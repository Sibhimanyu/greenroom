//
//  HomeTilePanelRules.swift
//
//  Pure rules for the Home tile panels (Look, Camera, ...): which sections a
//  panel shows, how a tap changes the camera list, and how arrow keys move.
//  Foundation only, so Tests/ compiles it without any view code.
//
import Foundation

/// The Home dock, left to right (R18.5, R23.1: camera and mic first): Look is not a tile, it lives in the Camera panel. The raw
/// values are the names `DebugTour popup name=` opens. The dock has no number keys; arrows move
/// inside a panel (`HomeTileKeyRules`).
enum HomeDockRules {
    enum Tile: String, CaseIterable { case camera, microphone = "mic", share, layout, record, more }
    static let tiles: [Tile] = [.camera, .microphone, .share, .layout, .record, .more]

    /// R77.1: both modes have the same six tiles. In Record mode the Recording tile chooses the layout and the Camera
    /// and Screen tiles only choose sources (it was merged into the camera tile by R58.1 until then). The cells share the
    /// width equally (`DockFace` is `maxWidth: .infinity`); More stays last.
    static func tiles(session: SessionMode) -> [Tile] { tiles }
}

/// Arrow-key movement through a row of choices.
enum HomeTileKeyRules {
    /// The next index after `delta` steps, clamped to the ends (no wrap: the
    /// edge is where the eye expects the row to stop).
    static func moved(from index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index + delta, 0), count - 1)
    }

    /// Where the keyboard starts: the chosen one, else the first.
    static func startIndex(selected: Int?, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(selected ?? 0, 0), count - 1)
    }
}

/// What the Camera panel shows and what a tap does.
enum CameraPanelRules {
    enum Section: Equatable { case cameras, switching }

    /// The switch is only worth offering with somewhere to cut to.
    static func showsSwitchToggle(availableCount: Int) -> Bool { availableCount >= 2 }

    /// Auto-switch tuning (delay, cut or fade) needs the switch on AND two or
    /// more cameras chosen: with one there is nothing to switch between.
    static func showsSwitching(switchOn: Bool, chosenCount: Int) -> Bool {
        switchOn && chosenCount >= 2
    }

    /// Switch on with fewer than two chosen: say what is missing.
    static func showsPickAnotherHint(switchOn: Bool, chosenCount: Int) -> Bool {
        switchOn && chosenCount < 2
    }

    static func sections(switchOn: Bool, chosenCount: Int) -> [Section] {
        showsSwitching(switchOn: switchOn, chosenCount: chosenCount) ? [.cameras, .switching] : [.cameras]
    }

    /// Chosen cameras that are plugged in right now, in cut order.
    static func chosen(order: [String], available: [String]) -> [String] {
        let present = Set(available)
        return order.filter { present.contains($0) }
    }

    /// Whether a camera's row carries the check.
    static func isSelected(uid: String, switchOn: Bool, order: [String], single: String?, noCamera: Bool) -> Bool {
        if switchOn { return order.contains(uid) }
        return !noCamera && single == uid
    }

    /// The 1-based cut position shown on a row; only while switching is on.
    static func position(of uid: String, switchOn: Bool, order: [String]) -> Int? {
        guard switchOn, let index = order.firstIndex(of: uid) else { return nil }
        return index + 1
    }

    /// The list after tapping a camera. Switching on: toggles membership, so
    /// the order is the order they were chosen in. Off: that camera becomes
    /// the one, moved to the front of the same list.
    static func tapped(uid: String, switchOn: Bool, order: [String]) -> [String] {
        if switchOn {
            return order.contains(uid) ? order.filter { $0 != uid } : order + [uid]
        }
        return [uid] + order.filter { $0 != uid }
    }

    /// The list when the switch turns on: the camera already in use stays in
    /// it, so turning switching on starts from what the picture shows.
    static func orderWhenSwitchingOn(order: [String], single: String?) -> [String] {
        guard let single, !order.contains(single) else { return order }
        return [single] + order
    }

