//
//  HelperIndicatorArt.swift
//
//  The menu bar item's two symbols, and off-screen pictures of the item and its menu for review
//  (`GreenroomLabHelper --render-cards <dir>`; no status item and no window is made).
//
import AppKit
import SwiftUI

enum IndicatorArt {
    static func image(_ i: TesterIndicator) -> NSImage {
        if !i.recording, let eye = NSImage(systemSymbolName: "eye", accessibilityDescription: nil) {
            eye.isTemplate = true       // black or white with the menu bar
            return eye
        }
        let dot = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            NSColor(LabColor.timeDot).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        dot.isTemplate = false
        return dot
    }
}

@MainActor
enum IndicatorRender {
    static var shots: [(name: String, indicator: TesterIndicator)] {
        [("recording", TesterIndicator(recording: true, streams: ["screen", "camera", "mic"])),
         ("watched", TesterIndicator(recording: false, streams: ["screen", "camera", "mic"])),
         ("recording-part-seen", TesterIndicator(recording: true, streams: ["screen", "camera", "mic", "sound"], unrecorded: ["camera"])),
         ("starting", TesterIndicator(recording: false))]
    }

    static func renderAll(to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try shots.flatMap { shot in
            try [false, true].map { dark in
                guard let png = png(shot.indicator, dark: dark) else { throw NSError(domain: "IndicatorRender", code: 1) }
                let url = directory.appendingPathComponent("indicator-\(shot.name)-\(dark ? "dark" : "light").png")
                try png.write(to: url)
                return url
            }
        }
    }

    /// A menu bar with the item, and its open menu under it.
    static func png(_ i: TesterIndicator, dark: Bool) -> Data? {
        let size = NSSize(width: 920, height: 76), scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            let ink: NSColor = dark ? .white : .black
            (dark ? NSColor(white: 0.14, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
            NSRect(origin: .zero, size: size).fill()
            (dark ? NSColor(white: 0.05, alpha: 1) : NSColor(white: 0.99, alpha: 1)).setFill()
            NSRect(x: 0, y: size.height - 24, width: size.width, height: 24).fill()
            var image = IndicatorArt.image(i)
            if image.isTemplate {
                let template = image
                image = NSImage(size: template.size, flipped: false) { rect in
                    template.draw(in: rect)
                    ink.set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
            }
            image.draw(in: NSRect(x: 20, y: size.height - 12 - image.size.height / 2, width: image.size.width, height: image.size.height))
            NSAttributedString(string: IndicatorRules.title(i), attributes: [.font: NSFont.menuBarFont(ofSize: 0), .foregroundColor: ink])
                .draw(at: NSPoint(x: 24 + image.size.width, y: size.height - 20))
            let line = NSAttributedString(string: IndicatorRules.line(i), attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: ink.withAlphaComponent(0.35)])
            (dark ? NSColor(white: 0.22, alpha: 1) : .white).setFill()
            NSBezierPath(roundedRect: NSRect(x: 14, y: 10, width: line.size().width + 28, height: 30), xRadius: 8, yRadius: 8).fill()
            line.draw(at: NSPoint(x: 28, y: 25 - line.size().height / 2))
        }
        return rep.representation(using: .png, properties: [:])
    }
}
