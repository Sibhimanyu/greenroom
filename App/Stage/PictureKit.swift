//
//  PictureKit.swift
//  Greenroom
//
//  R71: the ONE Core Image kit every picture path draws through (the recording's `ShotDrawing`, the camera Zoom gets in
//  `ChannelCompositor`, the two-camera picture, the Stage's `StageRenderer` and takes recomposed in Edit). Fit, fill,
//  fit over blur, the rounded and bordered frame, the flat name card and the Ink backdrop live here and nowhere else;
//  every number comes from `PictureLook`, and which way a picture goes into a box is `PictureFitRules`. All rectangles
//  are in Core Image space (bottom-left origin).
//

import AppKit
import CoreImage
import CoreText
import Foundation

enum PictureKit {
    fileprivate static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    // MARK: Backdrop

    /// A flat `PictureLook.backdrop` (Ink) over `rect`.
    static func backdrop(_ rect: CGRect) -> CIImage {
        let c = PictureLook.backdrop
        return CIImage(color: CIColor(red: c.red, green: c.green, blue: c.blue, colorSpace: sRGB)!).cropped(to: rect)
    }

    // MARK: Fit

    /// Aspect-fill `image` over `rect`, centred, cropped to it.
    static func fill(_ image: CIImage, in rect: CGRect) -> CIImage { placed(image, in: rect, cover: true) }

    /// Aspect-fit `image` inside `rect`, centred, clipped to it. Leaves bars; callers draw it over a blur (`fitOverBlur`).
    static func fit(_ image: CIImage, in rect: CGRect) -> CIImage { placed(image, in: rect, cover: false) }

