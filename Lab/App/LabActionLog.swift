//
//  LabActionLog.swift
//
//  Every action as a take event: what a `LabCommand` becomes in the log (kind, a short safe detail), the categories the
//  Moments list and the export filter by, and the words for the events that carry a command. Text typed or put on a
//  clipboard is never kept, and a web address keeps only its host. Foundation only; tested in Lab/Tests/LabActionLogTests.swift.
//
import Foundation

enum LabEventCategory: String, CaseIterable, Hashable {
    case note, talk, listen, control, keyboard, pointer, draw, display, power, apps, test, device, permission, recording, speech, gaze
    /// Not an event's: the trouble spots beside the moments.
    case trouble
    /// Not an event's either: the take's sections (LW9).
    case section

    var title: String {
        switch self {
        case .note: return "Notes"
        case .talk: return "Talk"
        case .listen: return "Listen"
        case .control: return "Control"
        case .keyboard: return "Keys and clipboard"
        case .pointer: return "Pointer"
        case .draw: return "Draw"
        case .display: return "Sound and display"
        case .power: return "Power"
        case .apps: return "Apps"
        case .test: return "Prepare and finish"
        case .device: return "Machine and link"
        case .permission: return "Permissions"
        case .recording: return "Recording"
        case .speech: return "Speech"
        case .gaze: return "Gaze"
        case .trouble: return "Trouble spots"
        case .section: return "Sections"
        }
    }
}

/// What one command becomes in the log.
struct LabCommandEntry: Equatable {
    var kind: LabEventKind
    var category: LabEventCategory
    /// Never the text typed or on a clipboard, never more of an address than its host.
    var detail: String?
    /// The app asks this by itself (to fill a menu), so it is not an action anyone took: not logged.
    var automatic = false
}

enum LabActionLog {
    static func entry(for command: LabCommand) -> LabCommandEntry {
        func made(_ category: LabEventCategory, _ detail: String? = nil, kind: LabEventKind = .command, automatic: Bool = false) -> LabCommandEntry {
            LabCommandEntry(kind: kind, category: category, detail: detail, automatic: automatic)
        }
        func onOff(_ on: Bool) -> String { on ? "on" : "off" }
        switch command {
        case .lock, .displaySleep, .displayWake, .powerMode, .sleep, .restart, .shutDown, .logOut: return made(.power)
        case .keepAwake(let on): return made(.power, onOff(on))
        case .listApps: return made(.apps, automatic: true)
        case .openApp(let b), .quitApp(let b), .forceQuitApp(let b): return made(.apps, b)
        case .hideOtherApps(let b): return made(.apps, b)
        case .openURL(let url): return made(.apps, host(of: url))
        case .nightShift(let on): return made(.display, onOff(on))
        case .appearance(let mode): return made(.display, mode.rawValue)
        case .selectDisplay(let id): return made(.display, String(id))
        case .listAudioOutputs: return made(.display, automatic: true)
        case .setAudioOutput(let id): return made(.display, id)
        case .setInputVolume(let level): return made(.display, "\(Int((level * 100).rounded()))%")
        case .doNotDisturb(let on): return made(.display, onOff(on))
        case .typeText, .setClipboard, .getClipboard: return made(.keyboard)
        case .prepare, .finish: return made(.test)
        case .askPermission(let p): return made(.permission, p.wireName, kind: .permissionAsked)
        }
    }

    static func category(_ capability: LabCapability) -> LabEventCategory {
        switch capability {
        case .powerLock, .powerDisplaySleep, .powerSleep, .powerRestart, .powerShutdown, .powerLogOut, .powerKeepAwake, .powerMode, .powerDisplayWake: return .power
        case .appsList, .appsOpen, .appsOpenURL, .appsQuit, .appsForceQuit, .appsHideOthers: return .apps
        case .displayNightShift, .displayAppearance, .displaySelect, .audioListOutputs, .audioSetOutput, .audioSetInputVolume,
             .focusDND, .systemAudio, .preview, .bluetooth: return .display
        case .typeText, .clipboardSet, .clipboardGet: return .keyboard
        case .testPrepare, .testFinish: return .test
        case .permissionsAsk: return .permission
        case .pointer: return .pointer
        }
    }

    static func host(of url: String) -> String? { URLComponents(string: url)?.host }

