//
//  LabWireMessages.swift
//
//  The control-stream JSON between the host and a labagent (Lab/Agent/PROTOCOL.md sections 4 to 6): what the host says
//  (`LabWire`, text ready to frame) and what the agent says (`LabAgentMessage.parse`).
//
//  Reuse: the host messages that the session helper also acts on (marks, talk, take control, and the agent's relays
//  `input.event`, `control.started`, `device.*`) are `HostMessage`, the Codable twin in
//  Lab/Agent/helper/Sources/IPC/HelperMessages.swift, compiled in place. This file adds only the control-plane
//  messages that never reach the helper (open, hello, clock, session, profile, pairing). Foundation only.
//
import Foundation

struct LabWiredStatus: Equatable {
    var interface: String?
    var ok: Bool
}

struct LabShapingStatus: Equatable {
    var interface: String?
    var available: Bool
}

struct LabHello: Equatable {
    var deviceID: String
    var name: String
    var os: String
    var agentVersion: String
    var wired: LabWiredStatus
    var shaping: LabShapingStatus
    var helperConnected: Bool
    /// A session is already running (the host is reconnecting).
    var sessionID: String?
    var clockUs: UInt64
}

/// `profile.confirmed`: what is really in effect.
struct LabProfileConfirmation: Equatable {
    var name: String?
    /// Nil after a clear.
    var values: NetworkProfileValues?
    var interface: String?
    var applied: Bool
    var dryRun: Bool
    var note: String?
}

enum LabAgentMessage: Equatable {
    case hello(LabHello)
    case status(wired: LabWiredStatus, shaping: LabShapingStatus, helperConnected: Bool, sessionID: String?)
    case error(code: String, message: String, fatal: Bool)
    case clockPong(id: UInt64, t1: UInt64, t2: UInt64, t3: UInt64)
    case sessionStarted(sessionID: String, streams: [String], tAgentUs: UInt64)
    case sessionStopped(sessionID: String, reason: String)
    case profileConfirmed(LabProfileConfirmation)
    case pairSpake(spake: Data, fingerprint: String, deviceID: String, name: String)
    case pairConfirm(mac: String)
    case pairPaired(deviceID: String)
    case pairFailed(reason: String, triesLeft: Int)
    /// `control.started`, `control.denied`, `input.event`, `device.connected`, `device.lost` (the helper's `HostMessage`).
    case relayed(HostMessage)
    case unknown(type: String)

    static func parse(_ text: String) -> LabAgentMessage? {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = obj["type"] as? String else { return nil }
        func str(_ k: String) -> String? { obj[k] as? String }
        func num(_ o: [String: Any], _ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
        func uint(_ k: String) -> UInt64? { (obj[k] as? NSNumber).flatMap { $0.int64Value >= 0 ? UInt64($0.int64Value) : nil } }
        func wired(_ o: [String: Any]?) -> LabWiredStatus {
            LabWiredStatus(interface: o?["interface"] as? String, ok: (o?["ok"] as? Bool) ?? false)
        }
        func shaping(_ o: [String: Any]?) -> LabShapingStatus {
            LabShapingStatus(interface: o?["interface"] as? String, available: (o?["available"] as? Bool) ?? false)
        }
        switch type {
        case "hello":
            guard let id = str("device_id"), let clock = uint("clock_us") else { return nil }
            return .hello(LabHello(deviceID: id, name: str("name") ?? "Lab device", os: str("os") ?? "", agentVersion: str("agent_version") ?? "",
                                   wired: wired(obj["wired"] as? [String: Any]), shaping: shaping(obj["shaping"] as? [String: Any]),
                                   helperConnected: (obj["helper_connected"] as? Bool) ?? false, sessionID: str("session_id"), clockUs: clock))
        case "status":
            return .status(wired: wired(obj["wired"] as? [String: Any]), shaping: shaping(obj["shaping"] as? [String: Any]),
                           helperConnected: (obj["helper_connected"] as? Bool) ?? false, sessionID: str("session_id"))
        case "error":
            return .error(code: str("code") ?? "unknown", message: str("message") ?? "", fatal: (obj["fatal"] as? Bool) ?? false)
        case "clock.pong":
            guard let id = uint("id"), let t1 = uint("t1"), let t2 = uint("t2"), let t3 = uint("t3") else { return nil }
            return .clockPong(id: id, t1: t1, t2: t2, t3: t3)
        case "session.started":
            guard let id = str("session_id") else { return nil }
            return .sessionStarted(sessionID: id, streams: (obj["streams"] as? [String]) ?? [], tAgentUs: uint("t_agent_us") ?? 0)
        case "session.stopped":
            guard let id = str("session_id") else { return nil }
            return .sessionStopped(sessionID: id, reason: str("reason") ?? "")
        case "profile.confirmed":
            var values: NetworkProfileValues?
            var name: String?
            if let p = obj["profile"] as? [String: Any] {
                name = p["name"] as? String
                values = NetworkProfileValues(downKbps: Int(num(p, "down_kbps") ?? 0), upKbps: Int(num(p, "up_kbps") ?? 0),
                                              delayMs: Int(num(p, "delay_ms") ?? 0), jitterMs: Int(num(p, "jitter_ms") ?? 0),
                                              lossPercent: num(p, "loss_pct") ?? 0)
            }
            return .profileConfirmed(LabProfileConfirmation(name: name, values: values, interface: str("interface"),
                                                            applied: (obj["applied"] as? Bool) ?? false, dryRun: (obj["dry_run"] as? Bool) ?? false,
                                                            note: str("note")))
        case "pair.spake":
            guard let b64 = str("spake"), let spake = Data(base64Encoded: b64), let fp = str("fingerprint") else { return nil }
            return .pairSpake(spake: spake, fingerprint: fp, deviceID: str("device_id") ?? "", name: str("name") ?? "")
        case "pair.confirm":
            guard let mac = str("mac") else { return nil }
            return .pairConfirm(mac: mac)
        case "pair.paired": return .pairPaired(deviceID: str("device_id") ?? "")
        case "pair.failed": return .pairFailed(reason: str("reason") ?? "", triesLeft: Int(num(obj, "tries_left") ?? 0))
        case "control.started", "control.denied", "input.event", "device.connected", "device.lost":
            guard let host = try? JSONDecoder().decode(HostMessage.self, from: Data(text.utf8)) else { return nil }
            return .relayed(host)
        default: return .unknown(type: type)
        }
    }
}

/// What the host says, as text ready for a `LabFraming` text message.
enum LabWire {
    static let version = 1
    static let pairDone = #"{"type":"pair.done"}"#
    static let profileClear = #"{"type":"profile.clear"}"#
    /// Media connections: ask for a key frame / a fresh encoder (WifiCamWire.keyframeMessage, restartMessage).
    static let keyframe = WifiCamWire.keyframeMessage
    static let restart = WifiCamWire.restartMessage

