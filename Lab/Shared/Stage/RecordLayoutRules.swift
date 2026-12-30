//
//  RecordLayoutRules.swift
//  Greenroom
//
//  Spec: studio-recording R77. Record mode's Recording tile decides the LAYOUT; the camera and screen pop-outs only decide
//  which sources are in the recording. Depending on how many sources there are (the live `RecordCombo`: one camera, two
//  cameras, screen + one, screen + two) this offers a few recommended layouts, all inside `ShotStandard` margins and gaps.
//  A preset is a set of boxes for the combo's pieces; choosing one replaces the combo's saved places, and dragging on the
//  preview afterwards makes it "Custom" (no preset matches). Nothing new is saved: the matching preset is read back from
//  the saved places (`RecordArrangement`), the first preset of each combo is `RecordArrangementRules.defaults`.
//  Foundation only (with RecordArrangementRules, UnitRect, ShotStandard, ShotDesign); the tests compile this file as it is.
//
import Foundation

enum RecordLayoutRules {

    /// One recommended layout of a combo's pieces.
    struct Preset: Equatable, Identifiable {
        var id: String
        /// The card's name.
        var title: String
        /// The dock tile's value: short enough for one line of a six-tile dock.
        var short: String
        var rects: [RecordPiece: UnitRect]
        /// The camera drawn above the other with two cameras; nil when the boxes do not overlap, so the order is moot.
        var cameraOnTop: RecordPiece? = nil
    }

    static let customTitle = "Custom"

    // MARK: The presets

    private static var m: Double { ShotStandard.margin }
    private static var mY: Double { ShotStandard.marginY }
    private static var gap: Double { ShotStandard.gap }
    private static var gapY: Double { ShotStandard.gapY }
    private static let whole = UnitRect(x: 0, y: 0, w: 1, h: 1)

    /// A 16:9 box (equal fractions of the 16:9 canvas) of width `w`, centred vertically.
    private static func centred(x: Double, w: Double) -> UnitRect { UnitRect(x: x, y: (1 - w) / 2, w: w, h: w) }

    /// R77.2: the recommended layouts for the combo; the first is the starting arrangement (R61.3).
    static func presets(_ combo: RecordCombo) -> [Preset] {
        let start = RecordArrangementRules.defaults(combo)
        let inner = 1 - 2 * m   // the width between the margins
        switch (combo.screen, combo.twoCameras) {
        case (false, false):
            // R119: one camera is full frame, nothing to choose ("Framed" is gone); the one preset names the dock tile.
            return [Preset(id: "full", title: "Full frame", short: "Full frame", rects: start)]
        case (false, true):
            return [
                Preset(id: "sideBySide", title: "Side by side", short: "Side by side", rects: start, cameraOnTop: nil),
                Preset(id: "inset", title: "Picture in picture", short: "Inset",
                       rects: [.camera1: whole, .camera2: ShotStandard.cornerCamera], cameraOnTop: .camera2),
                // R85: "Framed pair" is gone: the starting side by side is now exactly that (16:9 boxes, centred).
            ]
        case (true, false):
            let usable = inner - gap
            let big = usable * 2 / 3, small = usable / 3
            return [
                Preset(id: "corner", title: "Corner camera", short: "Corner camera", rects: start),
                Preset(id: "split", title: "Side by side", short: "Side by side",
                       rects: [.screen: centred(x: m, w: big), .camera1: centred(x: m + big + gap, w: small)]),
                Preset(id: "cameraLarge", title: "Camera large", short: "Camera large",
                       rects: [.camera1: centred(x: m, w: big), .screen: centred(x: m + big + gap, w: small)]),
            ]
        case (true, true):
            // The two cameras are stacked, as tall together as the screen: 3 widths + a gap + a gap fill the margins.
            let cam = (inner - gap - gapY) / 3
            let screen = 2 * cam + gapY
            let top = (1 - screen) / 2
            let x = m + screen + gap
            return [
                Preset(id: "corners", title: "Two corners", short: "Two corners", rects: start, cameraOnTop: .camera2),
                Preset(id: "stacked", title: "Cameras stacked", short: "Stacked",
                       rects: [.screen: UnitRect(x: m, y: top, w: screen, h: screen),
                               .camera1: UnitRect(x: x, y: top, w: cam, h: cam),
                               .camera2: UnitRect(x: x, y: top + cam + gapY, w: cam, h: cam)]),
            ]
        }
    }

