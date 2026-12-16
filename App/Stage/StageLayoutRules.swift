//
//  StageLayoutRules.swift
//  Greenroom
//
//  Spec: stage-mode S17. The Stage's layout cards follow what is on the stage: the screen slot (switched on or off on the
//  Presenter row) and the cameras switched on, in order (two at most). For each set there are pre-made layouts, each a list
//  of boxes (a slot and a rect of the 16:9 canvas, 0...1, back to front). Two cameras is the app-wide maximum. The host can move or resize a box by hand; that is
//  stored as an override keyed by (source set, layout id) and dropped by Reset. Every picture of a layout (the program, the
//  console's picture, Home's Stage preview, the cards) is drawn from the rects `layout(...)` returns: one truth.
//  The screen with one camera keeps Record's geometry exactly (it is `RecordLayoutRules`' own presets, mapped).
//  Foundation only (with UnitRect, ShotDesign, ShotStandard, RecordLayoutRules, RecordArrangementRules); the tests compile
//  this file as it is.
//
import Foundation

enum StageLayoutRules {

    /// Where a box's picture comes from.
    enum Slot: Hashable {
        case screen
        /// The nth camera switched on (0 is the first).
        case camera(Int)

        var key: String {
            switch self {
            case .screen: return "screen"
            case .camera(let n): return "camera\(n)"
            }
        }
        init?(key: String) {
            if key == "screen" { self = .screen; return }
            guard key.hasPrefix("camera"), let n = Int(key.dropFirst(6)), n >= 0 else { return nil }
            self = .camera(n)
        }
    }

    struct Box: Equatable {
        var slot: Slot
        var rect: UnitRect
    }

    /// One pre-made layout; `boxes` are back to front (the z-order).
    struct Layout: Equatable, Identifiable {
        var id: String
        var name: String
        var boxes: [Box]
        var edited = false

        func rect(of slot: Slot) -> UnitRect? { boxes.first { $0.slot == slot }?.rect }
    }

    /// What is on the stage.
    struct Sources: Equatable {
        var screen: Bool
        /// The cameras switched on, in order (their ids).
        var cameras: [String]

        static let maxCameras = RecordCameraRules.maxCameras

        init(screen: Bool, cameras: [String]) {
            self.screen = screen
            self.cameras = Array(cameras.prefix(Self.maxCameras))
        }

        var slots: [Slot] { (screen ? [.screen] : []) + cameras.indices.map { .camera($0) } }
        var isEmpty: Bool { slots.isEmpty }

        /// The key an override is saved under with the layout id: the set itself, steady across launches.
        var signature: String { (screen ? "screen" : "-") + "|" + cameras.joined(separator: ",") }
    }

    // MARK: The presets

    private static let m = ShotStandard.margin
    private static let mY = ShotStandard.marginY
    private static let gap = ShotStandard.gap
    private static let gapY = ShotStandard.gapY
    private static let whole = UnitRect(x: 0, y: 0, w: 1, h: 1)

    private static func map(_ preset: RecordLayoutRules.Preset, cameras: [RecordPiece]) -> [Box] {
        // Back to front: the screen, then the cameras, the one on top last.
        var order: [RecordPiece] = [.screen] + cameras.filter { $0 != preset.cameraOnTop }
        if let top = preset.cameraOnTop { order.append(top) }
        return order.compactMap { piece in
            guard let rect = preset.rects[piece] else { return nil }
            return Box(slot: piece == .screen ? .screen : .camera(piece == .camera1 ? 0 : 1), rect: rect)
        }
    }

    private static func fromRecord(_ combo: RecordCombo, ids: [String]? = nil) -> [Layout] {
        let cams: [RecordPiece] = combo.twoCameras ? [.camera1, .camera2] : [.camera1]
        return RecordLayoutRules.presets(combo).map { Layout(id: $0.id, name: $0.title, boxes: map($0, cameras: cams)) }
    }

    // Tighter layouts to try (all after the existing ones, so the starting layout never changes): every box keeps the standard
    // margin and gap, the screen is 16:9 and centred, the cameras fill the safe-area height. Rights and bottoms are formulas
    // so they land exactly on `1 - margin` / `1 - marginY`.

