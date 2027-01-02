//
//  LabMachineRules.swift
//
//  The Machines grid's decisions, as pure values (docs/specs/lab-machines.md, "The Machines grid" and "Recording"): a card's
//  one-word state and its mono status line, how much each machine streams, sort / group / reorder, selection, and why a
//  machine cannot be recorded now. Foundation only; tested in Lab/Tests/LabMachineRulesTests.swift.
//
import Foundation

/// What the agent does not do yet. Every control that waits for it is faded with this sentence.
enum LabAgentNeeds {
    static let version = "0.1.4"
    static let reason = "Needs agent \(version)"
}

/// What a machine has told about itself (`device.info` and the link), for its card and window.
struct LabMachineFacts: Equatable {
    var model: String?
    var batteryPercent: Int?
    var charging = false
    var wifi: String?
    var locked = false
    var asleep = false
    /// The name of another host that controls this machine now.
    var controlledBy: String?

}

/// A paired machine that is not on the network: asleep (it was here a moment ago and can be woken) or offline.
enum LabAwayRules {
    static let asleepWithin: TimeInterval = 3600
    /// How long a card says "Waking" after a magic packet.
    static let wakeWait: TimeInterval = 60

    /// `turnedOff`: this Mac shut it down, so a packet cannot wake it.
    static func isAsleep(reachable: Bool, canWake: Bool, lastSeen: Double?, now: Double, turnedOff: Bool) -> Bool {
        guard !reachable, canWake, !turnedOff, let lastSeen else { return false }
        return now - lastSeen < asleepWithin
    }
}

// MARK: State

enum LabMachineState: Equatable {
    /// Record was pressed; waiting for the full picture.
    case starting
    case recording(ms: Int)
    case inUse
    case locked
    case asleep
    /// A wake packet was sent and the machine has not been seen yet.
    case waking
    /// Another host holds it.
    case heldByOther(String)
    /// Prepare for test finished without a failure.
    case ready
    case settingUp(String)
    case problem(String)
    /// Linked, but nothing has arrived for `LabLivenessRules.quietAfter`.
    case notResponding(seconds: Int)
    /// The silent link was closed and is being opened again.
    case reconnecting(seconds: Int)
    case connecting
    case updateAvailable
    case offline
    case running
    /// This Mac only (R54): not turned on yet, its programs starting, or a Lab built without them.
    case notStarted
    case turningOn
    case notIncluded

    enum Dot: Equatable { case running, ring, recording, lock, sleep, warning, offline, waiting }

    var word: String {
        switch self {
        case .starting: return "Starting recording\u{2026}"
        case .recording: return "Recording"
        case .inUse: return "In use by you"
        case .locked: return "Locked"
        case .asleep: return "Asleep"
        case .waking: return "Waking"
        case .heldByOther(let who): return "Controlled by \(who)"
        case .ready: return "Ready for test"
        case .settingUp: return "Setting up"
        case .problem: return "Problem"
        case .notResponding: return "Not responding"
        case .reconnecting: return "Reconnecting"
        case .connecting: return "Connecting"
        case .updateAvailable: return "Update available"
        case .offline: return "Offline"
        case .running: return "Running"
        case .notStarted: return "Not started"
        case .turningOn: return "Starting"
        case .notIncluded: return "Not included"
        }
    }

    var dot: Dot {
        switch self {
        case .starting: return .waiting
        case .recording: return .recording
        case .inUse: return .ring
        case .locked: return .lock
        case .asleep: return .sleep
        case .waking: return .waiting
        case .heldByOther: return .lock
        case .settingUp, .problem, .notResponding, .reconnecting: return .warning
        case .offline: return .offline
        case .connecting, .turningOn: return .waiting
        case .notStarted, .notIncluded: return .offline
        case .running, .updateAvailable, .ready: return .running
        }
    }