    static func defaultPreset(_ combo: RecordCombo) -> Preset { presets(combo)[0] }

    // MARK: Choosing

    /// R77.3: the arrangement with the preset's places for the combo (the other combos untouched). The starting preset
    /// clears the saved places instead of storing copies of them.
    static func applying(_ preset: Preset, to arrangement: RecordArrangement, _ combo: RecordCombo) -> RecordArrangement {
        if preset.id == defaultPreset(combo).id { return arrangement.resetting(combo) }
        var a = arrangement.resetting(combo)
        for piece in combo.pieces {
            if let rect = preset.rects[piece] { a.saved[combo.key, default: [:]][piece.rawValue] = rect }
        }
        if let top = preset.cameraOnTop { a.onTop[combo.key] = top.rawValue }
        return a
    }

    /// R77.4: the preset the combo's places match, nil when they match none (Custom).
    static func current(_ arrangement: RecordArrangement, _ combo: RecordCombo) -> Preset? {
        let now = arrangement.rects(for: combo)
        return presets(combo).first { preset in
            combo.pieces.allSatisfy { piece in
                guard let a = now[piece], let b = preset.rects[piece] else { return false }
                return a.isClose(to: b, tolerance: 1e-6)
            } && (preset.cameraOnTop == nil || arrangement.drawOrder(combo).last == preset.cameraOnTop)
        }
    }

    // MARK: Words

    /// The sources the layouts are for ("Screen and camera").
    static func sourcesTitle(_ combo: RecordCombo) -> String {
        switch (combo.screen, combo.twoCameras) {
        case (false, false): return "One camera"
        case (false, true): return "Two cameras"
        case (true, false): return "Screen and camera"
        case (true, true): return "Screen and two cameras"
        }
    }

    /// With no camera in the recording there is nothing to arrange: say what the recording is, never an empty list.
    /// On the stage the screen slot is always there (the presenter, or its waiting card), so only the camera is missing.
    static func emptyNote(cameraOff: Bool, sharing: Bool, session: SessionMode = .record) -> String? {
        guard cameraOff else { return nil }
        if session == .stage { return "Turn a camera on to choose a layout." }
        return sharing ? "Only your screen is in the recording. Turn a camera on to choose a layout."
                       : "Turn a camera on or share your screen to choose a layout."
    }

    /// The Recording tile's value line: the layout's short name, "Custom" once dragged, or what the recording is
    /// when there is nothing to arrange.
    static func tileValue(_ arrangement: RecordArrangement, _ combo: RecordCombo, cameraOff: Bool) -> String {
        if cameraOff { return combo.screen ? "Screen only" : "Nothing yet" }
        return current(arrangement, combo)?.short ?? customTitle
    }

    /// The card's name for the current layout (the selected card), "Custom" when none matches.
    static func currentTitle(_ arrangement: RecordArrangement, _ combo: RecordCombo) -> String {
        current(arrangement, combo)?.title ?? customTitle
    }

    // MARK: Sections of the Recording pop-out

    enum Section: Equatable { case layouts, shape, folder }

    /// The pop-out, top to bottom: the layouts (never with no camera in the recording), the camera's shape only where
    /// the camera can sit over the screen (a screen is shared), the folder.
    /// R77.6 (owner, 2026-12-14: "in this layout the cutout view is not applicable, then it should not let me do that"):
    /// the shape shows only while a camera actually sits over the screen in the live arrangement (Corner camera yes,
    /// Side by side no); a shape applies only there (R61.5).
    static func sections(combo: RecordCombo, cameraOff: Bool, arrangement: RecordArrangement = RecordArrangement(),
                         session: SessionMode = .record) -> [Section] {
        var out: [Section] = []
        if !cameraOff, RecordArrangementRules.isArrangeable(combo) { out.append(.layouts) }   // R119
        // R115.6: whether a shape means anything is the one rule the drawing uses: a camera over the screen in this design.
        let cameraOverScreen = ShotOutlineRules.hasShapedCamera(in: RecordArrangementRules.design(combo: combo, arrangement: arrangement))
        if !cameraOff && combo.screen && cameraOverScreen { out.append(.shape) }
        if session != .stage { out.append(.folder) }   // a stage has no recordings folder to point at
        return out
    }

