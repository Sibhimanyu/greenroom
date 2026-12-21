//
//  LabNetRules.swift
//
//  The decisions of the real agent connection, as pure values (docs/specs/lab.md R34 to R40): fingerprints, the words
//  for what an agent reports, how strokes become `mark.*` messages, when to reconnect, which interface is the lab's,
//  what a Bonjour record may say, and how the mouse over a tile becomes 0..1 device input. Foundation, CoreGraphics and
//  CryptoKit only; tested in Lab/Tests/LabNetRulesTests.swift.
//
import CoreGraphics
import CryptoKit
import Foundation

// MARK: Fingerprints

enum LabFingerprint {
    /// SHA-256 of the DER certificate, lowercase hex, 64 characters, no colons (PROTOCOL.md section 2).
    static func sha256Hex(der: Data) -> String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    static func isValid(_ s: String) -> Bool {
        s.count == 64 && s.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    /// Equal ignoring case, compared without stopping at the first difference.
    static func equal(_ a: String, _ b: String) -> Bool {
        let x = Array(a.lowercased().utf8), y = Array(b.lowercased().utf8)
        var diff = x.count ^ y.count
        for i in 0..<max(x.count, y.count) { diff |= Int((i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0)) }
        return diff == 0
    }
}

// MARK: Words

enum LabAgentWords {
    /// A plain sentence for an `error` the agent sent. `name` is the device's name.
    static func error(code: String, message: String, name: String) -> String {
        switch code {
        case "not_paired", "unpaired": return "\(name) no longer trusts this Mac. Remove it here and pair it again."
        case "busy": return "Another control room is connected to \(name)."
        case "replaced": return "Another window of Greenroom Lab took over \(name)."
        case "silent": return "The link to \(name) went quiet and was closed."
        case "version": return "\(name) runs a different version of the lab protocol. Update Greenroom Lab or the agent."
        case "wired_link_missing": return wiredDown(name: name)
        case "helper_unavailable": return "\(name) has no one logged in, or its session helper is not running."
        case "session_active": return "\(name) is already running another session."
        case "no_session": return "\(name) has no session running."
        case "bad_profile": return "\(name) refused that network profile: \(message)"
        case "shaping_unavailable": return "\(name) has no Wi-Fi interface set up for network profiles."
        case "shaping_failed": return "\(name) could not change its network: \(message)"
        case "invalid", "bad_message", "unknown_type": return "\(name) did not understand a message: \(message)"
        default: return message.isEmpty ? "\(name) reported a problem (\(code))." : "\(name): \(message)"
        }
    }

    /// R25: a session on a device whose wired link is down would measure the wrong network.
    static func wiredDown(name: String) -> String {
        "\(name) has no wired lab connection, so no session starts on it: its results would not be valid. Plug in its Ethernet cable."
    }

    /// A capture source the agent lost (`device.lost`), for the tile.
    static func sourceLost(device: String, reason: String, name: String) -> String {
        switch (device, reason) {
        case ("screen", "denied"): return "Screen Recording is off for the Greenroom Lab helper on \(name). Allow it in System Settings, Privacy & Security."
        case ("camera", "denied"): return "Camera access is off for the Greenroom Lab helper on \(name)."
        case ("mic", "denied"): return "Microphone access is off for the Greenroom Lab helper on \(name)."
        case ("input", "denied"): return "Input Monitoring is off on \(name): the tester's clicks and keys are not recorded."
        case ("helper", _): return "The session helper on \(name) is not running. Is anyone logged in?"
        case (let d, "unavailable"): return "\(name) has no \(d) to capture."
        case (let d, let r): return "\(name): \(d) \(r.isEmpty ? "stopped" : r)."
        }
    }

    /// Take control refused (`control.denied`).
    static func controlDenied(reason: String, name: String) -> String {
        reason == "accessibility_not_granted"
            ? "Accessibility is off for the Greenroom Lab helper on \(name), so it cannot be controlled. Allow it in System Settings, Privacy & Security."
            : "\(name) did not allow take control (\(reason))."
    }