    private static let safeH = 1 - 2 * mY

    /// A 16:9 box (equal fractions of the 16:9 canvas) of width `w`, `y` from the top.
    private static func wide(x: Double, y: Double, w: Double) -> UnitRect { UnitRect(x: x, y: y, w: w, h: w) }

    /// Screen and two cameras: the screen big on the left, the two cameras in a column on the right; or the first
    /// camera tall on the left with the screen above the second camera.
    private static var screenWithTwoCamerasTight: [Layout] {
        let columnW = 486.0 / 1920
        let camX = 1 - m - columnW
        let screenW = camX - gap - m
        let camH = (safeH - gapY) / 2
        let column = Layout(id: "screenCameraColumn", name: "Camera column", boxes: [
            Box(slot: .screen, rect: wide(x: m, y: (1 - screenW) / 2, w: screenW)),
            Box(slot: .camera(0), rect: UnitRect(x: camX, y: mY, w: columnW, h: camH)),
            Box(slot: .camera(1), rect: UnitRect(x: camX, y: mY + camH + gapY, w: columnW, h: camH))])
        let tallW = 820.0 / 1920
        let rightX = m + tallW + gap
        let rightW = 1 - m - rightX
        let bottom = 1 - mY
        let secondY = mY + rightW + gapY
        let speaker = Layout(id: "speakerLarge", name: "Speaker large", boxes: [
            Box(slot: .screen, rect: wide(x: rightX, y: mY, w: rightW)),
            Box(slot: .camera(0), rect: UnitRect(x: m, y: mY, w: tallW, h: safeH)),
            Box(slot: .camera(1), rect: UnitRect(x: rightX, y: secondY, w: rightW, h: bottom - secondY))])
        return [column, speaker]
    }

    /// Screen and one camera: the camera as a tall column beside the screen, or the camera large with the screen smaller.
    private static var oneCameraBesideScreen: [Layout] {
        let tallW = 744.0 / 1920
        let camX = 1 - m - tallW
        let screenW = camX - gap - m
        let tall = Layout(id: "screenTallCamera", name: "Tall camera", boxes: [
            Box(slot: .screen, rect: wide(x: m, y: (1 - screenW) / 2, w: screenW)),
            Box(slot: .camera(0), rect: UnitRect(x: camX, y: mY, w: tallW, h: safeH))])
        let bigW = 902.0 / 1920
        let rightX = m + bigW + gap
        let rightW = 1 - m - rightX
        let speaker = Layout(id: "speakerLarge", name: "Speaker large", boxes: [
            Box(slot: .screen, rect: wide(x: rightX, y: (1 - rightW) / 2, w: rightW)),
            Box(slot: .camera(0), rect: UnitRect(x: m, y: mY, w: bigW, h: safeH))])
        return [tall, speaker]
    }

    /// Two cameras, no screen: both tall, or a main camera with a narrow strip.
    private static var twoCamerasTall: [Layout] {
        let half = (1 - 2 * m - gap) / 2
        let pair = Layout(id: "sideBySideTall", name: "Side by side, tall", boxes: [
            Box(slot: .camera(0), rect: UnitRect(x: m, y: mY, w: half, h: safeH)),
            Box(slot: .camera(1), rect: UnitRect(x: m + half + gap, y: mY, w: half, h: safeH))])
        let stripW = 744.0 / 1920
        let stripX = 1 - m - stripW
        let mainW = stripX - gap - m
        let strip = Layout(id: "mainStrip", name: "Main + strip", boxes: [
            Box(slot: .camera(0), rect: UnitRect(x: m, y: mY, w: mainW, h: safeH)),
            Box(slot: .camera(1), rect: UnitRect(x: stripX, y: mY, w: 1 - m - stripX, h: safeH))])
        return [pair, strip]
    }

