//
//  LabEventRules.swift
//
//  The Lab event log (docs/specs/lab.md R27): every observer action and device signal is one stamped
//  line of `T.lab.jsonl` while the take runs and `T.lab.json` once it is closed. Each line: `v`, `id`,
//  `t` (ms into the take, on the host take clock), `kind`, `device` (or none), `actor`, and a small payload.
//
//  The pattern is ChatLogRules / ReactionLogStore / QuestionLogStore (App/Recording): a live `.jsonl`
//  appended per event, a final `.json` at stop, and a recovery step that finishes the final from the live
//  file. The pure parts are here (value types, one-line encoding, parsing, ordering); `LabEventStore` is the
//  thin file runner. Foundation only, tested in Lab/Tests/LabEventRulesTests.swift.
//
import Foundation

enum LabEventKind: String, Codable, CaseIterable, Equatable {
    case markBegin = "mark.begin", markEnd = "mark.end", markErase = "mark.erase", markClear = "mark.clear"
    case talkStart = "talk.start", talkEnd = "talk.end"
    /// The observer's laser pointer: the tool on and off, and each "look here" click. Positions are in the take's
    /// `.observer.pointer` sidecar.
    case pointerOn = "pointer.on", pointerOff = "pointer.off", pointerClick = "pointer.click"
    /// Derived after the take from the tester's voice file (silence detection), not live.
    case testerSpeech = "tester.speech"
    /// Reserved now, implemented by M7 (take control): the UI logs them today.
    case controlStart = "control.start", controlClick = "control.click", controlEnd = "control.end"
    /// Never written now (network shaping is gone); kept so a take made by an earlier build still decodes.
    case networkProfile = "network.profile"
    case note
    /// Whether a recorded machine's clicks and pointer were being read at the start of the take (`status`: on or off).
    case inputState = "input.state"
    case deviceConnected = "device.connected", deviceLost = "device.lost"
    /// A capture source the tester's Mac is starting again, and it being back; its network put back by the agent.
    case captureStopped = "capture.stopped", captureResumed = "capture.resumed", networkRestored = "network.restored"
    /// The observer and a machine's Wi-Fi: the tester allowed to change it, locked again, and a switch (`detail`: minutes, or the network).
    case networkAllow = "network.allow", networkLock = "network.lock", networkSwitch = "network.switch"
    /// The observer changed the tester Mac's volume, mute, brightness or Bluetooth.
    case deviceVolume = "device.volume", deviceBrightness = "device.brightness", deviceBluetooth = "device.bluetooth"
    /// One dot of a gaze calibration (experimental, R44): where it was (`x`, `y`) and when it was on screen (`t` to `endMs`).
    case gazeCalibration = "gaze.calibration"
    case listenOn = "listen.on", listenOff = "listen.off"
    case controlRequested = "control.requested", controlDenied = "control.denied"
    case keyboardCaptured = "keyboard.captured", keyboardReleased = "keyboard.released"
    /// A Send keys chord (`detail` is its name), and text typed as key presses (never the text).
    case keysSent = "keys.sent", keysTyped = "keys.typed"
    case drawOn = "draw.on", drawOff = "draw.off"
    case qualityChanged = "quality.changed"
    /// A machine command and how it went (`command`, `ok`, `detail`), and one step of Prepare or After test.
    case command, testStep = "test.step"
    case permissionAsked = "permission.asked", permissionGranted = "permission.granted", permissionDenied = "permission.denied"
    case helperRestarted = "helper.restarted", deviceReconnected = "device.reconnected"
    case linkLost = "link.lost", linkRegained = "link.regained"
    /// The take itself. `wall` on these anchors take time to the clock on the wall (`LabLogExport`).
    case recordingStart = "recording.start", recordingPause = "recording.pause", recordingResume = "recording.resume", recordingStop = "recording.stop"
    /// Wake, Identify, Show setup and an agent update.
    case machineWake = "machine.wake", machineIdentify = "machine.identify", machineSetup = "machine.setup", agentUpdate = "agent.update"
    /// The observer asked for a calibration; how it ended (`reason`: good, fair or rough, or why it failed).
    case gazeStart = "gaze.calibration.start", gazeDone = "gaze.calibration.done", gazeFailed = "gaze.calibration.failed"
}