    /// What a failed connection means, as far as the host can tell.
    static func refused(name: String) -> String {
        "\(name) refused the connection. It may have been unpaired there: remove it here and pair it again."
    }
}

// MARK: Pair results

enum LabPairFailure: Error, Equatable {
    /// The agent refused: `wrong_code`, `window_closed`, `expired`, `busy`, `protocol`.
    case refused(reason: String, triesLeft: Int)
    case unreachable
    /// The agent answered with a certificate it did not claim, or a confirmation that did not verify (a man in the middle).
    case notTrusted
    case timedOut
    case dropped
    case internalError(String)
}

// MARK: Marks

/// Turns the tile's strokes into `mark.*` messages (PROTOCOL.md section 6.5), keeping the ids. The control room works with
/// whole sets of strokes (`LabMarkRules.State`); the device wants begin / points / end / erase / clear, so this holds what
/// the device has and sends the difference.
struct LabMarkWire {
    static let chunk = 1000
    private var committed: [(id: String, record: LabMarkRecord)] = []
    private var live: (id: String, sent: Int, tool: String)?
    private var counter = 0
    /// What the last `messages` call was shown, so a resync can replay it.
    private(set) var current = LabMarkRules.State()

    private mutating func newID() -> String { counter += 1; return "m\(counter)" }

    static func points(_ raw: [[Double]]) -> [UnitPoint] {
        raw.compactMap { p in p.count >= 2 && p[0].isFinite && p[1].isFinite ? UnitPoint(x: min(max(p[0], 0), 1), y: min(max(p[1], 0), 1)) : nil }
    }

    static func tool(_ name: String) -> HostTool { HostTool(rawValue: name) ?? .pen }

    private static func begin(id: String, _ r: LabMarkRecord, from start: Int = 0, upTo end: Int? = nil) -> [HostMessage] {
        let all = points(r.points)
        let stop = min(end ?? all.count, all.count)
        let slice = start < stop ? Array(all[start..<stop]) : []
        var out: [HostMessage] = [.markBegin(id: id, tool: tool(r.tool), color: r.color, points: Array(slice.prefix(chunk)))]
        var rest = Array(slice.dropFirst(chunk))
        while !rest.isEmpty { out.append(.markPoints(id: id, points: Array(rest.prefix(chunk)))); rest = Array(rest.dropFirst(chunk)) }
        return out
    }

    private static func more(id: String, _ r: LabMarkRecord, from start: Int) -> [HostMessage] {
        var rest = Array(points(r.points).dropFirst(start))
        var out: [HostMessage] = []
        while !rest.isEmpty { out.append(.markPoints(id: id, points: Array(rest.prefix(chunk)))); rest = Array(rest.dropFirst(chunk)) }
        return out
    }

    /// The messages that take the device from what it was last shown to `new`.
    mutating func messages(to new: LabMarkRules.State) -> [HostMessage] {
        var out: [HostMessage] = []
        // 1. The stroke being drawn. The eraser works on the finished strokes (the set below), so it is never streamed.
        if let p = new.inProgress, p.tool != "eraser" {
            if let l = live {
                let added = LabMarkWire.more(id: l.id, p, from: l.sent)
                out += added
                live = (l.id, LabMarkWire.points(p.points).count, l.tool)
            } else {
                let id = newID()
                out += LabMarkWire.begin(id: id, p)
                live = (id, LabMarkWire.points(p.points).count, p.tool)
            }
        }
        if new.inProgress == nil || new.inProgress?.tool == "eraser", let l = live {
            // The stroke ended. If it became a finished mark, the device keeps it under the same id.
            if new.marks.count == committed.count + 1, let last = new.marks.last, last.tool == l.tool {
                out += LabMarkWire.more(id: l.id, last, from: l.sent)
                out.append(.markEnd(id: l.id))
                committed.append((l.id, last))
            } else {
                out.append(.markEnd(id: l.id))
                if l.tool != "pointer" { out.append(.markErase(id: l.id)) }
            }
            live = nil
        }
        // 2. The set of finished strokes: erase what is gone, add what is new (a moved or resized stroke is both).
        var unmatched = committed
        var fresh: [LabMarkRecord] = []
        for record in new.marks {
            if let i = unmatched.firstIndex(where: { $0.record == record }) { unmatched.remove(at: i) } else { fresh.append(record) }
        }
        if !unmatched.isEmpty {
            if new.marks.isEmpty {
                out.append(.markClear)
            } else {
                for gone in unmatched { out.append(.markErase(id: gone.id)) }
            }
            committed.removeAll { c in unmatched.contains { $0.id == c.id } }
        }
        for record in fresh {
            let id = newID()
            out += LabMarkWire.begin(id: id, record)
            out.append(.markEnd(id: id))
            committed.append((id, record))
        }
        current = new
        return out
    }

