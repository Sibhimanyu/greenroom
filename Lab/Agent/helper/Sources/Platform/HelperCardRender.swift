//
//  HelperCardRender.swift
//
//  Off-screen pictures of every tester-screen card and state, for review without showing a window:
//
//      GreenroomLabHelper --render-cards <dir>
//
//  draws each state over a sample desktop (a wallpaper gradient, a menu bar, an app window) into a PNG at 2x. The card's
//  content is the real `TesterCardView` (ImageRenderer), the dot and its counter are the real `CalibrationPainter`, the
//  dim is the real 70 % black; only the glass is an approximation (a blurred copy of what is behind the card, a dark tint
//  and a hairline), because Liquid Glass is drawn by the window server and has nothing to show in an image. No window
//  is created, no focus is taken. The off-screen render pattern is the Screenroom and Webcam ones (.context/rr, .context/wr).
//
import AppKit
import CoreImage
import SwiftUI

@MainActor
enum CardRender {
    struct Shot {
        var name: String
        var card: TesterCard?
        var scene: CalibrationScene?
    }

    static let displaySize = CGSize(width: 1440, height: 900)
    static let scale: CGFloat = 2

    /// A fixed moment, so the countdown reads the same every time: 4:52 left of 5:00.
    static let now = Date(timeIntervalSince1970: 1_766_400_000)
    static func pairing(_ edit: (inout PairingCard) -> Void = { _ in }) -> TesterCard {
        var card = PairingCard(code: "482913", hostName: "Sibhi's Mac", expiresAt: now.addingTimeInterval(292))
        edit(&card)
        return .pairing(card)
    }

    static var shots: [Shot] {
        [
            Shot(name: "tester-pairing", card: pairing()),
            Shot(name: "tester-pairing-wrong-code", card: pairing { $0.triesLeft = 2; $0.shakes = 1 }),
            Shot(name: "tester-pairing-paired", card: pairing { $0.phase = .paired }),
            Shot(name: "tester-pairing-closed", card: pairing { $0.phase = .closed }),
            Shot(name: "tester-calibration-intro", card: .calibrationIntro(CalibrationIntroCard(secondsLeft: 3, canSkip: true))),
            Shot(name: "tester-calibration-dot", card: nil,
                 scene: CalibrationScene(dot: GazeDisplay(x: 0.92, y: 0.92, progress: 0.4, leadIn: false, index: 3, total: 9), total: 9, canSkip: true)),
            Shot(name: "tester-calibration-done", card: .calibrationDone, scene: CalibrationScene(dot: nil, total: 9, canSkip: false)),
            Shot(name: "tester-identify", card: .identify(IdentifyRules.card(deviceName: "Lab-04", testerLabel: "Tester 2"))),
        ]
    }

    /// Renders every shot into `directory` (created if needed). Main thread.
    @discardableResult
    static func renderAll(to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written: [URL] = []
        for shot in shots {
            guard let png = png(of: shot) else { throw NSError(domain: "CardRender", code: 1, userInfo: [NSLocalizedDescriptionKey: "could not draw \(shot.name)"]) }
            let url = directory.appendingPathComponent(shot.name + ".png")
            try png.write(to: url)
            written.append(url)
        }
        return written
    }

