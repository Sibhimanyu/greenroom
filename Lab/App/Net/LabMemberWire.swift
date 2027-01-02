//
//  LabMemberWire.swift
//
//  The control stream of a Mac that is a member of a lab's session (Lab/Agent/PROTOCOL.md 18): it speaks the browser's
//  messages (PROTOCOL-live.md 3) in place of the paired host's. Only what differs is here: `n` and `at` on everything
//  sent, what the laptop says first and live, and what is held while in control. Pure: Foundation only; tested in
//  Lab/Tests/LabMemberWireTests.swift.
//
import Foundation

/// What a lab's session gives one laptop's connection.
struct LabMemberLink: Sendable {
    var session: String
    var permit: @Sendable () -> String
    /// The person asked for control, or let it go: the server decides.
    var control: @Sendable (Bool) -> Void = { _ in }
    var talk: @Sendable (Bool) -> Void = { _ in }
}

/// What only a member is told.
enum LabMemberSays: Equatable {
    case ready(caps: [String], commands: [String])
    case state(camera: String?, mic: String?, screen: String?)
    case bye(String)
    case denied(of: String, reason: String)
    case heatState(blocked: Bool)
    case heatPoint(t: Double, x: Double, y: Double)
    case heatClick(t: Double, x: Double, y: Double)
    /// The pointer since this tester began: `[cell, count]`, `cell = row * columns + column`.
    case heatSum(t: Double, columns: Int, rows: Int, pointer: [[Int]])
    /// `[x, y, t]`.
    case heatClicks(t: Double, clicks: [[Double]])
    case heatReset
    case alive

    static func parse(_ text: String) -> LabMemberSays? {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], let type = o["type"] as? String else { return nil }
        func num(_ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
        func str(_ k: String) -> String? { o[k] as? String }
        switch type {
        case "ready": return .ready(caps: o["caps"] as? [String] ?? [], commands: o["commands"] as? [String] ?? [])
        case "state": return .state(camera: str("camera"), mic: str("mic"), screen: str("screen"))
        case "bye": return .bye(str("reason") ?? "")
        case "denied": return .denied(of: str("of") ?? "", reason: str("reason") ?? "")
        case "heat.state": return .heatState(blocked: str("input") == "blocked")
        case "heat.point", "heat.click":
            guard let t = num("t"), let x = num("x"), let y = num("y") else { return nil }
            return type == "heat.point" ? .heatPoint(t: t, x: x, y: y) : .heatClick(t: t, x: x, y: y)
        case "heat.sum":
            let grid = (o["grid"] as? [Int]) ?? []
            guard let t = num("t"), grid.count == 2, grid[0] > 0, grid[1] > 0 else { return nil }
            return .heatSum(t: t, columns: grid[0], rows: grid[1], pointer: (o["pointer"] as? [[Int]]) ?? [])
        case "heat.sum.clicks":
            guard let t = num("t") else { return nil }
            return .heatClicks(t: t, clicks: ((o["clicks"] as? [[NSNumber]]) ?? []).map { $0.map(\.doubleValue) })
        case "heat.reset": return .heatReset
        case "alive": return .alive
        default: return nil
        }
    }
}

enum LabMemberRules {
    /// What the laptop offers, as the capabilities the screens already read.
    static func capabilities(caps: [String], commands: [String]) -> [String] {
        var names = commands
        // A member always has the Mac's sound as a stream; drawing and identify are always there.
        names.append("system_audio")
        if caps.contains("point") { names.append("pointer") }
        if caps.contains("ask") { names.append("permissions.ask") }
        if caps.contains("calibrate") { names.append("calibrate") }
        // It can leave the microphone out of a recording.
        if caps.contains("microphone") { names.append("microphone") }
        return names
    }

    /// Asks for the laptop's clicks and pointer (the heatmap).
    static let heatOn = #"{"type":"heat","on":true}"#

    /// The laptop shows the dots itself and notes them in the recording; nothing comes back to a member.
    static let calibrate = #"{"type":"calibrate"}"#

    /// A member asks with its own message, never with `command`, which the laptop refuses a member for this.
    static func permissionAsk(_ permission: String) -> String { #"{"type":"permission.ask","permission":"\#(permission)"}"# }

    /// `n` counts up by one on the connection, `at` is this Mac's own milliseconds.
    static func stamp(_ text: String, n: Int, atMs: Int) -> String {
        guard var o = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return text }
        o["n"] = n
        o["at"] = atMs
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(text.utf8)
        return String(decoding: d, as: UTF8.self)
    }

    /// Each heat cell as one point in its middle per sample, at most `limit` in all.
    static func pointer(_ sum: [[Int]], columns: Int, rows: Int, limit: Int = 3000) -> [(x: Double, y: Double)] {
        let cells = sum.filter { $0.count == 2 && $0[0] >= 0 && $0[0] < columns * rows && $0[1] > 0 }
        let total = cells.reduce(0) { $0 + $1[1] }
        guard total > 0 else { return [] }
        let share = min(1, Double(limit) / Double(total))
        return cells.flatMap { cell -> [(x: Double, y: Double)] in
            let p = (x: (Double(cell[0] % columns) + 0.5) / Double(columns), y: (Double(cell[0] / columns) + 0.5) / Double(rows))
            return Array(repeating: p, count: max(1, Int((Double(cell[1]) * share).rounded())))
        }
    }
}

/// The keys and buttons held down in control: said again every 250 ms, or the laptop lets go.
struct LabHeld: Equatable {
    private(set) var keys: Set<String> = []
    private(set) var buttons: Set<String> = []

    var isEmpty: Bool { keys.isEmpty && buttons.isEmpty }

    mutating func key(_ name: String, down: Bool) { if down { keys.insert(name) } else { keys.remove(name) } }
    mutating func button(_ name: String, down: Bool) { if down { buttons.insert(name) } else { buttons.remove(name) } }
    mutating func clear() { keys = []; buttons = [] }

    var message: String {
        let o: [String: Any] = ["type": "control.hold", "keys": keys.sorted(), "buttons": buttons.sorted()]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    static let releaseAll = #"{"type":"control.release_all"}"#
    static let every: TimeInterval = 0.25
}
