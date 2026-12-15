//
//  CameraSetup.swift
//  Greenroom
//
//  The Camera setup (docs/specs/studio-recording.md, R74; shaped like the Meeting setup of docs/adr/0004): ONE module
//  that owns which cameras are in use. Its saved state is one value (the camera switch list and auto-switch with the
//  director's tuning, the second camera, the arrangement of two cameras). It answers "main, second, the picture now"
//  given the cameras that are connected (`Devices`), and it takes ONE kind of change (`Change`): pick the main camera,
//  pick the second, tick a switch camera, a mode, the arrangement, a Wi-Fi camera renamed or removed, the settings file.
//  Every change keeps the one rule that matters: the same device never fills both slots.
//
//  Foundation only; the tests compile this file as it is. The coordinator holds one `CameraSetup`, applies changes
//  through `apply`, persists it with `save`, and reads every answer from it (CoordinatorController+Camera2.swift).
//  The saved keys are the three it always had (`cameraDirectorSettings`, `camera2UID`, `cameraArrangement`), so an
//  older build's values load as they are.
//

import Foundation

struct CameraSetup: Equatable {

    /// The switch list (`cameraUIDs`, the first is the main camera), auto-switch (`enabled`) and the director's tuning.
    /// Only `CameraSetup.apply` changes the list and auto-switch; the tuning goes through `Change.tune`.
    private(set) var director = CameraDirectorSettings()
    /// The saved second camera ("" is None). Read through `effectiveSecond`.
    private(set) var second = ""
    /// R49.1: how two cameras sit in the picture; nil means the picture is not Two.
    private(set) var arrangement: CameraArrangement?

    init(director: CameraDirectorSettings = CameraDirectorSettings(), second: String = "", arrangement: CameraArrangement? = nil) {
        self.director = director
        self.second = second
        self.arrangement = arrangement
    }

    /// What is connected now. The coordinator makes it once from `LocalDeviceResolver` and hands it in, so the rules
    /// never look at the system themselves.
    struct Devices: Equatable {
        /// Every camera that can be opened now, in the connected order (a connected phone is among them).
        var available: [String]
        /// The camera the Stage films when nothing saved is connected: the Mac's own, else the first.
        var fallback: String?
        /// R39.1: the paired devices that are sending now.
        var liveWifi: Set<String> = []

        init(available: [String], fallback: String?, liveWifi: Set<String> = []) {
            self.available = available
            self.fallback = fallback
            self.liveWifi = liveWifi
        }

        /// R113: the same facts from a list a screen already holds (Home keeps one, paired phones that are away included):
        /// a phone that is away is not among them, the fallback is the Mac's own camera, else the first.
        init(listing sources: [CameraSource], liveWifi: Set<String>) {
            let usable = CameraInUseRules.listable(sources, livePhoneIDs: liveWifi)
            self.init(available: usable.map(\.id), fallback: (usable.first { $0.kind == .builtIn } ?? usable.first)?.id,
                      liveWifi: liveWifi)
        }
    }

    // MARK: Answers

    /// R74.1: the camera the Stage films as the main one: the first connected camera of the switch list, else the fallback.
    /// The ONE answer; Home's rules, Settings > Studio, the Stage and the program all read it.
    func main(_ devices: Devices) -> String? {
        director.cameraUIDs.first { devices.available.contains($0) } ?? devices.fallback
    }

    /// R34.1: the cameras the second camera can be: not the main camera, not a switch camera while switching is on.
    func secondChoices(_ devices: Devices) -> [String] {
        var taken = Set(director.enabled ? director.cameraUIDs : [])
        if let main = main(devices) { taken.insert(main) }
        var seen = Set<String>()
        return devices.available.filter { !taken.contains($0) && seen.insert($0).inserted }
    }

