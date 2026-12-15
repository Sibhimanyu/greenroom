//
//  RecordingPhase.swift
//
//  ONE answer to "where is the recording up to?" (docs/specs/studio-recording.md, R115.3): idle, counting down, recording,
//  paused or saving, as one value (`CoordinatorController.recordingPhase`), and the words every surface says about it. The
//  Bar's pill and menu, the menu bar, the toolbar, the Recording panel and its scene rows, and VoiceOver all word the phase
//  from here, so the countdown cannot read "Start Recording" in one place and "Not recording" in another, and a file that
//  is saving cannot be "RECORDING NOW" and "Starts here" at once. Foundation only; the tests compile this file as it is.
//
//  Spec: studio-recording R115.3
//

import Foundation

enum RecordingPhase: Equatable {
    case idle
    /// The 3-2-1 before a recording: pressing Record again cancels it.
    case countdown
    /// The file is closing: nothing applies.
    case saving
    case recording
    case paused

    /// The flags the coordinator holds, as the one value. Saving wins (the file is closing, whatever else is still set), then
    /// a take, then the countdown.
    init(recording: Bool, paused: Bool, saving: Bool, countdown: Bool) {
        if saving { self = .saving }
        else if recording { self = paused ? .paused : .recording }
        else if countdown { self = .countdown }
        else { self = .idle }
    }

    /// A take is rolling (paused or not).
    var isRecording: Bool { self == .recording || self == .paused }

    // MARK: The menus

    enum RecordMenuChoice: Equatable {
        case start, cancelCountdown, pause, resume, stop, saving

        var title: String {
            switch self {
            case .start: return "Start Recording"
            case .cancelCountdown: return "Cancel Countdown"
            case .pause: return "Pause Recording"
            case .resume: return "Resume Recording"
            case .stop: return "Stop Recording"
            case .saving: return "Saving\u{2026}"
            }
        }

        /// Saving is a status, not something to press.
        var isEnabled: Bool { self != .saving }
    }

    /// What a recording menu offers in this phase, in order. An item that does not apply is absent, not greyed.
    var menuChoices: [RecordMenuChoice] {
        switch self {
        case .idle: return [.start]
        case .countdown: return [.cancelCountdown]
        case .saving: return [.saving]
        case .recording: return [.pause, .stop]
        case .paused: return [.resume, .stop]
        }
    }

    /// What the Record button (or key) does in this phase.
    var primaryRow: RecordMenuChoice {
        switch self {
        case .idle: return .start
        case .countdown: return .cancelCountdown
        case .saving: return .saving
        case .recording, .paused: return .stop
        }
    }

    // MARK: The toolbar's Record button

    /// Its caption: the take's clock while one rolls.
    func toolbarCaption(clock: String) -> String {
        switch self {
        case .idle: return "Record"
        case .countdown: return "Starting\u{2026}"
        case .saving: return "Saving\u{2026}"
        case .recording, .paused: return clock
        }
    }

    var toolbarHelp: String {
        switch self {
        case .idle: return "Record this meeting"
        case .countdown: return "Cancel the countdown"
        case .saving: return "Saving the recording"
        case .recording, .paused: return "Stop recording"
        }
    }

    /// Pause and Resume sit beside Record only while a take is open (not while it saves).
    var offersPause: Bool { isRecording }

    // MARK: The menu bar

    /// The status line under the menu bar's live header; nil when there is nothing to say.
    func menuBarStatus(clock: String?) -> String? {
        switch self {
        case .idle: return nil
        case .countdown: return "Starting recording\u{2026}"
        case .saving: return "Saving recording\u{2026}"
        case .recording, .paused:
            var t = "\u{25CF} Recording"
            if let clock { t += " " + clock }
            if self == .paused { t += " \u{00B7} Paused" }
            return t
        }
    }

    // MARK: The Recording panel

    /// The small caption over the big picture.
    var monitorHeader: String {
        switch self {
        case .idle: return "RECORDING STARTS ON"
        case .countdown: return "STARTING"
        case .saving: return "SAVING THE RECORDING"
        case .recording, .paused: return "RECORDING NOW"
        }
    }

    /// What the status chip says when there is no clock to show.
    var monitorStatus: String {
        switch self {
        case .idle: return "Not recording"
        case .countdown: return "Starting\u{2026}"
        case .saving: return "Saving\u{2026}"
        case .recording, .paused: return ""
        }
    }

    /// VoiceOver for the status chip.
    func monitorSpoken(clock: String) -> String {
        switch self {
        case .idle: return "Not recording"
        case .countdown: return "Recording is about to start"
        case .saving: return "Saving the recording"
        case .recording: return "Recording, \(clock)"
        case .paused: return "Recording paused"
        }
    }

    /// The small state on the right of the scene that is on the picture: "On air" once a take rolls; before that it is only
    /// where the recording will start; while the file saves the take is over.
    var onAirRowText: String {
        switch self {
        case .recording: return "On air"
        case .paused: return "Paused"
        case .idle, .countdown: return "Starts here"
        case .saving: return "Ended here"
        }
    }

    /// What VoiceOver adds to the scene that is on the picture.
    var onAirSpoken: String {
        switch self {
        case .recording: return "recording now"
        case .paused: return "on air, recording paused"
        case .idle, .countdown: return "the recording starts here"
        case .saving: return "the recording ended here"
        }
    }
}
