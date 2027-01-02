//
//  HelperMessages.swift
//
//  The JSON of the service <-> helper protocol (Lab/Agent/PROTOCOL.md section 9), the Swift twin of
//  Lab/Agent/src/helper_ipc.rs and the host messages in src/protocol.rs. Pure Foundation.
//
//  The two sides are kept from drifting by tests/fixtures/helper_ipc.json: the Rust tests and HelperMessagesTests
//  both parse every message in it and write it back out unchanged.
//
import Foundation

enum HelperIPC {
    static let version = 1
}

/// Which media stream a binary message belongs to (the tag byte in front of a WifiCamWire frame).
enum HelperStream: UInt8 {
    case screen = 1, camera = 2, mic = 3
    /// Service to helper: the control room's voice.
    case talk = 4
    /// What this Mac plays (Opus stereo).
    case sound = 5

    /// The name the JSON uses (`StreamKind` in protocol.rs).
    var jsonName: String {
        switch self {
        case .screen: "screen"
        case .camera: "camera"
        case .mic: "mic"
        case .talk: "talk"
        case .sound: "sound"
        }
    }
    init?(jsonName: String) {
        switch jsonName {
        case "screen": self = .screen
        case "camera": self = .camera
        case "mic": self = .mic
        case "talk": self = .talk
        case "sound": self = .sound
        default: return nil
        }
    }
}

struct HelperCapabilities: Codable, Equatable {
    var screen = false, camera = false, mic = false, speaker = false, overlay = false, inputLog = false, inputInject = false
    enum CodingKeys: String, CodingKey {
        case screen, camera, mic, speaker, overlay
        case inputLog = "input_log", inputInject = "input_inject"
    }
}

enum HelperCaptureStatus: String, Codable { case running, stopped, denied, unavailable }

struct UnitPoint: Codable, Equatable {
    var x: Double
    var y: Double
}

/// One calibration dot the helper showed: where, and when it came up and went, on the agent clock (microseconds).
struct HostGazeDot: Codable, Equatable {
    var x: Double
    var y: Double
    var start: UInt64
    var end: UInt64
}

enum HostTool: String, Codable { case pointer, pen, highlighter, arrow, eraser }
enum HostMouseButton: String, Codable { case left, right, middle }
enum HostButtonAction: String, Codable { case down, up, click }
enum HostInputKind: String, Codable { case click, key, scroll, move }

/// The host messages the helper acts on or relays. Anything else the service might pass decodes as `.other`.
enum HostMessage: Equatable {
    case markBegin(id: String, tool: HostTool, color: String, points: [UnitPoint])
    case markPoints(id: String, points: [UnitPoint])
    case markEnd(id: String)
    case markErase(id: String)
    case markClear
    /// Host to helper (6.18): the observer's laser pointer, 0 to 1 device coordinates. Drawn only.
    case pointerMove(x: Double, y: Double)
    case pointerClick(x: Double, y: Double)
    case pointerHide
    case talkOn
    case talkOff
    case controlStart(controlID: String)
    case controlStarted(controlID: String)
    case controlDenied(controlID: String, reason: String)
    case controlClick(x: Double, y: Double, button: HostMouseButton, action: HostButtonAction, modifiers: [String] = [])
    case controlMove(x: Double, y: Double)
    case controlScroll(x: Double, y: Double, dx: Double, dy: Double)
    case controlKey(key: String, down: Bool, modifiers: [String])
    case controlEnd(controlID: String?)
    case inputEvent(t: UInt64, kind: HostInputKind, x: Double?, y: Double?, button: HostMouseButton?, key: String?, down: Bool?, modifiers: [String])
    /// `code` and `resuming` come from agent 0.1.6 and newer (PROTOCOL.md 6.20): `resumed`; `user_stopped`, `failed`, `interrupted`.
    case deviceConnected(device: String, detail: String?, code: String? = nil)
    case deviceLost(device: String, reason: String, code: String? = nil, resuming: Bool = false)
    /// Experimental gaze calibration (PROTOCOL.md 6.9): show `points` one at a time, `dwellMs` each.
    case gazeCalibrate(calibrationID: String, points: [UnitPoint], dwellMs: Int)
    /// The helper's answer: the dots it showed, and whether it got through all of them.
    case gazeCalibrated(calibrationID: String, dots: [HostGazeDot], completed: Bool)
    /// The tester pressed Esc during the calibration. Relayed to the host, followed by a `gazeCalibrated` with `completed: false`.
    case gazeSkipped(calibrationID: String)
    /// Host to helper (PROTOCOL.md 6.13): output volume and mute, built-in display brightness (0...1) and Bluetooth power.
    case deviceSetVolume(level: Double, muted: Bool)
    case deviceSetBrightness(level: Double)
    case deviceSetBluetooth(on: Bool)
    /// Helper to host: the levels now. A value this Mac has no control for is absent.
    case deviceLevels(volume: Double?, muted: Bool?, brightness: Double?, bluetooth: Bool? = nil)
    /// Host to helper (6.14), helper to host (6.14 to 6.17).
    case command(CommandRequest)
    case commandResult(CommandOutcome)
    case testProgress(StepProgress)
    case deviceInfo(SystemDetails)
    /// Helper to host (6.24): the app in front, a click in a native app, or the tester going quiet.
    case activity(HostActivity)
    case other(type: String)
}

