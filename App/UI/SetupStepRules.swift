//
//  SetupStepRules.swift
//  Greenroom
//
//  The setup guide's permission steps, as decisions. Pure (Foundation only, tested in
//  Tests/SetupStepRulesTests.swift): which steps exist and in what order, which are required,
//  and what state a step is in, from what macOS says (the permission flag) AND whether the
//  thing was proven to work (a real sample, a real frame). A flag alone never reads "Allowed":
//  macOS keeps a switch ON for an older copy of the app, and that copy gets nothing.
//
//  The live checks that produce the proof are PermissionSetupModel's; the guide's view is
//  PermissionSetupView.
//
import Foundation

enum SetupPermission: String, CaseIterable, Equatable, Identifiable {
    case microphone, camera, screenRecording, accessibility, notifications, browser
    var id: String { rawValue }
}

/// What macOS says, before any proof.
enum PermissionFlag: Equatable { case notAsked, denied, allowed }

/// Whether the permission was shown to work.
enum SetupProof: Equatable {
    /// The check is running; `seconds` since it started.
    case waiting(seconds: TimeInterval)
    case proven
    /// The check ended with nothing (a failed grab, an app that refused).
    case failed
    /// Not checked on purpose (a meeting holds the device); the flag is all there is.
    case notChecked
}

enum SetupStepState: Equatable {
    case notAsked
    /// Allowed by the flag, proof still on its way. Not a claim either way.
    case checking
    case allowed
    case off
    case allowedNotWorking
    /// Allowed by the flag, left unchecked while a meeting runs.
    case allowedNotChecked
}

enum SetupStepRules {
    /// "A few seconds": how long a flag that says yes may go without proof before it is called broken.
    static let proofTimeout: TimeInterval = 10

    /// The key the guide saves the step it should reopen on (Screen Recording applies after a relaunch).
    static let resumeKey = "setupResumePermission"
    /// The key holding the steps whose last proof failed (Home keeps flagging them).
    static let failedProofKey = "setupFailedProof"

    /// The fixed order. The browser step exists only when a layout uses a browser.
    static func steps(browserInUse: Bool) -> [SetupPermission] {
        SetupPermission.allCases.filter { $0 != .browser || browserInUse }
    }

    static func isRequired(_ step: SetupPermission) -> Bool {
        switch step {
        case .microphone, .camera, .screenRecording, .accessibility: return true
        case .notifications, .browser: return false
        }
    }

    static func state(flag: PermissionFlag, proof: SetupProof) -> SetupStepState {
        switch flag {
        case .notAsked: return .notAsked
        case .denied: return .off
        case .allowed:
            switch proof {
            case .proven: return .allowed
            case .failed: return .allowedNotWorking
            case .notChecked: return .allowedNotChecked
            case .waiting(let seconds): return seconds >= proofTimeout ? .allowedNotWorking : .checking
            }
        }
    }

    /// The same, per step. Notifications is optional and macOS offers no stronger signal than its flag, so
    /// an allowed flag is Allowed (the test notification is a button, not a gate): it never reads Checking.
    static func state(_ step: SetupPermission, flag: PermissionFlag, proof: SetupProof) -> SetupStepState {
        if step == .notifications, flag == .allowed { return .allowed }
        return state(flag: flag, proof: proof)
    }

    static func chipWords(_ state: SetupStepState) -> String {
        switch state {
        case .notAsked: return "Not asked"
        case .checking: return "Checking\u{2026}"
        case .allowed: return "Allowed"
        case .off: return "Off"
        case .allowedNotWorking: return "Allowed but not working"
        case .allowedNotChecked: return "Allowed, not checked"
        }
    }

    /// A required step that is not Allowed and working is a gap. Checking is not a verdict yet.
    static func needsAttention(_ step: SetupPermission, _ state: SetupStepState) -> Bool {
        isRequired(step) && state != .allowed && state != .checking && state != .allowedNotChecked
    }

