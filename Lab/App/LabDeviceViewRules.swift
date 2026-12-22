//
//  LabDeviceViewRules.swift
//
//  The words of the Devices page and the New Session sheet (docs/specs/lab-ux.md, "Devices", "New Session"): a tile's status
//  chip and when the device was last seen, the sidebar badge, rename, tester labels and the default session name.
//  Pure: Foundation only; tested in Lab/Tests/LabDeviceViewRulesTests.swift.
//
import Foundation

enum LabDeviceViewRules {
    /// "last seen 2 h ago", "last seen 5 min ago", "last seen yesterday", "last seen 3 days ago", or "never seen" with no record.
    static func lastSeenWords(lastSeen: Double?, now: Double) -> String {
        guard let lastSeen else { return "never seen" }
        let seconds = max(0, Int(now - lastSeen))
        switch seconds {
        case ..<60: return "last seen just now"
        case ..<3600: return "last seen \(seconds / 60) min ago"
        case ..<(24 * 3600): return "last seen \(seconds / 3600) h ago"
        case ..<(48 * 3600): return "last seen yesterday"
        default: return "last seen \(seconds / (24 * 3600)) days ago"
        }
    }

    struct Chip: Equatable {
        enum Dot: Equatable { case connected, ready, hollow }
        var dot: Dot
        var title: String
        /// "last seen 2 h ago" for a device that is not connected.
        var detail: String?
    }

    static func chip(link: WifiLink, lastSeen: Double?, now: Double) -> Chip {
        switch link {
        case .connected: return Chip(dot: .connected, title: link.title, detail: nil)
        case .ready: return Chip(dot: .ready, title: link.title, detail: nil)
        case .notConnected: return Chip(dot: .hollow, title: link.title, detail: lastSeenWords(lastSeen: lastSeen, now: now))
        }
    }

    /// What VoiceOver says for a tile: "Ana's MacBook, Connected" or "Lab-07, Not connected, last seen 2 h ago".
    static func spoken(name: String, chip: Chip) -> String {
        ([name, chip.title] + (chip.detail.map { [$0] } ?? [])).joined(separator: ", ")
    }

    /// The badge on Devices in the sidebar: how many devices are nearby and not paired. nil for none.
    static func nearbyBadge(count: Int) -> Int? { count > 0 ? count : nil }

    // MARK: Rename

    static let maxNameLength = 40

    /// Why Rename cannot be confirmed with `name`, nil when it can.
    static func renameBlockReason(_ name: String, others: [String]) -> String? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return "Type a name for the device." }
        if clean.count > maxNameLength { return "Use \(maxNameLength) letters or fewer." }
        if others.contains(where: { $0.localizedCaseInsensitiveCompare(clean) == .orderedSame }) { return "Another device already has that name." }
        return nil
    }

    // MARK: Session setup

    /// "Tester 1" by default.
    static func defaultTesterLabel(index: Int) -> String { "Tester \(index + 1)" }

    /// The label a typed field means: blank falls back to "Tester N" (N is the tile's position).
    static func testerLabel(typed: String?, index: Int) -> String {
        let clean = (typed ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? defaultTesterLabel(index: index) : String(clean.prefix(24))
    }

    /// "Session, 22 Dec, 10:30".
    static func defaultSessionName(now: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM, HH:mm"
        return "Session, " + f.string(from: now)
    }

    /// Why a device's tile cannot be picked for the session, nil when it can (`LabDeviceRules.selectBlockReason`'s words).
    static func pickReason(id: String, selected: [String]) -> String? { LabDeviceRules.selectBlockReason(id: id, selected: selected) }
}

/// The task list in the New Session sheet: reordering by ⌘↑ / ⌘↓ and by dragging.
enum LabTaskListRules {
    /// `items` with the one at `index` moved by `delta` places (clamped); nil when it cannot move that way.
    static func moved<T>(_ items: [T], index: Int, by delta: Int) -> [T]? {
        guard items.indices.contains(index) else { return nil }
        let target = index + delta
        guard items.indices.contains(target), target != index else { return nil }
        var out = items
        out.swapAt(index, target)
        return out
    }

    /// `items` with the one at `from` dropped at `to` (the drag): the others keep their order.
    static func moved<T>(_ items: [T], from: Int, to: Int) -> [T] {
        guard items.indices.contains(from), items.indices.contains(to), from != to else { return items }
        var out = items
        out.insert(out.remove(at: from), at: to)
        return out
    }

    static func moveBlockReason(count: Int, index: Int, delta: Int) -> String? {
        if !(0..<count).contains(index) { return "Click a task first." }
        if delta < 0, index == 0 { return "This is already the first task." }
        if delta > 0, index == count - 1 { return "This is already the last task." }
        return nil
    }
}
