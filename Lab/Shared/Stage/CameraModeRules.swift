//
//  CameraModeRules.swift
//  Greenroom
//
//  Home's Camera pop-out has one mode choice (docs/specs/studio-recording.md, R45): one camera, two cameras (the
//  meeting sees both), or auto-switch (two cameras, one picture of the one you face). The mode is not saved: it is
//  read from the settings that already exist, and choosing a mode writes them back consistently. These are the pure
//  decisions. Foundation only (with CameraSourceRules, Camera2Rules, ShotDesign, PhoneCameraRules); the tests
//  compile this file as it is.
//

import Foundation

enum CameraMode: String, CaseIterable, Equatable, Identifiable {
    case one, two, auto

    var id: String { rawValue }

    /// R45.1: short, plain words.
    var title: String {
        switch self {
        case .one: return "One camera"
        case .two: return "Two cameras"
        case .auto: return "Auto-switch"
        }
    }

    var symbol: String {
        switch self {
        case .one: return "video"
        case .two: return "rectangle.split.2x1"
        case .auto: return "arrow.triangle.2.circlepath.camera"
        }
    }

    /// R45.1, R49.4: the one line under the choice (meeting wording; Record mode says "The recording shows ...").
    func caption(arrangement: CameraArrangement? = nil, session: SessionMode = .meeting) -> String {
        CameraPictureRules.caption(mode: self, arrangement: arrangement, session: session)
    }
}

enum CameraModeRules {

    // MARK: Reading the mode (R45.5)

    /// R45.5, R49.1: auto-switch on is Auto-switch; else a saved arrangement is Two cameras; else One camera.
    static func mode(autoSwitchOn: Bool, arrangement: CameraArrangement?) -> CameraMode {
        if autoSwitchOn { return .auto }
        return arrangement != nil ? .two : .one
    }

    /// R45.5: the modes this Mac can offer. Two cameras needs two usable cameras (a phone counts); Auto-switch needs
    /// two device cameras on this Mac (the facing detection reads the device's own picture, R45.4). The saved mode is
    /// always offered, so a camera that was unplugged shows "(not available)" in its picker instead of the mode
    /// vanishing (R45.6).
    static func available(usable: [CameraSource], saved: CameraMode = .one) -> [CameraMode] {
        var modes: [CameraMode] = [.one]
        if usable.count >= 2 || saved == .two { modes.append(.two) }
        if usable.filter({ $0.kind.isDevice }).count >= 2 || saved == .auto { modes.append(.auto) }
        return modes
    }

    /// R45.5: with fewer than two usable cameras the mode row is hidden (never greyed): a single list remains.
    static func showsModeRow(available: [CameraMode]) -> Bool { available.count > 1 }

    // MARK: Which cameras are listed (R45.2, R42.7)

    /// R45.2: the cameras really used in this mode, and nothing else. (The saved switch list can hold every camera
    /// while auto-switch is off: it must not count, or Desk View cameras come back, R42.7.)
    static func inUse(mode: CameraMode, state: State) -> Set<String> {
        let pair = pair(mode: mode, state: state)
        switch mode {
        case .one: return Set([state.main].compactMap { $0 })
        case .two, .auto: return Set([pair.first, pair.second].filter { !$0.isEmpty })
        }
    }

    /// R45.2: Home never lists Desk View cameras (owner, 2026-12-13), except one that is really in use in this mode,
    /// so its tick is never lost.
    static func usable(_ sources: [CameraSource], inUse: Set<String>) -> [CameraSource] {
        PhoneCameraRules.quickList(sources, inUse: inUse)
    }

    // MARK: The saved settings, as the mode sees them

    struct State: Equatable {
        /// The main camera now (what the picture shows; the first of the switch list while switching).
        var main: String?
        /// The saved second camera ("" is None).
        var second: String
        /// R113: the second camera as it counts now (`CameraSetup.effectiveSecond`; "" when none): a saved phone that is
        /// away is `second` but not this. What a list ticks is this, so it never ticks a camera that is not filming.
        var secondInUse: String = ""
        /// `cameraDirectorSettings.cameraUIDs`.
        var switchList: [String]
        /// R49.1: the saved arrangement of two cameras; nil when the picture is not Two.
        var arrangement: CameraArrangement?
    }