    /// R18.10: the Camera pop-out's one switch. With no camera device it is off, disabled, and says so.
    /// R30.9: it can be turned off with share off too (Zoom's video goes off, the recording shows a card).
    struct CameraSwitch: Equatable { var isOn: Bool; var enabled: Bool; var note: String? }

    static func cameraSwitch(noDevice: Bool, cameraOff: Bool) -> CameraSwitch {
        if noDevice { return CameraSwitch(isOn: false, enabled: false, note: "No camera found.") }
        return CameraSwitch(isOn: !cameraOff, enabled: true, note: nil)
    }

    /// The camera list (and switching) folds away with the camera off, or with no camera to list.
    static func showsSources(noDevice: Bool, cameraOff: Bool) -> Bool { !noDevice && !cameraOff }

    /// SF Symbol for a camera row.
    static func symbol(name: String, isBuiltIn: Bool) -> String {
        if isBuiltIn { return "laptopcomputer" }
        if name.localizedCaseInsensitiveContains("iphone") { return "iphone" }
        return "web.camera"
    }

    /// The panel header's value: the camera in use, "2 cameras, switching",
    /// or Off.
    static func headerValue(noCamera: Bool, switchOn: Bool, chosenCount: Int, singleName: String?) -> String {
        if noCamera { return "Off" }
        if switchOn, chosenCount >= 2 { return "\(chosenCount) cameras, switching" }
        return singleName ?? "No camera found"
    }
}

/// What a Home camera tile (Look) shows and does, from the camera setting and
/// whether any camera device exists. Home is a control surface, so a camera
/// that is only off by setting is one click from on.
enum CameraTileRules {
    enum State: Equatable {
        case on
        /// The setting turned the camera off: the tile stays live and turns it on.
        case offBySetting
        /// No camera is connected at all: nothing to turn on.
        case noDevice
    }

    static func state(cameraIsOff: Bool, deviceCount: Int) -> State {
        if deviceCount == 0 { return .noDevice }
        return cameraIsOff ? .offBySetting : .on
    }

    static func isEnabled(_ state: State) -> Bool { state != .noDevice }

    static func value(_ state: State, onValue: String) -> String {
        switch state {
        case .on: return onValue
        case .offBySetting: return "Camera off"
        case .noDevice: return "No camera"
        }
    }

    static func symbol(_ state: State, onSymbol: String) -> String {
        switch state {
        case .on: return onSymbol
        case .offBySetting: return VisibilitySymbol.cameraOff.name
        case .noDevice: return VisibilitySymbol.noCameraDevice.name
        }
    }

    /// The corner badge: a question mark when no camera is connected.
    static func badge(_ state: State) -> String? {
        state == .noDevice ? VisibilitySymbol.noCameraDevice.badge : nil
    }

    /// Home's camera chip value: the camera's name while it is in the meeting's picture, else the
    /// state's own name (Only me is not "Off"). While video is stopped (R49), "Video stopped".
    static func chipValue(state: CameraState, cameraInPicture: Bool, deviceName: String,
                          videoStopped: Bool = false) -> String {
        if videoStopped { return VisibilitySymbol.videoStopped.words }
        return cameraInPicture ? deviceName : state.name
    }

    /// Home's camera chip icon: Stop video's own mark while stopped, else no camera connected, else
    /// the camera state's own (R17.3).
    static func chipMeaning(state: CameraState, noDevice: Bool, videoStopped: Bool) -> VisibilitySymbol {
        if videoStopped { return .videoStopped }
        return noDevice ? .noCameraDevice : .camera(state)
    }

    /// A tap turns the camera on only from the off-by-setting state.
    static func tapTurnsCameraOn(_ state: State) -> Bool { state == .offBySetting }

    static let noDeviceHelp = "No camera is connected. Plug one in to use it in the meeting."
    static let offHelp = "Camera is off. Click to turn it on for everyone in the meeting."

    /// The panel's off row: the action while the camera is on, the state once off.
    static func offRowTitle(cameraIsOff: Bool) -> String { cameraIsOff ? "Camera off" : "Turn camera off" }
}

