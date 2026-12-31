//
//  RoomSessionRules.swift
//  Greenroom Rooms
//
//  The decisions behind a room opened with nobody else (plans/rooms/PLAN.md, "How the code changes"), and the
//  settings a room changes, held so they can be put back. Foundation only; compiled by the tests.
//
import Foundation

enum RoomSessionRules {
    /// What a take records of the others. Rooms has no switch for either, so in a room a guest is always heard and
    /// has their own file, whatever the saved values say (they are left as they are).
    static func takeSounds(roomIsOpen: Bool, includeMeetingAudio: Bool, saveEachVoice: Bool)
        -> (meetingAudio: Bool, eachVoice: Bool) {
        (roomIsOpen || includeMeetingAudio, roomIsOpen || saveEachVoice)
    }


    /// Entering Stage makes the presenter's room, starts the questions service and turns the share into the
    /// presenter's laptop. A room with nobody else does none of it: nothing reaches the network, and Share is
    /// this Mac's screen.
    static func entersStageServices(roomIsOpen: Bool) -> Bool { !roomIsOpen }

    /// A Stage session makes its folder and opens questions as it comes up; a room waits for Record.
    static func opensSessionWhenUp(stage: Bool, roomIsOpen: Bool) -> Bool { stage && !roomIsOpen }

    /// A room with nothing rolling has nothing to lose: Quit just quits (a file still being written is waited
    /// for, as ever). Everything else asks as it did.
    static func quitIsAsked(live: Bool, roomIsOpen: Bool, rolling: Bool, remoteHere: Bool = false) -> Bool {
        live && (!roomIsOpen || rolling || remoteHere)
    }

    /// With the rooms interface on, a start from the menu bar, the island, a shortcut or a notice would make a
    /// session the rooms screen cannot show: it shows Rooms instead.
    static func sendsStartToRooms(roomsInterface: Bool) -> Bool { roomsInterface }

    enum WindowClose: Equatable {
        /// The room closes with the window, so the camera goes off.
        case closeRoom
        /// Someone is in the call: Close room, or keep going in the background.
        case ask
        /// A take is rolling, about to roll or counting down (the menu bar shows it), or no room is open.
        case carryOn
    }

    /// Somebody could still be in the meeting this room holds: a call is up or being made, or the room's own
    /// link lets people in. Closing the room, or quitting, ends it.
    static func meetingIsOpen(isCall: Bool, beingAdded: Bool, directLink: Bool) -> Bool {
        isCall || beingAdded || directLink
    }

    /// Every way out of a room asks only when there is something to lose: a take, somebody to put out, or a
    /// meeting and its link.
    static func asksBeforeClosing(recording: Bool, saving: Bool, anyoneHere: Bool, meeting: Bool = false) -> Bool {
        recording || saving || anyoneHere || meeting
    }

    static func closingWindow(roomIsOpen: Bool, recording: Bool, countdown: Bool, takeStarting: Bool,
                              remoteHere: Bool = false) -> WindowClose {
        guard roomIsOpen else { return .carryOn }
        if remoteHere { return .ask }
        return recording || countdown || takeStarting ? .carryOn : .closeRoom
    }

    /// A session is refused deletion only while it is being written or sent. Another session that holds it
    /// (not a room's) is always a refusal.
    static func mayDeleteSession(held: Bool, roomIsOpen: Bool, busy: Bool, uploading: Bool) -> Bool {
        if uploading { return false }
        return !held || (roomIsOpen && !busy)
    }

    /// Guests get the picture with a card on it: as their video while nothing is shared, else on the share.
    /// The room\u{2019}s picture holds both cameras, so with the second kept from the call it is not what they get.
    static func sendsSceneToGuests(roomIsOpen: Bool, roomIsCall: Bool, cardUp: Bool, sharesNothing: Bool,
                                   keepsSecondOut: Bool = false) -> Bool {
        roomIsOpen && roomIsCall && cardUp && sharesNothing && !keepsSecondOut
    }

    /// A room's meeting is its own for good, so it is ended for everyone only from inside it. Out of it (the call
    /// dropped, or is reconnecting) this Mac only lets go. The everyday app ends as it did.
    /// `notOurs`: a personal meeting this Mac did not start is only ever left, the room open or not.
    static func endsCallOnLeaving(roomIsOpen: Bool, inTheCall: Bool, notOurs: Bool = false) -> Bool {
        !notOurs && (!roomIsOpen || inTheCall)
    }

    /// The Countdown switch: off keeps the length it had, on brings it back.
    static func countdownToggled(seconds: Int, remembered: Int?) -> (seconds: Int, remembered: Int?) {
        if seconds > 0 { return (0, seconds) }
        return (remembered.map { max($0, 1) } ?? 3, remembered)
    }

