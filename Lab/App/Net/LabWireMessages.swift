//
//  LabWireMessages.swift
//
//  The control-stream JSON between the host and a grlab (Lab/Agent/PROTOCOL.md sections 4 to 6): what the host says
//  (`LabWire`, text ready to frame) and what the agent says (`LabAgentMessage.parse`).
//
//  Reuse: the host messages that the session helper also acts on (marks, talk, take control, and the agent's relays
//  `input.event`, `control.started`, `device.*`) are `HostMessage`, the Codable twin in
//  Lab/Agent/helper/Sources/IPC/HelperMessages.swift, compiled in place. This file adds only the control-plane
//  messages that never reach the helper (open, hello, clock, session, pairing). Foundation only.
//
import Foundation

struct LabHello: Equatable {
    var deviceID: String
    var name: String
    var os: String
    var agentVersion: String
    var helperConnected: Bool
    /// A session is already running (the host is reconnecting).
    var sessionID: String?
    var clockUs: UInt64
    /// What macOS has allowed on the device; nil until its helper has said (or from an agent older than 0.1.1).
    var permissions: HelperPermissions? = nil
    /// Agent 0.1.4 and newer; empty otherwise, and while the helper has not said.
    var capabilities = LabCapabilities()
}

enum LabAgentMessage: Equatable {
    case hello(LabHello)
    case status(helperConnected: Bool, sessionID: String?, permissions: HelperPermissions? = nil, capabilities: LabCapabilities = [])
    /// `holder`: with `busy`, the name of the host that holds the device.
    case error(code: String, message: String, fatal: Bool, holder: String? = nil)
    case clockPong(id: UInt64, t1: UInt64, t2: UInt64, t3: UInt64)
    case sessionStarted(sessionID: String, streams: [String], tAgentUs: UInt64)
    case sessionStopped(sessionID: String, reason: String)
    case pairSpake(spake: Data, fingerprint: String, deviceID: String, name: String)
    case pairConfirm(mac: String)
    case pairPaired(deviceID: String)
    case pairFailed(reason: String, triesLeft: Int)
    /// The answer to `pair.request`: a code is on the device's screen for `expiresIn` seconds.
    case pairWaiting(expiresIn: Int)
    /// `agent.update.progress` and `agent.update.failed` (PROTOCOL.md 6.11).
    case updateProgress(step: String)
    case updateFailed(reason: String)
    /// `device.info` (6.15), with the service's fields the helper's `HostMessage` does not carry.
    case deviceInfo(LabDeviceInfo)
    /// `command.result`, `test.progress`, `control.started`, `control.denied`, `input.event`, `gaze.calibrated`, `gaze.skipped`, `device.connected`, `device.lost`, `device.levels` (the helper's `HostMessage`).
    case relayed(HostMessage)
    /// `device.notice` (6.21): something the agent put right by itself. Kinds this build does not know are ignored.
    case notice(kind: String, detail: String, offSeconds: Int?, ageSeconds: Int?)
    /// `device.network` (6.22).
    case network(LabNetworkReport)
    /// `web.state`, `web.event` (6.23) and `activity.event` (6.24). Their times are the agent's clock, microseconds.
    case webState(testID: String, state: String, reason: String?)
    case webEvent(testID: String, event: LabWebEvent)
    case activity(LabActivityEvent)
    case unknown(type: String)

