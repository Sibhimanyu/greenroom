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
import Foundation

enum PictureKit {
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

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
        func layer(draw: (CGContext, CGRect) -> Void) -> CIImage? {
            guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            draw(cg, CGRect(x: 0, y: 0, width: width, height: height))
            return cg.makeImage().map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY)) }
        }
        let clipped: CIImage
        if radius > 0.5 {
            guard let mask = layer(draw: { cg, box in
                cg.setFillColor(CGColor(gray: 1, alpha: 1))
                cg.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)); cg.fillPath()
            }) else { return image }
            clipped = image.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        } else {
            clipped = image
        }
        guard showsBorder, let border = layer(draw: { cg, box in
            cg.setStrokeColor(CGColor(gray: 1, alpha: PictureLook.borderWhite)); cg.setLineWidth(line)
            cg.addPath(CGPath(roundedRect: box.insetBy(dx: line / 2, dy: line / 2), cornerWidth: radius, cornerHeight: radius,
                              transform: nil)); cg.strokePath()
        }) else { return clipped }
        return border.composited(over: clipped)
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
}