    static func png(of shot: Shot) -> Data? {
        let w = Int(displaySize.width * scale), h = Int(displaySize.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        guard let base = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let cg = base.cgContext
        cg.scaleBy(x: scale, y: scale)               // points
        cg.translateBy(x: 0, y: displaySize.height)
        cg.scaleBy(x: 1, y: -1)                      // top-left origin, as the overlay's canvas
        let gc = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        defer { NSGraphicsContext.restoreGraphicsState() }

        drawDesktop(in: CGRect(origin: .zero, size: displaySize))
        if let scene = shot.scene {
            NSColor.black.withAlphaComponent(GazeRules.dimAlpha).setFill()
            CGRect(origin: .zero, size: displaySize).fill()
            CalibrationPainter.draw(scene, in: displaySize)
        }
        if let card = shot.card { drawCard(card, backdrop: cg.makeImage(), in: cg, context: gc) }
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: Desktop

    private static func drawDesktop(in rect: CGRect) {
        func rgb(_ v: Int, _ a: CGFloat = 1) -> NSColor { CalibrationPainter.colour(v, alpha: Double(a)) }
        NSGradient(colors: [rgb(0x2C4A6B), rgb(0x5B3A6B), rgb(0x8A5A4A)], atLocations: [0, 0.6, 1], colorSpace: .sRGB)?.draw(in: rect, angle: -45)
        // The app window behind everything.
        let win = CGRect(x: rect.width * 0.08, y: rect.height * 0.12, width: rect.width * 0.62, height: rect.height * 0.70)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.45); shadow.shadowBlurRadius = 50; shadow.shadowOffset = NSSize(width: 0, height: -20)
        shadow.set()
        rgb(0xF6F7F9).setFill()
        NSBezierPath(roundedRect: win, xRadius: 10, yRadius: 10).fill()
        NSGraphicsContext.restoreGraphicsState()
        rgb(0xD5DAE2).setFill()
        for (i, f) in [1.0, 0.6, 0.75, 0.9, 0.5, 0.8].enumerated() {
            NSBezierPath(roundedRect: CGRect(x: win.minX + 30, y: win.minY + 40 + CGFloat(i) * 32, width: (win.width - 60) * f, height: 14), xRadius: 4, yRadius: 4).fill()
        }
        // The menu bar.
        rgb(0x000000, 0.4).setFill()
        CGRect(x: 0, y: 0, width: rect.width, height: 24).fill()
        NSAttributedString(string: "Safari    File    Edit    View", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.white])
            .draw(at: CGPoint(x: 38, y: 4))
    }

    // MARK: Card

    private static func drawCard(_ card: TesterCard, backdrop: CGImage?, in cg: CGContext, context: NSGraphicsContext) {
        let width = CardRules.width(display: displaySize)
        let renderer = ImageRenderer(content: TesterCardView(card: card, width: width, clock: .fixed(now)))
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        guard let content = renderer.cgImage else {
            FileHandle.standardError.write(Data("render-cards: the card content did not render\n".utf8))
            return
        }
        let size = CGSize(width: CGFloat(content.width) / scale, height: CGFloat(content.height) / scale)
        let frame = CardRules.frame(display: displaySize, size: size)
        NSGraphicsContext.current = context      // the renderer leaves its own context current
        let shape = NSBezierPath(roundedRect: frame, xRadius: CardRules.cornerRadius, yRadius: CardRules.cornerRadius)

        // The shadow under the glass.
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: 14), blur: 34, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        NSColor.black.setFill(); shape.fill()
        cg.restoreGState()

        // The glass: a blurred copy of what is behind, a dark tint, a hairline.
        cg.saveGState()
        shape.addClip()
        if let backdrop, let blurred = blurred(backdrop, crop: frame) { draw(blurred, in: frame, cg: cg) }
        CalibrationPainter.colour(0x282A30, alpha: 0.74).setFill(); frame.fill()
        cg.restoreGState()
        CalibrationPainter.colour(0xFFFFFF, alpha: 0.18).setStroke()
        shape.lineWidth = 1; shape.stroke()

        draw(content, in: frame, cg: cg)
    }

    /// Draws an image upright into a top-left-origin context.
    private static func draw(_ image: CGImage, in rect: CGRect, cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: rect.minX, y: rect.maxY)
        cg.scaleBy(x: 1, y: -1)
        cg.draw(image, in: CGRect(origin: .zero, size: rect.size))
        cg.restoreGState()
    }

    private static func blurred(_ image: CGImage, crop frame: CGRect) -> CGImage? {
        let ci = CIImage(cgImage: image)
        // CIImage has a bottom-left origin and the card's frame is top-left, in points.
        let px = CGRect(x: frame.minX * scale, y: CGFloat(image.height) - frame.maxY * scale, width: frame.width * scale, height: frame.height * scale)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(28 * scale, forKey: kCIInputRadiusKey)
        guard let out = filter.outputImage?.cropped(to: px) else { return nil }
        return CIContext().createCGImage(out, from: px)
    }
}