/// What the Mic panel shows.
enum MicPanelRules {
    /// A saved microphone that is not plugged in stays listed (and checked),
    /// so the panel never silently forgets the choice.
    static func showsSavedMissing(selection: String, available: [String]) -> Bool {
        !selection.isEmpty && !available.contains(selection)
    }

    /// The panel's one line. Stage speaks of the stage, not the recording.
    static func summary(session: SessionMode) -> String {
        session == .stage ? "Which microphone the stage uses." : "Which microphone everyone hears, and the recording takes."
    }

    /// The tile's hover line.
    static func tileHelp(name: String, session: SessionMode) -> String { "Microphone: \(name). \(summary(session: session))" }

    /// A saved microphone that is not plugged in: what is used in its place.
    static func savedMissingNote(session: SessionMode) -> String {
        session == .stage ? "The stage uses the system input until it is plugged back in."
                          : "Recording uses the system input until it is plugged back in."
    }

    /// The header's value: the device the meeting hears.
    static func headerValue(name: String, savedMissing: Bool) -> String {
        savedMissing ? "Saved microphone (not connected)" : name
    }

    /// R30 (lower list): one wording for no microphone, here, in the Look line and in the mic bar.
    static let noMicrophone = "No microphone"

    /// The device name the panel and the Look line show for an empty choice (the system input): its name, or
    /// "No microphone" when there is no input at all, never "System microphone".
    static func deviceName(picked: String?, system: String?, anyMicrophone: Bool) -> String {
        if let picked { return picked }
        if let system { return system }
        return anyMicrophone ? "System default" : noMicrophone
    }

    /// R30.13: the Recording section holds switches that read only at a take's start, and every row is about the
    /// meeting (its audio, each person's voice, its chat). A Record session has no meeting, so the section is not
    /// there. During a take the rows still change but apply from the next recording, and one line says so.
    struct RecordingSection: Equatable {
        var shows: Bool
        var caption: String?
    }

    static let nextRecordingCaption = "Applies from the next recording"

    static func recordingSection(session: SessionMode, takeRunning: Bool) -> RecordingSection {
        RecordingSection(shows: session == .meeting, caption: session == .meeting && takeRunning ? nextRecordingCaption : nil)
    }

    /// The Mac's sound comes from what is shared; with nothing shared there
    /// is none to add, so the toggle says so.
    static func showsNeedsShareHint(recordSystemAudio: Bool, shareIsNothing: Bool) -> Bool {
        recordSystemAudio && shareIsNothing
    }
}

/// What the Recording pop-out shows (R24.7): the starting shot, three switches, where recordings are saved. The clip
/// buffer is in Settings > Devices > Recording.
enum RecordPanelRules {
    enum Section: Equatable { case shot, switches, folder }

    /// Recording choices change nothing mid-meeting (the tile is disabled then),
    /// so a panel that is somehow open while live shows nothing to change.
    static func sections(isLive: Bool, session: SessionMode = .meeting) -> [Section] {
        // R36.3: in Record mode there is no meeting to start with and no chat to show: the shot and the folder.
        isLive ? [] : (session.takesTheRecordPath ? [.shot, .folder] : [.shot, .switches, .folder])
    }
}

/// The Settings tabs, in toolbar order (derived from `MorePanelRules`' one list). Pure, so the order, the shortcuts and
/// the Home "More" panel stay in step (HomeTilePanelRulesTests).
enum SettingsTabs {
    /// The real Account tab is currently exposed only in Debug builds.
    #if DEBUG
    static let buildHasAccount = true
    #else
    static let buildHasAccount = false
    #endif

    static func order(includingAccount: Bool) -> [String] {
        MorePanelRules.tabs(includingAccount: includingAccount).map(\.id)
    }

    /// Home's "Look" More…: the camera, which Settings > Devices owns.
    static let cameraLookID = "camera"
    /// The Share pop-out's "More screen settings…": Devices, which holds the camera and screen sources. Workspaces
    /// have no camera and no share (layouts-builder R50), so nothing here lands on them.
    static let shareID = "share"