/// The body of `activity.event` (PROTOCOL.md 6.24). `kind`: `app`, `element` or `idle`; only that kind's fields are there.
struct HostActivity: Codable, Equatable {
    var t: UInt64
    var kind: String
    var app: String? = nil
    var id: String? = nil
    var role: String? = nil
    var name: String? = nil
    var ctx: String? = nil
    /// x, y, width, height, 0 to 1 on the captured display.
    var box: [Double]? = nil
    /// x, y, 0 to 1 on the captured display.
    var click: [Double]? = nil
    var active: Bool? = nil
    /// `idle` only.
    var on: Bool? = nil
}

private struct DynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension HostMessage: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        func key(_ s: String) -> DynamicKey { DynamicKey(s) }
        let type = try c.decode(String.self, forKey: key("type"))
        switch type {
        case "mark.begin":
            self = .markBegin(id: try c.decode(String.self, forKey: key("id")), tool: try c.decode(HostTool.self, forKey: key("tool")),
                              color: try c.decode(String.self, forKey: key("color")), points: try c.decode([UnitPoint].self, forKey: key("points")))
        case "mark.points":
            self = .markPoints(id: try c.decode(String.self, forKey: key("id")), points: try c.decode([UnitPoint].self, forKey: key("points")))
        case "mark.end": self = .markEnd(id: try c.decode(String.self, forKey: key("id")))
        case "mark.erase": self = .markErase(id: try c.decode(String.self, forKey: key("id")))
        case "mark.clear": self = .markClear
        case "pointer.move": self = .pointerMove(x: try c.decode(Double.self, forKey: key("x")), y: try c.decode(Double.self, forKey: key("y")))
        case "pointer.click": self = .pointerClick(x: try c.decode(Double.self, forKey: key("x")), y: try c.decode(Double.self, forKey: key("y")))
        case "pointer.hide": self = .pointerHide
        case "talk.on": self = .talkOn
        case "talk.off": self = .talkOff
        case "control.start": self = .controlStart(controlID: try c.decode(String.self, forKey: key("control_id")))
        case "control.started": self = .controlStarted(controlID: try c.decode(String.self, forKey: key("control_id")))
        case "control.denied":
            self = .controlDenied(controlID: try c.decode(String.self, forKey: key("control_id")), reason: try c.decode(String.self, forKey: key("reason")))
        case "control.click":
            self = .controlClick(x: try c.decode(Double.self, forKey: key("x")), y: try c.decode(Double.self, forKey: key("y")),
                                 button: try c.decode(HostMouseButton.self, forKey: key("button")),
                                 action: try c.decodeIfPresent(HostButtonAction.self, forKey: key("action")) ?? .click,
                                 modifiers: try c.decodeIfPresent([String].self, forKey: key("modifiers")) ?? [])
        case "control.move": self = .controlMove(x: try c.decode(Double.self, forKey: key("x")), y: try c.decode(Double.self, forKey: key("y")))
        case "control.scroll":
            self = .controlScroll(x: try c.decode(Double.self, forKey: key("x")), y: try c.decode(Double.self, forKey: key("y")),
                                  dx: try c.decode(Double.self, forKey: key("dx")), dy: try c.decode(Double.self, forKey: key("dy")))
        case "control.key":
            self = .controlKey(key: try c.decode(String.self, forKey: key("key")), down: try c.decode(Bool.self, forKey: key("down")),
                               modifiers: try c.decodeIfPresent([String].self, forKey: key("modifiers")) ?? [])
        case "control.end": self = .controlEnd(controlID: try c.decodeIfPresent(String.self, forKey: key("control_id")))
        case "input.event":
            self = .inputEvent(t: try c.decode(UInt64.self, forKey: key("t")), kind: try c.decode(HostInputKind.self, forKey: key("kind")),
                               x: try c.decodeIfPresent(Double.self, forKey: key("x")), y: try c.decodeIfPresent(Double.self, forKey: key("y")),
                               button: try c.decodeIfPresent(HostMouseButton.self, forKey: key("button")),
                               key: try c.decodeIfPresent(String.self, forKey: key("key")), down: try c.decodeIfPresent(Bool.self, forKey: key("down")),
                               modifiers: try c.decodeIfPresent([String].self, forKey: key("modifiers")) ?? [])
        case "device.connected":
            self = .deviceConnected(device: try c.decode(String.self, forKey: key("device")), detail: try c.decodeIfPresent(String.self, forKey: key("detail")),
                                    code: try c.decodeIfPresent(String.self, forKey: key("code")))
        case "device.lost":
            self = .deviceLost(device: try c.decode(String.self, forKey: key("device")), reason: try c.decode(String.self, forKey: key("reason")),
                               code: try c.decodeIfPresent(String.self, forKey: key("code")), resuming: try c.decodeIfPresent(Bool.self, forKey: key("resuming")) ?? false)
        case "gaze.calibrate":
            self = .gazeCalibrate(calibrationID: try c.decode(String.self, forKey: key("calibration_id")), points: try c.decode([UnitPoint].self, forKey: key("points")),
                                  dwellMs: try c.decode(Int.self, forKey: key("dwell_ms")))
        case "gaze.calibrated":
            self = .gazeCalibrated(calibrationID: try c.decode(String.self, forKey: key("calibration_id")), dots: try c.decode([HostGazeDot].self, forKey: key("dots")),
                                   completed: try c.decode(Bool.self, forKey: key("completed")))
        case "gaze.skipped": self = .gazeSkipped(calibrationID: try c.decode(String.self, forKey: key("calibration_id")))
        case "device.set_volume": self = .deviceSetVolume(level: try c.decode(Double.self, forKey: key("level")), muted: try c.decode(Bool.self, forKey: key("muted")))
        case "device.set_brightness": self = .deviceSetBrightness(level: try c.decode(Double.self, forKey: key("level")))
        case "device.set_bluetooth": self = .deviceSetBluetooth(on: try c.decode(Bool.self, forKey: key("on")))
        case "device.levels":
            self = .deviceLevels(volume: try c.decodeIfPresent(Double.self, forKey: key("volume")), muted: try c.decodeIfPresent(Bool.self, forKey: key("muted")),
                                 brightness: try c.decodeIfPresent(Double.self, forKey: key("brightness")),
                                 bluetooth: try c.decodeIfPresent(Bool.self, forKey: key("bluetooth")))
        case "command": self = .command(try CommandRequest(from: decoder))
        case "command.result": self = .commandResult(try CommandOutcome(from: decoder))
        case "test.progress": self = .testProgress(try StepProgress(from: decoder))
        case "device.info": self = .deviceInfo(try SystemDetails(from: decoder))
        case "activity.event": self = .activity(try HostActivity(from: decoder))
        default: self = .other(type: type)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        func put<T: Encodable>(_ k: String, _ v: T) throws { try c.encode(v, forKey: DynamicKey(k)) }
        func putIf<T: Encodable>(_ k: String, _ v: T?) throws { if let v { try c.encode(v, forKey: DynamicKey(k)) } }
        switch self {
        case let .markBegin(id, tool, color, points):
            try put("type", "mark.begin"); try put("id", id); try put("tool", tool); try put("color", color); try put("points", points)
        case let .markPoints(id, points): try put("type", "mark.points"); try put("id", id); try put("points", points)
        case let .markEnd(id): try put("type", "mark.end"); try put("id", id)
        case let .markErase(id): try put("type", "mark.erase"); try put("id", id)
        case .markClear: try put("type", "mark.clear")
        case let .pointerMove(x, y): try put("type", "pointer.move"); try put("x", x); try put("y", y)
        case let .pointerClick(x, y): try put("type", "pointer.click"); try put("x", x); try put("y", y)
        case .pointerHide: try put("type", "pointer.hide")
        case .talkOn: try put("type", "talk.on")
        case .talkOff: try put("type", "talk.off")
        case let .controlStart(id): try put("type", "control.start"); try put("control_id", id)
        case let .controlStarted(id): try put("type", "control.started"); try put("control_id", id)
        case let .controlDenied(id, reason): try put("type", "control.denied"); try put("control_id", id); try put("reason", reason)
        case let .controlClick(x, y, button, action, modifiers):
            try put("type", "control.click"); try put("x", x); try put("y", y); try put("button", button); try put("action", action)
            if !modifiers.isEmpty { try put("modifiers", modifiers) }
        case let .controlMove(x, y): try put("type", "control.move"); try put("x", x); try put("y", y)
        case let .controlScroll(x, y, dx, dy):
            try put("type", "control.scroll"); try put("x", x); try put("y", y); try put("dx", dx); try put("dy", dy)
        case let .controlKey(key, down, modifiers):
            try put("type", "control.key"); try put("key", key); try put("down", down); try put("modifiers", modifiers)
        case let .controlEnd(id): try put("type", "control.end"); try putIf("control_id", id)
        case let .inputEvent(t, kind, x, y, button, key, down, modifiers):
            try put("type", "input.event"); try put("t", t); try put("kind", kind)
            try putIf("x", x); try putIf("y", y); try putIf("button", button); try putIf("key", key); try putIf("down", down)
            if !modifiers.isEmpty { try put("modifiers", modifiers) }
        case let .deviceConnected(device, detail, code):
            try put("type", "device.connected"); try put("device", device); try putIf("detail", detail); try putIf("code", code)
        case let .deviceLost(device, reason, code, resuming):
            try put("type", "device.lost"); try put("device", device); try put("reason", reason); try putIf("code", code)
            if resuming { try put("resuming", true) }
        case let .gazeCalibrate(id, points, dwellMs):
            try put("type", "gaze.calibrate"); try put("calibration_id", id); try put("points", points); try put("dwell_ms", dwellMs)
        case let .gazeCalibrated(id, dots, completed):
            try put("type", "gaze.calibrated"); try put("calibration_id", id); try put("dots", dots); try put("completed", completed)
        case let .gazeSkipped(id): try put("type", "gaze.skipped"); try put("calibration_id", id)
        case let .deviceSetVolume(level, muted): try put("type", "device.set_volume"); try put("level", level); try put("muted", muted)
        case let .deviceSetBrightness(level): try put("type", "device.set_brightness"); try put("level", level)
        case let .deviceSetBluetooth(on): try put("type", "device.set_bluetooth"); try put("on", on)
        case let .deviceLevels(volume, muted, brightness, bluetooth):
            try put("type", "device.levels"); try putIf("volume", volume); try putIf("muted", muted); try putIf("brightness", brightness); try putIf("bluetooth", bluetooth)
        case let .command(r): try put("type", "command"); try r.encode(to: encoder)
        case let .commandResult(r): try put("type", "command.result"); try r.encode(to: encoder)
        case let .testProgress(p): try put("type", "test.progress"); try p.encode(to: encoder)
        case let .deviceInfo(i): try put("type", "device.info"); try i.encode(to: encoder)
        case let .activity(a): try put("type", "activity.event"); try a.encode(to: encoder)
        case let .other(type): try put("type", type)
        }
    }
}

