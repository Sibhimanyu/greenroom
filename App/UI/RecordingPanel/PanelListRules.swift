//
//  PanelListRules.swift
//  Greenroom
//
//  The Recording panel as a list (docs/specs/studio-recording.md, R53): what is recording now, a list of the
//  scenes (one row each, number key, name, a small state), and the lined-up scene's one preview with the
//  controls. The pure decisions: the rows (scenes first in the strip's order, then the automatic tiles, with a
//  dimmed row and a short reason for a scene that cannot show right now), the state words, and the layout by
//  width. Foundation and CoreGraphics only (with ShotTileRules and the shot library); the tests compile this
//  file as it is.
//
import CoreGraphics
import Foundation

/// One row of the Scenes list.
struct PanelListRow: Equatable, Identifiable {
    enum State: Equatable {
        case onAir
        case next
        case idle
        /// The scene cannot show now; the short reason ("Needs a shared screen").
        case unavailable(String)
    }

    /// The tile's id, or "scene-<id>" for a scene with no tile right now.
    let id: String
    let name: String
    /// 1 to 9; nil past the ninth (click only).
    let key: Int?
    var state: State
    /// The tile to line up or cut to; nil for a dimmed row.
    var tileID: String?
    /// R123 (P1): the tile shows someone's share and no picture of it has arrived yet ("Waiting for Ana's screen").
    var waiting: String? = nil

    var isEnabled: Bool { tileID != nil }
}

enum PanelListRules {

    // MARK: The rows (R53.2)

    /// Scenes and automatic tiles in key order (the strip's order, then the automatic tiles after it), keyless ones
    /// last. A scene that has no tile right now still has a row, dimmed, with why: Active speaker and Everyone need
    /// someone else, Share + camera a shared screen, Side by side two speakers. A Record take (no meeting) leaves
    /// out the rows that are about a meeting instead of dimming them. A scene that is hidden because another tile
    /// looks the same (R32.2) is not "unavailable" and gets no row of its own: its twin's row takes its key.
    static func rows(tiles: [ShotTile], library: ShotLibrary, mode: SessionMode, people: [PanelPerson] = []) -> [PanelListRow] {
        var rows: [PanelListRow] = tiles.map { tile in
            PanelListRow(id: tile.id, name: tile.label, key: tile.key,
                         state: tile.isLive ? .onAir : tile.isQueued ? .next : .idle, tileID: tile.id,
                         waiting: tile.isWaiting ? waitingText(for: tile, people: people) : nil)
        }
        let used = Set(tiles.flatMap { [$0.key].compactMap { $0 } + $0.extraKeys })
        for design in library.all {
            guard let reason = unavailableReason(design, tiles: tiles, mode: mode) else { continue }
            let key = SceneKeyRules.key(of: design.id, in: library)
            // A key already held by a tile (its kept twin) means the scene is not missing, only hidden.
            if let key, used.contains(key) { continue }
            rows.append(PanelListRow(id: "scene-\(design.id)", name: design.name, key: key, state: .unavailable(reason), tileID: nil))
        }
        return rows.enumerated().sorted { a, b in
            let ka = a.element.key ?? Int.max, kb = b.element.key ?? Int.max
            return (ka, a.offset) < (kb, b.offset)
        }.map(\.element)
    }

    private static func unavailableReason(_ design: ShotDesign, tiles: [ShotTile], mode: SessionMode) -> String? {
        let id = design.id
        if tiles.contains(where: { $0.id == id || $0.id == "design-\(id)" }) { return nil }
        switch id {
        case ShotBuiltIns.activeSpeakerID, ShotBuiltIns.everyoneID, ShotBuiltIns.discussionID:
            return mode.takesTheRecordPath ? nil : "Needs someone else"
        case ShotBuiltIns.shareCameraID:
            return tiles.contains { $0.shot.isShareScene && !$0.shot.cast.isEmpty } ? nil : "Needs a shared screen"
        case ShotBuiltIns.sideBySideID:
            if mode.takesTheRecordPath { return nil }
            return tiles.contains { $0.shot.design.id == ShotBuiltIns.sideBySideID && !$0.shot.cast.isEmpty } ? nil : "Needs two speakers"
        default:
            // A saved scene is always offered in a meeting; a Record take offers only the ones about Me and the cameras,
            // and leaves the rest out.
            return nil
        }
    }

    // MARK: Words (R53.2, R53.3)

    /// R123 (P1): what a scene says while the share it shows has sent no picture yet.
    static func waitingText(for tile: ShotTile, people: [PanelPerson]) -> String {
        guard let id = tile.shot.cast.sharer ?? tile.shot.people.first, let who = people.first(where: { $0.id == id }) else {
            return "Waiting for the shared screen"
        }
        return "Waiting for \(who.name)'s screen"
    }

