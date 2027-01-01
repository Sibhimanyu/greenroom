import XCTest

/// Asking on the tester's Mac: what a test needs, prompt or card, the 10 minutes, and a preview that never asks.
final class HelperPermissionAskRulesTests: XCTestCase {
    final class FakeSystem: PermissionSystem {
        var states: [SetupPermission: PermissionState] = [:]
        var prompts: [SetupPermission] = []
        var cards: [[SetupPermission]] = []
        var cardShownAt: [String: Date] = [:]
        func state(of p: SetupPermission) -> PermissionState { states[p] ?? .granted }
        func prompt(_ p: SetupPermission) { prompts.append(p) }
        func showCard(_ p: [SetupPermission]) { cards.append(p) }
    }

    private var time = Date(timeIntervalSince1970: 1_000_000)
    private func asker(_ system: FakeSystem) -> PermissionAsker { PermissionAsker(system: system, now: { self.time }) }

    func testWhatEachStreamNeeds() {
        XCTAssertEqual(PermissionAskRules.session(screen: true, camera: false, mic: true, sound: false, inputLog: true), [.microphone, .screen, .inputMonitoring])
        XCTAssertEqual(PermissionAskRules.session(screen: false, camera: true, mic: false, sound: true, inputLog: false), [.camera, .screen],
                       "the Mac's sound is the Screen & System Audio Recording permission")
        XCTAssertEqual(PermissionAskRules.session(screen: false, camera: false, mic: false, sound: false, inputLog: false), [])
    }

    func testNotDeterminedPrompts() {
        let system = FakeSystem()
        system.states = [.microphone: .notDetermined, .camera: .notDetermined]
        XCTAssertEqual(asker(system).ask([.camera, .microphone], explicit: false), [.camera: .prompted, .microphone: .prompted])
        XCTAssertEqual(system.prompts, [.camera, .microphone])
        XCTAssertTrue(system.cards.isEmpty, "macOS's own prompt is enough")
    }

    func testASwitchPermissionNeverAskedGetsThePromptAndTheCard() {
        let system = FakeSystem()
        system.states = [.screen: .notDetermined]
        XCTAssertEqual(asker(system).ask([.screen], explicit: false), [.screen: .card])
        XCTAssertEqual(system.prompts, [.screen])
        XCTAssertEqual(system.cards, [[.screen]])
    }

    func testDeniedShowsTheCardOnceInTenMinutes() {
        let system = FakeSystem()
        system.states = [.microphone: .denied, .camera: .denied]
        let asker = asker(system)
        XCTAssertEqual(asker.ask([.microphone], explicit: false), [.microphone: .card])
        time += 599
        XCTAssertEqual(asker.ask([.microphone, .camera], explicit: false), [.microphone: .recent, .camera: .card], "the limit is per permission")
        time += 2
        XCTAssertEqual(asker.ask([.microphone], explicit: false), [.microphone: .card])
        XCTAssertEqual(system.cards, [[.microphone], [.camera], [.microphone]])
        XCTAssertTrue(system.prompts.isEmpty, "macOS will not ask again")
    }

    func testTheObserverAskingIsNotRateLimited() {
        let system = FakeSystem()
        system.states = [.accessibility: .denied]
        let asker = asker(system)
        asker.ask([.accessibility], explicit: false)
        XCTAssertEqual(asker.ask([.accessibility], explicit: true), [.accessibility: .card])
        XCTAssertEqual(system.cards.count, 2)
        XCTAssertEqual(system.prompts, [.accessibility, .accessibility], "asked again each time: the old entry is reset first")
    }

    func testAllowedDoesNothing() {
        let system = FakeSystem()
        XCTAssertEqual(asker(system).ask([.screen, .microphone], explicit: true), [.screen: .allowed, .microphone: .allowed])
        XCTAssertTrue(system.prompts.isEmpty && system.cards.isEmpty)
    }

    func testRestartAfterAGrant() {
        XCTAssertEqual(PermissionAskRules.restartsFor([.screen], inSession: true, awaiting: [.screen]), [.screen])
        XCTAssertEqual(PermissionAskRules.restartsFor([.inputMonitoring], inSession: true, awaiting: [.screen]), [], "a test is not cut for something nobody asked")
        XCTAssertEqual(PermissionAskRules.restartsFor([.inputMonitoring], inSession: false, awaiting: []), [.inputMonitoring])
        XCTAssertEqual(PermissionAskRules.restartsFor([.microphone], inSession: false, awaiting: []), [])
    }

    func testWords() {
        XCTAssertEqual(PermissionAskRules.cardTitle(.microphone), "The microphone is off")
        XCTAssertEqual(PermissionAskRules.cardWhy(.microphone), "The people running the test can\u{2019}t hear you.")
        XCTAssertTrue(SetupPermission.microphone.settingsURL.hasSuffix("?Privacy_Microphone"))
        XCTAssertEqual(SetupPermission.allCases.map(\.wireName), ["camera", "mic", "screen", "accessibility", "input"])
        for p in SetupPermission.allCases { XCTAssertEqual(SetupPermission(wireName: p.wireName), p) }
        XCTAssertNil(SetupPermission(wireName: "microphone"))
    }
}
