//
//  RoomMorphPicture.swift
//  Greenroom Rooms
//
//  The flat picture of the room window that RoomMorph starts from or ends on, with the live video put where it is
//  shown, and the marks the room’s views leave for it.
//

import AppKit
import SwiftUI

// MARK: The picture of the room

/// Marks what the flat picture of a window cannot take by itself.
struct RoomMorphMark: View {
    enum Kind {
        /// The room\u{2019}s picture tile, whose rounded shape everything in it keeps to.
        case box(corner: CGFloat)
        /// A live picture, drawn 16 by 9 in this view\u{2019}s middle.
        case live(() -> NSImage?)
        /// Lies over a live picture: it stays on top.
        case over(corner: CGFloat)
    }
    let kind: Kind
    @Environment(\.roomsSolid) private var solid

    /// Off-screen renders have no room window to take a picture of, and cannot draw an AppKit view.
    var body: some View { if !solid { Anchor(kind: kind) } }

    private struct Anchor: NSViewRepresentable {
        let kind: Kind

        func makeNSView(context: Context) -> RoomMorphMarkView { RoomMorphMarkView() }
        func updateNSView(_ view: RoomMorphMarkView, context: Context) { view.kind = kind }
    }
}

final class RoomMorphMarkView: NSView {
    var kind: RoomMorphMark.Kind?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A view whose video a flat picture shows black: hidden while the picture is taken, so its ground shows.
@MainActor protocol RoomMorphVideo: NSView {
    var morphHides: [NSView] { get }
}

enum RoomMorphPicture {
    /// The window\u{2019}s page as it looks, with the live picture where it is shown.
    /// `sharp`: at the screen\u{2019}s own scale. Else one pixel to the point, which takes a fraction of the time and is
    /// for a picture that starts moving at once.
    @MainActor static func of(_ view: NSView, sharp: Bool = true) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        var marks: [RoomMorphMarkView] = []
        var videos: [NSView] = []
        func walk(_ v: NSView) {
            if v.isHidden { return }
            if let mark = v as? RoomMorphMarkView { marks.append(mark) }
            if let video = v as? RoomMorphVideo { videos += video.morphHides.filter { !$0.isHidden } }
            v.subviews.forEach(walk)
        }
        walk(view)
        videos.forEach { $0.isHidden = true }
        defer { videos.forEach { $0.isHidden = false } }
        let size = view.bounds.size
        guard !view.bounds.isEmpty, let shot = sharp ? view.bitmapImageRepForCachingDisplay(in: view.bounds)
                : NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let canvas = CGContext(data: nil, width: shot.pixelsWide, height: shot.pixelsHigh, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        shot.size = size
        view.cacheDisplay(in: view.bounds, to: shot)
        canvas.scaleBy(x: CGFloat(shot.pixelsWide) / size.width, y: CGFloat(shot.pixelsHigh) / size.height)
        let context = NSGraphicsContext(cgContext: canvas, flipped: false)
        let all = CGRect(origin: .zero, size: size)
        /// A mark\u{2019}s place in the picture, which counts from the bottom.
        func place(_ mark: NSView) -> CGRect {
            var rect = mark.convert(mark.bounds, to: view)
            if view.isFlipped { rect.origin.y = size.height - rect.maxY }
            return rect
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        // The page paints no ground of its own (the window's frost sheets do), so the picture gets it here.
        NSColor(Brand.ground).setFill()
        all.fill()
        shot.draw(in: all)
        let boxes: [(CGRect, CGFloat)] = marks.compactMap {
            if case .box(let corner) = $0.kind { return (place($0), corner) }
            return nil
        }
        for mark in marks {
            guard case .live(let image) = mark.kind else { continue }
            let area = place(mark)
            let rect = RoomMorphRules.board(in: area)
            NSGraphicsContext.saveGraphicsState()
            if let box = boxes.first(where: { $0.0.intersects(area) }) {
                NSBezierPath(roundedRect: box.0, xRadius: box.1, yRadius: box.1).addClip()
            }
            if let picture = image() {
                picture.draw(in: rect)
            } else {
                NSColor(Brand.quietDeep).setFill()
                rect.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        for mark in marks {
            guard case .over(let corner) = mark.kind else { continue }
            let area = place(mark)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: area, xRadius: corner, yRadius: corner).addClip()
            shot.draw(in: all)
            NSGraphicsContext.restoreGraphicsState()
        }
        context.flushGraphics()
        return canvas.makeImage()
    }
}