    /// For sorting by status: what needs the observer first.
    var rank: Int {
        switch self {
        case .starting, .recording: return 0
        case .inUse: return 1
        case .ready: return 2
        case .running: return 3
        case .updateAvailable: return 4
        case .connecting: return 5
        case .problem, .notResponding, .reconnecting: return 6
        case .settingUp: return 7
        case .locked: return 8
        case .heldByOther: return 9
        case .waking: return 10
        case .asleep: return 11
        case .offline: return 12
        case .turningOn: return 5
        case .notStarted, .notIncluded: return 12
        }
    }

    struct Input {
        var reachable = false
        var linked = false
        var recordingMs: Int?
        var starting = false
        /// This Mac has (or is asking for) control. A window that only watches does not count.
        var controlling = false
        var facts = LabMachineFacts()
        var permissionNotice: String?
        var problem: String?
        var updateAvailable = false
        var waking = false
        var silentSeconds: Int?
        var ready = false
        /// This Mac's launcher, nil for any other machine.
        var thisMac: LabThisMacState?
    }

    /// One state per card, first match wins. A recording stays "Recording" through a lost link: the take is still running.
    static func resolve(_ i: Input) -> LabMachineState {
        if i.starting { return .starting }
        if let ms = i.recordingMs { return .recording(ms: ms) }
        switch i.thisMac {
        case .notIncluded: return .notIncluded
        case .off: return .notStarted
        case .starting: return .turningOn
        case .failed(let why): return .problem(why)
        // Up, and the link is on its way.
        case .running where !i.reachable: return .connecting
        case .running, nil: break
        }
        if i.waking, !i.reachable { return .waking }
        if i.facts.asleep { return .asleep }
        if !i.reachable { return .offline }
        if let s = i.silentSeconds { return i.linked ? .notResponding(seconds: s) : .reconnecting(seconds: s) }
        if let who = i.facts.controlledBy, !i.linked { return .heldByOther(who) }
        if let notice = i.permissionNotice { return .settingUp(notice) }
        if let problem = i.problem, !problem.isEmpty { return .problem(problem) }
        if i.facts.locked { return .locked }
        if !i.linked { return .connecting }
        if i.controlling { return .inUse }
        if i.ready { return .ready }
        if i.updateAvailable { return .updateAvailable }
        return .running
    }
}

enum LabMachineText {
    /// The mono line: only what is reported (battery, Wi-Fi, round trip); "last seen" for an offline machine.
    static func statusLine(facts: LabMachineFacts, roundTripMs: Int?, offlineWords: String?, silent: Bool = false) -> String {
        if let offlineWords { return offlineWords }
        // What the device last said is out of date.
        if silent { return "\u{2014}" }
        var parts: [String] = []
        if let b = facts.batteryPercent { parts.append("\(b)%" + (facts.charging ? " \u{26A1}\u{FE0E}" : "")) }
        if let w = facts.wifi { parts.append("Wi-Fi \(w)") }
        if let ms = roundTripMs { parts.append("\(ms) ms") }
        return parts.joined(separator: " \u{00B7} ")
    }

}

// MARK: Streaming

/// How much a machine sends. A grid preview is a small, slow screen with no camera and no sound.
enum LabStreamLevel: Equatable { case preview, full }

enum LabStreamRules {
    /// What a grid preview asks for, from Settings → Preview quality. The protocol takes at most 5 fps and 960 px.
    static var previewFps: Int { LabPreviewQuality.stored().preview.fps }
    static var previewMaxDimension: Int { LabPreviewQuality.stored().preview.maxDimension }
    /// No preview is ever larger than this: a picture this small never goes into a take.
    static let previewCeiling = 960

    struct Input {
        var windowOpen = false
        var recording = false
        var listening = false
        var talking = false
        var gridVisible = false
        /// Its small picture is in the session window's column (CR44).
        var column = false
        /// Gaze is calibrated or being calibrated: it is read from the camera all the while.
        var gaze = false
        /// Stopped for a moment so an update or the set-up window can run (the agent refuses both during a session).
        var suspended = false
        /// A website test is open or opening there: it lives only as long as the session.
        var website = false
    }