    static func parse(_ text: String) -> LabAgentMessage? {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = obj["type"] as? String else { return nil }
        func str(_ k: String) -> String? { obj[k] as? String }
        func num(_ o: [String: Any], _ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
        func permissions() -> HelperPermissions? {
            guard let o = obj["permissions"], let data = try? JSONSerialization.data(withJSONObject: o) else { return nil }
            return try? JSONDecoder().decode(HelperPermissions.self, from: data)
        }
        func capabilities() -> LabCapabilities { LabCapabilities((obj["capabilities"] as? [String]) ?? []) }
        func uint(_ k: String) -> UInt64? { (obj[k] as? NSNumber).flatMap { $0.int64Value >= 0 ? UInt64($0.int64Value) : nil } }
        switch type {
        case "hello":
            guard let id = str("device_id"), let clock = uint("clock_us") else { return nil }
            return .hello(LabHello(deviceID: id, name: str("name") ?? "Lab device", os: str("os") ?? "", agentVersion: str("agent_version") ?? "",
                                   helperConnected: (obj["helper_connected"] as? Bool) ?? false, sessionID: str("session_id"), clockUs: clock, permissions: permissions(), capabilities: capabilities()))
        case "status":
            return .status(helperConnected: (obj["helper_connected"] as? Bool) ?? false, sessionID: str("session_id"), permissions: permissions(), capabilities: capabilities())
        case "error":
            return .error(code: str("code") ?? "unknown", message: str("message") ?? "", fatal: (obj["fatal"] as? Bool) ?? false, holder: str("holder"))
        case "clock.pong":
            guard let id = uint("id"), let t1 = uint("t1"), let t2 = uint("t2"), let t3 = uint("t3") else { return nil }
            return .clockPong(id: id, t1: t1, t2: t2, t3: t3)
        case "session.started":
            guard let id = str("session_id") else { return nil }
            return .sessionStarted(sessionID: id, streams: (obj["streams"] as? [String]) ?? [], tAgentUs: uint("t_agent_us") ?? 0)
        case "session.stopped":
            guard let id = str("session_id") else { return nil }
            return .sessionStopped(sessionID: id, reason: str("reason") ?? "")
        case "pair.spake":
            guard let b64 = str("spake"), let spake = Data(base64Encoded: b64), let fp = str("fingerprint") else { return nil }
            return .pairSpake(spake: spake, fingerprint: fp, deviceID: str("device_id") ?? "", name: str("name") ?? "")
        case "pair.confirm":
            guard let mac = str("mac") else { return nil }
            return .pairConfirm(mac: mac)
        case "pair.paired": return .pairPaired(deviceID: str("device_id") ?? "")
        case "pair.waiting": return .pairWaiting(expiresIn: Int(num(obj, "expires_in_s") ?? 0))
        case "pair.failed": return .pairFailed(reason: str("reason") ?? "", triesLeft: Int(num(obj, "tries_left") ?? 0))
        case "agent.update.progress": return .updateProgress(step: str("step") ?? "")
        case "agent.update.failed": return .updateFailed(reason: str("reason") ?? "The update failed.")
        case "control.started", "control.denied", "input.event", "gaze.calibrated", "gaze.skipped", "device.connected", "device.lost", "device.levels", "command.result", "test.progress":
            guard let host = try? JSONDecoder().decode(HostMessage.self, from: Data(text.utf8)) else { return nil }
            return .relayed(host)
        case "device.notice":
            guard let kind = str("kind") else { return nil }
            return .notice(kind: kind, detail: str("detail") ?? "", offSeconds: num(obj, "off_seconds").map { Int($0.rounded()) },
                           ageSeconds: num(obj, "age_s").map { Int($0.rounded()) })
        case "device.network":
            return .network(LabNetworkReport(ssid: str("ssid"), saved: (obj["saved"] as? [String]) ?? [], locked: (obj["locked"] as? Bool) ?? false,
                                             allowedUntil: num(obj, "allowed_until").map { Int($0) }, labSSID: str("lab_ssid")))
        case "device.info":
            guard let info = try? JSONDecoder().decode(LabDeviceInfo.self, from: Data(text.utf8)) else { return nil }
            return .deviceInfo(info)
        case "web.state":
            guard let id = str("test_id"), let state = str("state") else { return nil }
            return .webState(testID: id, state: state, reason: str("reason"))
        case "web.event":
            guard let id = str("test_id"), let e = obj["e"] as? [String: Any], let event = LabWebDecode.web(e) else { return nil }
            return .webEvent(testID: id, event: event)
        case "activity.event":
            guard let event = LabWebDecode.activity(obj) else { return nil }
            return .activity(event)
        default: return .unknown(type: type)
        }
    }
}

/// What the host says, as text ready for a `LabFraming` text message.
enum LabWire {
    static let version = 1
    static let pairDone = #"{"type":"pair.done"}"#
    static let pairCancel = #"{"type":"pair.cancel"}"#
    /// Opens the set-up window on the device (PROTOCOL.md 6.12).
    static let setupShow = #"{"type":"setup.show"}"#
    /// The observer and the machine's Wi-Fi (PROTOCOL.md 6.22).
    static func network(_ request: LabNetworkRequest) -> String {
        switch request {
        case .allow(let minutes): return json(["type": "network.allow_changes", "minutes": minutes])
        case .lockNow: return json(["type": "network.allow_changes", "off": true])
        case .switchTo(let ssid): return json(["type": "network.switch", "ssid": ssid])
        }
    }