    /// The two cameras the pickers show ("" is empty). Two cameras: main and second. Auto-switch: the first two of the
    /// switch list (the list is trimmed to them as soon as one is changed).
    static func pair(mode: CameraMode, state: State) -> (first: String, second: String) {
        switch mode {
        case .one: return (state.main ?? "", "")
        case .two:
            let first = state.main ?? ""
            return (first, state.second == first ? "" : state.second)
        case .auto:
            let list = state.switchList
            return (list.first ?? state.main ?? "", list.count > 1 ? list[1] : "")
        }
    }

    // MARK: Pickers (R45.3, R45.4)

    struct Picker: Equatable {
        let options: [PhoneCameraRules.ListRow]
        /// The title the closed picker shows.
        let title: String
        let kind: CameraSourceKind?
        let selectedID: String
        /// R45.6: the saved camera is not plugged in: it shows "(not available)" and is not among the options.
        let missing: Bool
    }

    /// R45.3: one picker: every usable camera except the other picker's (never the same camera twice). Auto-switch
    /// takes device cameras only. `missingName` names a saved camera that is not there.
    static func picker(sources: [CameraSource], selected: String, other: String, deviceOnly: Bool,
                       missingName: String?, emptyTitle: String = "Choose a camera") -> Picker {
        let candidates = sources.filter { (!deviceOnly || $0.kind.isDevice) && $0.id != other }
        let options = candidates.map { PhoneCameraRules.ListRow(id: $0.id, name: $0.name, kind: $0.kind, selected: $0.id == selected) }
        if selected.isEmpty {
            return Picker(options: options, title: emptyTitle, kind: nil, selectedID: "", missing: false)
        }
        if let found = candidates.first(where: { $0.id == selected }) {
            return Picker(options: options, title: found.name, kind: found.kind, selectedID: selected, missing: false)
        }
        return Picker(options: options, title: "\(missingName ?? "Saved camera") (not available)", kind: nil,
                      selectedID: selected, missing: true)
    }

    // MARK: Writing the settings (R45.5)

    /// What a mode change or a pick writes. `camera2UID` nil leaves the saved second camera alone.
    struct Change: Equatable {
        var autoSwitchOn: Bool
        var cameraUIDs: [String]
        var camera2UID: String?
        /// R49.1: the arrangement to save; nil is not Two.
        var arrangement: CameraArrangement?
    }

    /// R45.5: choosing a mode. One: the main camera only, auto off, the meeting back on the plain main camera (R45.3).
    /// Two: main and second (a second is picked for you when none is), auto off, the meeting on "Two cameras". Auto:
    /// exactly two device cameras, auto on, the meeting on the plain camera (the director cuts it).
    static func change(to mode: CameraMode, state: State, usable: [CameraSource]) -> Change {
        let first = state.main.flatMap { id in usable.contains { $0.id == id } ? id : nil } ?? usable.first?.id
        switch mode {
        case .one:
            return Change(autoSwitchOn: false, cameraUIDs: first.map { [$0] } ?? [], camera2UID: nil, arrangement: nil)
        case .two:
            let wanted = [state.second, state.switchList.dropFirst().first ?? ""]
            let second = wanted.first { id in !id.isEmpty && id != first && usable.contains { $0.id == id } }
                ?? usable.first { $0.id != first }?.id ?? ""
            return Change(autoSwitchOn: false, cameraUIDs: first.map { [$0] } ?? [], camera2UID: second,
                          arrangement: state.arrangement ?? .sideBySide)
        case .auto:
            let devices = usable.filter { $0.kind.isDevice }
            let a = first.flatMap { id in devices.contains { $0.id == id } ? id : nil } ?? devices.first?.id
            let wanted = [state.second, state.switchList.dropFirst().first ?? ""]
            let b = wanted.first { id in !id.isEmpty && id != a && devices.contains { $0.id == id } }
                ?? devices.first { $0.id != a }?.id
            return Change(autoSwitchOn: true, cameraUIDs: [a, b].compactMap { $0 }, camera2UID: nil, arrangement: nil)
        }
    }