    /// nil: nothing streams (the link stays open, so the card still knows the machine's state).
    static func level(_ i: Input) -> LabStreamLevel? {
        if i.recording { return .full }
        if i.suspended { return nil }
        if i.windowOpen || i.listening || i.gaze || i.website { return .full }
        return i.gridVisible || i.talking || i.column ? .preview : nil
    }
}

/// Settings' preview quality, kept in UserDefaults.
enum LabPreviewQuality: String, CaseIterable {
    case auto, sharp, smooth
    static let key = "labDefaultQuality"
    var title: String { rawValue.capitalized }

    struct Preview: Equatable {
        var fps: Int
        var maxDimension: Int
    }

    /// Sharp: a larger picture, fewer frames. Smooth: more frames, a smaller picture.
    var preview: Preview {
        switch self {
        case .auto: return Preview(fps: 3, maxDimension: 640)
        case .sharp: return Preview(fps: 2, maxDimension: 960)
        case .smooth: return Preview(fps: 5, maxDimension: 480)
        }
    }

    static func stored(in defaults: UserDefaults = .standard) -> LabPreviewQuality {
        defaults.string(forKey: key).flatMap(LabPreviewQuality.init(rawValue:)) ?? .auto
    }
}

// MARK: Arranging the grid

enum LabSort: String, Codable, CaseIterable, Identifiable {
    case name, status, lastUsed, manual
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: return "Name"
        case .status: return "Status"
        case .lastUsed: return "Last used"
        case .manual: return "My order"
        }
    }
}

enum LabCardSize: String, Codable, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var letter: String {
        switch self { case .small: return "S"; case .medium: return "M"; case .large: return "L" }
    }
    var minWidth: CGFloat {
        switch self { case .small: return 210; case .medium: return 270; case .large: return 360 }
    }
}

/// Kept on this Mac: the grid's order, room tags, sort, grouping and card size.
struct LabArrangement: Codable, Equatable {
    var order: [String] = []
    var rooms: [String: String] = [:]
    var lastUsed: [String: Double] = [:]
    var sort: LabSort = .name
    var groupByRoom = false
    var size: LabCardSize = .medium

    static let maxRoomLength = 24

    /// Sets or, blank, removes a machine's room tag.
    mutating func setRoom(_ room: String, for id: String) {
        let clean = String(room.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxRoomLength))
        rooms[id] = clean.isEmpty ? nil : clean
    }

    /// A card was dragged onto another: it takes that card's place. `shown` is the order on screen, so the first drag
    /// keeps what was there.
    mutating func move(_ id: String, onto target: String, shown: [String]) {
        guard id != target, let from = shown.firstIndex(of: id), let to = shown.firstIndex(of: target) else { return }
        var next = shown
        next.remove(at: from)
        next.insert(id, at: to)
        order = next
        sort = .manual
    }

    struct Machine: Equatable {
        var id: String
        var name: String
        var rank: Int
    }

    struct Section: Equatable {
        /// nil when the grid is not grouped.
        var title: String?
        var ids: [String]
    }

    static let noRoom = "No room"

    func sorted(_ machines: [Machine]) -> [Machine] {
        func byName(_ a: Machine, _ b: Machine) -> Bool {
            let r = a.name.localizedStandardCompare(b.name)
            return r == .orderedSame ? a.id < b.id : r == .orderedAscending
        }
        switch sort {
        case .name: return machines.sorted(by: byName)
        case .status: return machines.sorted { $0.rank != $1.rank ? $0.rank < $1.rank : byName($0, $1) }
        case .lastUsed:
            return machines.sorted {
                let a = lastUsed[$0.id] ?? 0, b = lastUsed[$1.id] ?? 0
                return a != b ? a > b : byName($0, $1)
            }
        case .manual:
            let place = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
            return machines.sorted {
                let a = place[$0.id] ?? Int.max, b = place[$1.id] ?? Int.max
                return a != b ? a < b : byName($0, $1)
            }
        }
    }

    /// The grid's sections: one unnamed, or one per room tag (by name, untagged last).
    func sections(_ machines: [Machine]) -> [Section] {
        let all = sorted(machines)
        guard groupByRoom else { return [Section(title: nil, ids: all.map(\.id))] }
        let groups = Dictionary(grouping: all) { rooms[$0.id] ?? "" }
        return groups.keys.sorted { a, b in
            a.isEmpty != b.isEmpty ? b.isEmpty : a.localizedStandardCompare(b) == .orderedAscending
        }.map { Section(title: $0.isEmpty ? Self.noRoom : $0, ids: groups[$0]!.map(\.id)) }
    }
}