    /// R34.1: the saved second camera as it counts now. None when unset, unplugged, or taken as the main or a switch
    /// camera. R39.1: a phone counts only while it is connected (the choice is kept, so it counts again when it comes
    /// back), and R42.4 never while it is the main camera.
    func effectiveSecond(_ devices: Devices) -> String? {
        guard !second.isEmpty else { return nil }
        if Camera2Rules.isWifiPhone(second) {
            return devices.liveWifi.contains(second) && main(devices) != second ? second : nil
        }
        return secondChoices(devices).contains(second) ? second : nil
    }

    /// R38.2: the two cameras in use.
    func slots(_ devices: Devices) -> CameraSlots { CameraSlots(main: main(devices), second: effectiveSecond(devices)) }

    /// R45.5, R49.1: the mode as saved.
    var mode: CameraMode { CameraModeRules.mode(autoSwitchOn: director.enabled, arrangement: arrangement) }

    /// R49.1: what the camera picture counts as right now (Two with no usable second camera is One).
    func picture(_ devices: Devices) -> CameraPictureRules.Resolved {
        CameraPictureRules.resolve(mode: mode, arrangement: arrangement, secondAvailable: effectiveSecond(devices) != nil)
    }

    /// The cameras a scene build opens, in cut order: while Off, none. With auto-switch on and two or more connected,
    /// all of them; else the main camera alone.
    func stageCameras(_ devices: Devices, cameraRuns: Bool) -> [String] {
        guard cameraRuns else { return [] }
        let connected = director.cameraUIDs.filter { devices.available.contains($0) }
        if director.enabled, connected.count >= 2 { return connected }
        return main(devices).map { [$0] } ?? []
    }

    /// R74.1: the saved settings as the mode rules read them. `cameraRuns` false (Off) leaves the main camera unselected
    /// (R45.8: Off is "nothing selected"); the saved settings themselves are untouched.
    func modeState(_ devices: Devices, cameraRuns: Bool) -> CameraModeRules.State {
        CameraModeRules.State(main: cameraRuns ? main(devices) : nil, second: second,
                              secondInUse: effectiveSecond(devices) ?? "", switchList: director.cameraUIDs, arrangement: arrangement)
    }

    // MARK: Changes

    /// R113: what moving the cards from `now` to `next` (Settings > Devices) changes: the main camera if it moved, the
    /// second only if it moved. A saved second that is not in use now (a phone that is away) is not `now.second`, so a
    /// change of the main camera never forgets it.
    static func changes(from now: CameraSlots, to next: CameraSlots) -> [Change] {
        var out: [Change] = []
        if let main = next.main, main != now.main { out.append(.pickMain(main)) }
        if (next.second ?? "") != (now.second ?? "") { out.append(.pickSecond(next.second ?? "")) }
        return out
    }

    enum Change: Equatable {
        /// A camera chosen as the main one (Settings > Studio's cards). Auto-switch on: it goes first in the list.
        case pickMain(String)
        /// R36.1: a camera chosen as the second ("" is None).
        case pickSecond(String)
        /// A camera ticked into, or out of, the cut order.
        case toggleSwitchCamera(String)
        case setAutoSwitch(Bool)
        case setArrangement(CameraArrangement?)
        /// R45.5: what a mode or a pick on Home or in Settings says.
        case mode(CameraModeRules.Change)
        /// The director's dwell, aim threshold, transition and the camera-off flag. Never the list or auto-switch.
        case tune(CameraDirectorSettings)
        /// R47.4: a paired device was removed: it leaves any slot.
        case wifiRemoved(String)
        /// R57.1, R47.8: a paired device's id changed (the same phone paired again, an older build's id moved).
        case wifiRenamed(from: String, to: String)
        /// The settings file: its camera switch list and tuning (the ids may belong to another Mac).
        case imported(CameraDirectorSettings)

        /// Picks are what the person asked for, so a refused or surprising one is said in a line.
        var isPick: Bool {
            switch self {
            case .pickMain, .pickSecond, .toggleSwitchCamera, .mode: return true
            default: return false
            }
        }
    }