/// The five macOS permissions the tester's Mac can give the helper (`helper.permissions`, and `permissions` in the
/// host's `hello` and `status`). `mic` and `input` are the wire names of Microphone and Input Monitoring.
struct HelperPermissions: Codable, Equatable {
    var screen = false, camera = false, mic = false, accessibility = false, input = false
}

/// What the pairing card shows next (`pairing.update.state`).
enum HelperPairingState: String, Codable, Equatable {
    case wrongCode = "wrong_code"
    case paired
    case closed
}

/// Service to helper.
/// What the tester's menu bar item says (CR35).
enum HelperIndicatorState: String, Codable, Equatable { case none, watched, recording }

enum ToHelper: Equatable {
    /// `streams`: what is captured now, by name. `unrecorded`: of those, what a recording leaves out.
    case indicator(state: HelperIndicatorState, streams: [String], unrecorded: [String])
    case serviceHello(v: Int)
    case captureStart(sessionID: String, screen: Bool, camera: Bool, mic: Bool, fps: Int?, maxDimension: Int?, agentClockUS: UInt64, preview: Bool = false, sound: Bool = false, resumeAfterUserStop: Bool = true)
    case captureStop
    case keyframe(stream: String)
    /// The average rate this video stream's encoder should make, for a web session (0: its own).
    case bitrate(stream: String, bps: Int)
    case forward(HostMessage)
    /// Draw the pairing code on this screen (`expiresAt` in Unix seconds); take it down again with `pairingHide`.
    case pairingShow(code: String, hostName: String, expiresAt: UInt64)
    case pairingHide
    /// What happened to the open window: a wrong code (with the tries left), paired, or closed.
    case pairingUpdate(state: HelperPairingState, triesLeft: Int?)
    /// Show this device's name and the tester's label for a few seconds.
    case identify(deviceName: String, testerLabel: String)
    /// Open the "Allow Greenroom Lab on this Mac" window (ignored during a session, and when nothing is missing).
    case setupShow
    /// The control host is gone and no session runs: let go of anything held for it (keep awake).
    case hostGone
    /// This Mac's name on the lab network and whether a control room is paired with it (the set-up window's step 2).
    case deviceState(name: String, paired: Bool)
    /// The answer to `permission.reset`; not `ok`: the helper tries itself.
    case permissionResetDone(permission: String, ok: Bool)
    /// A website under test (6.23): open the test Chrome, and end it and delete its profile.
    case webLaunch(testID: String)
    case webQuit(testID: String)
    /// News of the lab, for the set-up window (only after `lab.watch`).
    case lab(HelperLabNews)
}

