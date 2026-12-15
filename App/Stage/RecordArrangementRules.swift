//
//  RecordArrangementRules.swift
//  Greenroom
//
//  Record mode's recording is not a scene (docs/specs/studio-recording.md, R61): it is up to three pieces, each its own
//  box: Camera 1, Camera 2 (Two cameras with a second camera) and Screen (when something is shared). Each combination
//  of pieces (one camera, two cameras, screen + one, screen + two) remembers its own arrangement; editing one never moves
//  another. Decided here: the combo that is live, the starting arrangements, the saved places (clamped), which camera is on
//  top, and the shot design the program draws for the combo. Foundation only (with UnitRect, ShotDesign, ShotStandard,
//  CameraPictureRules, CameraShapeRules); the tests compile this file as it is.
//
import Foundation

/// R61.1: one box of a Record take.
enum RecordPiece: String, Codable, CaseIterable {
    case camera1, camera2, screen

    var title: String {
        switch self {
        case .camera1: return "Camera 1"
        case .camera2: return "Camera 2"
        case .screen: return "Screen"
        }
    }

    var isCamera: Bool { self != .screen }

    /// The id of the design box the program draws this piece in (`RecordArrangementRules.design`), and back (R84).
    var boxID: String { "record-\(rawValue)" }
    init?(boxID: String) {
        guard let piece = Self.allCases.first(where: { $0.boxID == boxID }) else { return nil }
        self = piece
    }
}

/// R61.1, R61.4: which pieces the take has right now; each combo has its own saved arrangement.
struct RecordCombo: Hashable, Codable {
    var twoCameras: Bool
    var screen: Bool

    /// Back to front: the screen first (always at the back), then the cameras.
    var pieces: [RecordPiece] {
        (screen ? [.screen] : []) + [.camera1] + (twoCameras ? [.camera2] : [])
    }

    /// The key it is saved under.
    var key: String { (screen ? "screen+" : "") + (twoCameras ? "two" : "one") }
}

/// R61.4: the saved places, per combo. String keys keep the JSON simple.
struct RecordArrangement: Codable, Equatable {
    /// combo key -> piece raw value -> rect. Only pieces that were moved are stored.
    var saved: [String: [String: UnitRect]] = [:]
    /// combo key -> the camera drawn above the other (the last one touched).
    var onTop: [String: String] = [:]

    init(saved: [String: [String: UnitRect]] = [:], onTop: [String: String] = [:]) {
        self.saved = saved
        self.onTop = onTop
    }

    private enum Keys: String, CodingKey { case saved, onTop }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        saved = try c.decodeIfPresent([String: [String: UnitRect]].self, forKey: .saved) ?? [:]
        onTop = try c.decodeIfPresent([String: String].self, forKey: .onTop) ?? [:]
    }

    /// R61.4: where each piece of the combo is: the saved place over the starting one, clamped like a scene's box (on the
    /// canvas, never under `ShotBox.minimum`).
    func rects(for combo: RecordCombo) -> [RecordPiece: UnitRect] {
        var out = RecordArrangementRules.defaults(combo)
        // R119: one camera alone has nothing to arrange: always the full picture, whatever was saved before.
        guard RecordArrangementRules.isArrangeable(combo) else { return out }
        let legacy = RecordArrangementRules.legacyDefaults(combo)
        for piece in combo.pieces {
            guard let rect = saved[combo.key]?[piece.rawValue] else { continue }
            // R85: a place saved equal to an OLD starting place is the new starting place (a saved copy of the old default).
            if let old = legacy[piece], rect.isClose(to: old, tolerance: 1e-6) { continue }
            out[piece] = Self.clamp(rect)
        }
        return out
    }

    private static func clamp(_ rect: UnitRect) -> UnitRect { ShotBox(id: "clamp", role: .mainCamera, rect: rect).clamped.rect }

    /// R61.5: the camera that is on top in the combo (the last one touched); nil until one was.
    func cameraOnTop(for combo: RecordCombo) -> RecordPiece? {
        guard let raw = onTop[combo.key], let piece = RecordPiece(rawValue: raw), piece.isCamera,
              combo.pieces.contains(piece) else { return nil }
        return piece
    }

    /// R61.5: back to front: the screen, then the cameras with the one last touched on top.
    func drawOrder(_ combo: RecordCombo) -> [RecordPiece] {
        let cameras = combo.pieces.filter(\.isCamera)
        guard let top = cameraOnTop(for: combo) else { return combo.pieces }
        return combo.pieces.filter { !$0.isCamera } + cameras.filter { $0 != top } + [top]
    }

    /// R61.4: a piece moved or resized. Touching a camera puts it on top.
    func setting(_ piece: RecordPiece, _ rect: UnitRect, _ combo: RecordCombo) -> RecordArrangement {
        var a = self
        a.saved[combo.key, default: [:]][piece.rawValue] = Self.clamp(rect)
        if piece.isCamera, combo.twoCameras { a.onTop[combo.key] = piece.rawValue }
        return a
    }

    /// R61.4: "Reset arrangement": this combo back to its starting arrangement; the others keep theirs.
    func resetting(_ combo: RecordCombo) -> RecordArrangement {
        var a = self
        a.saved[combo.key] = nil
        a.onTop[combo.key] = nil
        return a
    }

    /// Whether Reset arrangement has anything to undo: a place that is not the starting one, or a camera put on top.
    func differsFromDefaults(_ combo: RecordCombo) -> Bool {
        let now = rects(for: combo), start = RecordArrangementRules.defaults(combo)
        if combo.pieces.contains(where: { piece in
            guard let a = now[piece], let b = start[piece] else { return false }
            return !a.isClose(to: b)
        }) { return true }
        return combo.twoCameras && cameraOnTop(for: combo) == .camera1   // the starting order has Camera 2 on top
    }
}