    /// Applies one change; returns the one plain line to say, if any. Idempotent.
    @discardableResult
    mutating func apply(_ change: Change, devices: Devices, nameOf: (String) -> String? = { _ in nil }) -> String? {
        var notice: String?
        switch change {
        case .pickMain(let uid):
            director.cameraUIDs = director.enabled ? [uid] + director.cameraUIDs.filter { $0 != uid } : [uid]
        case .pickSecond(let uid):
            notice = pickSecond(uid, devices: devices, nameOf: nameOf)
        case .toggleSwitchCamera(let uid):
            if director.cameraUIDs.contains(uid) { director.cameraUIDs.removeAll { $0 == uid } } else { director.cameraUIDs.append(uid) }
        case .setAutoSwitch(let on):
            director.enabled = on
        case .setArrangement(let value):
            arrangement = value
        case .mode(let change):
            director.enabled = change.autoSwitchOn
            director.cameraUIDs = change.cameraUIDs
            var firstNotice: String?
            if let first = change.cameraUIDs.first { firstNotice = reconcile(nameOf: nameOf, first: first) }
            notice = firstNotice
            if let second = change.camera2UID { notice = pickSecond(second, devices: devices, nameOf: nameOf) }
            arrangement = change.arrangement
        case .tune(let tuning):
            director.dwellSeconds = tuning.dwellSeconds
            director.awayDegrees = tuning.awayDegrees
            director.transition = tuning.transition
            director.noCamera = tuning.noCamera
        case .wifiRemoved(let uid):
            director.cameraUIDs.removeAll { $0 == uid }
            if second == uid { second = "" }
        case .wifiRenamed(let old, let new):
            director.cameraUIDs = director.cameraUIDs.map { $0 == old ? new : $0 }
            if second == old { second = new }
        case .imported(let file):
            var seen = Set<String>()
            director = file
            director.cameraUIDs = file.cameraUIDs.filter { seen.insert($0).inserted }
        }
        // One device never fills both slots, whatever changed (the switch list's first camera is the main one).
        if let first = director.cameraUIDs.first, first == second {
            let said = reconcile(nameOf: nameOf, first: first)
            if notice == nil { notice = said }
        }
        return notice
    }

    /// R36.1: Camera 1 taking Camera 2's device empties Camera 2, and says so.
    private mutating func reconcile(nameOf: (String) -> String?, first: String) -> String? {
        guard !first.isEmpty, first == second else { return nil }
        second = ""
        return "\(nameOf(first) ?? "That camera") is now your main camera, so it is no longer the second camera. One camera cannot be both."
    }

    /// R36.1: the second camera cannot be the main camera (the pickers do not list it, so this is a guard).
    private mutating func pickSecond(_ uid: String, devices: Devices, nameOf: (String) -> String?) -> String? {
        if !uid.isEmpty, uid == main(devices) {
            return "\(nameOf(uid) ?? "That camera") is already your main camera. Pick another camera as the second."
        }
        second = uid
        return nil
    }

    // MARK: Saved state

    /// The saved value, from the three keys an older build wrote. `oldMeetingCameraID` is R49.1's migration of the
    /// meeting camera that was a scene id.
    static func load(from defaults: UserDefaults, oldMeetingCameraID: String = "") -> CameraSetup {
        let arrangement = CameraPictureRules.migratedArrangement(saved: SavedSettings.cameraArrangement.load(from: defaults),
                                                                 oldMeetingCameraID: oldMeetingCameraID)
        return CameraSetup(director: CameraDirectorSettings.load(defaults), second: SavedSettings.camera2UID.load(from: defaults),
                           arrangement: CameraPictureRules.arrangement(saved: arrangement))
    }

    /// Writes what changed since `old` (all of it when `old` is nil), under the same three keys.
    func save(to defaults: UserDefaults, since old: CameraSetup? = nil) {
        if old?.director != director { director.save(defaults) }
        if old?.second != second { SavedSettings.camera2UID.save(second, to: defaults) }
        if old?.arrangement != arrangement { SavedSettings.cameraArrangement.save(arrangement?.rawValue ?? "", to: defaults) }
    }
}