/// `lab`: `event` is `state`, `code`, `waiting`, `claimed`, `expired`, `joined`, `declined`, `left` or `failed`.
struct HelperLabNews: Codable, Equatable {
    var event: String
    var lab: String?
    var code: String?
    var expiresInS: Int?
    var trouble: Bool?
    var told: Bool?
    var what: String?
    var reason: String?

    enum CodingKeys: String, CodingKey {
        case event, lab, code, trouble, told, what, reason
        case expiresInS = "expires_in_s"
    }
}

/// What the set-up window asks of the service about the lab. `auth`: an authorisation's external form in hex, which
/// the service asks an administrator's password with.
enum HelperLabRequest: Equatable {
    case watch, join, check, cancel
    case confirm(yes: Bool, auth: String?)
    case leave(auth: String)
}

extension ToHelper: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        func key(_ s: String) -> DynamicKey { DynamicKey(s) }
        switch try c.decode(String.self, forKey: key("type")) {
        case "service.hello": self = .serviceHello(v: try c.decode(Int.self, forKey: key("v")))
        case "capture.start":
            self = .captureStart(sessionID: try c.decode(String.self, forKey: key("session_id")), screen: try c.decode(Bool.self, forKey: key("screen")),
                                 camera: try c.decode(Bool.self, forKey: key("camera")), mic: try c.decode(Bool.self, forKey: key("mic")),
                                 fps: try c.decodeIfPresent(Int.self, forKey: key("fps")), maxDimension: try c.decodeIfPresent(Int.self, forKey: key("max_dimension")),
                                 agentClockUS: try c.decode(UInt64.self, forKey: key("agent_clock_us")), preview: try c.decodeIfPresent(Bool.self, forKey: key("preview")) ?? false,
                                 sound: try c.decodeIfPresent(Bool.self, forKey: key("sound")) ?? false,
                                 resumeAfterUserStop: try c.decodeIfPresent(Bool.self, forKey: key("resume_after_user_stop")) ?? true)
        case "capture.stop": self = .captureStop
        case "keyframe": self = .keyframe(stream: try c.decode(String.self, forKey: key("stream")))
        case "bitrate": self = .bitrate(stream: try c.decode(String.self, forKey: key("stream")), bps: try c.decode(Int.self, forKey: key("bps")))
        case "forward": self = .forward(try c.decode(HostMessage.self, forKey: key("message")))
        case "pairing.show":
            self = .pairingShow(code: try c.decode(String.self, forKey: key("code")), hostName: try c.decode(String.self, forKey: key("host_name")),
                                expiresAt: try c.decode(UInt64.self, forKey: key("expires_at")))
        case "pairing.hide": self = .pairingHide
        case "pairing.update":
            self = .pairingUpdate(state: try c.decode(HelperPairingState.self, forKey: key("state")), triesLeft: try c.decodeIfPresent(Int.self, forKey: key("tries_left")))
        case "setup.show": self = .setupShow
        case "permission.reset_done":
            self = .permissionResetDone(permission: try c.decode(String.self, forKey: key("permission")), ok: try c.decode(Bool.self, forKey: key("ok")))
        case "host.gone": self = .hostGone
        case "web.launch": self = .webLaunch(testID: try c.decode(String.self, forKey: key("test_id")))
        case "web.quit": self = .webQuit(testID: try c.decode(String.self, forKey: key("test_id")))
        case "lab": self = .lab(try HelperLabNews(from: decoder))
        case "device.state": self = .deviceState(name: try c.decode(String.self, forKey: key("name")), paired: try c.decode(Bool.self, forKey: key("paired")))
        case "indicator":
            self = .indicator(state: try c.decode(HelperIndicatorState.self, forKey: key("state")), streams: try c.decodeIfPresent([String].self, forKey: key("streams")) ?? [],
                              unrecorded: try c.decodeIfPresent([String].self, forKey: key("unrecorded")) ?? [])
        case "identify":
            self = .identify(deviceName: try c.decode(String.self, forKey: key("device_name")), testerLabel: try c.decodeIfPresent(String.self, forKey: key("tester_label")) ?? "")
        case let other:
            throw DecodingError.dataCorruptedError(forKey: key("type"), in: c, debugDescription: "unknown service message \(other)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        func put<T: Encodable>(_ k: String, _ v: T) throws { try c.encode(v, forKey: DynamicKey(k)) }
        switch self {
        case let .serviceHello(v): try put("type", "service.hello"); try put("v", v)
        case let .captureStart(sessionID, screen, camera, mic, fps, maxDimension, clock, preview, sound, resume):
            try put("type", "capture.start"); try put("session_id", sessionID); try put("screen", screen); try put("camera", camera); try put("mic", mic)
            try put("fps", fps); try put("max_dimension", maxDimension); try put("agent_clock_us", clock)   // None is `null`, as serde writes it
            if preview { try put("preview", true) }
            if sound { try put("sound", true) }
            if !resume { try put("resume_after_user_stop", false) }
        case .captureStop: try put("type", "capture.stop")
        case let .keyframe(stream): try put("type", "keyframe"); try put("stream", stream)
        case let .bitrate(stream, bps): try put("type", "bitrate"); try put("stream", stream); try put("bps", bps)
        case let .forward(message): try put("type", "forward"); try put("message", message)
        case let .pairingShow(code, hostName, expiresAt):
            try put("type", "pairing.show"); try put("code", code); try put("host_name", hostName); try put("expires_at", expiresAt)
        case .pairingHide: try put("type", "pairing.hide")
        case let .pairingUpdate(state, triesLeft):
            try put("type", "pairing.update"); try put("state", state)
            if let triesLeft { try put("tries_left", triesLeft) }
        case .setupShow: try put("type", "setup.show")
        case let .permissionResetDone(permission, ok): try put("type", "permission.reset_done"); try put("permission", permission); try put("ok", ok)
        case .hostGone: try put("type", "host.gone")
        case let .webLaunch(testID): try put("type", "web.launch"); try put("test_id", testID)
        case let .webQuit(testID): try put("type", "web.quit"); try put("test_id", testID)
        case let .lab(news): try put("type", "lab"); try news.encode(to: encoder)
        case let .deviceState(name, paired): try put("type", "device.state"); try put("name", name); try put("paired", paired)
        case let .indicator(state, streams, unrecorded):
            try put("type", "indicator"); try put("state", state)
            if !streams.isEmpty { try put("streams", streams) }
            if !unrecorded.isEmpty { try put("unrecorded", unrecorded) }
        case let .identify(deviceName, testerLabel):
            try put("type", "identify"); try put("device_name", deviceName); try put("tester_label", testerLabel)
        }
    }
}

