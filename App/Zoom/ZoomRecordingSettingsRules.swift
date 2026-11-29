//
//  ZoomRecordingSettingsRules.swift
//  Greenroom
//
//  The pure part of "Zoom recording" in Settings, Devices, Recording (spec
//  docs/specs/zoom-recording-settings.md): the two account settings Greenroom
//  edits (Record to computer files, Play voice prompt for), how Zoom's
//  GET /users/me/settings answer is read, the PATCH body (only the changed
//  field), what a read back proves, the sentences, and the group's state
//  machine. Foundation only; the network is ZoomRESTAccess's.
//
import Foundation

enum ZoomRecordingSettingsRules {
    /// `recording.recording_notification_for_zoom_client.play_voice_prompt`:
    /// Zoom's own option names, on read and write.
    enum VoicePrompt: String, CaseIterable, Equatable {
        case allParticipants = "All participants"
        case guestOnly = "Guest only"
        case noOne = "No one"
        var title: String { rawValue }
    }

    /// nil is "Zoom did not say", never "off".
    struct Reading: Equatable {
        var localRecording: Bool?
        var voicePrompt: VoicePrompt?
    }

    enum Change: Equatable {
        case localRecording(Bool)
        case voicePrompt(VoicePrompt)
    }

    enum Outcome: Equatable { case saved, keptAsWas }

    enum Answer: Equatable {
        case reading(Reading)
        case missingPermission
        case failed(String)
    }

    enum WriteResult: Equatable {
        case ok
        case missingPermission
        case failed(String)
    }

    // MARK: Reading and writing

    static func read(_ json: [String: Any]) -> Reading {
        let recording = json["recording"] as? [String: Any]
        let notification = recording?["recording_notification_for_zoom_client"] as? [String: Any]
        return Reading(
            localRecording: recording?["local_recording"] as? Bool,
            voicePrompt: (notification?["play_voice_prompt"] as? String).flatMap(VoicePrompt.init(rawValue:)))
    }

    /// Only the changed field, nested the way Zoom's PATCH takes it.
    static func patchBody(_ change: Change) -> [String: Any] {
        switch change {
        case .localRecording(let on):
            return ["recording": ["local_recording": on]]
        case .voicePrompt(let choice):
            return ["recording": ["recording_notification_for_zoom_client": ["play_voice_prompt": choice.rawValue]]]
        }
    }

    static func outcome(asked: Change, after reading: Reading) -> Outcome {
        switch asked {
        case .localRecording(let on): return reading.localRecording == on ? .saved : .keptAsWas
        case .voicePrompt(let choice): return reading.voicePrompt == choice ? .saved : .keptAsWas
        }
    }

    /// Zoom answers a call made without the scope with code 4711 and
    /// "... does not contain scopes:[...]".
    static func isMissingScope(status: Int, body: Data) -> Bool {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if json?["code"] as? Int == 4711 { return true }
        return ((json?["message"] as? String) ?? "").contains("scopes")
    }

    private static func message(_ body: Data) -> String {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if let text = json?["message"] as? String, !text.isEmpty { return text }
        return "Zoom did not say why."
    }

    static func interpret(status: Int, body: Data) -> Answer {
        if isMissingScope(status: status, body: body) { return .missingPermission }
        guard (200...299).contains(status) else { return .failed(message(body)) }
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return .failed(unreadable) }
        return .reading(read(json))
    }

    static func writeResult(status: Int, body: Data) -> WriteResult {
        if isMissingScope(status: status, body: body) { return .missingPermission }
        return (200...299).contains(status) ? .ok : .failed(message(body))
    }

    // MARK: Words

    static let groupTitle = "Zoom recording"
    static let groupCaption = "Your Zoom account\u{2019}s settings, the same as on zoom.us."
    static let localTitle = "Record to computer files"
    static let localCaption = "Needed to record the meeting\u{2019}s audio."
    /// R8: Greenroom keeps local recording on itself (there is no switch). Shown only when Zoom kept it off.
    static let lockedOffSentence = "Zoom keeps Record to computer files off, so recordings can\u{2019}t include the meeting\u{2019}s audio. Your Zoom admin may have locked it."

    /// R8.1: turn it on when the meeting's audio is wanted and Zoom says it is off (never on a guess).
    static func turnsOnLocalRecording(_ reading: Reading, includeMeetingAudio: Bool) -> Bool {
        includeMeetingAudio && reading.localRecording == false
    }
    static let voiceTitle = "Play voice prompt for"
    static let permissionLine = "Greenroom needs permission to read and change your Zoom settings."
    static let notConnectedLine = "Connect Zoom to change these here."
    static let keptSentence = "Zoom kept this setting as it was. Your Zoom admin may have locked it; you can change it on zoom.us."
    static let couldNotConfirm = "Zoom took the change, but Greenroom couldn\u{2019}t read it back to confirm it. Press Try again."
    static let unreadable = "Zoom\u{2019}s answer wasn\u{2019}t what Greenroom expected."
    static func permissionButton(ownApps: Bool) -> String { ownApps ? "Add permission" : "Open Zoom settings" }
}

