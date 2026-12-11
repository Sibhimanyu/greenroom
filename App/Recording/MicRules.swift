//
//  MicRules.swift
//  Greenroom
//
//  When the recorder's microphone starts, retries, follows a device and gives up.
//  Pure (Foundation only, tested in Tests/MicRulesTests.swift). The plumbing that
//  acts on these answers lives in SessionRecorder and MicrophoneTap.
//
//  The rule that matters: a start that did not work never latches. The recorder
//  used to mark the microphone as running before asking it to start, so one early
//  refusal (the macOS prompt not yet answered) left it dead for the session.
//

import Foundation

/// What the recorder's microphone is doing, for the status UI.
enum MicState: Equatable {
    case off
    case running(deviceName: String)
    case noPermission
    case noDevice
    case failed(reason: String)
}

/// Microphone permission as the rules see it (mapped from AVFoundation by the caller).
enum MicAuth: Equatable { case authorized, notDetermined, denied }

/// How one attempt to open the microphone ended.
enum MicStartOutcome: Equatable {
    case running(String)        // the device's name
    case denied
    case noDevice
    case failed(String)
}

enum MicLossResponse: Equatable { case useSystemDefault, giveUp }

enum MicRules {
    static func shouldStart(needed: Bool, configured: Bool, running: Bool) -> Bool {
        needed && configured && !running
    }

    static func shouldStop(needed: Bool, running: Bool) -> Bool { !needed && running }

    /// Whether the tap counts as running afterwards, and the state to show.
    /// Anything but `.running` clears the flag so a later trigger tries again.
    static func outcome(_ result: MicStartOutcome) -> (isRunning: Bool, state: MicState) {
        switch result {
        case .running(let name): return (true, .running(deviceName: name))
        case .denied: return (false, .noPermission)
        case .noDevice: return (false, .noDevice)
        case .failed(let why): return (false, .failed(reason: why))
        }
    }

    /// A cheap timer runs only while a start is wanted and has not happened.
    static func shouldPoll(needed: Bool, configured: Bool, running: Bool) -> Bool {
        shouldStart(needed: needed, configured: configured, running: running)
    }

    /// On a poll tick: is another attempt worth making? Without permission it is
    /// not (the attempt would only be refused again) until the status flips.
    /// While the state is `.failed` the attempts back off (see `retryDelay`); a missing
    /// permission or device is retried on every tick once permission is granted.
    static func retryDue(state: MicState, auth: MicAuth, failures: Int = 0, sinceLastAttempt: TimeInterval = .infinity) -> Bool {
        guard auth == .authorized else { return false }
        if case .failed = state { return sinceLastAttempt >= retryDelay(failures: failures) }
        return true
    }

    /// 2 s, 4 s, 8 s ... capped at 30 s after consecutive failed starts; 0 with none.
    static func retryDelay(failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return min(30, 2 * pow(2, Double(min(failures, 6) - 1)))
    }

    /// The uid to open: the chosen one, or the system's input (empty) after the
    /// chosen one was lost. nil means no microphone at all.
    static func effectiveUID(chosen: String?, fellBack: Bool) -> String? {
        guard let chosen else { return nil }
        return fellBack ? "" : chosen
    }

    static func lossResponse(chosen: String?, fellBack: Bool) -> MicLossResponse {
        guard let chosen, !fellBack || chosen.isEmpty else { return .giveUp }
        return .useSystemDefault
    }

    static func followsDefault(effectiveUID: String?) -> Bool { effectiveUID == "" }

    /// At a take's start, "System default" is re-resolved: restart if the tap is
    /// on a different device from today's default.
    static func restartAtTakeStart(effectiveUID: String?, activeDeviceUID: String?, defaultUID: String?) -> Bool {
        guard followsDefault(effectiveUID: effectiveUID), let activeDeviceUID, let defaultUID else { return false }
        return activeDeviceUID != defaultUID
    }

    static func deviceChangeNeedsRestart(old: String?, new: String?) -> Bool { old != new }

    static func logLine(for state: MicState) -> String? {
        switch state {
        case .off: return nil
        case .running(let name): return "Microphone: \(name)."
        case .noPermission: return "Microphone permission is off, so recordings and clips have no sound."
        case .noDevice: return "No microphone found, so recordings and clips have no sound."
        case .failed(let why): return "The microphone would not start (\(why))."
        }
    }
}