/// The `config` / `audio` / `audioOff` text messages of a media stream (`MediaText` in media.rs).
enum HelperMediaText: Equatable {
    case config(codec: String, width: Int, height: Int, description: String)
    case audio(codec: String, rate: Int, channels: Int)
    case audioOff(reason: String)
}

extension HelperMediaText: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        func key(_ s: String) -> DynamicKey { DynamicKey(s) }
        switch try c.decode(String.self, forKey: key("type")) {
        case "config":
            self = .config(codec: try c.decode(String.self, forKey: key("codec")), width: try c.decode(Int.self, forKey: key("width")),
                           height: try c.decode(Int.self, forKey: key("height")), description: try c.decode(String.self, forKey: key("description")))
        case "audio":
            self = .audio(codec: try c.decode(String.self, forKey: key("codec")), rate: try c.decode(Int.self, forKey: key("rate")),
                          channels: try c.decode(Int.self, forKey: key("channels")))
        case "audioOff": self = .audioOff(reason: try c.decode(String.self, forKey: key("reason")))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: key("type"), in: c, debugDescription: "unsupported media text \(other)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        func put<T: Encodable>(_ k: String, _ v: T) throws { try c.encode(v, forKey: DynamicKey(k)) }
        switch self {
        case let .config(codec, width, height, description):
            try put("type", "config"); try put("codec", codec); try put("width", width); try put("height", height); try put("description", description)
        case let .audio(codec, rate, channels):
            try put("type", "audio"); try put("codec", codec); try put("rate", rate); try put("channels", channels)
        case let .audioOff(reason): try put("type", "audioOff"); try put("reason", reason)
        }
    }
}

