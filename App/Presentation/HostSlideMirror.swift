//
//  HostSlideMirror.swift
//  Greenroom
//
//  Stage S15.10: the host's own slide on air, as the presenter's page needs it. The coordinator says which slide is on air
//  (`set`, one entry point next to `PresentationFeed.setOwnSlide`); the one live presenter connection (`PresenterPeer`)
//  listens, says it to its page and, when the page asks for the picture, gets it encoded here (once per slide, a few kept).
//  The decisions are `HostSlideRules`. Any thread.
//
import CoreImage
import Foundation
import ImageIO

final class HostSlideMirror: @unchecked Sendable {
    static let shared = HostSlideMirror()

    private let lock = NSLock()
    private var currentID: String?
    private var image: CIImage?
    private var observerOwner: AnyObject?
    private var observer: ((String?) -> Void)?
    private var encoded: [(id: String, mime: String, data: Data)] = []
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// The slide on air (its id and decoded picture), or nil for none. Tells the connection when it changed.
    func set(id: String?, image: CIImage?) {
        let wire = (id.flatMap { HostSlideRules.isWireID($0) ? $0 : nil }, image)
        lock.lock()
        let slide = wire.0 != nil && wire.1 != nil
        let newID = slide ? wire.0 : nil
        let changed = newID != currentID
        currentID = newID; self.image = slide ? wire.1 : nil
        if newID == nil { encoded = [] }
        let tell = changed ? observer : nil
        lock.unlock()
        tell?(newID)
    }

    /// The id of the slide on air now.
    var current: String? { lock.lock(); defer { lock.unlock() }; return currentID }

    /// The connection that listens (only one is live). `nil` stops it, and only the owner can stop it; true when it was.
    @discardableResult
    func setObserver(owner: AnyObject, _ observe: ((String?) -> Void)?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let observe { observerOwner = owner; observer = observe; return true }
        guard observerOwner === owner else { return false }
        observerOwner = nil; observer = nil
        return true
    }

    /// The picture of slide `id` as it goes to the page (long side at most `HostSlideRules.maxLongSide`), or nil when that
    /// slide is no longer the one on air. Encoding is slow: call off the main thread.
    func picture(for id: String) -> (mime: String, data: Data)? {
        lock.lock()
        guard id == currentID, let image else { lock.unlock(); return nil }
        if let hit = encoded.first(where: { $0.id == id }) { lock.unlock(); return (hit.mime, hit.data) }
        lock.unlock()
        guard let made = Self.encode(image) else { return nil }
        lock.lock()
        if id == currentID { encoded = Array((encoded + [(id, made.mime, made.data)]).suffix(2)) }
        lock.unlock()
        return made
    }

    /// JPEG (a slide is shown on black, so no alpha is kept), scaled down to the long side, never up.
    static func encode(_ source: CIImage) -> (mime: String, data: Data)? {
        let extent = source.extent.integral
        guard extent.width >= 1, extent.height >= 1, extent.width.isFinite, extent.height.isFinite else { return nil }
        let size = HostSlideRules.scaledSize(width: Int(extent.width), height: Int(extent.height))
        var picture = source.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        if size.width != Int(extent.width) || size.height != Int(extent.height) {
            let k = Double(size.width) / extent.width
            picture = picture.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
        }
        picture = picture.cropped(to: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = context.jpegRepresentation(of: picture, colorSpace: space,
                                                     options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.9]) else { return nil }
        return ("image/jpeg", data)
    }
}