    /// The pre-made layouts of the set; the first is the starting one. None for an empty set.
    static func presets(_ s: Sources) -> [Layout] {
        let n = s.cameras.count
        func cam(_ i: Int, _ r: UnitRect) -> Box { Box(slot: .camera(i), rect: r) }
        switch (s.screen, n) {
        case (false, 0):
            return []
        case (true, 0):
            return [Layout(id: "fullScreen", name: "Full screen", boxes: [Box(slot: .screen, rect: whole)])]
        case (false, 1):
            return [Layout(id: "fullCamera", name: "Full camera", boxes: [cam(0, whole)])]
        case (true, 1):
            return fromRecord(RecordCombo(twoCameras: false, screen: true)) + oneCameraBesideScreen
        case (false, 2):
            let two = fromRecord(RecordCombo(twoCameras: true, screen: false))
            return [two[0].with(id: "sideBySide", name: "Side by side"),
                    two[1].with(id: "mainCorner", name: "Main + corner")] + twoCamerasTall
        case (true, 2):
            let two = fromRecord(RecordCombo(twoCameras: true, screen: true))
            let side = (1 - 2 * m - gap) / 2
            let row = (1 - side) / 2
            let large = Layout(id: "camerasLarge", name: "Cameras large", boxes: [
                cam(0, UnitRect(x: m, y: row, w: side, h: side)),
                cam(1, UnitRect(x: m + side + gap, y: row, w: side, h: side)),
                Box(slot: .screen, rect: ShotStandard.cornerCamera)])
            return [two[1].with(id: "camerasSide", name: "Cameras on the side"),
                    two[0].with(id: "cornerCameras", name: "Corner cameras"), large] + screenWithTwoCamerasTight
        default:
            return []   // `Sources` keeps two cameras at most, so nothing else is reachable
        }
    }

    /// The layout kept when the set changes: the same id if the new set has it, else the first.
    static func resolvedID(_ s: Sources, chosen: String?) -> String? {
        let all = presets(s)
        guard let first = all.first else { return nil }
        if let chosen, all.contains(where: { $0.id == chosen }) { return chosen }
        return first.id
    }

    // MARK: Overrides (the host's hand-made changes)

    struct Overrides: Codable, Equatable {
        /// "signature#layout id" -> slot key -> rect. Only the boxes that were moved are stored.
        var saved: [String: [String: UnitRect]] = [:]

        static func key(_ s: Sources, _ id: String) -> String { s.signature + "#" + id }

        func isEdited(_ s: Sources, _ id: String) -> Bool { saved[Self.key(s, id)]?.isEmpty == false }

        func setting(_ slot: Slot, _ rect: UnitRect, _ s: Sources, _ id: String) -> Overrides {
            var o = self
            // The edited box goes on top; the rest keep their places (the whole layout is stored so it stays as it was).
            guard let base = presets(s).first(where: { $0.id == id }) else { return self }
            var stored = o.saved[Self.key(s, id)] ?? [:]
            for box in base.boxes where stored[box.slot.key] == nil { stored[box.slot.key] = box.rect }
            stored[slot.key] = Self.clamp(rect)
            o.saved[Self.key(s, id)] = stored
            return o
        }

        /// Reset: back to the pre-made layout of this set and id; others keep theirs.
        func resetting(_ s: Sources, _ id: String) -> Overrides {
            var o = self
            o.saved[Self.key(s, id)] = nil
            return o
        }

        private static func clamp(_ r: UnitRect) -> UnitRect { ShotBox(id: "clamp", role: .mainCamera, rect: r).clamped.rect }
    }

    /// The layout as shown: the pre-made one with its override applied; the edited box is drawn last (on top).
    static func layout(_ s: Sources, chosen: String?, overrides: Overrides) -> Layout? {
        guard let id = resolvedID(s, chosen: chosen), var layout = presets(s).first(where: { $0.id == id }) else { return nil }
        guard let stored = overrides.saved[Overrides.key(s, id)], !stored.isEmpty else { return layout }
        layout.boxes = layout.boxes.map { box in
            guard let r = stored[box.slot.key] else { return box }
            return Box(slot: box.slot, rect: r)
        }
        layout.edited = true
        return layout
    }