/// Helper to service.
enum FromHelper: Equatable {
    case helperHello(v: Int, helperVersion: String, uid: UInt32, capabilities: HelperCapabilities, displayWidth: Int, displayHeight: Int)
    case captureState(device: String, status: HelperCaptureStatus, detail: String?)
    /// `capture.state` with a `code` (6.20): a stream that stopped by itself (`user_stopped`, `failed`, `interrupted`,
    /// with whether it is being started again) or came back (`resumed`).
    case captureChange(device: String, status: HelperCaptureStatus, detail: String?, code: String, resuming: Bool)
    case streamText(stream: String, text: HelperMediaText)
    /// Whether the tester is talking now, on change.
    case voice(speaking: Bool)
    case relay(HostMessage)
    /// Which permissions are allowed; sent after `helper.hello` and whenever that changes.
    case permissions(HelperPermissions)
    /// The tester typed a new name for this Mac.
    case rename(name: String)
    /// The command names this Mac can carry out.
    case controls([String])
    /// Clear this Mac's old privacy entry for the helper before it asks again.
    case lab(HelperLabRequest)
    case permissionReset(permission: String)
    /// The test Chrome is up, with its debugging port on 127.0.0.1 (6.23).
    case webLaunched(testID: String, port: Int, pid: Int32, version: String)
    case webFailed(testID: String, reason: String)
    /// The test Chrome quit by itself (not after `web.quit`).
    case webExited(testID: String)
}

extension FromHelper: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        func key(_ s: String) -> DynamicKey { DynamicKey(s) }
        switch try c.decode(String.self, forKey: key("type")) {
        case "helper.hello":
            self = .helperHello(v: try c.decode(Int.self, forKey: key("v")), helperVersion: try c.decode(String.self, forKey: key("helper_version")),
                                uid: try c.decode(UInt32.self, forKey: key("uid")), capabilities: try c.decode(HelperCapabilities.self, forKey: key("capabilities")),
                                displayWidth: try c.decode(Int.self, forKey: key("display_width")), displayHeight: try c.decode(Int.self, forKey: key("display_height")))
        case "capture.state":
            let device = try c.decode(String.self, forKey: key("device")), status = try c.decode(HelperCaptureStatus.self, forKey: key("status"))
            let detail = try c.decodeIfPresent(String.self, forKey: key("detail"))
            if let code = try c.decodeIfPresent(String.self, forKey: key("code")) {
                self = .captureChange(device: device, status: status, detail: detail, code: code, resuming: try c.decodeIfPresent(Bool.self, forKey: key("resuming")) ?? false)
            } else {
                self = .captureState(device: device, status: status, detail: detail)
            }
        case "voice": self = .voice(speaking: try c.decode(Bool.self, forKey: key("speaking")))
        case "stream.text": self = .streamText(stream: try c.decode(String.self, forKey: key("stream")), text: try c.decode(HelperMediaText.self, forKey: key("text")))
        case "helper.permissions": self = .permissions(try HelperPermissions(from: decoder))
        case "device.rename": self = .rename(name: try c.decode(String.self, forKey: key("name")))
        case "helper.controls": self = .controls(try c.decode([String].self, forKey: key("controls")))
        case "permission.reset": self = .permissionReset(permission: try c.decode(String.self, forKey: key("permission")))
        case "lab.watch": self = .lab(.watch)
        case "lab.join": self = .lab(.join)
        case "lab.check": self = .lab(.check)
        case "lab.cancel": self = .lab(.cancel)
        case "lab.confirm": self = .lab(.confirm(yes: try c.decode(Bool.self, forKey: key("yes")), auth: try c.decodeIfPresent(String.self, forKey: key("auth"))))
        case "lab.leave": self = .lab(.leave(auth: try c.decode(String.self, forKey: key("auth"))))
        case "relay": self = .relay(try c.decode(HostMessage.self, forKey: key("message")))
        case "web.launched":
            self = .webLaunched(testID: try c.decode(String.self, forKey: key("test_id")), port: try c.decode(Int.self, forKey: key("port")),
                                pid: try c.decode(Int32.self, forKey: key("pid")), version: try c.decode(String.self, forKey: key("version")))
        case "web.failed": self = .webFailed(testID: try c.decode(String.self, forKey: key("test_id")), reason: try c.decode(String.self, forKey: key("reason")))
        case "web.exited": self = .webExited(testID: try c.decode(String.self, forKey: key("test_id")))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: key("type"), in: c, debugDescription: "unknown helper message \(other)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        func put<T: Encodable>(_ k: String, _ v: T) throws { try c.encode(v, forKey: DynamicKey(k)) }
        switch self {
        case let .helperHello(v, helperVersion, uid, capabilities, w, h):
            try put("type", "helper.hello"); try put("v", v); try put("helper_version", helperVersion); try put("uid", uid)
            try put("capabilities", capabilities); try put("display_width", w); try put("display_height", h)
        case let .captureState(device, status, detail):
            try put("type", "capture.state"); try put("device", device); try put("status", status)
            if let detail { try put("detail", detail) }
        case let .captureChange(device, status, detail, code, resuming):
            try put("type", "capture.state"); try put("device", device); try put("status", status)
            if let detail { try put("detail", detail) }
            try put("code", code)
            if resuming { try put("resuming", true) }
        case let .voice(speaking): try put("type", "voice"); try put("speaking", speaking)
        case let .streamText(stream, text): try put("type", "stream.text"); try put("stream", stream); try put("text", text)
        case let .relay(message): try put("type", "relay"); try put("message", message)
        case let .permissions(p): try put("type", "helper.permissions"); try p.encode(to: encoder)
        case let .rename(name): try put("type", "device.rename"); try put("name", name)
        case let .controls(list): try put("type", "helper.controls"); try put("controls", list)
        case let .permissionReset(permission): try put("type", "permission.reset"); try put("permission", permission)
        case .lab(.watch): try put("type", "lab.watch")
        case .lab(.join): try put("type", "lab.join")
        case .lab(.check): try put("type", "lab.check")
        case .lab(.cancel): try put("type", "lab.cancel")
        case let .lab(.confirm(yes, auth)):
            try put("type", "lab.confirm"); try put("yes", yes)
            if let auth { try put("auth", auth) }
        case let .lab(.leave(auth)): try put("type", "lab.leave"); try put("auth", auth)
        case let .webLaunched(testID, port, pid, version):
            try put("type", "web.launched"); try put("test_id", testID); try put("port", port); try put("pid", pid); try put("version", version)
        case let .webFailed(testID, reason): try put("type", "web.failed"); try put("test_id", testID); try put("reason", reason)
        case let .webExited(testID): try put("type", "web.exited"); try put("test_id", testID)
        }
    }
}