    /// R45.2 to R45.4: a camera picked in a mode's picker or list. `slot` 0 is the first camera, 1 the second. Picking
    /// the other picker's camera swaps the two (a safety: the pickers never offer it).
    static func pick(_ uid: String, slot: Int, mode: CameraMode, state: State) -> Change {
        let pair = pair(mode: mode, state: state)
        var first = pair.first, second = pair.second
        if slot == 0 { if uid == second { second = first }; first = uid } else { if uid == first { first = second }; second = uid }
        switch mode {
        case .one:
            return Change(autoSwitchOn: false, cameraUIDs: [uid], camera2UID: nil, arrangement: nil)
        case .two:
            return Change(autoSwitchOn: false, cameraUIDs: first.isEmpty ? [] : [first], camera2UID: second,
                          arrangement: state.arrangement ?? .sideBySide)
        case .auto:
            return Change(autoSwitchOn: true, cameraUIDs: [first, second].filter { !$0.isEmpty }, camera2UID: nil, arrangement: nil)
        }
    }

    // MARK: Off is "nothing selected" (R45.8)

    enum Tap: Equatable {
        /// Write these settings (the camera is on).
        case change(Change)
        /// Nothing is left selected: the camera goes off (the saved settings stay for when it is turned on again).
        case cameraOff
    }

    /// R45.8: a tap on a camera (a list row in One camera, a picker's menu entry in Two cameras and Auto-switch). The
    /// checked one tapped again is deselected; nothing selected is Off. One camera: the main camera deselected is Off.
    /// Two cameras and Auto-switch: the tapped picker is emptied; with both empty it is Off; emptying the first
    /// leaves the second as the only (main) camera.
    /// The selected mode tile tapped again turns the camera off (owner, 2026-12-14; unselect = off, as the checked
    /// camera in the list, R45.8). Any other tile changes the mode.
    static func tapMode(_ tapped: CameraMode, current: CameraMode, state: State, usable: [CameraSource]) -> Tap {
        tapped == current ? .cameraOff : .change(change(to: tapped, state: state, usable: usable))
    }

    /// The selected mode tile's tooltip and VoiceOver hint.
    static let modeOffHint = "Click again to turn your camera off"

    static func tap(_ uid: String, slot: Int, mode: CameraMode, state: State) -> Tap {
        let pair = pair(mode: mode, state: state)
        let current = slot == 0 ? pair.first : pair.second
        guard !uid.isEmpty, uid == current else { return .change(pick(uid, slot: slot, mode: mode, state: state)) }
        switch mode {
        case .one: return .cameraOff
        case .two, .auto:
            let remaining = slot == 0 ? pair.second : pair.first
            if remaining.isEmpty { return .cameraOff }
            let meeting: CameraArrangement = state.arrangement ?? .sideBySide
            if mode == .two {
                // First emptied: the second becomes the main camera and the second slot is None.
                return .change(Change(autoSwitchOn: false, cameraUIDs: [remaining], camera2UID: "", arrangement: meeting))
            }
            return .change(Change(autoSwitchOn: true, cameraUIDs: [remaining], camera2UID: nil, arrangement: nil))
        }
    }

    /// R45.8: with the camera off the mode choice is hidden: just the camera list, nothing checked, and one line.
    static func showsModeRow(available: [CameraMode], off: Bool) -> Bool { !off && showsModeRow(available: available) }

    static let offCaption = "Your camera is off. Pick a camera to turn it on."
    static let clickAgainHelp = "Click again to turn the camera off"
    static let noCameraNote = "No camera found."

    /// R45.8: the line under the mode choice (or the only line while off). nil: nothing to say (One camera, no mode row).
    static func caption(mode: CameraMode, off: Bool, showsModeRow: Bool, arrangement: CameraArrangement? = nil,
                        session: SessionMode = .meeting) -> String? {
        if off { return offCaption }
        return showsModeRow || mode != .one ? mode.caption(arrangement: arrangement, session: session) : nil
    }

    // MARK: Words

    /// R45.1: the panel header's value. Off when nothing is selected (R45.8).
    static func headerValue(mode: CameraMode, mainName: String?, off: Bool = false) -> String {
        if off { return "Off" }
        switch mode {
        case .one: return mainName ?? "No camera found"
        case .two, .auto: return mode.title
        }
    }

    static let pickerLabels = (first: "First", second: "Second")
}
