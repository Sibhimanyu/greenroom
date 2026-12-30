//
//  SoundCheckRules.swift
//  Greenroom
//
//  An honest answer to "does the microphone work": the permission, what the recorder's
//  mic is doing, and whether sound actually arrives. Pure (Foundation only, tested in
//  Tests/SoundCheckRulesTests.swift). The recorder measures (SessionRecorder), the
//  coordinator acts on the verdicts (CoordinatorController+SoundCheck.swift).
//
//  Before this, every status was a permission flag: "never asked" read as Ready and
//  nothing checked that sound arrived, so a recording could be silent while the app said
//  everything was fine.
//

import Foundation

/// Microphone permission as the rules see it (mapped from AVFoundation by the caller).
enum MicPermission: Equatable { case notDetermined, denied, restricted, authorized }

/// What the status shows about the microphone.
enum SoundVerdict: Equatable {
    case ready
    case notAskedYet
    case permissionOff
    case noDevice
    /// The mic is open but no samples arrive.
    case notSendingSound
    /// Samples arrive but stay far below speech for a long time.
    case silent
    case failed(String)
}

enum PreCheckStep: Equatable { case pass, problem(SoundVerdict), waiting, timedOut }
enum PromptUnattended: Equatable { case cancel, recordAnyway }

/// Whether Record mode's "Record anyway" has silenced the general warnings for this take.
struct PreCheckPromptState: Equatable {
    private(set) var silencing = false
    mutating func flowBegan() { silencing = false }
    mutating func recordAnywayChosen() { silencing = true }
    mutating func flowAbandoned() { silencing = false }
    mutating func liveEnded() { silencing = false }
}

struct SoundInput: Equatable {
    var permission: MicPermission
    var micState: MicState
    /// While the mic runs: seconds since the last sample, or since it started if none came yet. Nil when not running.
    var secondsWithoutSamples: TimeInterval?
    /// While the mic runs: seconds since a sample last rose above `silenceFloorDB`, or since it started. Nil when not running.
    var secondsQuiet: TimeInterval?
    /// How long "no samples" may last before it counts: `midTakeNoSamples`, or `preCheckWait` for the start check.
    var noSamplesAfter: TimeInterval = SoundCheckRules.midTakeNoSamples
}

enum SoundCheckRules {
    /// Record mode, right after the take begins: how long to wait for the first samples.
    static let preCheckWait: TimeInterval = 1.5
    /// During a meeting or a take: no samples for this long is a warning.
    static let midTakeNoSamples: TimeInterval = 3
    /// Samples below the floor for this long is the soft "sounds silent" warning.
    static let silenceAfter: TimeInterval = 120
    /// Peak level under which a sample counts as silence.
    static let silenceFloorDB: Double = -70
    /// A permission or device problem must last this long before it is shown (a blip is not news).
    static let holdBeforeWarning: TimeInterval = 3
    /// In a meeting, after Zoom's audio is up: wait this long before judging the mic.
    static let meetingGrace: TimeInterval = 3
    /// Samples that arrive further apart than this are a gap in a take.
    static let gapThreshold: TimeInterval = 1
    /// A gap total under this is not worth saying.
    static let gapWorthSaying: TimeInterval = 2

    static func verdict(_ input: SoundInput) -> SoundVerdict {
        switch input.permission {
        case .notDetermined: return .notAskedYet
        case .denied, .restricted: return .permissionOff
        case .authorized: break
        }
        switch input.micState {
        case .off: return .ready
        case .noPermission: return .permissionOff   // macOS says yes, the mic was refused: an older copy of the app is remembered
        case .noDevice: return .noDevice
        case .failed(let why): return .failed(why)
        case .running:
            if let without = input.secondsWithoutSamples, without >= input.noSamplesAfter { return .notSendingSound }
            if let quiet = input.secondsQuiet, quiet >= silenceAfter { return .silent }
            return .ready
        }
    }

    /// While the mic is reopening (running, but the recorder has no reading yet) there is no verdict: the last one holds.
    static func heldVerdict(previous: SoundVerdict, input: SoundInput) -> SoundVerdict {
        if case .running = input.micState, input.permission == .authorized, input.secondsWithoutSamples == nil { return previous }
        return verdict(input)
    }

    /// Whether the general warnings (island toast, notification) may run right now. Only when the recorder
    /// needs the mic (a take or the clip buffer); a live meeting with nothing recording has no sound to lose.
    static func warningActive(takeRunning: Bool, meetingLive: Bool, secondsLive: TimeInterval,
                              recorderNeedsMic: Bool, promptShown: Bool) -> Bool {
        guard recorderNeedsMic, !promptShown else { return false }
        return takeRunning || (meetingLive && secondsLive >= meetingGrace)
    }

    /// One look of Record mode's pre-check loop.
    static func preCheckStep(gotSamples: Bool, verdict: SoundVerdict, micState: MicState, sinceProbe: TimeInterval) -> PreCheckStep {
        if gotSamples { return .pass }
        // A problem is believed once the microphone has really been tried (the state moved off "off").
        if isProblem(verdict), micState != .off { return .problem(verdict) }
        // The microphone never answered at all: treat it as sending nothing.
        if sinceProbe > preCheckWait + 2.5 { return .timedOut }
        return .waiting
    }