    /// Media connections: ask for a key frame / a fresh encoder (WifiCamWire.keyframeMessage, restartMessage).
    static let keyframe = WifiCamWire.keyframeMessage
    static let restart = WifiCamWire.restartMessage

    /// The first message of every connection.
    static func open(stream: String, hostID: String, hostName: String, sessionID: String? = nil, permit: String? = nil) -> String {
        var o: [String: Any] = ["type": "open", "v": version, "stream": stream, "host_id": String(hostID.prefix(64)), "host_name": String(hostName.prefix(60))]
        if let sessionID { o["session_id"] = sessionID }
        if let permit { o["permit"] = permit }
        return json(o)
    }

    /// The renewed permit of a lab session (PROTOCOL.md 18).
    static func permit(_ permit: String) -> String { json(["type": "permit", "permit": permit]) }

    static func pairSpake(_ message: Data, fingerprint: String) -> String {
        json(["type": "pair.spake", "spake": message.base64EncodedString(), "fingerprint": fingerprint])
    }

    /// Asks the device to show a code on its own screen (the code is never sent to the host).
    static func pairRequest(hostName: String, fingerprint: String) -> String {
        json(["type": "pair.request", "host_name": String(hostName.prefix(60)), "host_fingerprint": fingerprint.lowercased()])
    }

    /// Identify (PROTOCOL.md 6.10): the device shows its own name and this label on its screen for 3 seconds. Needs no session.
    static func identify(testerLabel: String) -> String { json(["type": "identify", "tester_label": String(testerLabel.prefix(60))]) }

    /// Asks the device to replace its agent with this release (PROTOCOL.md 6.11).
    static func agentUpdate(_ release: LabAgentRelease) -> String {
        json(["type": "agent.update", "version": release.version, "url": release.url, "sha256": release.sha256])
    }

    static func pairConfirm(mac: String) -> String { json(["type": "pair.confirm", "mac": mac]) }

    static func clockPing(id: UInt64, t1: UInt64) -> String { json(["type": "clock.ping", "id": id, "t1": t1]) }

    static func sessionStart(id: String, screen: Bool = true, camera: Bool = true, mic: Bool = true, fps: Int? = 30,
                             maxDimension: Int? = 1920, preview: Bool = false,
                             sound: Bool = false) -> String {
        var o: [String: Any] = ["type": "session.start", "session_id": id, "screen": screen, "camera": camera, "mic": mic]
        if let fps { o["fps"] = fps }
        if let maxDimension { o["max_dimension"] = maxDimension }
        // Only for an agent that lists `preview` (6.3).
        if preview { o["preview"] = true }
        // Only for an agent that lists `system_audio`: the Mac's own sound as the `sound` stream.
        if sound { o["sound"] = true }
        return json(o)
    }

    static func sessionStop(id: String) -> String { json(["type": "session.stop", "session_id": id]) }

    /// Only for an agent that lists `web` (6.23).
    static func webOpen(testID: String, url: String, salt: String) -> String {
        json(["type": "web.open", "test_id": testID, "url": url, "salt": salt])
    }

    static func webClose(testID: String) -> String { json(["type": "web.close", "test_id": testID]) }

    static func recordingState(on: Bool, screen: Bool, camera: Bool, mic: Bool, sound: Bool) -> String {
        json(["type": "recording.state", "on": on, "screen": screen, "camera": camera, "mic": mic, "sound": sound])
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