// MARK: Selecting

enum LabSelectionRules {
    /// ⌘-click toggles one; a plain click leaves only it selected, or nothing when it already was the only one.
    static func click(_ id: String, command: Bool, in selection: Set<String>) -> Set<String> {
        if command { return selection.symmetricDifference([id]) }
        return selection == [id] ? [] : [id]
    }
}

// MARK: Recording

enum LabRecordRules {
    static var tooMany: String { "A recording takes at most \(LabDeviceRules.maxDevicesPerSession) machines. Select up to \(LabDeviceRules.maxDevicesPerSession) and record them." }
    static let alreadyRunning = "A recording is running. A machine joins a recording only at its start: stop it first."

    /// Why these machines cannot be recorded now, nil when they can. `connected` are the ones with a link.
    static func blockReason(names: [String], connected: Int, running: Bool, saving: Bool) -> String? {
        if saving { return "The last recording is being saved." }
        if running { return alreadyRunning }
        if names.isEmpty { return "No machine is connected." }
        if connected == 0 { return names.count == 1 ? "\(names[0]) is not connected." : "None of these machines is connected." }
        if connected > LabDeviceRules.maxDevicesPerSession { return tooMany }
        return nil
    }
}

// MARK: Keyboard

/// Where the arrow keys go. Left and right walk the order on screen; up and down go to the nearest card in the next row.
enum LabGridKeyRules {
    enum Direction { case left, right, up, down }

    /// nil: there is nothing to select. Nothing selected yet: the first card. At an edge it stays.
    static func next(from current: String?, _ direction: Direction, shown: [String], frames: [String: CGRect]) -> String? {
        guard let current, let index = shown.firstIndex(of: current) else { return shown.first }
        switch direction {
        case .left: return shown[max(index - 1, 0)]
        case .right: return shown[min(index + 1, shown.count - 1)]
        case .up, .down:
            // A lazy grid has frames only for the rows it has laid out: past them, step by one row of the order.
            guard let here = frames[current] else { return row(from: index, direction, shown: shown, frames: frames) }
            let beyond = shown.compactMap { id -> (id: String, frame: CGRect)? in
                guard let f = frames[id], direction == .down ? f.minY >= here.maxY : f.maxY <= here.minY else { return nil }
                return (id, f)
            }
            guard let top = direction == .down ? beyond.map(\.frame.minY).min() : beyond.map(\.frame.minY).max() else {
                return row(from: index, direction, shown: shown, frames: frames)
            }
            return beyond.filter { abs($0.frame.minY - top) < 1 }
                .min { abs($0.frame.midX - here.midX) < abs($1.frame.midX - here.midX) }?.id ?? current
        }
    }

    /// One row up or down by position in the order; the columns are the most cards seen side by side.
    private static func row(from index: Int, _ direction: Direction, shown: [String], frames: [String: CGRect]) -> String {
        let columns = Dictionary(grouping: shown.compactMap { frames[$0] }, by: { $0.minY.rounded() }).values.map(\.count).max() ?? 1
        if direction == .up { return shown[index >= columns ? index - columns : index] }
        if index + columns < shown.count { return shown[index + columns] }
        // A short last row: go to its end, unless already in it.
        return index / columns < (shown.count - 1) / columns ? shown[shown.count - 1] : shown[index]
    }
}