    /// An unattended Record prompt abandons the start; it never records on its own.
    static let answerWhenUnattended = PromptUnattended.cancel
    static let promptTimeout: TimeInterval = 600

    /// Seconds of gap since the last sample, nil when it is not worth counting or no sample came yet.
    static func gapSeconds(lastSample: Double?, now: Double) -> Double? {
        guard let last = lastSample, now - last > gapThreshold else { return nil }
        return now - last
    }

    static func isLoud(dB: Double) -> Bool { dB > silenceFloorDB }

    /// Peak (0...1) as dBFS; -infinity for zero.
    static func decibels(peak: Float) -> Double {
        peak > 0 ? 20 * log10(Double(peak)) : -.infinity
    }

    /// A verdict that means the recording would have no sound from you.
    static func isProblem(_ verdict: SoundVerdict) -> Bool {
        switch verdict {
        case .ready, .silent: return false
        case .notAskedYet, .permissionOff, .noDevice, .notSendingSound, .failed: return true
        }
    }

    // MARK: Words

    /// Home's and the menu bar's pill. Nil when there is nothing to fix (silent is a soft island warning only).
    static func pillProblem(_ verdict: SoundVerdict) -> String? {
        switch verdict {
        case .ready, .silent: return nil
        case .notAskedYet: return "Mic: not set up yet"
        case .permissionOff: return "Mic: not allowed"
        case .noDevice: return "Mic: not found"
        case .notSendingSound: return "Mic: no sound"
        case .failed: return "Mic: won\u{2019}t start"
        }
    }

    /// The island's warning: a headline and one line under it.
    static func warningWords(_ verdict: SoundVerdict) -> (title: String, detail: String)? {
        switch verdict {
        case .ready: return nil
        case .notAskedYet:
            return ("Your microphone isn\u{2019}t set up yet", "Recording has no sound \u{2014} click to set it up")
        case .permissionOff:
            return ("Your microphone is off for Greenroom", "Recording has no sound \u{2014} click to turn it on")
        case .noDevice:
            return ("No microphone found", "Recording has no sound \u{2014} plug one in or pick another")
        case .notSendingSound:
            return ("Your microphone isn\u{2019}t sending sound", "Recording has no sound \u{2014} click to fix")
        case .silent:
            return ("Your microphone sounds silent", "Check it isn\u{2019}t muted or turned right down")
        case .failed:
            return ("Your microphone won\u{2019}t start", "Recording has no sound \u{2014} click to fix")
        }
    }

    /// The notification, for when Greenroom is behind other apps.
    static func notificationWords(_ verdict: SoundVerdict) -> (title: String, body: String)? {
        guard isProblem(verdict) else { return nil }
        return ("Recording has no sound", "Check your microphone.")
    }

    /// Record mode's prompt after the take begins and no sound arrives.
    static let recordPromptTitle = "Your microphone isn\u{2019}t sending sound"
    static let recordPromptDetail = "This recording would have no sound from you."

    /// The sentence the end-of-take log line adds, or nil when the sound was fine.
    static func endOfTakeNote(hadAudioTrack: Bool, micSentSound: Bool, gapSeconds: TimeInterval, takeSeconds: TimeInterval) -> String? {
        if !hadAudioTrack { return "This recording has no sound at all \u{2014} check your microphone." }
        if !micSentSound { return "Your microphone never sent sound, so your voice is not in this recording." }
        if gapSeconds >= gapWorthSaying {
            return "Your microphone dropped out for about \(Int(gapSeconds.rounded())) s, so that part has no sound from you."
        }
        return nil
    }
}

/// Decides when a warning goes up and comes down. Fed the verdict about once a second.
struct SoundWarningGate: Equatable {
    enum Action: Equatable { case none, show(SoundVerdict), showSoft, clear }

    private(set) var shown: SoundVerdict?
    private var candidate: SoundVerdict?
    private var candidateSince: TimeInterval = 0
    private var softShown = false

    /// `active`: a take is running, or a meeting is live and past its grace.
    mutating func feed(_ verdict: SoundVerdict, now: TimeInterval, active: Bool) -> Action {
        guard active else {
            candidate = nil
            softShown = false
            return dropShown()
        }
        if verdict == .silent {
            candidate = nil
            let hadHard = dropShown()
            if !softShown { softShown = true; return .showSoft }
            return hadHard
        }
        if !SoundCheckRules.isProblem(verdict) {
            candidate = nil
            softShown = false
            return dropShown()
        }
        if verdict == shown { return .none }
        if candidate != verdict { candidate = verdict; candidateSince = now }
        let hold: TimeInterval = verdict == .notSendingSound ? 0 : SoundCheckRules.holdBeforeWarning
        guard now - candidateSince >= hold else { return .none }
        shown = verdict
        return .show(verdict)
    }

    private mutating func dropShown() -> Action {
        guard shown != nil else { return .none }
        shown = nil
        return .clear
    }
}
