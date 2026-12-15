//
//  LayoutRefineRules.swift
//  Greenroom
//
//  The pure rules behind the refined share and inspector UI (R32 to R36, docs/specs/layouts-builder.md):
//  the one share pop-out (Home), the simple piece inspectors, and Home's hint when the share is not the
//  whole screen. Workspaces no longer carry a share (R50): the `.atStart` context and its "Shared display" section
//  have no host now and stay only until the share pop-out is next reworked. Foundation only, so the
//  test target compiles this file as it is.
//
import Foundation

// MARK: - R32 The share pop-out

/// Where the pop-out opens: Home (the meeting that runs). `.atStart` was Layouts (what is saved to start with); nothing opens it now.
enum SharePopoutContext: Equatable { case thisMeeting, atStart }

enum SharePopoutRules {
    enum Section: Hashable { case share, gone, permission, sharedDisplay, displays, windows, follow, presentation }

    static func title(_ c: SharePopoutContext) -> String {
        "Screen \u{00B7} " + (c == .thisMeeting ? "this meeting" : "at start")
    }

    /// The saved kind in the panel's words.
    static func shareKind(_ kind: ShareTarget.Kind) -> SetupSummary.ShareKind {
        switch kind {
        case .display: return .display
        case .app: return .app
        case .window: return .window
        case .whiteboard: return .whiteboard
        case .presentation: return .presentation
        case .nothing: return .nothing
        }
    }

    static func sections(context: SharePopoutContext, kind: ShareTarget.Kind, displayCount: Int, hasTwoDisplays: Bool,
                         browsingWindows: Bool, gone: Bool, permissionMissing: Bool) -> [Section] {
        let live = ScreenPanelRules.sections(kind: shareKind(kind), displayCount: displayCount, browsingWindows: browsingWindows,
                                             gone: gone, permissionMissing: permissionMissing)
        func map(_ s: ScreenPanelRules.Section) -> Section {
            switch s {
            case .share: return .share
            case .gone: return .gone
            case .permission: return .permission
            case .displays: return .displays
            case .windows: return .windows
            case .follow: return .follow
            case .presentation: return .presentation
            }
        }
        switch context {
        case .thisMeeting:
            return live.map(map)
        case .atStart:
            var out: [Section] = [.share]
            // The display only matters for Whole screen; a window, app, whiteboard or Just me ignores it.
            // .app reads back as the whole screen.
            if hasTwoDisplays && (kind == .display || kind == .app) { out.append(.sharedDisplay) }
            if live.contains(.windows) { out.append(.windows) }
            if live.contains(.follow) { out.append(.follow) }
            if live.contains(.presentation) { out.append(.presentation) }
            return out
        }
    }

    /// The saved share after a tile; nil for "A window", which waits for a pick.
    static func applying(_ tile: ScreenPanelRules.Tile, to share: ShareTarget) -> ShareTarget? {
        var out = share
        switch tile {
        case .screen: out.kind = .display
        case .whiteboard: out.kind = .whiteboard
        case .presentation:
            if share.kind != .presentation { out.kindBeforePresentation = share.kind }   // in memory only (ShareTarget.encode)
            out.kind = .presentation
        case .window: return nil
        }
        return out
    }

    // MARK: Share off (R18)

    /// Sharing something. Off is "just me": the camera fills the picture.
    static func isSharing(_ share: ShareTarget) -> Bool { !share.sharesNothing }

    /// The share with sharing turned on or off. Off remembers what was shared; on restores it (a saved
    /// One app reads back as the whole screen; a window with no app named has nothing to restore, so
    /// it becomes the whole screen). With nothing remembered, on is the whole screen. Already in the
    /// asked state is a no-op, so the memory is never overwritten by a second off.
    static func settingShared(_ on: Bool, in share: ShareTarget) -> ShareTarget {
        var out = share
        if on {
            guard share.sharesNothing else { return share }
            var kind = share.kindBeforeOff ?? .display
            if kind == .app { kind = .display }
            if kind == .window, share.appBundleID.isEmpty { kind = .display }
            out.kind = kind
            out.kindBeforeOff = nil
        } else {
            guard !share.sharesNothing else { return share }
            out.kindBeforeOff = share.kind
            out.kind = .nothing
        }
        return out
    }

