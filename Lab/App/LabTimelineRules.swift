//
//  LabTimelineRules.swift
//
//  The read side of a take for the Sessions player (docs/specs/lab.md R30): the events and the notes merged into one
//  timeline beside the video, each line in plain words, and which line is current at a moment. Pure; tested.
//
import Foundation

struct LabTimelineItem: Equatable, Identifiable {
    var id: String
    var ms: Int
    /// An SF Symbol name.
    var symbol: String
    var text: String
    var device: String?
    var isNote: Bool
    var category: LabEventCategory = .note
    var group: LabMomentGroup = .note
    /// A tagged note's tag, and whether words were typed for it.
    var mark: LabNoteMark? = nil
    var hasWords = true
    /// A talk to several machines: the ones it was to. The line is shown for those only.
    var targets: [String]? = nil
    /// Who wrote a note of a web session's crew.
    var author: String? = nil

    /// Whether the chip for `group` shows this line. A tagged note with words is also a note.
    func matches(_ focus: LabMomentGroup) -> Bool {
        focus == .note && mark != nil ? hasWords : group == focus
    }
}

enum LabTimelineRules {
    /// Events and notes in time order. `deviceNames` maps a device id to the name people know it by.
    /// `note` events are folded into the note itself (they say "a note exists here"; the text is in notes.jsonl).
    /// Strokes show once, when they end; `mark.begin` is the log's, not the person's.
    /// `speakerNames` (the tester labels, by device id) name who spoke: "Ana spoke", not the machine.
    static func items(events: [LabEvent], notes: [ScreenroomNote], deviceNames: [String: String],
                      speakerNames: [String: String] = [:], marks: [UUID: LabNoteMark] = [:]) -> [LabTimelineItem] {
        var out: [LabTimelineItem] = []
        var lastGazeEnd: [String: Int] = [:]
        // A note's tester (the `note` event's device) is where the note is shown; notes with none are about the session.
        var noteDevice: [String: String] = [:]
        for e in events where e.kind == .note { if let id = e.payload.noteID, let d = e.device { noteDevice[id] = d } }
        for e in events {
            if e.kind == .markBegin || e.kind == .note { continue }
            // "Being read" is the normal case, and a refused permission already has its own line.
            if e.kind == .inputState, e.payload.status != "off" || events.contains(where: { $0.kind == .permissionDenied && $0.device == e.device && $0.payload.detail == "input" }) { continue }
            if e.kind == .gazeCalibration {
                // Nine dots are one calibration: one line, where the first dot came up.
                let key = e.device ?? ""
                let previous = lastGazeEnd[key]
                lastGazeEnd[key] = e.payload.endMs ?? e.t
                if let previous, e.t - previous < 3000 { continue }
            }
            out.append(LabTimelineItem(id: e.id, ms: e.t, symbol: symbol(for: e),
                                       text: describe(e, deviceNames: e.kind == .testerSpeech ? deviceNames.merging(speakerNames) { $1 } : deviceNames), device: e.device, isNote: false,
                                       category: LabEventRules.category(e), group: LabMomentGroup.of(e), targets: e.payload.targets))
        }
        for n in notes {
            // The `note` event is skipped above; the note itself is the one line (and shows even if its event was lost).
            let mark = marks[n.id]
            out.append(LabTimelineItem(id: n.id.uuidString, ms: n.atMs, symbol: mark?.tag.symbol ?? "note.text", text: mark?.line(n.text) ?? n.text,
                                       device: noteDevice[n.id.uuidString], isNote: true, group: mark == nil ? .note : .tag, mark: mark,
                                       hasWords: !n.text.isEmpty, author: n.author))
        }
        return out.enumerated().sorted { $0.element.ms != $1.element.ms ? $0.element.ms < $1.element.ms : $0.offset < $1.offset }
            .map(\.element)
    }

    /// Where each of one tester's sections begins, by its name. They are the take's own file, not logged events.
    static func sectionItems(_ spans: [LabSectionSpan], device: String?) -> [LabTimelineItem] {
        spans.enumerated().map { index, span in
            LabTimelineItem(id: "section-\(index)", ms: Int((span.from * 1000).rounded()), symbol: "text.line.first.and.arrowtriangle.forward",
                            text: span.name, device: device, isNote: false, category: .section, group: .section)
        }
    }