    /// The first message of every connection.
    static func open(stream: String, hostID: String, hostName: String, sessionID: String? = nil) -> String {
        var o: [String: Any] = ["type": "open", "v": version, "stream": stream, "host_id": String(hostID.prefix(64)), "host_name": String(hostName.prefix(60))]
        if let sessionID { o["session_id"] = sessionID }
        return json(o)
    }

    static func pairSpake(_ message: Data, fingerprint: String) -> String {
        json(["type": "pair.spake", "spake": message.base64EncodedString(), "fingerprint": fingerprint])
    }

    static func pairConfirm(mac: String) -> String { json(["type": "pair.confirm", "mac": mac]) }

    static func clockPing(id: UInt64, t1: UInt64) -> String { json(["type": "clock.ping", "id": id, "t1": t1]) }

    static func sessionStart(id: String, screen: Bool = true, camera: Bool = true, mic: Bool = true, fps: Int? = 30,
                             maxDimension: Int? = 1920, profile: LabProfileChoice? = nil) -> String {
        var o: [String: Any] = ["type": "session.start", "session_id": id, "screen": screen, "camera": camera, "mic": mic]
        if let fps { o["fps"] = fps }
        if let maxDimension { o["max_dimension"] = maxDimension }
        if let profile { o["profile"] = profileSpec(profile) }
        return json(o)
    }

    static func sessionStop(id: String) -> String { json(["type": "session.stop", "session_id": id]) }

    static func profileSet(_ choice: LabProfileChoice) -> String { json(["type": "profile.set", "profile": profileSpec(choice)]) }

    /// `{"preset":"slow_3g"}` or `{"name":...,"down_kbps":...}` (PROTOCOL.md section 6.4).
    static func profileSpec(_ choice: LabProfileChoice) -> [String: Any] {
        switch choice {
        case .preset(let p): return ["preset": presetKey(p)]
        case .custom(let c):
            return ["name": c.cleanName, "down_kbps": c.values.downKbps, "up_kbps": c.values.upKbps, "delay_ms": c.values.delayMs,
                    "jitter_ms": c.values.jitterMs, "loss_pct": c.values.lossPercent]
        }
    }

    static func presetKey(_ p: LabNetworkPreset) -> String {
        switch p {
        case .goodWifi: return "good_wifi"
        case .slow3G: return "slow_3g"
        case .patchyWifi: return "patchy_wifi"
        case .offline: return "offline"
        }
    }

    /// A `HostMessage` (marks, talk, take control) as text.
    static func host(_ message: HostMessage) -> String { HelperJSON.encode(message) }

    /// Talk-back: one Opus packet in a WifiCamWire frame, stamped on the host take clock (PROTOCOL.md section 8).
    static func opusFrame(_ packet: Data, hostMicros: UInt64) -> Data {
        var d = WifiCamWire.frameHeaderBytes(kind: .opus, timestampMicros: hostMicros)
        d.append(packet)
        return d
    }

    private static func json(_ o: [String: Any]) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: d, as: UTF8.self)
    }
}