    /// Where a deep link lands. The Webcam tab is gone (R11): its old id, `cameraLookID` and `shareID` open
    /// Devices. Any other id is its own tab.
    /// The ids that open a connector's page (`ConnectionsRules.connector(forTabID:)` picks which); kept as literals so this
    /// file stays free of the account rules (the render scripts compile it alone).
    private static let connectorIDs: Set<String> = ["zoom", "youtube", "workdrive", "connections"]

    /// "zoom", "youtube" and "workdrive" are connectors now, pages of the Connections tab (docs/specs/connections-ux.md);
    /// `ConnectionsRules.connector(forTabID:)` says which page.
    static func destination(for id: String) -> String {
        if id == "webcam" || id == cameraLookID || id == shareID { return "devices" }
        if connectorIDs.contains(id) { return "connections" }
        return id
    }

    /// ⌘1...⌘9, then ⌘0; nothing past ten. (`Character("10")` would trap.)
    static func shortcutKey(at index: Int) -> Character? {
        switch index {
        case 0...8: return Character(String(index + 1))
        case 9: return "0"
        default: return nil
        }
    }
}

/// What the More panel shows: the Settings tabs it jumps to, in order.
enum MorePanelRules {
    struct Tab: Equatable {
        var id: String      // SettingsView's tag, and .showSettingsTab's object
        var title: String
        var symbol: String
        var beta = false
    }

    /// The Account tab is currently exposed only in Debug (SettingsView), so
    /// a Release More panel must not list it.
    #if DEBUG
    static let tabs: [Tab] = tabs(includingAccount: true)
    #else
    static let tabs: [Tab] = tabs(includingAccount: false)
    #endif

    static func tabs(includingAccount: Bool) -> [Tab] {
        (includingAccount ? [account] : []) + common
    }

    private static let account = Tab(id: "account", title: "Account", symbol: "person.crop.circle")

    /// The one list of tabs: `SettingsTabs.order` is derived from it.
    private static let common: [Tab] = [
        Tab(id: "layout", title: "Workspaces", symbol: "rectangle.split.2x1"),
        Tab(id: "devices", title: "Devices", symbol: "headphones"),
        Tab(id: "studio", title: "Recording", symbol: "film"),
        Tab(id: "shortcuts", title: "Shortcuts", symbol: "command"),
        Tab(id: "connections", title: "Connections", symbol: "link"),
        Tab(id: "cues", title: "Cues", symbol: "waveform.and.magnifyingglass", beta: true),
        Tab(id: "transfer", title: "Transfer", symbol: "square.and.arrow.up.on.square"),
    ]
}

/// What the Screen panel shows. Kinds come from `SetupSummary.ShareKind` so
/// this file stays free of ShareTarget (AppKit).
enum ScreenPanelRules {
    /// The three things the SHARE row offers. "One app" is not offered: a saved one is read back as
    /// the whole screen. There is no "just me" tile (R18.1): share off is the switch above them.
    /// `presentation` is Stage's source; it is never a tile here: Stage has no Screen pop-out, its Presenter button
    /// takes that place (docs/specs/stage-mode.md S2.1), and the console picks it with the same `applying`.
    enum Tile: String, CaseIterable { case screen, window, whiteboard, presentation }
    enum Section: Hashable { case share, gone, permission, displays, windows, follow }

    /// The tiles the Screen pop-out offers.
    static let tiles: [Tile] = [.screen, .window, .whiteboard]

    /// The tile a kind lights; nil while nothing is shared.
    static func tile(for kind: SetupSummary.ShareKind) -> Tile? {
        switch kind {
        case .display, .app: return .screen
        case .window: return .window
        case .whiteboard: return .whiteboard
        case .presentation: return .presentation
        case .nothing: return nil
        }
    }

    static func capturesScreen(_ kind: SetupSummary.ShareKind) -> Bool {
        switch kind {
        case .display, .app, .window: return true
        case .whiteboard, .presentation, .nothing: return false
        }
    }