    /// After the device lost its overlay (a new session, a helper restart): draw everything again.
    mutating func resync() -> [HostMessage] {
        let state = current
        committed = []
        live = nil
        var out: [HostMessage] = [.markClear]
        for record in state.marks {
            let id = newID()
            out += LabMarkWire.begin(id: id, record)
            out.append(.markEnd(id: id))
            committed.append((id, record))
        }
        if let p = state.inProgress, p.tool != "eraser" {
            let id = newID()
            out += LabMarkWire.begin(id: id, p)
            live = (id, LabMarkWire.points(p.points).count, p.tool)
        }
        return out
    }

    mutating func reset() { committed = []; live = nil; current = LabMarkRules.State() }
}

// MARK: Reconnecting

enum LabReconnectRules {
    /// Seconds to wait before reconnection attempt `attempt` (0 is the first): 0.5, 1, 2, 4, then 5 for ever.
    static func delay(attempt: Int) -> TimeInterval {
        min(5, 0.5 * pow(2, Double(max(0, min(attempt, 10)))))
    }

    /// Codes after which trying again is pointless until a person acts.
    static func shouldRetry(afterErrorCode code: String) -> Bool {
        !["unpaired", "not_paired", "version"].contains(code)
    }
}

// MARK: Interfaces

struct LabInterfaceInfo: Equatable, Identifiable {
    enum Kind: String, Equatable { case wired, wifi, loopback, other }
    var name: String
    var kind: Kind
    var id: String { name }

    var label: String {
        switch kind {
        case .wired: return "\(name) \u{00B7} Ethernet"
        case .wifi: return "\(name) \u{00B7} Wi-Fi"
        case .loopback: return "\(name) \u{00B7} this Mac only"
        case .other: return name
        }
    }
}

enum LabInterfaceRules {
    /// The interface the lab network is on: the one the person chose if it is still there, else the first wired Ethernet
    /// (by name), else (DEBUG) loopback. Wi-Fi is never chosen for the person: the lab link must not be the tested one.
    static func pick(saved: String?, available: [LabInterfaceInfo], allowLoopback: Bool) -> LabInterfaceInfo? {
        let usable = available.filter { $0.kind == .wired || $0.kind == .other || $0.kind == .wifi || (allowLoopback && $0.kind == .loopback) }
        if let saved, let hit = usable.first(where: { $0.name == saved }) { return hit }
        if let wired = available.filter({ $0.kind == .wired }).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }).first { return wired }
        return allowLoopback ? available.first { $0.kind == .loopback } : nil
    }

    /// What the Devices screen says about the choice.
    static func sentence(picked: LabInterfaceInfo?) -> String {
        guard let picked else { return "No wired network found. Plug the Mac into the lab network or choose an interface." }
        return "Lab network: \(picked.label)"
    }
}

// MARK: Discovery

struct LabDiscoveredDevice: Equatable, Identifiable {
    var id: String
    var name: String
}

enum LabDiscoveryRules {
    static let serviceType = "_greenroomlab._tcp"

    /// The TXT record is exactly `id`, `name`, `v` (PROTOCOL.md section 1). Nil for a record that is not a lab agent of this version.
    static func parse(txt: [String: String]) -> LabDiscoveredDevice? {
        guard txt["v"] == "1", let id = txt["id"], id.count == 16, id.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }) else { return nil }
        let name = (txt["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return LabDiscoveredDevice(id: id, name: String(name.prefix(60)).isEmpty ? "Lab device" : String(name.prefix(60)))
    }
}

// MARK: Pairing