enum LabActor: String, Codable, Equatable { case observer, tester }

/// One stroke, in device-normalised coordinates: `points` are `[x, y]` pairs, 0 to 1, top-left origin.
struct LabMarkRecord: Codable, Equatable {
    var tool: String
    /// "#RRGGBB" (sRGB).
    var color: String
    var points: [[Double]]
}

/// The small payload. Only the fields a kind uses are written; the rest are absent from the line.
struct LabEventPayload: Codable, Equatable {
    // mark.begin / mark.end: the stroke (begin carries only its first point).
    var tool: String?
    var color: String?
    var points: [[Double]]?
    /// mark.erase: every stroke still on the screen after the erase (a move or resize counts as one).
    var marks: [LabMarkRecord]?
    // talk.*: a device id, or "all".
    var target: String?
    // talk.* to several but not through one id: the machines talked to (`target` stays "all"). Missing: `target` says it,
    // and "all" means everyone, as older takes wrote it.
    var targets: [String]?
    // control.*: where, and which button ("left" or "right"), in 0 to 1 device coordinates.
    var x: Double?
    var y: Double?
    var button: String?
    // note: the text lives in notes.jsonl.
    var noteID: String?
    // device.lost, device.connected
    var reason: String?
    // capture.*: screen, sound, camera or mic (capture.stopped keeps the wire code in `detail`).
    var source: String?
    // network.restored: how long it was off (its sentence is `detail`).
    var offSeconds: Int?
    // device.volume, device.brightness: 0 to 1, and (volume) muted.
    var level: Double?
    var muted: Bool?
    // device.bluetooth: true when turned on.
    var on: Bool?
    // tester.speech: the span's end (`t` is its start), ms into the take.
    var endMs: Int?
    // command, test.step, permission.*: see `LabActionLog`.
    var command: String?
    var ok: Bool?
    var code: String?
    var detail: String?
    var step: String?
    var status: String?
    /// Milliseconds since 1970, when the event was logged as it happened.
    var wall: Int?

    init() {}
}

struct LabEvent: Codable, Equatable, Identifiable {
    static let schemaVersion = 1

    var v: Int = LabEvent.schemaVersion
    var id: String
    /// Milliseconds into the take (host take clock, pauses removed).
    var t: Int
    var kind: LabEventKind
    var device: String?
    var actor: LabActor
    var payload: LabEventPayload
}

enum LabEventRules {
    /// Who does it: the observer in the control room, or the tester's device.
    static func actor(for kind: LabEventKind) -> LabActor {
        switch kind {
        case .testerSpeech, .deviceConnected, .deviceLost, .gazeCalibration, .gazeDone, .gazeFailed, .deviceReconnected, .helperRestarted,
             .linkLost, .linkRegained, .inputState, .permissionGranted, .permissionDenied, .captureStopped, .captureResumed, .networkRestored: return .tester
        default: return .observer
        }
    }

    static func make(_ kind: LabEventKind, at ms: Int, device: String? = nil, id: String = UUID().uuidString,
                     payload: LabEventPayload = LabEventPayload()) -> LabEvent {
        LabEvent(id: id, t: max(0, ms), kind: kind, device: device, actor: actor(for: kind), payload: payload)
    }

    // MARK: Constructors (the payload shapes live here, once)

    static func mark(_ kind: LabEventKind, at ms: Int, device: String, stroke: LabMarkRecord) -> LabEvent {
        var p = LabEventPayload()
        p.tool = stroke.tool; p.color = stroke.color; p.points = stroke.points
        return make(kind, at: ms, device: device, payload: p)
    }

    static func markErase(at ms: Int, device: String, remaining: [LabMarkRecord]) -> LabEvent {
        var p = LabEventPayload()
        p.marks = remaining
        return make(.markErase, at: ms, device: device, payload: p)
    }

    static func markClear(at ms: Int, device: String) -> LabEvent { make(.markClear, at: ms, device: device) }

    static func talk(_ on: Bool, target: String, at ms: Int, targets: [String]? = nil) -> LabEvent {
        var p = LabEventPayload(); p.target = target; p.targets = targets
        return make(on ? .talkStart : .talkEnd, at: ms, device: target == allTarget ? nil : target, payload: p)
    }