    private static func placed(_ image: CIImage, in rect: CGRect, cover: Bool) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return image }
        let sx = rect.width / e.width, sy = rect.height / e.height
        let scale = cover ? max(sx, sy) : min(sx, sy)
        let w = e.width * scale, h = e.height * scale
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.minX + (rect.width - w) / 2, y: rect.minY + (rect.height - h) / 2))
        return image.transformed(by: t).cropped(to: rect)
    }

    /// R55: the whole picture, centred, over a blurred, darkened, a little desaturated fill of itself.
    static func fitOverBlur(_ image: CIImage, in rect: CGRect) -> CIImage {
        let behind = fill(image, in: rect).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: PictureLook.blurRadius(box: rect.size)])
            .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: PictureLook.blurBrightness,
                                                            kCIInputSaturationKey: PictureLook.blurSaturation])
            .cropped(to: rect)
        return fit(image, in: rect).composited(over: behind).cropped(to: rect)
    }

    /// The picture in `rect` the way `way` says (`PictureFitRules`).
    static func place(_ image: CIImage, in rect: CGRect, way: PictureFitRules.Way) -> CIImage {
        switch way {
        case .fill: return fill(image, in: rect)
        case .fit: return fit(image, in: rect)
        case .fitOverBlur: return fitOverBlur(image, in: rect)
        }
    }

    /// A camera or person picture: fill when the shape is close, else whole over its own blur. `wantsFill` false is a
    /// box that asked for the plain fit (a design's Fit).
    static func placeCamera(_ image: CIImage, in rect: CGRect, wantsFill: Bool = true) -> CIImage {
        place(image, in: rect, way: PictureFitRules.way(source: image.extent.size, box: rect.size, wantsFill: wantsFill))
    }

    /// A screen: fill only when the shapes match, else whole over its own blur (R61.9).
    static func placeScreen(_ image: CIImage, in rect: CGRect) -> CIImage {
        place(image, in: rect, way: PictureFitRules.screenWay(source: image.extent.size, box: rect.size))
    }

    // MARK: Frame

    /// `image` clipped to `rect` with the corner `radius` (points of this picture) and, when `border`, the standard thin
    /// light line, `PictureLook.borderWidth` for a picture `canvasHeight` high.
    static func framed(_ image: CIImage, in rect: CGRect, canvasHeight: CGFloat, radius: CGFloat, border showsBorder: Bool) -> CIImage {
        let line = PictureLook.borderWidth(canvasHeight: canvasHeight)
        let width = max(Int(rect.width.rounded(.up)), 1), height = max(Int(rect.height.rounded(.up)), 1)
        func layer(_ line: CGFloat?) -> CIImage? {
            frameLayers.layer(width: width, height: height, radius: radius, line: line)?
                .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        }
        let clipped: CIImage
        if radius > 0.5 {
            guard let mask = layer(nil) else { return image }
            clipped = image.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        } else {
            clipped = image
        }
        guard showsBorder, let border = layer(line) else { return clipped }
        return border.composited(over: clipped)
    }

    /// The frame's two drawings, kept: a box asks again 30 times a second, and a kept picture is also uploaded once.
    static let frameLayers = FrameLayers()

    /// The corner mask (`line` nil) or the border line of a box, at the origin. Least recently used go first, so boxes
    /// gliding through many sizes never pile up; a drawing larger than the whole allowance is made and not kept.
    final class FrameLayers {
        private struct Key: Hashable { let width: Int, height: Int, radius: CGFloat, line: CGFloat? }
        private var kept: [Key: (image: CIImage, bytes: Int, used: Int)] = [:]
        private var clock = 0
        private(set) var bytes = 0
        private let lock = NSLock()
        let limitCount: Int, limitBytes: Int
        var count: Int { lock.lock(); defer { lock.unlock() }; return kept.count }

        init(limitCount: Int = 32, limitBytes: Int = 40 << 20) { self.limitCount = limitCount; self.limitBytes = limitBytes }

        func layer(width: Int, height: Int, radius: CGFloat, line: CGFloat?) -> CIImage? {
            let key = Key(width: width, height: height, radius: radius, line: line)
            lock.lock(); defer { lock.unlock() }
            clock += 1
            if let hit = kept[key] { kept[key]?.used = clock; return hit.image }
            guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: PictureKit.sRGB,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let box = CGRect(x: 0, y: 0, width: width, height: height)
            if let line {
                cg.setStrokeColor(CGColor(gray: 1, alpha: PictureLook.borderWhite)); cg.setLineWidth(line)
                cg.addPath(CGPath(roundedRect: box.insetBy(dx: line / 2, dy: line / 2), cornerWidth: radius, cornerHeight: radius,
                                  transform: nil)); cg.strokePath()
            } else {
                cg.setFillColor(CGColor(gray: 1, alpha: 1))
                cg.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)); cg.fillPath()
            }
            guard let made = cg.makeImage() else { return nil }
            let image = CIImage(cgImage: made), size = made.bytesPerRow * made.height
            guard size <= limitBytes, limitCount > 0 else { return image }
            while kept.count >= limitCount || bytes + size > limitBytes,
                  let oldest = kept.min(by: { $0.value.used < $1.value.used }) {
                kept[oldest.key] = nil
                bytes -= oldest.value.bytes
            }
            kept[key] = (image, size, clock)
            bytes += size
            return image
        }
    }

    /// The standard frame for a box inside the canvas: `PictureLook.cornerRadius` and the border.
    static func framedStandard(_ image: CIImage, in rect: CGRect, canvasHeight: CGFloat) -> CIImage {
        framed(image, in: rect, canvasHeight: canvasHeight, radius: PictureLook.cornerRadius(box: rect.size), border: true)
    }

    // MARK: Card

    /// The card for a box with no picture: flat Ink to the box's own edges, the name white, semibold, centred
    /// (`PictureLook.cardFontSize`), and an optional `note` line under it (R83.2). Origin zero, `size` big; callers translate it.
    static func card(name: String, size: CGSize, note: String? = nil) -> CIImage {
        let width = max(Int(size.width), 1), height = max(Int(size.height), 1)
        let flat = backdrop(CGRect(origin: .zero, size: size))
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return flat }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let fontSize = PictureLook.cardFontSize(box: size)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ])
        let inset = min(size.width, size.height) * 0.08
        // R83.2: an optional second line (a smaller, softer note) under the name; the pair stays centred.
        let noteSize = fontSize * 0.62
        let gap = note == nil ? 0 : fontSize * 0.3
        let block = fontSize * 1.4 + (note == nil ? 0 : gap + noteSize * 1.4)
        let top = (size.height + block) / 2
        text.draw(in: NSRect(x: inset, y: top - fontSize * 1.4, width: size.width - inset * 2, height: fontSize * 1.4))
        if let note {
            let line = NSAttributedString(string: note, attributes: [
                .font: NSFont.systemFont(ofSize: noteSize, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.6),
                .paragraphStyle: paragraph,
            ])
            line.draw(in: NSRect(x: inset, y: top - fontSize * 1.4 - gap - noteSize * 1.4, width: size.width - inset * 2, height: noteSize * 1.4))
        }
        guard let made = cg.makeImage() else { return flat }
        // Text over the flat Ink (the bitmap itself is transparent where nothing is drawn).
        return CIImage(cgImage: made).composited(over: flat)
    }

    // MARK: A room (`RoomStageLook`)

    /// Says that a buffer\u{2019}s numbers are sRGB, so the video encoder keeps a room\u{2019}s sand and greens as chosen
    /// instead of reading them as video levels. Buffers are reused, so outside a room the note is taken off again.
    static func saysItsColours(_ buffer: CVPixelBuffer, _ says: Bool) {
        let notes: [(CFString, CFString)] = [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
                                             (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB),
                                             (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)]
        for (key, value) in notes {
            if says { CVBufferSetAttachment(buffer, key, value, .shouldPropagate) } else { CVBufferRemoveAttachment(buffer, key) }
        }
    }

    /// A flat colour over `rect`.
    static func plate(_ colour: FaceTile.Colour, _ rect: CGRect) -> CIImage {
        CIImage(color: CIColor(red: colour.red, green: colour.green, blue: colour.blue, colorSpace: sRGB)!).cropped(to: rect)
    }

    /// A rounded rectangle to cut a tile with, at the origin.
    /// A line `width` wide just inside a rounded tile of `size`, clear everywhere else.
    static func edge(_ size: CGSize, radius: CGFloat, width line: CGFloat, colour: CGColor) -> CIImage {
        let width = max(Int(size.width.rounded(.up)), 1), height = max(Int(size.height.rounded(.up)), 1)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return CIImage.empty() }
        let inside = CGRect(origin: .zero, size: size).insetBy(dx: line / 2, dy: line / 2)
        let corner = min(max(0, radius - line / 2), min(inside.width, inside.height) / 2)
        cg.setStrokeColor(colour)
        cg.setLineWidth(line)
        cg.addPath(CGPath(roundedRect: inside, cornerWidth: corner, cornerHeight: corner, transform: nil))
        cg.strokePath()
        return cg.makeImage().map { CIImage(cgImage: $0) } ?? CIImage.empty()
    }

    static func mask(_ size: CGSize, radius: CGFloat) -> CIImage {
        let width = max(Int(size.width.rounded(.up)), 1), height = max(Int(size.height.rounded(.up)), 1)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
        }
        cg.setFillColor(CGColor(gray: 1, alpha: 1))
        cg.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: size.width, height: size.height), cornerWidth: radius,
                          cornerHeight: radius, transform: nil))
        cg.fillPath()
        return cg.makeImage().map { CIImage(cgImage: $0) } ?? CIImage.empty()
    }

    /// A room's camera-off tile: the whole of it in the person's colour, their initials large in the middle.
    static func face(initials: String, fill: CGColor, ink: CGColor, size: CGSize) -> CIImage {
        let whole = CGRect(origin: .zero, size: size)
        let flat = CIImage(color: CIColor(cgColor: fill)).cropped(to: whole)
        let letters = words(initials, font: roomFont((size.height * 0.2).rounded(), weight: 600), colour: ink,
                            size: nil, plate: nil)
        guard let letters else { return flat }
        let e = letters.extent
        return letters.transformed(by: CGAffineTransform(translationX: ((size.width - e.width) / 2).rounded(),
                                                         y: ((size.height - e.height) / 2).rounded()))
            .composited(over: flat).cropped(to: whole)
    }

    /// A name in a small dark pill, shortened to fit `widest`.
    static func pill(_ name: String, widest: CGFloat, ink: CGColor, scale: CGFloat) -> CIImage {
        let font = roomFont(RoomStageLook.pillText * scale, weight: 600)
        let height = RoomStageLook.pillHeight * scale, pad = 18 * scale
        func wide(_ text: String) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
        var shown = name
        let room = min(widest, 440 * scale) - 2 * pad
        if wide(shown) > room {
            while shown.count > 1, wide(shown + "\u{2026}") > room { shown.removeLast() }
            shown = shown.trimmingCharacters(in: .whitespaces) + "\u{2026}"
        }
        return words(shown, font: font, colour: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                     size: CGSize(width: wide(shown) + 2 * pad, height: height), plate: ink.copy(alpha: 0.78))
            ?? CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2))
    }

    /// Words as a picture of their own size, or centred in `size` on a capsule of `plate`.
    private static func words(_ text: String, font: NSFont, colour: CGColor, size: CGSize?, plate: CGColor?) -> CIImage? {
        let drawn = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(cgColor: colour) ?? .black])
        let needed = drawn.size()
        let width = max(Int(ceil(size?.width ?? needed.width)), 1), height = max(Int(ceil(size?.height ?? needed.height)), 1)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if let plate {
            cg.setFillColor(plate)
            let radius = CGFloat(height) / 2
            cg.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerWidth: radius,
                              cornerHeight: radius, transform: nil))
            cg.fillPath()
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        drawn.draw(at: NSPoint(x: (CGFloat(width) - needed.width) / 2, y: (CGFloat(height) - needed.height) / 2))
        return cg.makeImage().map { CIImage(cgImage: $0) }
    }

    /// The rooms' own font (Mona Sans, in the app's resources); the system's where it is not there.
    static func roomFont(_ size: CGFloat, weight: CGFloat) -> NSFont {
        guard let descriptor = roomDescriptor else { return .systemFont(ofSize: size, weight: .semibold) }
        let varied = CTFontDescriptorCreateCopyWithAttributes(
            descriptor, [kCTFontVariationAttribute: [0x77676874: weight]] as CFDictionary)   // the "wght" axis
        return CTFontCreateWithFontDescriptor(varied, size, nil) as NSFont
    }

    private static let roomDescriptor: CTFontDescriptor? = {
        var url = Bundle.main.url(forResource: "mona-sans", withExtension: "woff2")
        #if DEBUG
        // The tests have no resources: the file in the repo.
        if url == nil {
            url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("UI/Rooms/Resources/mona-sans.woff2")
        }
        #endif
        return url.flatMap { (CTFontManagerCreateFontDescriptorsFromURL($0 as CFURL) as? [CTFontDescriptor])?.first }
    }()
}