    /// Camera Off in a room closes the camera. With nothing else on the picture the engine would go on drawing
    /// it, into the recording too.
    static func keepsCameraOpen(roomIsOpen: Bool, cameraRuns: Bool) -> Bool { !roomIsOpen || cameraRuns }

    /// The presenter page's server. With the rooms interface on, a Stage mode alone never starts it: only the
    /// old interface's Stage, or services already up.
    static func stageWantsDeviceServer(stageMode: Bool, roomsInterface: Bool, stageServicesUp: Bool) -> Bool {
        (stageMode && !roomsInterface) || stageServicesUp
    }
}

/// Work the app waits for only so long (a room's closing on a dead network). The work is not cancelled: it goes on,
/// and is told to stop by whoever gave up on it.
@MainActor
enum RoomDeadline {
    /// True when the work finished in time.
    static func finish(within seconds: Double, _ work: @escaping @MainActor () async -> Void) async -> Bool {
        await withCheckedContinuation { (waiting: CheckedContinuation<Bool, Never>) in
            var answered = false
            let answer: @MainActor (Bool) -> Void = { inTime in
                guard !answered else { return }
                answered = true
                waiting.resume(returning: inTime)
            }
            Task { @MainActor in await work(); answer(true) }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                answer(false)
            }
        }
    }
}

/// Adding guests to a room that is already open. Nothing touches the room, its picture or its take until the call is
/// up: a failure at any point leaves the call and the room is as it was.
@MainActor
protocol RoomAttachHost: AnyObject {
    /// The room is still open and alone, and nothing is closing it.
    var attachStillWanted: Bool { get }
    func createCallMeeting() async throws
    /// The picture into the call, and the meeting hosted.
    func joinCallMeeting() async throws
    var callMeetingIsUp: Bool { get }
    /// A countdown, a take starting or a file closing is let finish first.
    var takeIsBetweenStates: Bool { get }
    func pauseForTake() async
    /// The room is a call from here on. Cannot fail.
    func becomeCall()
    /// Undoes whatever `createCallMeeting` and `joinCallMeeting` did. Safe after either failed.
    func leaveCallMeeting()
}

@MainActor
enum RoomAttach {
    enum Outcome: Equatable {
        case attached
        case failed(String)
        /// The room was closed meanwhile.
        case abandoned
    }

    struct CallLost: LocalizedError {
        var errorDescription: String? { "The call did not come up." }
    }

    static func run(_ host: RoomAttachHost) async -> Outcome {
        guard host.attachStillWanted else { return .abandoned }
        do {
            try await host.createCallMeeting()
            guard host.attachStillWanted else { return undo(host, .abandoned) }
            try await host.joinCallMeeting()
            while host.takeIsBetweenStates, host.attachStillWanted { await host.pauseForTake() }
            guard host.attachStillWanted else { return undo(host, .abandoned) }
            guard host.callMeetingIsUp else { throw CallLost() }
        } catch {
            return undo(host, host.attachStillWanted ? .failed(error.localizedDescription) : .abandoned)
        }
        host.becomeCall()
        return .attached
    }

    private static func undo(_ host: RoomAttachHost, _ outcome: Outcome) -> Outcome {
        host.leaveCallMeeting()
        return outcome
    }
}

/// While a room is open, nothing that names the service behind the call is shown: no toast, notification or
/// island. The log keeps the words.
enum RoomQuiet {
    /// Set with the coordinator's `roomIsOpen`.
    static var roomIsOpen = false

    static func names(_ words: String?) -> Bool { words?.range(of: "zoom", options: .caseInsensitive) != nil }

    static func drops(_ title: String, _ body: String?) -> Bool { roomIsOpen && (names(title) || names(body)) }

    /// The open room, or its bar over other apps, is on screen: it says its own news, so neither a macOS
    /// notification nor the island says it too. One answer for every notice.
    @MainActor static var onScreen: () -> Bool = { false }

    /// `barCards`: the room is folded into the bar, which shows cards (not the small G) or does not. Nil: no bar,
    /// and the room's window is looked at or not.
    static func seen(open: Bool, barCards: Bool?, windowLooked: @autoclosure () -> Bool) -> Bool {
        open && (barCards ?? windowLooked())
    }