    /// A command's glyph is its category's.
    static func symbol(for event: LabEvent) -> String {
        guard event.kind == .command else { return symbol(for: event.kind) }
        switch LabEventRules.category(event) {
        case .power: return "power"
        case .apps: return "square.grid.2x2"
        case .display: return "slider.horizontal.3"
        case .keyboard: return "doc.on.clipboard"
        case .test: return "checklist"
        default: return symbol(for: event.kind)
        }
    }

    static func symbol(for kind: LabEventKind) -> String {
        switch kind {
        case .markBegin, .markEnd: return "pencil.tip"
        case .markErase, .markClear: return "eraser"
        case .talkStart, .talkEnd: return "mic.fill"
        case .testerSpeech: return "waveform"
        case .pointerOn, .pointerOff, .pointerClick: return "smallcircle.filled.circle"
        case .controlStart, .controlClick, .controlEnd: return "cursorarrow.click"
        case .networkProfile: return "network"
        case .note: return "note.text"
        case .deviceConnected, .deviceLost: return "display"
        case .inputState: return "keyboard"
        case .captureStopped: return "rectangle.on.rectangle.slash"
        case .captureResumed: return "rectangle.on.rectangle"
        case .networkRestored, .networkSwitch: return "wifi"
        case .networkAllow: return "lock.open"
        case .networkLock: return "lock"
        case .gazeCalibration: return "scope"
        case .gazeStart, .gazeDone, .gazeFailed: return "eye"
        case .deviceVolume: return "speaker.wave.2"
        case .deviceBrightness: return "sun.max"
        case .deviceBluetooth: return "dot.radiowaves.left.and.right"
        case .listenOn: return "headphones"
        case .listenOff: return "headphones.circle"
        case .controlRequested: return "cursorarrow"
        case .controlDenied: return "cursorarrow.slash"
        case .keyboardCaptured, .keyboardReleased, .keysSent, .keysTyped: return "keyboard"
        case .drawOn, .drawOff: return "pencil.tip.crop.circle"
        case .qualityChanged: return "dial.medium"
        case .command: return "terminal"
        case .testStep: return "checklist"
        case .permissionAsked: return "hand.raised"
        case .permissionGranted: return "checkmark.shield"
        case .permissionDenied: return "exclamationmark.shield"
        case .helperRestarted: return "arrow.clockwise"
        case .deviceReconnected: return "display"
        case .linkLost: return "wifi.slash"
        case .linkRegained: return "wifi"
        case .recordingStart: return "record.circle"
        case .recordingPause: return "pause.circle"
        case .recordingResume: return "play.circle"
        case .recordingStop: return "stop.circle"
        case .machineWake: return "sunrise"
        case .machineIdentify: return "tag"
        case .machineSetup: return "gearshape"
        case .agentUpdate: return "arrow.down.circle"
        }
    }