    /// Top to bottom. `browsingWindows`: the Window tile was tapped but no
    /// window is picked yet, so the list shows to pick from.
    static func sections(kind: SetupSummary.ShareKind, displayCount: Int, browsingWindows: Bool,
                         gone: Bool, permissionMissing: Bool) -> [Section] {
        var out: [Section] = [.share]
        if gone { out.append(.gone) }
        if permissionMissing && capturesScreen(kind) { out.append(.permission) }
        if (kind == .display || kind == .app) && displayCount >= 2 { out.append(.displays) }
        if kind == .window || browsingWindows { out.append(.windows) }
        if kind == .window { out.append(.follow) }
        return out
    }

    /// Windows in app groups, each app at its first appearance, windows in
    /// their given order. `firstOfApp` marks where an app's heading goes.
    static func grouped(bundleIDs: [String]) -> (order: [Int], firstOfApp: [Bool]) {
        var seen: [String] = []
        for id in bundleIDs where !seen.contains(id) { seen.append(id) }
        var order: [Int] = []
        for id in seen { order += bundleIDs.indices.filter { bundleIDs[$0] == id } }
        var shown = Set<String>()
        let first = order.map { shown.insert(bundleIDs[$0]).inserted }
        return (order, first)
    }
}

/// What the Layout panel shows.
enum LayoutPanelRules {
    /// "Show on screen" needs a workspace with pieces; "Open this workspace's apps" needs a piece that is an
    /// app. Which sections the pop-out shows is `WorkspaceSwitchRules.sections` (R26).
    static func showsShowOnScreen(activePieceCount: Int?) -> Bool { (activePieceCount ?? 0) > 0 }

    /// The header hint for a workspace that uses a second display (pieces on its second arrangement): nil otherwise.
    static func twoDisplayNote(hasTwoDisplays: Bool, secondConnected: Bool) -> String? {
        guard hasTwoDisplays else { return nil }
        return secondConnected ? "Using two displays" : "Uses your second display when connected"
    }

    static let twoDisplayBadgeHelp = "Uses your second display when connected"

    /// R51: the header hint for a workspace that puts windows on more than the main display. `used` counts
    /// the displays it uses, main included (`LayoutTemplate.usedDisplayCount`); `usedConnected` how many of
    /// those are connected right now. Nil when it uses only the main display.
    static func displaysNote(used: Int, usedConnected: Int) -> String? {
        guard used > 1 else { return nil }
        if usedConnected >= used { return "Using \(used) displays" }
        return used == 2 ? twoDisplayBadgeHelp : "Uses \(used) displays when connected"
    }

    /// The tooltip on a workspace tile's display badge.
    static func displaysBadgeHelp(used: Int) -> String {
        used > 2 ? "Uses \(used) displays when connected" : twoDisplayBadgeHelp
    }

    static let lockedNote = "A meeting runs the workspace it started with. Pick the next one after it ends."
}

/// The one container every Home pop-out (Screen, Camera, Mic, Record, Layout, Look, More) is built in:
/// width, inner padding and the gap between sections. A panel never pads or sizes itself.
enum HomeTileMetrics {
    static let width: CGFloat = 330
    static let padding: CGFloat = 14
    static let sectionSpacing: CGFloat = 10
    static let tileGap: CGFloat = 6
    /// What is left for content.
    static var contentWidth: CGFloat { width - 2 * padding }

    /// Whether `count` tiles of `tileWidth` and their gaps fit in the content width.
    static func rowFits(tileWidth: CGFloat, count: Int) -> Bool {
        tileWidth * CGFloat(count) + tileGap * CGFloat(max(0, count - 1)) <= contentWidth
    }

    /// The widest whole-point tile that lets `count` of them fill the row.
    static func tileWidth(count: Int) -> CGFloat {
        ((contentWidth - tileGap * CGFloat(max(0, count - 1))) / CGFloat(max(1, count))).rounded(.down)
    }
}