    /// The first required step that needs attention (where "Finish setup" opens), nil when all is well.
    static func firstFailing(_ states: [SetupPermission: SetupStepState], browserInUse: Bool) -> SetupPermission? {
        steps(browserInUse: browserInUse).first { needsAttention($0, states[$0] ?? .notAsked) }
    }

    /// The required steps this setup actually uses: the microphone always, the camera unless it is off,
    /// Screen Recording when the share target captures the screen, Accessibility when the active layout
    /// moves windows. Home never counts a permission nothing needs.
    static func usedSteps(cameraOff: Bool, capturesScreen: Bool, layoutMovesWindows: Bool) -> Set<SetupPermission> {
        var used: Set<SetupPermission> = [.microphone]
        if !cameraOff { used.insert(.camera) }
        if capturesScreen { used.insert(.screenRecording) }
        if layoutMovesWindows { used.insert(.accessibility) }
        return used
    }

    /// Home's "Finish setup": the used, required steps whose flag is not yes, or whose last proof failed.
    /// (A flag that says yes with no proof on record is not nagged about: only a failure is news.)
    static func homeGaps(flags: [SetupPermission: PermissionFlag], failedProof: Set<SetupPermission>,
                         used: Set<SetupPermission>) -> [SetupPermission] {
        SetupPermission.allCases.filter { step in
            guard isRequired(step), used.contains(step) else { return false }
            return (flags[step] ?? .notAsked) != .allowed || failedProof.contains(step)
        }
    }

    // MARK: Proof and failures

    enum ProofPlan: Equatable { case runProbe, useRunningSession, checkAfterMeeting }

    /// Where a step's proof comes from. While a meeting (or a take, or the clip buffer) holds the device,
    /// the guide never opens a second capture of it: the running session is the proof when it is delivering,
    /// otherwise the flag is all there is, until the meeting ends.
    static func proofPlan(_ step: SetupPermission, busy: Bool, runningProof: Bool) -> ProofPlan {
        guard busy, [.microphone, .camera, .screenRecording].contains(step) else { return .runProbe }
        return runningProof ? .useRunningSession : .checkAfterMeeting
    }

    enum AfterLeaving: Equatable { case keep, resetToFlag }

    /// A step left mid-check goes back to its flag state, its timeout forgotten. Proven or really failed stays.
    static func afterLeaving(proven: Bool, failed: Bool) -> AfterLeaving { proven || failed ? .keep : .resetToFlag }

    enum FailureChange: Equatable { case record, clear, keep }

    /// What to do with a step's saved failure. Only the step on screen can record one (a timeout is only a
    /// timeout while someone watched it); a working step, or one whose flag is not yes, clears it.
    static func failureChange(isCurrent: Bool, flag: PermissionFlag, state: SetupStepState) -> FailureChange {
        if flag != .allowed { return .clear }
        switch state {
        case .allowedNotWorking: return isCurrent ? .record : .keep
        case .allowed: return .clear
        default: return .keep
        }
    }

    /// Saved failures that still stand: the flag is yes, and the real thing is not working now.
    static func standingFailures(_ saved: Set<SetupPermission>, flags: [SetupPermission: PermissionFlag],
                                 working: Set<SetupPermission>) -> Set<SetupPermission> {
        saved.filter { flags[$0] == .allowed && !working.contains($0) }
    }

    /// At launch: a flag that is not yes shows as its own gap, and Screen Recording is the one that a
    /// relaunch fixes, so neither carries a saved failure over.
    static func failuresAtLaunch(_ saved: Set<SetupPermission>, flags: [SetupPermission: PermissionFlag]) -> Set<SetupPermission> {
        standingFailures(saved, flags: flags, working: [.screenRecording])
    }

