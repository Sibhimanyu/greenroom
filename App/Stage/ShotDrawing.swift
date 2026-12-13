//
//  ShotDrawing.swift
//  Greenroom
//
//  How a shot is drawn from the people frames, the share, the owner's layers and the Stage
//  (docs/specs/studio-recording.md, R12, R13, R20): the one drawing the program (full size, its own
//  queue) and the shot previews (1/6 size, their own queue) both use. An instance holds caches (name
//  cards, converted people frames, overlay text), so it belongs to ONE serial queue. The chat and
//  reactions overlay (R21) is drawn after the shot by `applyOverlays`.
//

import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

final class ShotDrawing {
    /// What there is to draw from, all by reference.
    struct Inputs {
        var stage: CVPixelBuffer?
        var sources: DirectorSources
        var people: [UInt32: PeopleFrame] = [:]
        var share: PeopleFrame?
        var layers: StageLayerFrame?
        var names: [UInt32: String] = [:]
        var ownerName = "You"
        /// R21: the chat and reactions to draw on top at this moment; nil when nothing shows.
        var overlay: OverlayFrame?
    }

    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private var cards: [String: CIImage] = [:]
    private var convertedCache: [UInt32: (time: CMTime, image: CIImage)] = [:]

    /// The picture of `shot` from `inputs`, `scale` times the program's size (1 for the program, 1/6 for a
    /// 320x180 preview): cells, picture fits and name cards are all made at that size.
    func picture(for shot: Shot, _ snap: Inputs, scale: CGFloat = 1) -> CIImage {
        let outputSize = CGSize(width: DirectorRules.programSize.width * scale, height: DirectorRules.programSize.height * scale)
        let canvas = CGRect(origin: .zero, size: outputSize)
        var out = CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue,
                                         colorSpace: sRGB)!).cropped(to: canvas)
        let isShareShot: Bool = { if case .shareAndCamera = shot { return true } else { return false } }()
        for (index, cell) in DirectorRules.layout(for: shot, sources: snap.sources).enumerated() {
            // The layout is top-left origin, Core Image bottom-left.
            let rect = CGRect(x: cell.rect.minX * scale, y: outputSize.height - cell.rect.maxY * scale,
                              width: cell.rect.width * scale, height: cell.rect.height * scale)
            // R13.2: no picture shows the name card, never black.
            let drawn: CIImage
            if let source = image(of: cell.source, snap) {
                drawn = Self.fit(source, in: rect)
            } else {
                drawn = card(name: name(of: cell.source, snap), size: rect.size)
                    .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
            }
            // R32.3: the corner camera is a rounded, thinly framed picture, so it reads apart from the share.
            if isShareShot, index > 0 {
                out = Self.framed(drawn, in: rect, scale: scale).composited(over: out)
            } else {
                out = drawn.composited(over: out)
            }
        }
        return out.cropped(to: canvas)
    }

    private func image(of source: ProgramSource, _ snap: Inputs) -> CIImage? {
        switch source {
        case .stage: return snap.stage.map { CIImage(cvPixelBuffer: $0) }
        case .person(let id): return snap.people[id].flatMap(converted)
        case .share: return snap.share.flatMap(converted)
        case .ownerCamera: return snap.layers?.camera.map { CIImage(cvPixelBuffer: $0) }
        case .ownerScreen: return snap.layers?.screen
        }
    }

    /// A people frame as a drawable picture. Core Image cannot read planar I420, so it is converted
    /// once per arriving frame (cached by who and when), not once per program tick.
    private func converted(_ frame: PeopleFrame) -> CIImage? {
        let key = frame.isShare ? UInt32.max : frame.userID
        if let hit = convertedCache[key], hit.time == frame.hostTime { return hit.image }
        guard let bgra = I420Conversion.bgra(from: frame.pixelBuffer) else { return nil }
        let image = CIImage(cvPixelBuffer: bgra)
        if convertedCache.count > 24 { convertedCache.removeAll() }
        convertedCache[key] = (frame.hostTime, image)
        return image
    }

    private func name(of source: ProgramSource, _ snap: Inputs) -> String {
        switch source {
        case .person(let id): return snap.names[id] ?? "Participant"
        case .share: return "No share"
        case .ownerCamera: return snap.ownerName
        case .ownerScreen: return "No screen"
        case .stage: return ""
        }
    }

    /// `image` clipped to a rounded rectangle at `rect` with a thin light border (R32.3), sized for `scale`.
    private static func framed(_ image: CIImage, in rect: CGRect, scale: CGFloat) -> CIImage {
        let radius = max(2, 14 * scale)
        let line = max(1, 3 * scale)
        let width = max(Int(rect.width.rounded(.up)), 1), height = max(Int(rect.height.rounded(.up)), 1)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func layer(draw: (CGContext, CGRect) -> Void) -> CIImage? {
            guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            draw(cg, CGRect(x: 0, y: 0, width: width, height: height))
            return cg.makeImage().map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY)) }
        }
        let mask = layer { cg, box in
            cg.setFillColor(CGColor(gray: 1, alpha: 1))
            cg.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)); cg.fillPath()
        }
        let border = layer { cg, box in
            cg.setStrokeColor(CGColor(gray: 1, alpha: 0.85)); cg.setLineWidth(line)
            cg.addPath(CGPath(roundedRect: box.insetBy(dx: line / 2, dy: line / 2), cornerWidth: radius, cornerHeight: radius,
                              transform: nil)); cg.strokePath()
        }
        guard let mask, let border else { return image }
        let clipped = image.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        return border.composited(over: clipped)
    }

    /// Aspect-fit `image` inside `rect`, centred, clipped to it.
    private static func fit(_ image: CIImage, in rect: CGRect) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return image }
        let scale = min(rect.width / e.width, rect.height / e.height)
        let w = e.width * scale, h = e.height * scale
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.minX + (rect.width - w) / 2, y: rect.minY + (rect.height - h) / 2))
        return image.transformed(by: t).cropped(to: rect)
    }

    // MARK: Name cards (R13.2)

    /// A dark plate with the name, from the DESIGN.md neutrals only (`--ink`, white, the
    /// plate lightened by white at low alpha), like `AudioOnlyCard`. Cached per name and size.
    private func card(name: String, size: CGSize) -> CIImage {
        let key = "\(name)|\(Int(size.width))x\(Int(size.height))"
        if let hit = cards[key] { return hit }
        let image = Self.drawCard(name: name, size: size)
        if cards.count > 24 { cards.removeAll() }
        cards[key] = image
        return image
    }

    private static func drawCard(name: String, size: CGSize) -> CIImage {
        let width = max(Int(size.width), 1), height = max(Int(size.height), 1)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        }
        let graphics = NSGraphicsContext(cgContext: cg, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor(srgbRed: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        NSColor.white.withAlphaComponent(0.08).setFill()
        let inset = min(size.width, size.height) * 0.04
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset),
                     xRadius: inset, yRadius: inset).fill()

        let fontSize = max(14, min(size.height * 0.09, size.width * 0.08))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ])
        let box = NSRect(x: inset * 2, y: (size.height - fontSize * 1.4) / 2, width: size.width - inset * 4, height: fontSize * 1.4)
        text.draw(in: box)
        guard let made = cg.makeImage() else { return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)) }
        return CIImage(cgImage: made)
    }

    // MARK: Overlays (R21)

    private let overlayDrawing = OverlayDrawing()

    /// The chat and reactions over `base`, after the shot (and its cross-fade) is drawn, so the program, the
    /// meeting (when it takes the program) and the preview tiles all carry them (R21.4, R21.5). See `OverlayDrawing`.
    func applyOverlays(to base: CIImage, _ frame: OverlayFrame?, scale: CGFloat = 1) -> CIImage {
        overlayDrawing.apply(to: base, frame, scale: scale)
    }
}
