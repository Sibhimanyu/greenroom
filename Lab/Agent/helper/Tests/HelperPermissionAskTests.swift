import XCTest

/// The crew's Ask on the tester's Mac: prompt or card.
final class HelperPermissionAskRulesTests: XCTestCase {
    final class FakeSystem: PermissionSystem {
        var states: [SetupPermission: PermissionState] = [:]
        var prompts: [SetupPermission] = []
        var cards: [[SetupPermission]] = []
        func state(of p: SetupPermission) -> PermissionState { states[p] ?? .granted }
        func prompt(_ p: SetupPermission) { prompts.append(p) }
        func showCard(_ p: [SetupPermission]) { cards.append(p) }
    }

    private func asker(_ system: FakeSystem) -> PermissionAsker { PermissionAsker(system: system) }

    func testNotDeterminedPrompts() {
        let system = FakeSystem()
        system.states = [.microphone: .notDetermined, .camera: .notDetermined]
        XCTAssertEqual(asker(system).ask([.camera, .microphone]), [.camera: .prompted, .microphone: .prompted])
        XCTAssertEqual(system.prompts, [.camera, .microphone])
        XCTAssertTrue(system.cards.isEmpty, "macOS's own prompt is enough")
    }

    func testASwitchPermissionNeverAskedGetsThePromptAndTheCard() {
        let system = FakeSystem()
        system.states = [.screen: .notDetermined]
        XCTAssertEqual(asker(system).ask([.screen]), [.screen: .card])
        XCTAssertEqual(system.prompts, [.screen])
        XCTAssertEqual(system.cards, [[.screen]])
    }

    func testEveryAskOfARefusedOneShowsTheCardAgain() {
        let system = FakeSystem()
        system.states = [.microphone: .denied, .accessibility: .denied]
        let asker = asker(system)
        XCTAssertEqual(asker.ask([.microphone]), [.microphone: .card])
        XCTAssertEqual(asker.ask([.accessibility]), [.accessibility: .card])
        XCTAssertEqual(asker.ask([.accessibility]), [.accessibility: .card])
        XCTAssertEqual(system.cards, [[.microphone], [.accessibility], [.accessibility]])
        XCTAssertEqual(system.prompts, [.accessibility, .accessibility], "asked again each time: the old entry is reset first")
    }

    func testAllowedDoesNothing() {
        let system = FakeSystem()
        XCTAssertEqual(asker(system).ask([.screen, .microphone]), [.screen: .allowed, .microphone: .allowed])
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
