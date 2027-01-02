//
//  HelperPermissionAskRules.swift
//
//  Asking on the tester's Mac for a permission it does not have, when the crew press Ask (PROTOCOL.md 6.19):
//  whether to raise macOS's own prompt or show the one-permission card, and what the card says. Nothing else asks: a
//  session never brings up a question by itself (lab-admin.md LA10). Pure Foundation; the machine is behind
//  `PermissionSystem`.
//
import Foundation

enum PermissionState: Equatable { case granted, notDetermined, denied }

/// What an ask did (`command.result.text` of `permissions.ask`).
enum PermissionAskOutcome: String, Equatable {
    /// Nothing to do: it is allowed.
    case allowed
    /// macOS's own prompt is up.
    case prompted
    /// The card with the Settings button is up (with macOS's prompt too, where it has one).
    case card
}

protocol PermissionSystem: AnyObject {
    /// Never shows anything.
    func state(of permission: SetupPermission) -> PermissionState
    /// macOS's own prompt. Only the first one per app does anything, unless the old entry was reset first.
    func prompt(_ permission: SetupPermission)
    /// The card on the tester's screen, for these, the first on top. Never takes keyboard focus.
    func showCard(_ permissions: [SetupPermission])
}

extension SetupPermission {
    /// The name in `permissions` (hello, status) and in `permissions.ask`.
    var wireName: String {
        switch self {
        case .camera: "camera"
        case .microphone: "mic"
        case .screen: "screen"
        case .accessibility: "accessibility"
        case .inputMonitoring: "input"
        }
    }

    init?(wireName: String) {
        guard let found = SetupPermission.allCases.first(where: { $0.wireName == wireName }) else { return nil }
        self = found
    }
}

enum PermissionAskRules {
    static func plan(_ permission: SetupPermission, state: PermissionState) -> (prompt: Bool, card: Bool, outcome: PermissionAskOutcome) {
        switch state {
        case .granted:
            return (false, false, .allowed)
        case .notDetermined:
            // For a switch permission macOS cannot say whether its prompt will still appear, so the card comes too.
            return permission.needsSwitch ? (true, true, .card) : (true, false, .prompted)
        case .denied:
            // A switch permission is asked again too: the old entry is reset first, so macOS prompts and lists the helper.
            return (permission.needsSwitch, true, .card)
        }
    }

    /// Which newly granted permissions (seen by a fresh process, not by this one) are worth restarting for. During a
    /// session only something this Mac was just asked for, so a test is not cut for anything else.
    static func restartsFor(_ gained: [SetupPermission], inSession: Bool, awaiting: Set<SetupPermission>) -> [SetupPermission] {
        gained.filter { awaiting.contains($0) || (!inSession && $0.needsSwitch) }
    }

    static func cardTitle(_ permission: SetupPermission) -> String {
        switch permission {
        case .camera: "The camera is off"
        case .microphone: "The microphone is off"
        case .screen: "Screen recording is off"
        case .accessibility: "Accessibility is off"
        case .inputMonitoring: "Input Monitoring is off"
        }
    }

    static func cardWhy(_ permission: SetupPermission) -> String {
        switch permission {
        case .camera: "The people running the test can\u{2019}t see you."
        case .microphone: "The people running the test can\u{2019}t hear you."
        case .screen: "The people running the test can\u{2019}t see this screen."
        case .accessibility: "The people running the test can\u{2019}t help if you get stuck."
        case .inputMonitoring: "Your clicks and keys are not noted during a test."
        }
    }

    static let openSettings = "Open Settings"
    static let notNow = "Not now"
    static let done = "Done"
}

/// The one place that decides.
final class PermissionAsker {
    private unowned let system: PermissionSystem
    private let lock = NSLock()

    init(system: PermissionSystem) { self.system = system }

    @discardableResult
    func ask(_ permissions: [SetupPermission]) -> [SetupPermission: PermissionAskOutcome] {
        lock.lock(); defer { lock.unlock() }
        var outcomes: [SetupPermission: PermissionAskOutcome] = [:]
        var cards: [SetupPermission] = []
        for permission in permissions where outcomes[permission] == nil {
            let plan = PermissionAskRules.plan(permission, state: system.state(of: permission))
            outcomes[permission] = plan.outcome
            if plan.prompt { system.prompt(permission) }
            if plan.card { cards.append(permission) }
        }
        if !cards.isEmpty { system.showCard(cards) }
        return outcomes
    }
}