    /// What is saved: the Screen switch, the layout last chosen and the hand-made changes.
    struct State: Codable, Equatable {
        var screenOn = true
        var chosen: String?
        var overrides = Overrides()

        func sources(cameras: [String]) -> Sources { Sources(screen: screenOn, cameras: cameras) }
        func layout(cameras: [String]) -> Layout? { StageLayoutRules.layout(sources(cameras: cameras), chosen: chosen, overrides: overrides) }
        func cards(cameras: [String]) -> [Card] { StageLayoutRules.cards(sources(cameras: cameras), chosen: chosen, overrides: overrides) }
        func isEdited(cameras: [String]) -> Bool {
            let s = sources(cameras: cameras)
            guard let id = StageLayoutRules.resolvedID(s, chosen: chosen) else { return false }
            return overrides.isEdited(s, id)
        }

        func choosing(_ id: String, cameras: [String]) -> State {
            var n = self
            if StageLayoutRules.presets(sources(cameras: cameras)).contains(where: { $0.id == id }) { n.chosen = id }
            return n
        }
        func moving(_ slot: Slot, to rect: UnitRect, cameras: [String]) -> State {
            let s = sources(cameras: cameras)
            guard let id = StageLayoutRules.resolvedID(s, chosen: chosen) else { return self }
            var n = self
            n.chosen = id
            n.overrides = overrides.setting(slot, rect, s, id)
            return n
        }
        func resetting(cameras: [String]) -> State {
            let s = sources(cameras: cameras)
            guard let id = StageLayoutRules.resolvedID(s, chosen: chosen) else { return self }
            var n = self
            n.overrides = overrides.resetting(s, id)
            return n
        }
    }

    // MARK: Drawing and cards

    /// The shot design of a layout: the same value the program draws. Roles: Camera 1 and Camera 2 (two cameras is the maximum).
    static func design(_ layout: Layout?, thumbnail: Bool = false) -> ShotDesign {
        let boxes = (layout?.boxes ?? []).compactMap { box -> ShotBox? in
            switch box.slot {
            case .screen: return ShotBox(id: RecordPiece.screen.boxID, role: .share, rect: box.rect)
            case .camera(0): return ShotBox(id: RecordPiece.camera1.boxID, role: .mainCamera, rect: box.rect)
            case .camera(1): return ShotBox(id: RecordPiece.camera2.boxID, role: .secondCamera, rect: box.rect)
            case .camera: return nil
            }
        }
        return ShotStandard.normalized(ShotDesign(id: "stage-layout", name: layout?.name ?? "Stage", boxes: boxes))
    }

    /// Cards draw from the very rects.
    struct Card: Identifiable, Equatable {
        var id: String
        var title: String
        var design: ShotDesign
        var selected: Bool
        var edited: Bool
    }

    static func cards(_ s: Sources, chosen: String?, overrides: Overrides) -> [Card] {
        let current = resolvedID(s, chosen: chosen)
        return presets(s).map { preset in
            let shown = preset.id == current ? (layout(s, chosen: current, overrides: overrides) ?? preset) : preset
            return Card(id: preset.id, title: preset.name, design: design(shown, thumbnail: true), selected: preset.id == current,
                        edited: preset.id == current && shown.edited)
        }
    }

    static let editedMark = "Edited"
    static let resetTitle = "Reset"
    static let resetHelp = "Put this layout back the way it was made."
    static let screenSwitchTitle = "Screen on stage"
    static let screenSwitchHelp = "Turn the screen off to leave it out of every layout."
    static let cardsHint = "Drag a box on the preview to place it yourself."

    /// The Layout tile's value: the layout's name (with Edited once moved), or what is on stage when nothing is arranged.
    static func tileValue(_ state: State, cameras: [String]) -> String {
        guard let layout = state.layout(cameras: cameras) else { return "Nothing yet" }
        return layout.edited ? layout.name + " (\(editedMark.lowercased()))" : layout.name
    }
    static let emptyNote = "Turn a camera or the screen on to choose a layout."
}

private extension StageLayoutRules.Layout {
    func with(id: String, name: String) -> Self { var l = self; l.id = id; l.name = name; return l }
}
