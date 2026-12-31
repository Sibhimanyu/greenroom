//
//  RoomAudienceFeed.swift
//  Greenroom
//
//  What Greenroom Rooms puts on the audience screen, in place of the recording's picture. Only a room sets it,
//  and only `ProjectorRenderer` reads it, so the recording and what guests are sent never change. With nothing
//  set (the everyday interface) the Projector draws as it always has.
//

import CoreImage
import CoreVideo
import SwiftUI

/// Laid over the finished page, after everything else. Asked on the Projector\u{2019}s queue.
protocol RoomFeedOverlay: AnyObject {
    /// It is to be drawn steadily.
    func moves(at now: TimeInterval) -> Bool
    /// Nil while there is nothing: the page is as it was.
    func over(_ page: CIImage, at now: TimeInterval) -> CIImage?
    /// The screen closed: gone at once.
    func clear()
}

final class RoomAudienceFeed {
    /// A place in the page that live video fills.
    struct Slot {
        enum Source {
            /// The shared screen, fitted whole.
            case screen
            /// The picture that is recorded, fitted whole.
            case recording
            /// The audience screen's own layout, drawn live by the program at the page's shape; placed over the whole page.
            case own
            /// The host's own camera, cropped to fill.
            case me
            /// A guest by number: the newest frame is taken as the picture is drawn, and cropped to fill.
            case person(UInt32)
            /// A guest's newest picture, cropped to fill.
            case picture(CIImage)
        }
        /// In the picture's own pixels, origin bottom left.
        var rect: CGRect
        var source: Source
        /// Corners left square: it goes to the page's edges.
        var square = false
        /// Below 1 while it fades in.
        var alpha: CGFloat = 1
    }

    struct Content {
        /// A change of this cross-fades.
        var key = ""
        var under: CIImage
        var slots: [Slot] = []
        var over: CIImage?
        /// Reactions rising over the finished page (`RoomFloatRules`), as it is at this moment. Nil while none is up.
        var rising: ((CIImage) -> CIImage)?
        /// The page's size, which is the audience display's shape. Only a room's page is ever another size.
        var size = DirectorRules.programSize
        /// The shared screen is on its way to another place.
        var glides = false
        /// The host's newest camera picture. Any thread.
        var ownCamera: (() -> CameraPicture?)?
        /// The newest picture the recorder was given. Any thread.
        var recording: (() -> CVPixelBuffer?)?
        /// A chosen layout\u{2019}s placeholder for the shared screen, for a laptop that is sent the page around its own.
        var screenStandIn: CIImage?
        /// The newest picture of the audience screen's own layout (`offerOwn`). Any thread.
        var own: (() -> CVPixelBuffer?)? = { RoomAudienceFeed.shared.newestOwn }
        /// Something on it moves by itself, so it is drawn steadily.
        var moves: Bool {
            glides || rising != nil || slots.contains { switch $0.source { case .me, .person: return true; default: return false } }
        }
        /// The shared screen is to be read even when the recording's layout leaves it out.
        var wantsScreen: Bool { slots.contains { if case .screen = $0.source { return true } else { return false } } }
        var showsOwn: Bool { slots.contains { if case .own = $0.source { return true } else { return false } } }
        /// The recorder's picture (or the own layout's), when the page is that and nothing else: corner to corner, the page's own size, in
        /// the colours it is shown in. Then the full draw would only copy it. Nil: the page is to be drawn.
        func wholeRecording() -> CVPixelBuffer? {
            guard over == nil, rising == nil, slots.count == 1, let slot = slots.first, slot.alpha == 1,
                  slot.rect == CGRect(origin: .zero, size: size), let picture = only(slot.source),
                  CVPixelBufferGetWidth(picture) == Int(size.width), CVPixelBufferGetHeight(picture) == Int(size.height),
                  CVPixelBufferGetPixelFormatType(picture) == kCVPixelFormatType_32BGRA,
                  Self.says(picture, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
                  Self.says(picture, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB) else { return nil }
            return picture
        }
        private func only(_ source: Slot.Source) -> CVPixelBuffer? {
            switch source {
            case .recording: return recording?()
            case .own: return own?()
            default: return nil
            }
        }
        private static func says(_ buffer: CVPixelBuffer, _ key: CFString, _ value: CFString) -> Bool {
            (CVBufferCopyAttachment(buffer, key, nil) as? String) == value as String
        }
    }