    /// What the room itself already says on screen.
    static func saysItself(_ title: String) -> Bool {
        ["recording", "microphone", "disk space"].contains { title.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// A notification as a room sends it: nil for none. No shortcut that does nothing there, no Workspaces, no
    /// meeting. With no room open it is left as it is.
    static func notification(_ title: String, _ body: String, front: Bool) -> (title: String, body: String)? {
        guard roomIsOpen else { return (title, body) }
        if names(title) || names(body) || (front && saysItself(title)) { return nil }
        switch title {
        case "Recording started": return (title, "Greenroom is recording.")
        case "Shared window is blank": return (title, "Bring it to this screen, or choose another from Share.")
        case "Screen sharing is blank":
            return (title, "Choose the screen again from Share, and check Screen Recording in System Settings.")
        case "Low disk space for recording": return (title, body.replacingOccurrences(of: "meeting", with: "recording"))
        case "Recording less of the meeting", "Recording without the meeting\u{2019}s audio":
            return ("Recording without participants\u{2019} sound", "Open Greenroom to see what is wrong.")
        default:
            return body.contains("Workspaces") || body.contains("\u{2318}")
                ? (title, "Open Greenroom to see what is wrong.") : (title, body)
        }
    }
}

/// The settings opening a room changes. Their saved values are held in one defaults entry from before the
/// first change until they are put back: when the room closes, after a failed start, or at the next launch if
/// the app ended with a room open.
enum RoomSettingsSnapshot {
    static let holdKey = "rooms.settingsToRestore"

    /// The defaults keys a room may write. Share and camera state are changed only for the session, and are
    /// held as a second guard.
    static let keys = ["meetingMode", "className", "micDeviceUID", "speakerDeviceUID", "stageLayoutState", "cameraDirectorSettings",
                       "camera2UID", "cameraArrangement", "meetingSetup.cameraState", "shareTarget", "roomScreenPlace",
                       "extraMicUIDs", "recordingCountdownSeconds", "cameraBackground", "cameraBackgroundImage",
                       "camera.mirrorSelfView", "screenCaptureDisplayUUID"]

    static func isHolding(in defaults: UserDefaults) -> Bool { defaults.dictionary(forKey: holdKey) != nil }

    /// Holds the values as they are now. Already holding means an earlier room never put them back: those are
    /// the person's own, so they are kept.
    static func hold(in defaults: UserDefaults) {
        guard !isHolding(in: defaults) else { return }
        var held: [String: Any] = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) { held[key] = value }
        }
        defaults.set(["values": held, "set": [String: Any](), "none": [String]()], forKey: holdKey)
    }

    /// Called right after the room changes a setting: what it is now is what the room made it.
    static func mark(_ changed: [String], in defaults: UserDefaults) {
        guard var entry = defaults.dictionary(forKey: holdKey) else { return }
        var set = entry["set"] as? [String: Any] ?? [:]
        var none = Set(entry["none"] as? [String] ?? [])
        for key in changed where keys.contains(key) {
            if let value = defaults.object(forKey: key) { set[key] = value; none.remove(key) }
            else { set[key] = nil; none.insert(key) }
        }
        entry["set"] = set
        entry["none"] = none.sorted()
        defaults.set(entry, forKey: holdKey)
    }

    /// What goes back: each value the room changed and that is still as the room left it. Anything else is the
    /// person's own (changed in Settings while the room was open) and stays. A nil value takes the key away.
    static func due(in defaults: UserDefaults) -> [(key: String, value: Any?)] {
        guard let entry = defaults.dictionary(forKey: holdKey) else { return [] }
        let held = entry["values"] as? [String: Any] ?? [:]
        let set = entry["set"] as? [String: Any] ?? [:]
        let none = Set(entry["none"] as? [String] ?? [])
        return keys.compactMap { key in
            let now = defaults.object(forKey: key)
            if none.contains(key) { return now == nil ? (key, held[key]) : nil }
            guard let made = set[key], let now, same(now, made) else { return nil }
            return (key, held[key])
        }
    }

    /// A saved value written again may order its keys differently: compared as what it says.
    private static func same(_ a: Any, _ b: Any) -> Bool {
        if let a = a as? Data, let b = b as? Data,
           let x = try? JSONSerialization.jsonObject(with: a, options: .fragmentsAllowed) as? NSObject,
           let y = try? JSONSerialization.jsonObject(with: b, options: .fragmentsAllowed) as? NSObject {
            return x.isEqual(y)
        }
        return (a as? NSObject)?.isEqual(b) ?? false
    }

    static func write(_ values: [(key: String, value: Any?)], to defaults: UserDefaults) {
        for (key, value) in values {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }

    static func release(in defaults: UserDefaults) { defaults.removeObject(forKey: holdKey) }

    /// At launch: nothing is running, so writing the defaults is all it takes. Does nothing without a hold.
    static func restoreAtLaunch(_ defaults: UserDefaults) {
        guard isHolding(in: defaults) else { return }
        write(due(in: defaults), to: defaults)
        release(in: defaults)
    }
}