    /// The small state on the right of a row. "On air" once a take rolls; before that the scene is only where the
    /// recording will start, so it says so.
    static func stateText(_ state: PanelListRow.State, monitor: RecordingPhase) -> String? {
        switch state {
        case .onAir:
            return monitor.onAirRowText   // R115.3
        case .next: return "Next"
        case .idle: return nil
        case .unavailable(let reason): return reason
        }
    }

    /// The row's small words: its state's, or (a scene not yet on air or lined up) that it waits for a share's picture.
    static func stateText(_ row: PanelListRow, monitor: RecordingPhase) -> String? {
        if let waiting = row.waiting, row.state == .idle { return waiting }
        return stateText(row.state, monitor: monitor)
    }

    static let nextEmpty = "Click a scene to line it up"
    static let listHint = "Click to line up, double-click to stage"
    /// One line shown instead of the list while the Studio switch is off (R41.2).
    static let studioOffNote = StudioSwitchRules.panelOffNote

    /// The row's spoken form: "Scene 4, Share plus Ana, on air", "Scene 5, Side by side, needs two speakers".
    static func spoken(_ row: PanelListRow, monitor: RecordingPhase) -> String {
        switch row.state {
        case .unavailable(let reason):
            let name = row.name.replacingOccurrences(of: " + ", with: " plus ")
            return (row.key.map { "Scene \($0), \(name)" } ?? "Scene, \(name)") + ", unavailable, \(reason.lowercased())"
        case .idle where row.waiting != nil:
            let name = row.name.replacingOccurrences(of: " + ", with: " plus ")
            return (row.key.map { "Scene \($0), \(name)" } ?? "Scene, \(name)") + ", \(row.waiting?.lowercased() ?? "")"
        case .onAir, .next, .idle:
            return SwitcherRules.tileSpoken(label: row.name, key: row.key, isLive: row.state == .onAir, isQueued: row.state == .next, monitor: monitor)
        }
    }

    // MARK: Layout (R53.5)

    enum Layout: Equatable {
        /// Side panel and narrow windows: Recording now, the list, Next and its controls, one under another.
        case stacked
        /// A wide window: Recording now over Next on the left, the list (and the section) on the right.
        case beside
    }

    /// Wider than this the window puts the list beside the pictures.
    static let besideFrom: CGFloat = 640
    /// The list's column in the wide layout.
    static let listColumn: CGFloat = 300
    /// A row's height.
    static let rowHeight: CGFloat = 30

    /// The list's height range for `rows` rows. Stacked: all of them up to six (then it scrolls), so Next and its
    /// controls stay close under it. Wide: all of them, giving way to the section down to four rows.
    static func listHeight(rows: Int, layout: Layout) -> (min: CGFloat, max: CGFloat) {
        let step = rowHeight + 2
        let natural = CGFloat(rows) * step
        switch layout {
        case .stacked:
            let height = min(natural, 6 * step)
            return (height, height)
        case .beside:
            return (min(natural, 4 * step), natural)
        }
    }

    static func layout(width: CGFloat) -> Layout { width >= besideFrom ? .beside : .stacked }

    /// What the stacked layout spends on everything but the Recording now picture and the list: the header, labels,
    /// the compact Next block, the gaps and the padding.
    static let stackedChrome: CGFloat = 300

    /// R87.1: the layout that makes the Recording now picture biggest in this window. Wide enough for beside, a window
    /// still stacks when one full-width picture beats beside's by a quarter (beside also shows Next big, so it gets that
    /// much credit). `height` nil (not measured yet): by width alone.
    static func layout(width: CGFloat, height: CGFloat?, rows: Int, padding: CGFloat = 16, columnGap: CGFloat = 20) -> Layout {
        guard width >= besideFrom, let height else { return layout(width: width) }
        let contentWidth = width - 2 * padding, contentHeight = height - 2 * padding
        let beside = pictureWidth(contentWidth: contentWidth, columnGap: columnGap, height: height)
        let list = listHeight(rows: rows, layout: .stacked).max
        let stacked = min(contentWidth, max(0, (contentHeight - stackedChrome - list) * 16 / 9))
        return stacked > beside * 1.25 ? .stacked : .beside
    }

    /// What the wide layout spends on everything but the two pictures: the header, the labels, the controls row, the gaps
    /// and the padding.
    static let besideChrome: CGFloat = 170
    static let pictureWidthFloor: CGFloat = 240

    /// The pictures' width in the wide layout: what is left of the window beside the list (R87.2: no fixed cap), and no
    /// wider than two 16:9 pictures plus the controls fit in the window's height (`height` nil: not measured yet).
    static func pictureWidth(contentWidth: CGFloat, columnGap: CGFloat, height: CGFloat? = nil) -> CGFloat {
        let byWidth = max(0, contentWidth - listColumn - columnGap)
        guard let height else { return byWidth }
        let byHeight = ((height - besideChrome) / 2 * 16 / 9).rounded(.down)
        return max(min(byWidth, pictureWidthFloor), min(byWidth, byHeight))
    }
}
