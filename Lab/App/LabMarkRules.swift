//
//  LabMarkRules.swift
//
//  Pen tools over a tile (docs/specs/lab.md R24, R27). The drawing itself is Greenroom's own
//  (`ScreenAnnotationModel`, `AnnotationCanvasView`, `AnnotationPainter`, `AnnotationToolbarView`); what is
//  Lab's is where a mark lives and how it is reported:
//
//   - A tile's canvas works in a fixed REFERENCE size (1000 points wide, the device screen's own shape). The
//     canvas view is scaled onto whatever the tile is showing, so a mark keeps its place when the tile grows
//     into the focused view and nothing has to be rescaled.
//   - A mark goes to the agent and into the log in device-normalised coordinates, 0 to 1, top-left origin,
//     found with Greenroom's own `MarkProjection`.
//   - Each change to the model is turned into the event it means: begin, end, erase (the strokes left, which
//     also covers a move or resize) or clear. The player replays them (`replay`).
//
//  Pure: Foundation and CoreGraphics, plus `MarkProjection` from ScreenAnnotation.swift.
//
import CoreGraphics
import Foundation

enum LabMarkRules {
    /// The canvas is this many points wide.
    static let referenceWidth: CGFloat = 1000

    /// The canvas size for a device screen of `aspect` (width over height); 16:9 until the first picture says otherwise.
    static func referenceSize(aspect: CGFloat) -> CGSize {
        let a = aspect.isFinite && aspect > 0.2 && aspect < 6 ? aspect : 16.0 / 9.0
        return CGSize(width: referenceWidth, height: (referenceWidth / a).rounded())
    }

    /// Points in canvas space to `[x, y]` pairs in 0...1. A point outside the canvas is held on its edge.
    static func normalised(_ points: [CGPoint], reference: CGSize) -> [[Double]] {
        let source = CGRect(origin: .zero, size: reference)
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard source.width > 1, source.height > 1 else { return [] }
        return points.map { p in
            let inside = CGPoint(x: min(max(p.x, 0), source.maxX.nextDown), y: min(max(p.y, 0), source.maxY.nextDown))
            let q = MarkProjection.canvasPoint(forGlobal: inside, source: source, placed: unit) ?? .zero
            return [Double(q.x), Double(q.y)]
        }
    }

    /// "#RRGGBB" from sRGB components in 0...1.
    static func hex(red: Double, green: Double, blue: Double) -> String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    /// What the model holds at one moment, already normalised.
    struct State: Equatable {
        var marks: [LabMarkRecord] = []
        var inProgress: LabMarkRecord?
    }

    /// The events a change from `old` to `new` means (usually none or one). `eraserActive`: the eraser tool is picked, so
    /// an empty screen after a change is an erase and not the trash button's clear.
    static func events(from old: State, to new: State, eraserActive: Bool, at ms: Int, device: String) -> [LabEvent] {
        if old.inProgress == nil, let started = new.inProgress {
            var first = started
            first.points = Array(started.points.prefix(1))
            return [LabEventRules.mark(.markBegin, at: ms, device: device, stroke: first)]
        }
        if new.marks == old.marks { return [] }
        if new.marks.count == old.marks.count + 1, Array(new.marks.dropLast()) == old.marks, let added = new.marks.last {
            return [LabEventRules.mark(.markEnd, at: ms, device: device, stroke: added)]
        }
        if new.marks.isEmpty, !old.marks.isEmpty, !eraserActive {
            return [LabEventRules.markClear(at: ms, device: device)]
        }
        return [LabEventRules.markErase(at: ms, device: device, remaining: new.marks)]
    }

    /// The strokes on a device's screen at `ms` into the take, replayed from the log.
    static func replay(_ events: [LabEvent], device: String, atMs ms: Int) -> [LabMarkRecord] {
        var marks: [LabMarkRecord] = []
        for e in LabEventRules.sorted(events) where e.device == device && e.t <= ms {
            switch e.kind {
            case .markEnd:
                if let tool = e.payload.tool, let color = e.payload.color, let points = e.payload.points {
                    marks.append(LabMarkRecord(tool: tool, color: color, points: points))
                }
            case .markErase: marks = e.payload.marks ?? []
            case .markClear: marks = []
            default: break
            }
        }
        return marks
    }
}

enum LabGeometryRules {
    /// The largest rect of shape `aspect` (width over height) that fits `container`, centred.
    static func fit(aspect: CGFloat, in container: CGSize) -> CGRect {
        guard aspect.isFinite, aspect > 0, container.width > 0, container.height > 0 else { return .zero }
        let w = min(container.width, container.height * aspect)
        let h = w / aspect
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    /// How many columns a grid of `count` tiles uses: one tile alone, two side by side, then two by two.
    static func columns(count: Int) -> Int {
        switch count { case ...1: return 1; default: return 2 }
    }

    /// The camera's corner inset in a tile of `tile`: a quarter of the width, with a margin, bottom right.
    static func cameraRect(in tile: CGRect, cameraAspect: CGFloat) -> CGRect {
        let aspect = cameraAspect.isFinite && cameraAspect > 0 ? cameraAspect : 4.0 / 3.0
        let w = tile.width * 0.24
        let h = w / aspect
        let margin = max(6, tile.width * 0.02)
        return CGRect(x: tile.maxX - w - margin, y: tile.maxY - h - margin, width: w, height: h)
    }

    /// A box of `size` dragged to `origin`, kept inside a frame.
    static func keptInside(_ origin: CGPoint, size: CGSize, in frame: CGSize) -> CGPoint {
        CGPoint(x: min(max(0, origin.x), max(0, frame.width - size.width)), y: min(max(0, origin.y), max(0, frame.height - size.height)))
    }
}