enum LabPairWords {
    /// The agent's `pair.failed` as the sheet's verdict.
    static func verdict(reason: String, triesLeft: Int) -> LabPairingRules.Verdict {
        switch reason {
        case "wrong_code": return triesLeft > 0 ? .wrong(triesLeft: triesLeft) : .windowClosed
        case "window_closed": return .windowClosed
        case "expired": return .windowExpired
        case "busy": return .busy
        default: return .failed("The device ended pairing (\(reason)). Ask for a new code on the device.")
        }
    }

    static func verdict(_ failure: LabPairFailure) -> LabPairingRules.Verdict {
        switch failure {
        case .refused(let reason, let left): return verdict(reason: reason, triesLeft: left)
        case .unreachable: return .failed("The device could not be reached on the lab network.")
        case .notTrusted: return .failed("The device did not prove it has the code, so nothing was saved. Try again, and check you are on the lab network.")
        case .timedOut: return .failed("The device did not answer in time. Run the pair command again and retry.")
        case .dropped: return .failed("The connection to the device dropped. Run the pair command again and retry.")
        case .internalError(let why): return .failed("Pairing could not run: \(why)")
        }
    }
}

// MARK: Take control input

enum LabControlInputRules {
    /// A point inside a picture rect (view coordinates, top-left origin) as 0..1 device coordinates; nil when the rect is empty.
    static func unit(_ p: CGPoint, in rect: CGRect) -> (x: Double, y: Double)? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        return (Double(min(max((p.x - rect.minX) / rect.width, 0), 1)), Double(min(max((p.y - rect.minY) / rect.height, 0), 1)))
    }

    /// The wire's name for a key, nil for keys the device cannot be told about.
    static func keyName(code: UInt16) -> String? { HelperKeys.name(forCode: CGKeyCode(code)) }

    /// Modifier names from AppKit's flag bits (the shift, control, option and command masks are the same bits as CGEventFlags).
    static func modifiers(rawFlags: UInt) -> [String] { HelperKeys.modifiers(from: CGEventFlags(rawValue: UInt64(rawFlags))) }

    /// Esc gives control back. Shift-Esc sends an Escape to the device instead.
    static func releases(keyCode: UInt16, modifiers: [String]) -> Bool { keyCode == 53 && modifiers.isEmpty }

    /// A move is sent at most 60 times a second and not for a hair's breadth.
    static func throttle() -> HelperInputRules.MoveThrottle {
        var t = HelperInputRules.MoveThrottle()
        t.minInterval = 1.0 / 60
        t.minDistance = 0.001
        return t
    }

    /// Scroll deltas from AppKit (points, positive up on the screen) to the wire's lines (positive down).
    static func scrollLines(deltaX: Double, deltaY: Double, precise: Bool) -> (dx: Double, dy: Double) {
        let k = precise ? 1.0 / 10 : 1.0
        return (-deltaX * k, -deltaY * k)
    }
}

// MARK: Reading what the tester did

enum LabInputWords {
    /// The key as the sidecar shows it ("\u{2318}A", "\u{21A9}"): modifier symbols, then the key. Same look as `FakeAgent`'s.
    static func keyDisplay(key: String, modifiers: [String]) -> String {
        var parts = ""
        if modifiers.contains("control") { parts += "\u{2303}" }
        if modifiers.contains("alt") { parts += "\u{2325}" }
        if modifiers.contains("shift") { parts += "\u{21E7}" }
        if modifiers.contains("command") { parts += "\u{2318}" }
        let names = ["Return": "\u{21A9}", "Tab": "\u{21E5}", "Backspace": "\u{232B}", "Delete": "\u{2326}", "Escape": "Esc",
                     "ArrowLeft": "\u{2190}", "ArrowRight": "\u{2192}", "ArrowDown": "\u{2193}", "ArrowUp": "\u{2191}"]
        return parts + (names[key] ?? (key.count == 1 ? key.uppercased() : key))
    }

    /// The OS name for a row: "macos" to "macOS".
    static func system(os: String) -> String {
        switch os.lowercased() {
        case "macos": return "macOS"
        case "windows": return "Windows"
        case "linux": return "Linux"
        case "": return ""
        default: return os
        }
    }
}
