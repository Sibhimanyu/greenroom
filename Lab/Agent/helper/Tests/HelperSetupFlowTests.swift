import XCTest

/// The set-up window's journey (drawings 01-20): what opens it, what each press leads to, and that it only ever asks
/// the service to join or leave.
final class HelperSetupFlowTests: XCTestCase {
    private let none = HelperPermissions()
    private let required = HelperPermissions(screen: true, camera: true, mic: true)
    private let all = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: true)
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func facts(_ p: HelperPermissions, lab: String? = nil, known: Bool = true, paired: Bool? = false) -> SetupFacts {
        SetupFacts(permissions: p, lab: lab, labKnown: known, paired: paired, deviceName: "Lab Mac")
    }

    private func flow(_ p: HelperPermissions, lab: String? = nil, memory: SetupMemory = SetupMemory(), paired: Bool? = false) -> SetupFlow {
        var f = SetupFlow()
        f.facts = facts(p, lab: lab, paired: paired)
        f.memory = memory
        return f
    }

    private func news(_ event: String, lab: String? = nil, code: String? = nil, what: String? = nil, reason: String? = nil, told: Bool? = nil, trouble: Bool? = nil) -> HelperLabNews {
        HelperLabNews(event: event, lab: lab, code: code, expiresInS: code == nil ? nil : 600, trouble: trouble, told: told, what: what, reason: reason)
    }

    private func change(_ f: inout SetupFlow, _ edit: (inout SetupFacts) -> Void) -> [SetupEffect] {
        var new = f.facts
        edit(&new)
        return f.update(new, now: t0)
    }

    func testAFreshLaptopGoesFromNameToReady() {
        var f = flow(none)
        XCTAssertEqual(f.open(.start, now: t0), [])
        XCTAssertEqual(f.page, .name)
        XCTAssertEqual(f.press(.name("  Window desk "), now: t0), [.rename("Window desk"), .prompt(.camera)])
        XCTAssertEqual(f.page, .permission(.camera))
        XCTAssertEqual(change(&f) { $0.permissions.camera = true }, [.prompt(.microphone)])
        XCTAssertEqual(change(&f) { $0.permissions.mic = true }, [])
        XCTAssertEqual(f.page, .permission(.screen))
        XCTAssertEqual(f.press(.openSettings), [.openSettings(.screen)])
        XCTAssertEqual(f.press(.checkAgain), [.restart])
        XCTAssertEqual(f.press(.skip), [], "a required one cannot be skipped")
        _ = change(&f) { $0.permissions.screen = true }
        XCTAssertEqual(f.page, .permission(.accessibility))
        _ = f.press(.skip, now: t0)
        XCTAssertEqual(f.page, .permission(.inputMonitoring))
        _ = f.press(.skip, now: t0)
        XCTAssertEqual(f.page, .addToLab)
        XCTAssertFalse(f.memory.done, "not done before it is ready, or Later")

        XCTAssertEqual(f.press(.getCode, now: t0), [.askCode])
        XCTAssertTrue(f.busy)
        XCTAssertEqual(f.press(.getCode, now: t0), [], "one at a time")
        _ = f.news(news("code", code: "482913"), now: t0)
        XCTAssertEqual(f.page, .code)
        XCTAssertEqual(f.codeSecondsLeft(now: t0.addingTimeInterval(19)), 581)
        XCTAssertEqual(f.tick(now: t0.addingTimeInterval(1)), [])
        XCTAssertEqual(f.tick(now: t0.addingTimeInterval(3)), [.checkCode])
        XCTAssertEqual(f.tick(now: t0.addingTimeInterval(9)), [], "the last check is not answered yet")
        _ = f.news(news("waiting", trouble: true), now: t0)
        XCTAssertEqual(f.note, SetupFlow.serverQuiet)
        XCTAssertEqual(f.tick(now: t0.addingTimeInterval(9)), [.checkCode])
        _ = f.news(news("claimed", lab: "Northside Lab"), now: t0)
        XCTAssertEqual(f.page, .question)
        XCTAssertEqual(f.claimed, "Northside Lab")

        XCTAssertEqual(f.press(.join(true), now: t0), [.confirmJoin])
        XCTAssertNil(f.facts.lab, "a yes in the window joins nothing by itself")
        _ = f.news(news("failed", what: "confirm", reason: "not_allowed"), now: t0)
        XCTAssertEqual(f.page, .question)
        XCTAssertEqual(f.note, SetupFlow.needsPassword)
        XCTAssertFalse(f.busy)
        XCTAssertEqual(f.press(.join(true), now: t0), [.confirmJoin])
        _ = f.news(news("joined", lab: "Northside Lab"), now: t0)
        XCTAssertEqual(f.page, .ready)
        XCTAssertTrue(f.memory.done)
        XCTAssertEqual(f.press(.done), [.close])
        XCTAssertNil(f.page)
    }

    func testAnUpdatedLaptopIsNotTakenThroughItAll() {
        for (lab, paired) in [("Northside Lab", false), (nil, true)] as [(String?, Bool)] {
            var f = flow(required, lab: lab, paired: paired)
            XCTAssertEqual(f.open(.start, now: t0), [])
            XCTAssertNil(f.page, "joined or paired, and allowed: no window (lab \(lab ?? "none"))")
            XCTAssertTrue(f.memory.done)

            var off = flow(HelperPermissions(camera: true, mic: true), lab: lab, paired: paired)
            _ = off.open(.start, now: t0)
            XCTAssertEqual(off.page, .lost(.screen), "only what is off")
        }
        // Allowed, never joined or paired: straight to the lab, no name and no permissions.
        var f = flow(all)
        _ = f.open(.start, now: t0)
        XCTAssertEqual(f.page, .addToLab)
    }

    func testAStartWaitsForTheServiceUnlessItAlreadyKnows() {
        var f = SetupFlow()
        f.facts = facts(all, known: false, paired: nil)
        XCTAssertFalse(f.canDecide)
        f.memory.done = true
        XCTAssertTrue(f.canDecide)
    }

    func testLaterIsKeptAndCanBeUndone() {
        var f = flow(all)
        _ = f.open(.start, now: t0)
        XCTAssertEqual(f.press(.later, now: t0), [.cancelJoin])
        XCTAssertEqual(f.page, .later)
        XCTAssertTrue(f.memory.later)
        XCTAssertEqual(f.press(.done), [.close])

        var again = flow(all, memory: f.memory)
        _ = again.open(.start, now: t0)
        XCTAssertNil(again.page, "Later is not asked again at every start")
        _ = again.open(.person, now: t0)
        XCTAssertEqual(again.page, .later)
        _ = again.press(.addToLab, now: t0)
        XCTAssertEqual(again.page, .addToLab)
        XCTAssertFalse(again.memory.later)
    }

    func testLaterOnTheCodeGivesItUp() {
        var f = flow(all)
        _ = f.open(.start, now: t0)
        _ = f.press(.getCode, now: t0)
        _ = f.news(news("code", code: "482913"), now: t0)
        XCTAssertEqual(f.press(.later, now: t0), [.cancelJoin])
        XCTAssertEqual(f.page, .later)
    }

    func testARefusedCameraSaysSoAndMovesOnByItself() {
        var f = flow(none, memory: SetupMemory(named: true))
        f.facts.denied = [.camera]
        XCTAssertEqual(f.open(.start, now: t0), [])
        XCTAssertEqual(f.page, .refused(.camera))
        XCTAssertEqual(f.press(.openSettings), [.openSettings(.camera)])
        XCTAssertEqual(change(&f) { $0.permissions.camera = true; $0.denied = [] }, [.prompt(.microphone)])
        XCTAssertEqual(change(&f) { $0.denied = [.microphone] }, [])
        XCTAssertEqual(f.page, .refused(.microphone))
    }

    func testOfflineTriesAgainByItselfAndOtherTroubleDoesNot() {
        var f = flow(all)
        _ = f.open(.start, now: t0)
        _ = f.press(.getCode, now: t0)
        _ = f.news(news("failed", what: "join", reason: "offline"), now: t0)
        XCTAssertEqual(f.page, .problem(.offline))
        XCTAssertEqual(f.tick(now: t0.addingTimeInterval(5)), [])
        XCTAssertEqual(f.tick(now: t0.addingTimeInterval(10)), [.askCode])
        _ = f.news(news("failed", what: "join", reason: "offline"), now: t0.addingTimeInterval(11))
        XCTAssertEqual(f.press(.tryNow, now: t0.addingTimeInterval(12)), [.askCode])
        _ = f.news(news("code", code: "482913"), now: t0.addingTimeInterval(13))
        XCTAssertEqual(f.page, .code)

        var many = flow(all)
        _ = many.open(.start, now: t0)
        _ = many.press(.getCode, now: t0)
        _ = many.news(news("failed", what: "join", reason: "too_many"), now: t0)
        XCTAssertEqual(many.page, .problem(.tooMany))
        XCTAssertEqual(many.tick(now: t0.addingTimeInterval(600)), [])
    }

    func testAnUnansweredRequestIsGivenUp() {
        var f = flow(all)
        _ = f.open(.start, now: t0)
        _ = f.press(.getCode, now: t0)
        _ = f.tick(now: t0.addingTimeInterval(61))
        XCTAssertEqual(f.page, .problem(.server))
    }

    func testACodeRunsOut() {
        var f = flow(all)
        _ = f.open(.start, now: t0)
        _ = f.press(.getCode, now: t0)
        _ = f.news(news("code", code: "482913"), now: t0)
        XCTAssertEqual(f.tick(now: t0.addingTimeInterval(600)), [.cancelJoin])
        XCTAssertEqual(f.page, .expired)
        XCTAssertEqual(f.code, "482913", "shown struck through")
        XCTAssertEqual(f.press(.getCode, now: t0), [.askCode])
    }

    func testClosingTheWindowGivesUpACodeAndAQuestion() {
        var f = flow(all)
        _ = f.open(.start, now: t0)
        _ = f.press(.getCode, now: t0)
        _ = f.news(news("code", code: "482913"), now: t0)
        XCTAssertEqual(f.close(), [.cancelJoin, .close])
        XCTAssertEqual(f.close(), [], "already closed")
    }

    func testNoToTheLabDeclines() {
        var f = flow(all)
        _ = f.open(.start, now: t0)
        _ = f.press(.getCode, now: t0)
        _ = f.news(news("code", code: "482913"), now: t0)
        _ = f.news(news("claimed", lab: "Northside Lab"), now: t0)
        XCTAssertEqual(f.press(.join(false), now: t0), [.decline])
        XCTAssertEqual(f.page, .later)
    }

    func testOpenedAgainRenamesAndLeaves() {
        var f = flow(all, lab: "Northside Lab", memory: SetupMemory(done: true))
        _ = f.open(.start, now: t0)
        XCTAssertNil(f.page)
        _ = f.open(.person, now: t0)
        XCTAssertEqual(f.page, .overview)
        XCTAssertEqual(f.press(.name("Door desk")), [.rename("Door desk")])
        XCTAssertEqual(f.press(.confirmLeave), [], "only from the sheet")
        _ = f.press(.leave)
        XCTAssertTrue(f.leaving)
        _ = f.press(.cancelLeave)
        XCTAssertFalse(f.leaving)
        _ = f.press(.leave)
        XCTAssertEqual(f.press(.confirmLeave, now: t0), [.confirmLeave])
        _ = f.news(news("failed", what: "leave", reason: "not_allowed"), now: t0)
        XCTAssertTrue(f.leaving)
        XCTAssertEqual(f.note, SetupFlow.needsPassword)
        XCTAssertEqual(f.facts.lab, "Northside Lab")
        XCTAssertEqual(f.press(.confirmLeave, now: t0), [.confirmLeave])
        // The service's state comes first, then its answer.
        _ = f.news(news("state"), now: t0)
        _ = f.news(news("left", told: false), now: t0)
        XCTAssertEqual(f.page, .later)
        XCTAssertEqual(f.note, SetupFlow.notTold)
        XCTAssertTrue(f.memory.later)
    }

    func testALabThatRemovesTheLaptopAndOneJoinedInTerminal() {
        var f = flow(all, lab: "Northside Lab", memory: SetupMemory(done: true))
        _ = f.open(.person, now: t0)
        _ = f.news(news("state"), now: t0)
        XCTAssertEqual(f.page, .later)
        _ = f.news(news("state", lab: "Other Lab"), now: t0)
        XCTAssertEqual(f.page, .ready)
    }

    func testAPermissionLostAfterwards() {
        var f = flow(all, lab: "Northside Lab")
        _ = f.open(.start, now: t0)
        XCTAssertEqual(change(&f) { $0.permissions.screen = false }, [])
        XCTAssertEqual(f.page, .lost(.screen))
        XCTAssertEqual(f.press(.openSettings), [.openSettings(.screen)])
        XCTAssertEqual(f.press(.checkAgain), [.restart])
        XCTAssertEqual(change(&f) { $0.permissions.screen = true }, [.close])
        _ = change(&f) { $0.permissions.camera = false }
        XCTAssertEqual(f.press(.notNow), [.close])
        // An optional one going is not a reason to open.
        XCTAssertEqual(change(&f) { $0.permissions.camera = true; $0.permissions.input = false }, [])
        XCTAssertNil(f.page)
    }

    func testAfterItsOwnRestart() {
        var f = flow(required, memory: SetupMemory(named: true))
        f.facts.labKnown = false
        _ = f.open(.resumed(.screen), now: t0)
        XCTAssertEqual(f.page, .screenDone)
        XCTAssertEqual(f.nextName, "Accessibility")
        XCTAssertEqual(f.tick(now: t0.addingTimeInterval(1)), [])
        _ = f.tick(now: t0.addingTimeInterval(3))
        XCTAssertEqual(f.page, .permission(.accessibility))

        var done = flow(required, lab: "Northside Lab", memory: SetupMemory(done: true))
        _ = done.open(.resumed(.screen), now: t0)
        XCTAssertEqual(done.page, .screenDone)
    }

    func testTheControlRoomAskingShowsOnlyWhatIsOff() {
        var f = flow(all, lab: "Northside Lab", memory: SetupMemory(done: true))
        XCTAssertEqual(f.open(.agent, now: t0), [])
        XCTAssertNil(f.page, "nothing missing")
        var optional = flow(required, lab: "Northside Lab", memory: SetupMemory(done: true))
        _ = optional.open(.agent, now: t0)
        XCTAssertEqual(optional.page, .permission(.accessibility))
    }

    func testTheControlRoomMacHasNoNameAndNoLab() {
        var f = flow(none, paired: true)
        f.thisMac = true
        XCTAssertEqual(f.open(.start, now: t0), [.prompt(.camera)])
        _ = change(&f) { $0.permissions = self.all }
        XCTAssertEqual(f.page, .ready)
    }

    /// The words the drawings fix.
    func testTheRefusedAndLostWords() {
        XCTAssertEqual(PermissionAskRules.cardTitle(.camera), "The camera is off")
        XCTAssertEqual(PermissionAskRules.cardTitle(.screen), "Screen recording is off")
        XCTAssertEqual(SetupPermission.camera.why, "So the people running the test can see you.")
        XCTAssertEqual(SetupPermission.microphone.why, "So the people running the test can hear you.")
        XCTAssertEqual(SetupTrouble(reason: "offline").title, "Can\u{2019}t reach your lab")
        XCTAssertEqual(SetupTrouble(reason: "something new"), .server)
    }
}