    /// The switch cannot turn share off with no camera device (the picture would be an empty backdrop).
    static func toggleEnabled(sharing: Bool, camera: CameraTileRules.State) -> Bool {
        !sharing || CameraTileRules.shareOffEnabled(camera)
    }

    /// The one plain line saying why.
    static func showsNoDeviceHint(sharing: Bool, camera: CameraTileRules.State) -> Bool {
        sharing && camera == .noDevice
    }

    /// The tiles (screen, window, whiteboard) and what hangs off them fold away while share is off.
    static func showsChoices(sharing: Bool) -> Bool { sharing }

    // MARK: Home: no switch, unselect to turn off (R46)

    // Spec: studio-recording R46.1
    /// Home's pop-out has no master switch: the three tiles carry the state. Layouts ("Everyone sees this") keeps its switch.
    static func showsSwitch(_ c: SharePopoutContext) -> Bool { c == .atStart }

    /// Home always shows the tiles (nothing checked is off); Layouts folds them away with its switch off.
    static func showsChoices(_ c: SharePopoutContext, sharing: Bool) -> Bool {
        c == .thisMeeting ? true : showsChoices(sharing: sharing)
    }

    enum TileTap: Equatable {
        /// Select this tile (turns share on with it).
        case pick(ScreenPanelRules.Tile)
        /// A window waits for a pick from the list.
        case browseWindows
        /// The selected tile again: share off.
        case stopSharing
        case nothing
    }

    /// What tapping a tile does. On Home the selected tile turns share off, unless no camera device is there to
    /// fill the picture (R18.3, then it does nothing). Any other tile is chosen as it is; "A window" opens the list.
    static func tapped(_ tile: ScreenPanelRules.Tile, share: ShareTarget, camera: CameraTileRules.State,
                       context: SharePopoutContext) -> TileTap {
        let selected = isSharing(share) ? ScreenPanelRules.tile(for: shareKind(readBack(share).kind)) : nil
        if tile == selected, context == .thisMeeting {
            return toggleEnabled(sharing: true, camera: camera) ? .stopSharing : .nothing
        }
        return tile == .window ? .browseWindows : .pick(tile)
    }

    // Spec: studio-recording R46.2
    static let offCaption = "Not sharing. Pick what to share."

    /// The line under the tiles while off; hidden while the window list is open (that is the next thing to do).
    static func showsOffCaption(context: SharePopoutContext, sharing: Bool, browsing: Bool) -> Bool {
        context == .thisMeeting && !sharing && !browsing
    }

    /// The selected tile says how to turn share off, when it can.
    static func tileHelp(_ title: String, selected: Bool, deselects: Bool, camera: CameraTileRules.State) -> String {
        selected && deselects && toggleEnabled(sharing: true, camera: camera) ? "\(title). Click again to stop sharing" : title
    }

    static let toggleTitle = "Share something"
    static let toggleHelp = "Off shows just you: nothing is shared and your camera fills the picture."

    static func picking(bundleID: String, appName: String, title: String, in share: ShareTarget) -> ShareTarget {
        var out = share
        out.kind = .window
        out.appBundleID = bundleID
        out.appName = appName
        out.windowTitle = title
        return out
    }

    /// A saved One app is read back as the whole screen.
    static func readBack(_ share: ShareTarget) -> ShareTarget {
        var out = share
        if out.kind == .app { out.kind = .display }
        return out
    }

    static func isChosen(_ context: SharePopoutContext, bundleID: String, title: String, in share: ShareTarget) -> Bool {
        guard share.kind == .window, share.appBundleID == bundleID else { return false }
        // At start a row is an app (a saved share names an app, R32.5); live, two windows of one app differ by title.
        return context == .atStart || share.windowTitle == title
    }

    /// Live windows come under their app's heading; at start the rows are the apps themselves.
    static func groupsByApp(_ c: SharePopoutContext) -> Bool { c == .thisMeeting }
}

// MARK: - R35 Every piece inspector

enum PieceInspectorRules {
    enum Row: Hashable { case app, opensAtStart, startsHidden, fillDisplay }
    enum MenuItem: Hashable { case closesOnStop, opensMinimised, reopenLastTabs, searchSuggestions, remove }

    static let maxRowsAtRest = 2