    /// The talk to these machines: one is its own `target`, several are listed (never "all" by itself, which would
    /// say the machines left out were talked to).
    static func talk(_ on: Bool, to ids: [String], at ms: Int) -> LabEvent {
        ids.count == 1 ? talk(on, target: ids[0], at: ms) : talk(on, target: allTarget, at: ms, targets: ids.sorted())
    }

    /// Whether an event is about this machine: its own, one about everyone, or a talk that lists it.
    static func concerns(_ e: LabEvent, device: String) -> Bool {
        if let list = e.payload.targets { return list.contains(device) }
        return e.device == nil || e.device == device
    }

    /// One machine left a talk that goes on for the others (it stopped answering).
    static func talkDropped(_ device: String, at ms: Int) -> LabEvent {
        var e = talk(false, target: device, at: ms)
        e.payload.reason = droppedReason
        return e
    }

    static let droppedReason = "dropped"

    /// Talk-back to every device at once.
    static let allTarget = "all"

    /// `device` is the tester the note was tagged to (`LabNoteTagRules`), nil for a note about the whole session.
    static func note(id: String, at ms: Int, device: String? = nil) -> LabEvent {
        var p = LabEventPayload(); p.noteID = id
        return make(.note, at: ms, device: device, payload: p)
    }

    static func device(connected: Bool, reason: String?, at ms: Int, device: String) -> LabEvent {
        var p = LabEventPayload(); p.reason = reason
        return make(connected ? .deviceConnected : .deviceLost, at: ms, device: device, payload: p)
    }

    static func captureStopped(source: String, code: String?, at ms: Int, device: String) -> LabEvent {
        var p = LabEventPayload(); p.source = source; p.detail = code
        return make(.captureStopped, at: ms, device: device, payload: p)
    }

    static func captureResumed(source: String, at ms: Int, device: String) -> LabEvent {
        var p = LabEventPayload(); p.source = source
        return make(.captureResumed, at: ms, device: device, payload: p)
    }

    static func networkRestored(detail: String, offSeconds: Int?, at ms: Int, device: String) -> LabEvent {
        var p = LabEventPayload(); p.detail = detail; p.offSeconds = offSeconds
        return make(.networkRestored, at: ms, device: device, payload: p)
    }

    static func network(_ request: LabNetworkRequest, at ms: Int, device: String) -> LabEvent {
        switch request {
        case .allow(let minutes): return simple(.networkAllow, at: ms, device: device, detail: String(minutes))
        case .lockNow: return simple(.networkLock, at: ms, device: device)
        case .switchTo(let ssid): return simple(.networkSwitch, at: ms, device: device, detail: ssid)
        }
    }

    static func volume(level: Double, muted: Bool, at ms: Int, device: String) -> LabEvent {
        var p = LabEventPayload(); p.level = level; p.muted = muted
        return make(.deviceVolume, at: ms, device: device, payload: p)
    }

    static func brightness(level: Double, at ms: Int, device: String) -> LabEvent {
        var p = LabEventPayload(); p.level = level
        return make(.deviceBrightness, at: ms, device: device, payload: p)
    }

    static func bluetooth(on: Bool, at ms: Int, device: String) -> LabEvent {
        var p = LabEventPayload(); p.on = on
        return make(.deviceBluetooth, at: ms, device: device, payload: p)
    }

    static func control(_ kind: LabEventKind, at ms: Int, device: String, x: Double? = nil, y: Double? = nil,
                        button: String? = nil) -> LabEvent {
        var p = LabEventPayload(); p.x = x; p.y = y; p.button = button
        return make(kind, at: ms, device: device, payload: p)
    }

    static func pointer(_ kind: LabEventKind, at ms: Int, device: String, x: Double? = nil, y: Double? = nil) -> LabEvent {
        var p = LabEventPayload(); p.x = x; p.y = y
        return make(kind, at: ms, device: device, payload: p)
    }

    static func inputState(_ status: String, at ms: Int, device: String) -> LabEvent {
        var p = LabEventPayload(); p.status = status
        return make(.inputState, at: ms, device: device, payload: p)
    }

