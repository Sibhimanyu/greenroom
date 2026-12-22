//
//  LabLayoutRules.swift
//
//  The control room's grid arithmetic (docs/specs/lab-ux.md, "The grid", and DESIGN.md "Panel composition"): one device
//  fills the area, two sit side by side, three or four make 2 x 2. Every tile is ONE column (header, picture, controls
//  share the picture's left and right edges) that keeps its device's screen aspect and is centred in its cell, with the
//  surplus left as margin. The same numbers place the camera inset in a corner and find the corner a drag ended nearest.
//  Pure: CoreGraphics only; tested in Lab/Tests/LabLayoutRulesTests.swift.
//
import CoreGraphics
import Foundation

enum LabGridRules {
    /// Rows and columns for `count` tiles.
    static func shape(count: Int) -> (columns: Int, rows: Int) {
        switch count {
        case ...1: return (1, 1)
        case 2: return (2, 1)
        default: return (2, 2)
        }
    }

    static let gap: CGFloat = 12
    static let headerHeight: CGFloat = 24
    static let controlsHeight: CGFloat = 52
    /// A caption line under the controls when marks are on a tester's screen ("Marks are on Ana's screen").
    static let captionHeight: CGFloat = 18

    struct Placement: Equatable {
        /// The cell the tile lives in.
        var cell: CGRect
        /// The whole tile column: header, picture, controls.
        var column: CGRect
        var header: CGRect
        var picture: CGRect
        var controls: CGRect
    }

    /// Where each of `aspects.count` tiles goes in `area`. A lone last tile (3 tiles) is centred in its row.
    static func place(aspects: [CGFloat], in area: CGSize, gap: CGFloat = gap) -> [Placement] {
        let count = aspects.count
        guard count > 0, area.width > 0, area.height > 0 else { return [] }
        let shape = shape(count: count)
        let cellW = (area.width - gap * CGFloat(shape.columns - 1)) / CGFloat(shape.columns)
        let cellH = (area.height - gap * CGFloat(shape.rows - 1)) / CGFloat(shape.rows)
        var out: [Placement] = []
        for (i, aspect) in aspects.enumerated() {
            let row = i / shape.columns, col = i % shape.columns
            var x = CGFloat(col) * (cellW + gap)
            if count == 3, i == 2 { x = (area.width - cellW) / 2 }
            let cell = CGRect(x: x, y: CGFloat(row) * (cellH + gap), width: cellW, height: cellH)
            out.append(placement(aspect: aspect, in: cell))
        }
        return out
    }

    /// One tile in `cell`: the widest picture of `aspect` whose whole column (header + picture + controls) fits the cell's height.
    static func placement(aspect: CGFloat, in cell: CGRect) -> Placement {
        let a = aspect.isFinite && aspect > 0.2 ? aspect : 16.0 / 9
        let chrome = headerHeight + controlsHeight + captionHeight
        let availableH = max(0, cell.height - chrome)
        let w = min(cell.width, availableH * a)
        let h = w / a
        let columnH = headerHeight + h + controlsHeight
        let colX = cell.minX + (cell.width - w) / 2
        // Centre the column (with the caption's room kept below) vertically in the cell.
        let colY = cell.minY + max(0, (cell.height - (columnH + captionHeight)) / 2)
        let column = CGRect(x: colX, y: colY, width: w, height: columnH)
        return Placement(cell: cell, column: column,
                         header: CGRect(x: colX, y: colY, width: w, height: headerHeight),
                         picture: CGRect(x: colX, y: colY + headerHeight, width: w, height: h),
                         controls: CGRect(x: colX, y: colY + headerHeight + h, width: w, height: controlsHeight))
    }

    /// The focus keys: the tile index ⌘1 to ⌘4 pick, nil when there is no such tile.
    static func focusIndex(forKey digit: Int, tileCount: Int) -> Int? {
        let i = digit - 1
        return (0..<tileCount).contains(i) ? i : nil
    }
}

/// Which corner of the picture the camera inset sits in.
enum LabCameraCorner: String, CaseIterable, Equatable {
    case topLeft, topRight, bottomLeft, bottomRight

    var isRight: Bool { self == .topRight || self == .bottomRight }
    var isBottom: Bool { self == .bottomLeft || self == .bottomRight }
}

enum LabCameraInsetRules {
    static let widthFraction: CGFloat = 0.24

    /// The inset's rect in `picture` (a quarter of the width, a margin from the corner).
    static func rect(in picture: CGRect, cameraAspect: CGFloat, corner: LabCameraCorner) -> CGRect {
        let aspect = cameraAspect.isFinite && cameraAspect > 0 ? cameraAspect : 4.0 / 3.0
        let w = picture.width * widthFraction
        let h = w / aspect
        let margin = max(6, picture.width * 0.02)
        let x = corner.isRight ? picture.maxX - w - margin : picture.minX + margin
        let y = corner.isBottom ? picture.maxY - h - margin : picture.minY + margin
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// The corner nearest the point a drag ended at (`point` in `picture`'s coordinates).
    static func nearestCorner(to point: CGPoint, in picture: CGRect) -> LabCameraCorner {
        let right = point.x >= picture.midX, bottom = point.y >= picture.midY
        switch (right, bottom) {
        case (false, false): return .topLeft
        case (true, false): return .topRight
        case (false, true): return .bottomLeft
        case (true, true): return .bottomRight
        }
    }
}

enum LabTileSpeechRules {
    /// The speaking bars light when the tester's meter (0 to 1, `LabAudioRules.meter`) is above this: about -36 dBFS.
    static let threshold = 0.4
    static func isSpeaking(level: Double) -> Bool { level >= threshold }

    /// Heights (in points, for a 14 pt box) of the three bars at animation step `phase`; flat when not speaking.
    static func barHeights(speaking: Bool, phase: Int) -> [CGFloat] {
        guard speaking else { return [3, 3, 3] }
        let table: [[CGFloat]] = [[5, 11, 7], [9, 6, 12], [6, 12, 5], [11, 7, 9]]
        return table[abs(phase) % table.count]
    }
}