    // MARK: Words by session (one layout value, two vocabularies)

    /// The Layout tile and its pop-out on Home's Stage tab are the SAME layout value and cards as Record's Recording tile
    /// and the Stage console's layout row; only the words differ. Stage speaks of the stage and the presenter, never "the
    /// recording", and has no Reset, no "Saved in" folder and no "More recording settings".
    static let stageLabel = "Layout"
    static let stageTileHelp = "Layout: how you and the presenter\u{2019}s screen sit on the stage."
    static let stageSummary = "How you and the presenter\u{2019}s screen sit on the stage."

    static func tileLabel(session: SessionMode) -> String { session == .stage ? stageLabel : RecordTileRules.label }
    static func tileHelp(session: SessionMode) -> String { session == .stage ? stageTileHelp : RecordTileRules.tileHelp }
    static func panelSummary(session: SessionMode) -> String {
        session == .stage ? stageSummary : "How your camera and screen sit in the recording."
    }
    /// The panel's last row: nil on the stage (it has no settings page of its own to go on to).
    static func moreTitle(session: SessionMode) -> String? { session == .stage ? nil : RecordTileRules.moreTitle }
    /// "Reset arrangement" only where a recording has saved places to undo; the stage console has none.
    static func showsReset(session: SessionMode, edited: Bool) -> Bool { session != .stage && RecordTileRules.showsReset(edited: edited) }
    /// The line under the cards.
    static func cardsHint(session: SessionMode, combo: RecordCombo) -> String {
        session == .stage ? "Drag a box on the preview to place it yourself."
                          : "Suggested for \(sourcesTitle(combo).lowercased()). Drag a box on the preview to place it yourself."
    }
    /// The console's line when there are no cards.
    static func consoleEmptyNote(session: SessionMode) -> String {
        session == .stage ? "Layouts appear once a camera is on the stage."
                          : "Layouts appear once a camera or the slides are in the recording."
    }

    // MARK: Drawing

    /// The shot a card draws: the combo with the preset applied, the program's own design (flush boxes square, boxes
    /// inside the canvas rounded and framed).
    static func design(_ preset: Preset, _ combo: RecordCombo) -> ShotDesign {
        RecordArrangementRules.design(combo: combo, arrangement: applying(preset, to: RecordArrangement(), combo))
    }

    /// The Custom card: the combo as it is now.
    static func customDesign(_ arrangement: RecordArrangement, _ combo: RecordCombo) -> ShotDesign {
        RecordArrangementRules.design(combo: combo, arrangement: arrangement)
    }

    // MARK: The cards (Home's Layout section and the Stage console's presets row show the same ones)

    struct Card: Identifiable {
        var id: String
        var title: String
        var design: ShotDesign
        var selected: Bool
        /// Nil for the Custom card: it is the state itself, picking it changes nothing.
        var preset: Preset?
    }

    /// One card per recommended layout, the current one marked; a Custom card is added (selected) when none matches.
    static func cards(_ arrangement: RecordArrangement, _ combo: RecordCombo) -> [Card] {
        guard RecordArrangementRules.isArrangeable(combo) else { return [] }   // R119: one camera, nothing to choose
        let now = current(arrangement, combo)
        var out = presets(combo).map {
            Card(id: $0.id, title: $0.title, design: design($0, combo), selected: $0.id == now?.id, preset: $0)
        }
        if now == nil {
            out.append(Card(id: "custom", title: customTitle, design: customDesign(arrangement, combo), selected: true, preset: nil))
        }
        return out
    }
}