    static func describe(_ e: LabEvent, deviceNames: [String: String]) -> String {
        func name(_ id: String?) -> String {
            guard let id else { return "everyone" }
            return id == LabEventRules.allTarget ? "everyone" : (deviceNames[id] ?? "a device")
        }
        let who = e.device.map { deviceNames[$0] ?? "a device" } ?? "the control room"
        /// "everyone" only when nobody was left out.
        func talked() -> String {
            guard let ids = e.payload.targets else { return name(e.payload.target ?? e.device) }
            if !deviceNames.isEmpty, Set(ids).isSuperset(of: deviceNames.keys) { return "everyone" }
            let names = ids.map { name($0) }.sorted()
            return names.count < 2 ? names.first ?? "nobody" : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
        switch e.kind {
        case .markBegin, .markEnd:
            let tool = e.payload.tool.map { toolWord($0) } ?? "mark"
            return "Drew \(tool) on \(who)"
        case .markErase: return "Rubbed out a mark on \(who)"
        case .markClear: return "Cleared the marks on \(who)"
        case .talkStart: return "Started talking to \(talked())"
        case .talkEnd: return "Stopped talking to \(talked())"
        case .pointerOn: return "Started pointing on \(who)"
        case .pointerOff: return "Stopped pointing on \(who)"
        case .pointerClick: return "Pointed \u{201C}look here\u{201D} on \(who)"
        case .testerSpeech:
            let seconds = max(0, ((e.payload.endMs ?? e.t) - e.t) / 1000)
            return "\(who) spoke for \(seconds) s"
        case .controlStart: return "Took control of \(who)"
        case .controlClick: return "Clicked on \(who)"
        case .controlEnd: return "Gave control of \(who) back"
        case .networkProfile: return "\(who): network changed (an older take)"
        case .note: return "Note"
        case .inputState: return "\(who): clicks and pointer " + (e.payload.status == "off" ? "are not being read" : "are being read")
        case .deviceConnected: return "\(who) connected"
        case .deviceLost: return "\(who) lost" + (e.payload.reason.map { " (\($0))" } ?? "")
        case .captureStopped: return LabResumeRules.logStopped(machine: who, source: e.payload.source ?? "capture", code: e.payload.detail)
        case .captureResumed: return LabResumeRules.logResumed(machine: who, source: e.payload.source ?? "capture")
        case .networkRestored: return LabResumeRules.networkRestored(machine: who, detail: e.payload.detail ?? "", offSeconds: e.payload.offSeconds)
        case .networkAllow: return LabNetworkRules.logAllowed(machine: who, minutes: e.payload.detail ?? "\(LabNetworkRules.allowMinutes)")
        case .networkLock: return LabNetworkRules.logLocked(machine: who)
        case .networkSwitch: return LabNetworkRules.logSwitch(machine: who, ssid: e.payload.detail ?? "another network")
        case .gazeCalibration: return "Gaze calibration on \(who) (experimental)"
        case .gazeStart: return "Asked \(who) to calibrate gaze (experimental)"
        case .gazeDone: return "Gaze ready on \(who): \(e.payload.reason ?? "calibrated") (experimental)"
        case .gazeFailed: return "Gaze calibration failed on \(who)" + (e.payload.reason.map { ": \($0)" } ?? "") + " (experimental)"
        case .deviceVolume:
            return e.payload.muted == true ? "Muted the sound of \(who)" : "Set the volume of \(who) to \(LabLevelRules.percent(e.payload.level ?? 0))"
        case .deviceBrightness: return "Set the brightness of \(who) to \(LabLevelRules.percent(e.payload.level ?? 0))"
        case .deviceBluetooth: return "Turned Bluetooth \(e.payload.on == true ? "on" : "off") on \(who)"
        case .listenOn: return "Started listening to \(who)"
        case .listenOff: return "Stopped listening to \(who)"
        case .controlRequested: return "Asked for control of \(who)"
        case .controlDenied:
            return e.payload.reason == "cancelled" ? "Cancelled asking for control of \(who)"
                : "Control of \(who) was refused" + (e.payload.reason.map { ": \($0)" } ?? "")
        case .keyboardCaptured: return "Keyboard and pointer went to \(who)"
        case .keyboardReleased: return "Keyboard and pointer came back from \(who)"
        case .keysSent: return "Sent \(e.payload.detail ?? "keys") to \(who)"
        case .keysTyped: return "Typed text on \(who)"
        case .drawOn: return "Started drawing on \(who)"
        case .drawOff: return "Stopped drawing on \(who)"
        case .qualityChanged: return "Set the picture quality of \(who) to \(e.payload.detail ?? "another")"
        case .command: return LabActionLog.words(e, who: who)
        case .testStep:
            let what = (e.payload.step ?? "step").replacingOccurrences(of: "_", with: " ")
            return "\(who): \(what)\(e.payload.detail.map { " (\($0))" } ?? "") \(e.payload.status ?? "")" + (e.payload.reason.map { ": \($0)" } ?? "")
        case .permissionAsked:
            let asked = "Asked on \(who) for \(LabActionLog.permissionName(e.payload.detail))"
            if e.payload.ok == false { return asked + " (failed: \(e.payload.reason ?? e.payload.code ?? "no reason given"))" }
            return asked + (e.payload.status.map { " (\($0))" } ?? "")
        case .permissionGranted: return "\(who) allowed \(LabActionLog.permissionName(e.payload.detail))"
        case .permissionDenied: return "\(who) does not allow \(LabActionLog.permissionName(e.payload.detail))"
        case .helperRestarted: return "The helper on \(who) restarted"
        case .deviceReconnected: return "\(who): \(e.payload.detail ?? "device") reconnected"
        case .linkLost: return "Lost the link to \(who)" + (e.payload.reason.map { " (\($0))" } ?? "")
        case .linkRegained: return "The link to \(who) is back"
        case .recordingStart: return "Recording started"
        case .recordingPause: return "Recording paused"
        case .recordingResume: return "Recording resumed"
        case .recordingStop: return "Recording stopped" + (e.payload.reason.map { " (\($0))" } ?? "")
        case .machineWake: return "Sent wake to \(who)"
        case .machineIdentify: return "Showed the name on \(who)"
        case .machineSetup: return "Opened the set-up window on \(who)"
        case .agentUpdate: return "Updated the agent on \(who)"
        }
    }

    private static func toolWord(_ tool: String) -> String {
        switch tool {
        case "arrow": return "an arrow"
        case "pen": return "a line"
        case "highlighter": return "a highlight"
        default: return "a mark"
        }
    }

    /// The index of the last item at or before `ms`, nil before the first.
    static func currentIndex(in items: [LabTimelineItem], atMs ms: Int) -> Int? {
        items.lastIndex { $0.ms <= ms }
    }

    /// Items for one device plus the ones for nobody in particular (notes, talk to all).
    static func filtered(_ items: [LabTimelineItem], device: String?) -> [LabTimelineItem] {
        guard let device else { return items }
        return items.filter { $0.targets?.contains(device) ?? ($0.device == nil || $0.device == device) }
    }
}

/// What a take on disk offers the player.
struct LabTakeContents: Equatable {
    struct DeviceTracks: Equatable, Identifiable {
        /// The device's name in file names (the folder under "Take N layers").
        var folderName: String
        var screenFile: URL?
        var cameraFile: URL?
        var micFile: URL?
        /// What the tester's Mac played (stereo).
        var soundFile: URL? = nil
        var id: String { folderName }
    }
    var name: String
    var devices: [DeviceTracks]
    var controlRoomVoice: URL?
}

enum LabPlayerRules {
    /// Whether a device has anything to play.
    static func isPlayable(_ d: LabTakeContents.DeviceTracks) -> Bool { d.screenFile != nil || d.cameraFile != nil }