/// The group's state, one at a time (spec R5).
struct ZoomRecordingSettingsModel: Equatable {
    typealias Rules = ZoomRecordingSettingsRules

    enum State: Equatable {
        case loading, ready, notConnected, missingPermission
        case failed(String)
        case saving(Rules.Change)
        case kept(String)
    }

    var state: State = .loading
    /// What Zoom last said.
    var reading = Rules.Reading()
    /// Greenroom asked Zoom to turn local recording on and Zoom kept it off (R8.3).
    var localLockedOff = false

    /// nil: no Zoom connection to ask.
    mutating func loadFinished(_ answer: Rules.Answer?) {
        switch answer {
        case nil: state = .notConnected
        case .missingPermission?: state = .missingPermission
        case .failed(let why)?: state = .failed(why)
        case .reading(let r)?: reading = r; state = .ready
        }
    }

    mutating func startLoading() { state = .loading }

    /// True when a save should run.
    mutating func ask(_ change: Rules.Change) -> Bool {
        switch state {
        case .ready, .kept:
            state = .saving(change)
            return true
        default: return false
        }
    }

    /// `readBack` is nil when the write itself did not work.
    mutating func saveFinished(asked: Rules.Change, write: Rules.WriteResult, readBack: Rules.Answer?) {
        switch write {
        case .missingPermission: state = .missingPermission
        case .failed(let why): state = .failed(why)
        case .ok:
            switch readBack {
            case .reading(let r)?:
                reading = r
                state = Rules.outcome(asked: asked, after: r) == .saved ? .ready : .kept(Rules.keptSentence)
            case .missingPermission?: state = .missingPermission
            case .failed?, nil: state = .failed(Rules.couldNotConfirm)
            }
        }
    }

    var showsSpinner: Bool {
        switch state {
        case .loading, .saving: return true
        default: return false
        }
    }

    var controlsEnabled: Bool { state == .ready || isKept }
    var localEnabled: Bool { controlsEnabled && reading.localRecording != nil }
    var voiceEnabled: Bool { controlsEnabled && reading.voicePrompt != nil }
    private var isKept: Bool { if case .kept = state { return true } else { return false } }

    /// Whether the two controls are drawn at all.
    var showsControls: Bool {
        switch state {
        case .notConnected, .missingPermission: return false
        default: return true
        }
    }

    var offersTryAgain: Bool { if case .failed = state { return true } else { return false } }

    /// The one line under the controls, if any.
    var message: String? {
        switch state {
        case .missingPermission: return Rules.permissionLine
        case .notConnected: return Rules.notConnectedLine
        case .failed(let why): return why
        case .kept(let sentence): return sentence
        default: return localLockedOff ? Rules.lockedOffSentence : nil
        }
    }

    /// While saving, the control shows the value asked for.
    var shownLocalRecording: Bool {
        if case .saving(.localRecording(let on)) = state { return on }
        return reading.localRecording ?? false
    }

    var shownVoicePrompt: Rules.VoicePrompt {
        if case .saving(.voicePrompt(let choice)) = state { return choice }
        return reading.voicePrompt ?? .allParticipants
    }
}