enum RecordArrangementRules {
    static let designID = "record-arrangement"

    /// R61.1, R61.7: the pieces the take has now. Auto-switch is one camera piece (the faced camera); Two with no second
    /// camera is one; a screen piece only while something is shared.
    static func combo(cameraPlan: CameraPictureRules.Plan, secondCameraAvailable: Bool, sharing: Bool) -> RecordCombo {
        var two = false
        if case .two = cameraPlan, secondCameraAvailable { two = true }
        return RecordCombo(twoCameras: two, screen: sharing)
    }

    /// R61.3: the starting arrangements (16:9, `ShotStandard` margins).
    static func defaults(_ combo: RecordCombo) -> [RecordPiece: UnitRect] {
        let whole = UnitRect(x: 0, y: 0, w: 1, h: 1)
        switch (combo.screen, combo.twoCameras) {
        case (false, false):
            return [.camera1: whole]
        case (false, true):
            // R85: two 16:9 boxes side by side, the group centred on the Ink (was two full-height halves, 8:9, which blurred).
            let two = ShotStandard.row(count: 2)
            return [.camera1: two[0], .camera2: two[1]]
        case (true, false):
            return [.screen: whole, .camera1: ShotStandard.cornerCamera]
        case (true, true):
            // Two corner boxes side by side along the bottom right, the standard gap between: the second is the usual
            // corner camera, the first sits to its left.
            let corner = ShotStandard.cornerCamera
            let first = UnitRect(x: corner.x - ShotStandard.gap - corner.w, y: corner.y, w: corner.w, h: corner.h)
            return [.screen: whole, .camera1: first, .camera2: corner]
        }
    }

    /// R85: the starting places before the 16:9 change (two full-height halves). Saved places equal to these count as the new
    /// starting places, so existing users get the new look; anything else they saved is theirs.
    static func legacyDefaults(_ combo: RecordCombo) -> [RecordPiece: UnitRect] {
        guard !combo.screen, combo.twoCameras else { return [:] }
        return [.camera1: UnitRect(x: 0, y: 0, w: 0.5, h: 1), .camera2: UnitRect(x: 0.5, y: 0, w: 0.5, h: 1)]
    }

    /// R61.1: the shot the program draws for the combo: one box per piece, screen at the back, the touched camera on top,
    /// in the standard look (flush boxes square, boxes inside the canvas rounded and framed).
    /// R119 (owner, 2026-12-15: "this two options is unwanted"): a recording of one camera and nothing else is that camera,
    /// full frame. Layout choices, the preview's arranger and saved places apply only when there are two pieces or more.
    static func isArrangeable(_ combo: RecordCombo) -> Bool { combo.pieces.count > 1 }

    static func design(combo: RecordCombo, arrangement: RecordArrangement) -> ShotDesign {
        let rects = arrangement.rects(for: combo)
        let boxes = arrangement.drawOrder(combo).compactMap { piece -> ShotBox? in
            guard let rect = rects[piece] else { return nil }
            switch piece {
            case .screen: return ShotBox(id: piece.boxID, role: .share, rect: rect)
            case .camera1: return ShotBox(id: piece.boxID, role: .mainCamera, rect: rect)
            case .camera2: return ShotBox(id: piece.boxID, role: .secondCamera, rect: rect)
            }
        }
        return ShotStandard.normalized(ShotDesign(id: designID, name: "Recording", boxes: boxes))
    }

    /// Stage S15.4: an own slide with the camera: the screen full and the camera in the standard corner (the starting
    /// arrangement of screen + one camera), whatever places the person saved for the layouts.
    static func screenWithCameraDesign() -> ShotDesign {
        design(combo: RecordCombo(twoCameras: false, screen: true), arrangement: RecordArrangement())
    }

    /// Stage S15: the host's own slide fills the picture alone: one share box over the whole canvas (the slide is fitted
    /// inside it, never stretched), no camera piece.
    static func screenOnlyDesign() -> ShotDesign {
        ShotStandard.normalized(ShotDesign(id: designID, name: "Recording",
                                           boxes: [ShotBox(id: RecordPiece.screen.boxID, role: .share, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))]))
    }
}