    static func rows(for kind: LayoutPiece.Kind, slot: LayoutSlot) -> [Row] {
        switch kind {
        case .chat, .recordingPanel: return []
        case .roomScreen: return []
        case .meeting: return slot != .main ? [.fillDisplay, .startsHidden] : [.startsHidden]
        case .view: return [.startsHidden]
        case .app: return [.app, .opensAtStart]
        }
    }

    static func menu(for kind: LayoutPiece.Kind) -> [MenuItem] {
        guard case let .app(app) = kind else { return [.remove] }
        if app.bundleID == Visibility.builtInBrowserID { return [.closesOnStop, .reopenLastTabs, .searchSuggestions, .remove] }
        return [.closesOnStop, .opensMinimised, .remove]
    }

    /// What each hint paragraph said, now on hover.
    static func tooltip(for kind: LayoutPiece.Kind) -> String {
        switch kind {
        case .roomScreen:
            return "The recording, without your camera, on the screen in the room. Set that screen as an extended display, not mirrored."
        case .recordingPanel: return "The Recording panel: what is recorded, the scenes, Cut. It opens in this space when the meeting starts."
        case .chat: return "The meeting chat window. It opens in this space when the meeting starts."
        case .meeting: return "The meeting window, in this space."
        case .view: return "One part of the meeting in its own window."
        case let .app(app):
            return app.bundleID == Visibility.builtInBrowserID
                ? "Greenroom\u{2019}s own browser: tabs, find in page, local history, no permissions to grant. Pick Chrome if you need extensions."
                : "Which app fills this space."
        }
    }

    static func readout(points: (w: Int, h: Int)) -> String { "\(points.w)\u{00D7}\(points.h)" }

    static func readoutHelp(columns: ClosedRange<Int>, rows: ClosedRange<Int>, points: (w: Int, h: Int)) -> String {
        "Columns \(columns.lowerBound)\u{2013}\(columns.upperBound), rows \(rows.lowerBound)\u{2013}\(rows.upperBound), \(points.w)\u{00D7}\(points.h) points"
    }

}

// MARK: - R36 Home: the share is not the whole screen

enum ShareHintRules {
    enum FooterNote: Equatable { case room(String), hint(String), secondDisplay(String) }

    /// The longest label that fits one dock tile at the minimum width (about 70pt of 10.5pt text).
    static let maxTileChars = 12

    static func hint(kind: ShareTarget.Kind, appName: String) -> String? {
        let lead = "Arranges your screen. The meeting sees "
        switch kind {
        case .display, .app: return nil
        case .nothing: return lead + "just you."
        case .whiteboard: return lead + "the whiteboard."
        case .presentation: return lead + "the slides."
        case .window: return lead + (appName.isEmpty ? "one window." : appName + ".")
        }
    }

    static func footerNote(room: String?, hint: String?, secondDisplay: String?) -> FooterNote? {
        if let room { return .room(room) }
        if let hint { return .hint(hint) }
        if let secondDisplay { return .secondDisplay(secondDisplay) }
        return nil
    }

    /// What the Home preview footer shows (R36.2).
    struct Footer: Equatable { var note: FooterNote?; var showsOutline: Bool }

    /// The preview footer. The room note stands on its own: a layout that places no window (an empty main
    /// and a Projector on a display that is missing) still says so. The hint, the second-display note and
    /// Show on screen need a row (a layout that places windows).
    static func footer(hasRow: Bool, room: String?, hint: String?, secondDisplay: String?) -> Footer? {
        guard hasRow || room != nil else { return nil }
        let note = hasRow ? footerNote(room: room, hint: hint, secondDisplay: secondDisplay) : room.map(FooterNote.room)
        return Footer(note: note, showsOutline: hasRow)
    }

    static func tileLabel(kind: ShareTarget.Kind, appName: String) -> String {
        switch kind {
        case .display, .app: return "Whole screen"
        case .whiteboard: return "Whiteboard"
        case .presentation: return "Presentation"
        case .nothing: return "Not sharing"
        case .window:
            guard !appName.isEmpty else { return "A window" }
            guard appName.count > maxTileChars else { return appName }
            let cut = appName.prefix(maxTileChars - 1).trimmingCharacters(in: .whitespaces)
            return cut + "\u{2026}"
        }
    }
}
