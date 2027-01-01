//
//  HelperPermissionAskRules.swift
//
//  Asking on the tester's Mac when something needs a permission it does not have (PROTOCOL.md 6.19): which
//  permissions a test needs, whether to raise macOS's own prompt or show the one-permission card, how often the card
//  may come back, and what the card says. Pure Foundation; the machine is behind `PermissionSystem`.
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
    /// The card was up less than 10 minutes ago, so it is not brought back by itself.
    case recent
}

protocol PermissionSystem: AnyObject {
    /// Never shows anything.
    func state(of permission: SetupPermission) -> PermissionState
    /// macOS's own prompt. Only the first one per app does anything, unless the old entry was reset first.
    func prompt(_ permission: SetupPermission)
    /// The card on the tester's screen, for these, the first on top. Never takes keyboard focus.
    func showCard(_ permissions: [SetupPermission])
    /// When each card was last shown (`SetupPermission.rawValue`), kept across a helper restart.
    var cardShownAt: [String: Date] { get set }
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
    static let cardEvery: TimeInterval = 600

    /// What a test session needs for what it was asked to send. Accessibility is not here: only take control needs it.
    static func session(screen: Bool, camera: Bool, mic: Bool, sound: Bool, inputLog: Bool) -> [SetupPermission] {
        var out: [SetupPermission] = []
        if camera { out.append(.camera) }
        if mic { out.append(.microphone) }
        if screen || sound { out.append(.screen) }          // "Screen & System Audio Recording"
        if inputLog { out.append(.inputMonitoring) }
        return out
    }

    /// What to do for one permission. `explicit`: the observer pressed the button, so the 10 minutes do not apply.
    static func plan(_ permission: SetupPermission, state: PermissionState, lastCard: Date?, now: Date, explicit: Bool) -> (prompt: Bool, card: Bool, outcome: PermissionAskOutcome) {
        switch state {
        case .granted:
            return (false, false, .allowed)
        case .notDetermined:
            // For a switch permission macOS cannot say whether its prompt will still appear, so the card comes too.
            return permission.needsSwitch ? (true, true, .card) : (true, false, .prompted)
        case .denied:
            if !explicit, let lastCard, now.timeIntervalSince(lastCard) < cardEvery { return (false, false, .recent) }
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

/// The one place that decides. A preview never gets here (`HelperController`).
final class PermissionAsker {
    private unowned let system: PermissionSystem
    private let now: () -> Date
    private let lock = NSLock()

    init(system: PermissionSystem, now: @escaping () -> Date = Date.init) { self.system = system; self.now = now }

    @discardableResult
    func ask(_ permissions: [SetupPermission], explicit: Bool) -> [SetupPermission: PermissionAskOutcome] {
        lock.lock(); defer { lock.unlock() }
        var outcomes: [SetupPermission: PermissionAskOutcome] = [:]
        var cards: [SetupPermission] = []
        var shown = system.cardShownAt
        let time = now()
        for permission in permissions where outcomes[permission] == nil {
            let plan = PermissionAskRules.plan(permission, state: system.state(of: permission), lastCard: shown[permission.rawValue], now: time, explicit: explicit)
            outcomes[permission] = plan.outcome
            if plan.prompt { system.prompt(permission) }
            if plan.card { cards.append(permission); shown[permission.rawValue] = time }
        }
        if !cards.isEmpty {
            system.cardShownAt = shown
            system.showCard(cards)
        }
        return outcomes
    }
}