    /// The Automation answer is a slow call: only on the Browser step, never faster than every 2 seconds.
    static func browserPollDue(current: SetupPermission, secondsSinceLast: TimeInterval?) -> Bool {
        current == .browser && (secondsSinceLast.map { $0 >= 2 } ?? true)
    }

    /// `/bin/sh` arguments that wait for this process to be gone, then open the app once (no `-n`).
    /// The path is passed as an argument, never spliced into the script.
    static func reopenArguments(pid: Int32, bundlePath: String) -> [String] {
        ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", bundlePath, String(pid)]
    }

    /// The saved step name read back, ignoring anything unknown.
    static func resume(_ raw: String?) -> SetupPermission? { raw.flatMap(SetupPermission.init(rawValue:)) }

    // MARK: What the button does

    enum Action: Equatable { case ask, openSettings, openSettingsAndFinder, none }

    /// The primary button for a state: ask the first time, the exact pane after a refusal, the pane plus the
    /// "this copy" help for a switch macOS keeps for another copy.
    static func primaryAction(_ state: SetupStepState) -> Action {
        switch state {
        case .notAsked: return .ask
        case .off: return .openSettings
        case .allowedNotWorking: return .openSettingsAndFinder
        case .checking, .allowed, .allowedNotChecked: return .none
        }
    }

    // MARK: Words

    static func title(_ step: SetupPermission) -> String {
        switch step {
        case .microphone: return "Microphone"
        case .camera: return "Camera"
        case .screenRecording: return "Screen Recording"
        case .accessibility: return "Accessibility"
        case .notifications: return "Notifications"
        case .browser: return "Browser control"
        }
    }

    static func why(_ step: SetupPermission) -> String {
        switch step {
        case .microphone: return "So your voice reaches the meeting and your recordings."
        case .camera: return "So you appear in the picture everyone sees."
        case .screenRecording: return "So your screen can be shown to everyone and recorded."
        case .accessibility: return "So Greenroom can place your meeting windows."
        case .notifications: return "So Greenroom can tell you if a recording loses sound."
        case .browser: return "So Greenroom can arrange your browser window."
        }
    }

    static func symbol(_ step: SetupPermission) -> String {
        switch step {
        case .microphone: return "mic"
        case .camera: return "camera"
        case .screenRecording: return "rectangle.inset.filled.on.rectangle"
        case .accessibility: return "accessibility"
        case .notifications: return "bell"
        case .browser: return "globe"
        }
    }

    static func grantTitle(_ step: SetupPermission) -> String {
        switch step {
        case .notifications: return "Allow and send a test"
        case .browser: return "Allow browser control"
        default: return "Allow \(title(step))"
        }
    }

    /// The System Settings page for a step.
    static func settingsAddress(_ step: SetupPermission) -> String {
        switch step {
        case .microphone: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .camera: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        case .screenRecording: return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .accessibility: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .notifications: return "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        case .browser: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        }
    }

    /// Under the chip: what to do about the state. Nil when there is nothing to say.
    static func stateNote(_ step: SetupPermission, _ state: SetupStepState) -> String? {
        switch state {
        case .notAsked, .allowed: return nil
        case .allowedNotChecked: return "Check after the meeting."
        case .checking:
            switch step {
            case .microphone: return "Say something."
            case .camera: return "Waiting for a picture from your camera."
            case .screenRecording: return "Taking one picture of your screen."
            default: return "Checking."
            }
        case .off:
            return "macOS won\u{2019}t ask again. Turn Greenroom on in System Settings; this page notices when you come back."
        case .allowedNotWorking:
            return staleCopyWords
        }
    }

    static let staleCopyWords = "macOS is remembering an older copy of Greenroom. In System Settings, remove Greenroom with \u{2212}, add it back, then reopen."

    /// Screen Recording only takes effect after a relaunch.
    static func needsRelaunch(_ step: SetupPermission, _ state: SetupStepState) -> Bool {
        step == .screenRecording && (state == .allowedNotWorking || state == .checking)
    }
}