    /// Where the playhead sits when a take opens: the first time the screen has a picture.
    static func openingMs(screenStartMs: Int, totalMs: Int) -> Int {
        screenStartMs > 0 && screenStartMs < totalMs ? screenStartMs : 0
    }

    /// Before the screen's first picture the player holds that picture still; this says so. nil from then on (and for a
    /// gap too short to notice).
    static func screenStartsNote(currentMs: Int, screenStartMs: Int) -> String? {
        guard screenStartMs >= 500, currentMs < screenStartMs else { return nil }
        return "Screen starts at \(ChatLogRules.clock(ms: screenStartMs))"
    }

    /// The seek bar's time label: "1:05 / 12:30".
    static func timeLabel(currentMs: Int, totalMs: Int) -> String {
        "\(ChatLogRules.clock(ms: currentMs)) / \(ChatLogRules.clock(ms: totalMs))"
    }

    /// The tester's spans in a window, for the thin speech lane under the seek bar, as fractions of `totalMs`.
    static func laneFractions(spans: [(start: Int, end: Int)], totalMs: Int) -> [ClosedRange<Double>] {
        guard totalMs > 0 else { return [] }
        return spans.map { min(1, Double($0.start) / Double(totalMs))...min(1, Double(max($0.end, $0.start)) / Double(totalMs)) }
    }
}