    /// An event that is just its kind and, at most, a word or two.
    static func simple(_ kind: LabEventKind, at ms: Int, device: String? = nil, detail: String? = nil, reason: String? = nil) -> LabEvent {
        var p = LabEventPayload(); p.detail = detail; p.reason = reason
        return make(kind, at: ms, device: device, payload: p)
    }

    static func category(_ e: LabEvent) -> LabEventCategory {
        switch e.kind {
        case .note: return .note
        case .talkStart, .talkEnd: return .talk
        case .listenOn, .listenOff: return .listen
        case .controlRequested, .controlDenied, .controlStart, .controlClick, .controlEnd: return .control
        case .keyboardCaptured, .keyboardReleased, .keysSent, .keysTyped: return .keyboard
        case .pointerOn, .pointerOff, .pointerClick: return .pointer
        case .markBegin, .markEnd, .markErase, .markClear, .drawOn, .drawOff: return .draw
        case .deviceVolume, .deviceBrightness, .deviceBluetooth, .qualityChanged: return .display
        case .command: return LabCapability(rawValue: e.payload.command ?? "").map { LabActionLog.category($0) } ?? .device
        case .testStep: return .test
        case .inputState, .permissionAsked, .permissionGranted, .permissionDenied: return .permission
        case .deviceConnected, .deviceLost, .deviceReconnected, .helperRestarted, .linkLost, .linkRegained, .networkProfile,
             .machineWake, .machineIdentify, .machineSetup, .agentUpdate, .captureStopped, .captureResumed, .networkRestored,
             .networkAllow, .networkLock, .networkSwitch: return .device
        case .recordingStart, .recordingPause, .recordingResume, .recordingStop: return .recording
        case .testerSpeech: return .speech
        case .gazeCalibration, .gazeStart, .gazeDone, .gazeFailed: return .gaze
        }
    }

    // `gazeCalibration` is the hook for the calibration's own events; new gaze actions add a kind and a category above.
    static func gazeCalibration(device: String, x: Double, y: Double, startMs: Int, endMs: Int) -> LabEvent {
        var p = LabEventPayload(); p.x = x; p.y = y; p.endMs = endMs
        return make(.gazeCalibration, at: startMs, device: device, payload: p)
    }

    /// `.gazeStart`, `.gazeDone` or `.gazeFailed`.
    static func gaze(_ kind: LabEventKind, at ms: Int, device: String, reason: String? = nil) -> LabEvent {
        var p = LabEventPayload(); p.reason = reason
        return make(kind, at: ms, device: device, payload: p)
    }

    static func speech(device: String, startMs: Int, endMs: Int) -> LabEvent {
        var p = LabEventPayload(); p.endMs = endMs
        return make(.testerSpeech, at: startMs, device: device, payload: p)
    }

    // MARK: Encoding

    private static func encoder(pretty: Bool) -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return e
    }

    /// One event as one line of the `.jsonl` (no newline inside).
    static func jsonLine(_ event: LabEvent) -> Data? { try? encoder(pretty: false).encode(event) }

    /// Events from `.jsonl` content; a line that does not decode (a truncated last line after a crash) is skipped.
    static func parseLines(_ data: Data) -> [LabEvent] {
        let d = JSONDecoder()
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? d.decode(LabEvent.self, from: Data($0)) }
    }

    static func encodeList(_ events: [LabEvent]) -> Data? { try? encoder(pretty: true).encode(sorted(events)) }

    /// An event of a kind this build does not know (an older take's `task.*`) is left out, not a reason to lose the list.
    static func decodeList(_ data: Data) -> [LabEvent]? {
        (try? JSONDecoder().decode([Lossy].self, from: data))?.compactMap(\.event)
    }

    private struct Lossy: Decodable {
        var event: LabEvent?
        init(from decoder: Decoder) throws { event = try? LabEvent(from: decoder) }
    }

    /// Time order; events at the same millisecond keep the order they were written.
    static func sorted(_ events: [LabEvent]) -> [LabEvent] {
        events.enumerated().sorted { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }
            .map(\.element)
    }

    /// The events of one device and the ones that belong to nobody in particular (notes, talk to all).
    static func forDevice(_ events: [LabEvent], device: String) -> [LabEvent] {
        events.filter { concerns($0, device: device) }
    }
}