    static let shared = RoomAudienceFeed()
    /// What lies over the finished page (`RoomOverlay`, day 29): the Projector\u{2019}s alone. Nil outside a room.
    var overlay: RoomFeedOverlay? {
        get { lock.lock(); defer { lock.unlock() }; return laid }
        set { lock.lock(); laid = newValue; lock.unlock() }
    }
    private var laid: RoomFeedOverlay?
    static let fade: TimeInterval = 0.3
    static let corner: CGFloat = 36

    private let lock = NSLock()
    private var held: Content?
    private var frame: CVPixelBuffer?
    /// The revision (`RoomScreenPlan`) what is held is up to date with, and the one `frame` was made for.
    private var stamped: Int?, framed: Int?
    private var ownFrame: CVPixelBuffer?
    private var key = ""
    private var last: CIImage?
    private var from: CIImage?
    private var since: TimeInterval = 0
    private var listeners: [ObjectIdentifier: () -> Void] = [:]

    /// Nil outside a room.
    var content: Content? {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set {
            lock.lock()
            // A page without an own layout keeps none of its pictures, and one layout\u{2019}s are never another\u{2019}s: an
            // old one must not flash up later.
            if newValue?.showsOwn != true || newValue?.key != held?.key { ownFrame = nil }
            held = newValue
            if newValue == nil { frame = nil; last = nil; from = nil; key = ""; stamped = nil; framed = nil }
            let wake = Array(listeners.values)
            let over = newValue == nil ? laid : nil
            lock.unlock()
            over?.clear()
            wake.forEach { $0() }
        }
    }

    /// Told of every change at once, so what changed is not left for the next slow tick. Nil stops it.
    func listen(_ owner: AnyObject, _ wake: (() -> Void)?) {
        lock.lock(); listeners[ObjectIdentifier(owner)] = wake; lock.unlock()
    }

    /// A new live picture is there to be drawn, such as the next recorded one.
    func pictureArrived() {
        lock.lock(); let wake = Array(listeners.values); lock.unlock()
        wake.forEach { $0() }
    }

    /// The size the program is to draw the own layout at: nil unless the page shows one.
    var ownPage: CGSize? {
        lock.lock(); defer { lock.unlock() }
        return held?.showsOwn == true ? held?.size : nil
    }

    var newestOwn: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return ownFrame }

    /// The program's newest picture of the own layout.
    func offerOwn(_ buffer: CVPixelBuffer) {
        lock.lock()
        let wanted = held?.showsOwn == true
        if wanted { ownFrame = buffer }
        lock.unlock()
        if wanted { pictureArrived() }
    }

    /// The layout is put away: its last picture goes too.
    func dropOwn() { lock.lock(); ownFrame = nil; lock.unlock() }

    /// A change is still fading in.
    func isFading(at now: TimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return from != nil && now - since < Self.fade
    }

