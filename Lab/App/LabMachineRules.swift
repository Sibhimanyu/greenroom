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

/// What a machine could tell about itself. The shipped agents report none of these; the hooks are here so the cards and the
/// machine window show them the day one does.
struct LabMachineFacts: Equatable {
    var model: String?
    var batteryPercent: Int?
    var wifi: String?
    var locked = false
    var asleep = false
    /// The name of another host that controls this machine now.
    var controlledBy: String?
}

// MARK: State

enum LabMachineState: Equatable {
    case recording(ms: Int)
    case inUse
    case locked
    case asleep
    case settingUp(String)
    case problem(String)
    case connecting
    case updateAvailable
    case offline
    case running

    enum Dot: Equatable { case running, ring, recording, lock, sleep, warning, offline, waiting }

    var word: String {
        switch self {
        case .recording: return "Recording"
        case .inUse: return "In use by you"
        case .locked: return "Locked"
        case .asleep: return "Asleep"
        case .settingUp: return "Setting up"
        case .problem: return "Problem"
        case .connecting: return "Connecting"
        case .updateAvailable: return "Update available"
        case .offline: return "Offline"
        case .running: return "Running"
        }
    }

    var dot: Dot {
        switch self {
        case .recording: return .recording
        case .inUse: return .ring
        case .locked: return .lock
        case .asleep: return .sleep
        case .settingUp, .problem: return .warning
        case .offline: return .offline
        case .connecting: return .waiting
        case .running, .updateAvailable: return .running
        }
    }

    /// For sorting by status: what needs the observer first.
    var rank: Int {
        switch self {
        case .recording: return 0
        case .inUse: return 1
        case .running: return 2
        case .updateAvailable: return 3
        case .connecting: return 4
        case .problem: return 5
        case .settingUp: return 6
        case .locked: return 7
        case .asleep: return 8
        case .offline: return 9
        }
    }

    struct Input {
        var reachable = false
        var linked = false
        var recordingMs: Int?
        /// This Mac has (or is asking for) control. A window that only watches does not count.
        var controlling = false
        var facts = LabMachineFacts()
        var permissionNotice: String?
        var problem: String?
        var updateAvailable = false
    }

    /// One state per card, first match wins. A recording stays "Recording" through a lost link: the take is still running.
    static func resolve(_ i: Input) -> LabMachineState {
        if let ms = i.recordingMs { return .recording(ms: ms) }
        if i.facts.asleep { return .asleep }
        if !i.reachable { return .offline }
        if let notice = i.permissionNotice { return .settingUp(notice) }
        if let problem = i.problem, !problem.isEmpty { return .problem(problem) }
        if i.facts.locked { return .locked }
        if !i.linked { return .connecting }
        if i.controlling { return .inUse }
        if i.updateAvailable { return .updateAvailable }
        return .running
    }
}

enum LabMachineText {
    /// The mono line: only what is reported (battery, Wi-Fi, round trip); "last seen" for an offline machine.
    static func statusLine(facts: LabMachineFacts, roundTripMs: Int?, offlineWords: String?) -> String {
        if let offlineWords { return offlineWords }
        var parts: [String] = []
        if let b = facts.batteryPercent { parts.append("\(b)%") }
        if let w = facts.wifi { parts.append("Wi-Fi \(w)") }
        if let ms = roundTripMs { parts.append("\(ms) ms") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// The line under the name: model or system, room, and a waiting update when the state word says something else.
    static func modelLine(model: String?, system: String, room: String?) -> String {
        [model ?? (system.isEmpty ? nil : system), room].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }
}

// MARK: Streaming

/// How much a machine sends. A grid preview is a small, slow screen with no camera and no sound.
enum LabStreamLevel: Equatable { case preview, full }

enum LabStreamRules {
    static let previewFps = 3
    static let previewMaxDimension = 640

    struct Input {
        var windowOpen = false
        var recording = false
        var listening = false
        var talking = false
        var gridVisible = false
        /// Stopped for a moment so an update or the set-up window can run (the agent refuses both during a session).
        var suspended = false
    }

    /// nil: nothing streams (the link stays open, so the card still knows the machine's state).
    static func level(_ i: Input) -> LabStreamLevel? {
        if i.recording { return .full }
        if i.suspended { return nil }
        if i.windowOpen || i.listening { return .full }
        return i.gridVisible || i.talking ? .preview : nil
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