    /// The reason a failed command gave is kept, except where the reason could quote what was typed, copied or opened.
    static func keepsReason(_ command: LabCommand) -> Bool {
        switch command {
        case .typeText, .setClipboard, .getClipboard, .openURL: return false
        default: return true
        }
    }

    /// The event for a command that was sent. `result` nil: asked, with no answer to report (the take stops first).
    static func event(for command: LabCommand, result: CommandOutcome?, at ms: Int, device: String) -> LabEvent {
        let entry = entry(for: command)
        var p = LabEventPayload()
        p.command = command.name
        p.detail = entry.detail
        if let result {
            p.ok = result.ok
            if !result.ok {
                p.code = result.code
                if keepsReason(command) { p.reason = result.reason }
            } else if case .askPermission = command {
                p.status = result.text
            }
        }
        return LabEventRules.make(entry.kind, at: ms, device: device, payload: p)
    }

    static func step(_ step: StepProgress, at ms: Int, device: String) -> LabEvent {
        var p = LabEventPayload()
        p.command = "test.\(step.phase)"
        p.step = step.step
        p.status = step.status.rawValue
        p.reason = step.reason
        p.detail = step.app
        return LabEventRules.make(.testStep, at: ms, device: device, payload: p)
    }

    // MARK: Words

    static func permissionName(_ wire: String?) -> String {
        wire.flatMap(SetupPermission.init(wireName:))?.name ?? "a permission"
    }

    private static func appName(_ bundleID: String?) -> String {
        guard let bundleID, !bundleID.isEmpty else { return "an app" }
        return LabKnownApps.name(bundleID)
    }

    /// "Locked the screen of Lab-01". A failure adds why.
    static func words(_ e: LabEvent, who: String) -> String {
        let p = e.payload
        var text: String
        switch LabCapability(rawValue: p.command ?? "") {
        case .powerLock: text = "Locked the screen of \(who)"
        case .powerDisplaySleep: text = "Put the display of \(who) to sleep"
        case .powerSleep: text = "Put \(who) to sleep"
        case .powerRestart: text = "Restarted \(who)"
        case .powerShutdown: text = "Shut down \(who)"
        case .powerLogOut: text = "Logged out \(who)"
        case .powerMode: text = "Changed the power mode of \(who)"
        case .powerDisplayWake: text = "Woke the screen of \(who)"
        case .powerKeepAwake: text = "Keep awake \(p.detail ?? "on") for \(who)"
        case .appsOpen: text = "Opened \(appName(p.detail)) on \(who)"
        case .appsOpenURL: text = "Opened \(p.detail ?? "an address") on \(who)"
        case .appsQuit: text = "Quit \(appName(p.detail)) on \(who)"
        case .appsForceQuit: text = "Force quit \(appName(p.detail)) on \(who)"
        case .appsHideOthers: text = "Hid other apps on \(who)"
        case .appsList: text = "Listed the apps of \(who)"
        case .displayNightShift: text = "Night Shift \(p.detail ?? "") on \(who)"
        case .displayAppearance: text = "Set \(who) to the \(p.detail ?? "") appearance"
        case .displaySelect: text = "Showed display \(p.detail ?? "") of \(who)"
        case .audioListOutputs: text = "Listed the sound outputs of \(who)"
        case .audioSetOutput: text = "Changed the sound output of \(who)"
        case .audioSetInputVolume: text = "Set the input volume of \(who) to \(p.detail ?? "")"
        case .focusDND: text = "Do Not Disturb \(p.detail ?? "") on \(who)"
        case .typeText: text = "Typed text on \(who)"
        case .clipboardSet: text = "Sent the clipboard to \(who)"
        case .clipboardGet: text = "Copied the clipboard of \(who)"
        case .testPrepare: text = "Prepared \(who) for the test"
        case .testFinish: text = "Turned \(who) back after the test"
        case .permissionsAsk, .preview, .systemAudio, .pointer, .bluetooth, nil: text = "Sent \(p.command ?? "a command") to \(who)"
        }
        if p.ok == nil { text = "Asked: " + text.prefix(1).lowercased() + text.dropFirst() }
        if p.ok == false { text += " (failed: \(p.reason ?? p.code ?? "no reason given"))" }
        return text
    }
}