    /// The last picture put on the audience screen, for the card's live view.
    var lastFrame: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return frame }
    func drew(_ buffer: CVPixelBuffer, revision: Int? = nil) {
        lock.lock(); if held != nil { frame = buffer; framed = revision }; lock.unlock()
    }
    /// What is held is what this revision wants; a change of it is drawn at once.
    func stamp(_ revision: Int) {
        lock.lock()
        let wake = stamped == revision || held == nil ? [] : Array(listeners.values)
        if held != nil { stamped = revision }
        lock.unlock()
        wake.forEach { $0() }
    }
    /// What is to be drawn, with its revision, read together.
    var snapshot: (content: Content?, revision: Int?) { lock.lock(); defer { lock.unlock() }; return (held, stamped) }
    var drawnRevision: Int? { lock.lock(); defer { lock.unlock() }; return framed }
    /// The last picture, only if it was made for this revision or a later one.
    func lastFrame(atLeast revision: Int) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return framed.map { $0 >= revision } == true ? frame : nil
    }
    /// A window is about to be made: its first picture does not fade in from what another one showed.
    func forgetLast() { lock.lock(); last = nil; from = nil; key = ""; lock.unlock() }

    /// A page as a picture, drawn into pixels of our own that are cleared first. `ImageRenderer.cgImage` must not be
    /// used here: for a view that draws nothing it hands back whatever it drew last (day 19: People's name tags stayed
    /// on top of Chat).
    @MainActor static func picture(of view: some View, size: CGSize) -> CIImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.clear(CGRect(origin: .zero, size: size))
        renderer.render { _, draw in draw(context) }
        return context.makeImage().map { CIImage(cgImage: $0) }
    }

    /// The page with its live pictures in place.
    static func compose(_ content: Content, screen: CIImage?, me: CameraPicture?) -> CIImage {
        var image = content.under
        for slot in content.slots {
            let picture: CIImage?
            var fills = true
            switch slot.source {
            case .screen: picture = screen; fills = false
            case .recording: picture = content.recording?().map { CIImage(cvPixelBuffer: $0) }; fills = false
            case .own: picture = content.own?().map { CIImage(cvPixelBuffer: $0) }; fills = false
            case .me: picture = me?.image
            case .person: picture = nil   // the projector has made it a picture, when there is one
            case .picture(let held): picture = held
            }
            guard let picture, picture.extent.width > 0, picture.extent.height > 0 else { continue }
            let wide = slot.rect.width / picture.extent.width, high = slot.rect.height / picture.extent.height
            let k = fills ? max(wide, high) : min(wide, high)
            let size = CGSize(width: picture.extent.width * k, height: picture.extent.height * k)
            let placed = picture
                .transformed(by: CGAffineTransform(translationX: -picture.extent.minX, y: -picture.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: k, y: k))
                .transformed(by: CGAffineTransform(translationX: slot.rect.midX - size.width / 2,
                                                   y: slot.rect.midY - size.height / 2))
            let area = fills ? slot.rect : placed.extent.intersection(slot.rect)
            guard let mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
                "inputExtent": CIVector(cgRect: area), "inputRadius": slot.square ? 0 : corner, "inputColor": CIColor(red: slot.alpha, green: slot.alpha, blue: slot.alpha)])?.outputImage
            else { continue }
            image = placed.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask]).cropped(to: image.extent)
        }
        if let over = content.over { image = over.composited(over: image) }
        if let rising = content.rising { image = rising(image) }
        return image
    }

    /// The pixels of `picture` into `buffer` of the same size, and nothing else of it: the audience screen's own buffer
    /// says nothing of its colours, as when it is drawn. False: draw instead.
    static func copy(_ picture: CVPixelBuffer, into buffer: CVPixelBuffer) -> Bool {
        let high = CVPixelBufferGetHeight(picture)
        guard CVPixelBufferGetWidth(picture) == CVPixelBufferGetWidth(buffer), high == CVPixelBufferGetHeight(buffer),
              CVPixelBufferLockBaseAddress(picture, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let from = CVPixelBufferGetBaseAddress(picture), let to = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let fromRow = CVPixelBufferGetBytesPerRow(picture), toRow = CVPixelBufferGetBytesPerRow(buffer)
        if fromRow == toRow {
            memcpy(to, from, fromRow * high)
        } else {
            for y in 0..<high { memcpy(to + y * toRow, from + y * fromRow, min(fromRow, toRow)) }
        }
        return true
    }

    /// `image`, or partway to it while a change is still fading in.
    func faded(_ image: CIImage, key new: String, at now: TimeInterval) -> CIImage {
        lock.lock(); defer { lock.unlock() }
        if new != key {
            from = key.isEmpty ? nil : last
            key = new
            since = now
        }
        var out = image
        let t = (now - since) / Self.fade
        if let from, t < 1 {
            out = from.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: image, kCIInputTimeKey: max(0, t)]).cropped(to: image.extent)
        } else {
            from = nil
        }
        last = image
        return out
    }
}