enum HelperJSON {
    static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(text.utf8))
    }
    static func encode<T: Encodable>(_ value: T) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: (try? e.encode(value)) ?? Data("{}".utf8), as: UTF8.self)
    }
}

// MARK: - Machine controls (PROTOCOL.md 6.14 to 6.17)
//
// Here, not in their own file: the host project (Lab/project.yml) compiles this file by name.


/// The body of `command`.
struct CommandRequest: Codable, Equatable {
    var requestID: String
    var name: String
    var on: Bool? = nil
    var mode: String? = nil
    var device: String? = nil
    var level: Double? = nil
    var displayID: UInt32? = nil
    var bundleID: String? = nil
    var url: String? = nil
    var text: String? = nil
    var confirm: String? = nil
    var preset: PreparePreset? = nil
    var after: AfterTest? = nil
    /// `permissions.ask`: `screen`, `camera`, `mic`, `accessibility` or `input`.
    var permission: String? = nil

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case name, on, mode, device, level, permission
        case displayID = "display_id"
        case bundleID = "bundle_id"
        case url, text, confirm, preset, after
    }
}

/// `test.prepare`.
struct PreparePreset: Codable, Equatable {
    var quitApps = false
    var skipUnsaved = true
    var keep: [String]? = nil
    var dnd = false
    var volume: Double? = nil
    var brightness: Double? = nil
    /// nil leaves Bluetooth as it is.
    var bluetooth: Bool? = nil
    var hideDesktopIcons = false
    var openApp: String? = nil
    var openURL: String? = nil
    var keepAwake = false
    var emptyDownloads = false
    var clearClipboard = false

    enum CodingKeys: String, CodingKey {
        case quitApps = "quit_apps", skipUnsaved = "skip_unsaved", keep, dnd, volume, brightness, bluetooth
        case hideDesktopIcons = "hide_desktop_icons", openApp = "open_app", openURL = "open_url"
        case keepAwake = "keep_awake", emptyDownloads = "empty_downloads", clearClipboard = "clear_clipboard"
    }

    init(quitApps: Bool = false, skipUnsaved: Bool = true, keep: [String]? = nil, dnd: Bool = false, volume: Double? = nil, brightness: Double? = nil,
         bluetooth: Bool? = nil,         hideDesktopIcons: Bool = false, openApp: String? = nil, openURL: String? = nil, keepAwake: Bool = false, emptyDownloads: Bool = false,
         clearClipboard: Bool = false) {
        self.quitApps = quitApps; self.skipUnsaved = skipUnsaved; self.keep = keep; self.dnd = dnd; self.volume = volume; self.brightness = brightness; self.bluetooth = bluetooth
        self.hideDesktopIcons = hideDesktopIcons; self.openApp = openApp; self.openURL = openURL; self.keepAwake = keepAwake; self.emptyDownloads = emptyDownloads
        self.clearClipboard = clearClipboard
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ k: CodingKeys, _ d: Bool = false) throws -> Bool { try c.decodeIfPresent(Bool.self, forKey: k) ?? d }
        quitApps = try flag(.quitApps)
        skipUnsaved = try flag(.skipUnsaved, true)
        keep = try c.decodeIfPresent([String].self, forKey: .keep)
        dnd = try flag(.dnd)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume)
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness)
        bluetooth = try c.decodeIfPresent(Bool.self, forKey: .bluetooth)
        hideDesktopIcons = try flag(.hideDesktopIcons)
        openApp = try c.decodeIfPresent(String.self, forKey: .openApp)
        openURL = try c.decodeIfPresent(String.self, forKey: .openURL)
        keepAwake = try flag(.keepAwake)
        emptyDownloads = try flag(.emptyDownloads)
        clearClipboard = try flag(.clearClipboard)
    }
}

