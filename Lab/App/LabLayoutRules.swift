//
//  LabLayoutRules.swift
//
//  Small arithmetic of a machine's picture (docs/specs/lab-machines.md): which corner the camera inset sits in, the corner
//  a drag ended nearest, and the speaking bars. Pure: CoreGraphics only; tested in Lab/Tests/LabLayoutRulesTests.swift.
//
import CoreGraphics
import Foundation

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