/// `test.finish`.
struct AfterTest: Codable, Equatable {
    var quitApps: [String]? = nil
    var dndOff = false
    var releaseKeepAwake = false
    var showDesktopIcons = false

    enum CodingKeys: String, CodingKey {
        case quitApps = "quit_apps", dndOff = "dnd_off", releaseKeepAwake = "release_keep_awake", showDesktopIcons = "show_desktop_icons"
    }

    init(quitApps: [String]? = nil, dndOff: Bool = false, releaseKeepAwake: Bool = false, showDesktopIcons: Bool = false) {
        self.quitApps = quitApps; self.dndOff = dndOff; self.releaseKeepAwake = releaseKeepAwake; self.showDesktopIcons = showDesktopIcons
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quitApps = try c.decodeIfPresent([String].self, forKey: .quitApps)
        dndOff = try c.decodeIfPresent(Bool.self, forKey: .dndOff) ?? false
        releaseKeepAwake = try c.decodeIfPresent(Bool.self, forKey: .releaseKeepAwake) ?? false
        showDesktopIcons = try c.decodeIfPresent(Bool.self, forKey: .showDesktopIcons) ?? false
    }
}

struct RunningApp: Codable, Equatable {
    var bundleID: String?
    var name: String
    var pid: Int32
    var active: Bool
    var hidden: Bool
    /// Unsaved changes; nil: not known.
    var unsaved: Bool?
    enum CodingKeys: String, CodingKey {
        case bundleID = "bundle_id", name, pid, active, hidden, unsaved
    }
}

struct AudioOutput: Codable, Equatable {
    var id: String
    var name: String
    var current: Bool
}

/// The body of `command.result`.
struct CommandOutcome: Codable, Equatable {
    var requestID: String
    var name: String
    var ok: Bool
    var code: String? = nil
    var reason: String? = nil
    var apps: [RunningApp]? = nil
    var outputs: [AudioOutput]? = nil
    var text: String? = nil
    enum CodingKeys: String, CodingKey {
        case requestID = "request_id", name, ok, code, reason, apps, outputs, text
    }
}

enum StepStatus: String, Codable { case ok, skipped, failed }

/// `test.progress`.
struct StepProgress: Codable, Equatable {
    var requestID: String
    var phase: String
    var step: String
    var status: StepStatus
    var index: Int
    var total: Int
    var reason: String? = nil
    var app: String? = nil
    enum CodingKeys: String, CodingKey {
        case requestID = "request_id", phase, step, status, index, total, reason, app
    }
}

struct DisplayDetails: Codable, Equatable {
    var id: UInt32
    var width: Int
    var height: Int
    var pixelWidth: Int
    var pixelHeight: Int
    var scale: Double
    var main: Bool
    var builtin: Bool
    enum CodingKeys: String, CodingKey {
        case id, width, height, pixelWidth = "pixel_width", pixelHeight = "pixel_height", scale, main, builtin
    }
}

struct WifiDetails: Codable, Equatable {
    var ssid: String? = nil
    var rssiDBm: Int? = nil
    var noiseDBm: Int? = nil
    var txRateMbps: Int? = nil
    enum CodingKeys: String, CodingKey {
        case ssid, rssiDBm = "rssi_dbm", noiseDBm = "noise_dbm", txRateMbps = "tx_rate_mbps"
    }
}

/// The helper's half of `device.info` (the service adds the MAC address, the controller and the login window).
struct SystemDetails: Codable, Equatable {
    var modelName: String? = nil
    var modelID: String? = nil
    var chip: String? = nil
    var memoryBytes: UInt64? = nil
    var osVersion: String? = nil
    var diskFreeBytes: UInt64? = nil
    var diskTotalBytes: UInt64? = nil
    var batteryPercent: Int? = nil
    var charging: Bool? = nil
    var onAC: Bool? = nil
    var wifi: WifiDetails? = nil
    var displays: [DisplayDetails]? = nil
    var capturedDisplay: UInt32? = nil
    var screenLocked: Bool? = nil
    var displayAsleep: Bool? = nil
    var onConsole: Bool? = nil
    var secureInput: Bool? = nil
    var appearance: String? = nil
    var nightShift: Bool? = nil
    var keepAwake: Bool? = nil
    var inputVolume: Double? = nil
    enum CodingKeys: String, CodingKey {
        case modelName = "model_name", modelID = "model_id", chip, memoryBytes = "memory_bytes", osVersion = "os_version"
        case diskFreeBytes = "disk_free_bytes", diskTotalBytes = "disk_total_bytes", batteryPercent = "battery_percent", charging, onAC = "on_ac"
        case wifi, displays, capturedDisplay = "captured_display", screenLocked = "screen_locked", displayAsleep = "display_asleep", onConsole = "on_console"
        case secureInput = "secure_input", appearance, nightShift = "night_shift", keepAwake = "keep_awake", inputVolume = "input_volume"
    }
}
