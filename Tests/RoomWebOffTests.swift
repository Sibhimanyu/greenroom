import XCTest

/// Control from the web switched off, and who may press in a room (n2-V13).
@MainActor final class RoomWebOffTests: XCTestCase {
    private func person(_ id: String, role: String = CoHostRules.roleModerator, owner: Bool = false,
                        door: Bool = false) -> CoHostRules.Person {
        var p = CoHostRules.Person(id: id, name: id, kind: "phone", label: id, connected: true, role: role, isOwner: owner)
        p.isDoor = door
        return p
    }

    private func verdict(_ id: String, owner: Bool = false, people: [CoHostRules.Person] = [], removing: Set<String> = [],
                         ownerAllowed: Bool = true) -> CoHostRules.RoomSenderVerdict {
        CoHostRules.roomSender(id: id, fromOwner: owner, people: people, removing: removing, ownerAllowed: ownerAllowed)
    }

    func testTheOwnersPageIsRefusedWhileTheSwitchIsOff() {
        XCTAssertEqual(verdict("o", owner: true, ownerAllowed: false), .refused(CoHostRules.ownerWebOff))
        // Listed as the owner, whatever the press says of itself.
        XCTAssertEqual(verdict("o", people: [person("o", owner: true)], ownerAllowed: false), .refused(CoHostRules.ownerWebOff))
    }

    func testTheOwnersPageRunsWhileTheSwitchIsOn() {
        XCTAssertEqual(verdict("o", owner: true), .allowed(.init(role: CoHostRules.roleOperator, owner: true)))
    }

    func testHelpersCarryOnWhileTheSwitchIsOff() {
        XCTAssertEqual(verdict("a", people: [person("a", role: CoHostRules.roleOperator)], ownerAllowed: false),
                       .allowed(.init(role: CoHostRules.roleOperator)))
    }

    func testASenderNotListedIsNeverAModerator() {
        XCTAssertEqual(verdict("x", people: [person("a")]), .unlisted)
        XCTAssertEqual(verdict(""), .unlisted)
    }

    func testSomeoneBeingRemovedIsRefused() {
        XCTAssertEqual(verdict("a", people: [person("a")], removing: ["a"]), .refused(CoHostRules.senderGone))
        XCTAssertEqual(verdict("a", removing: ["a"]), .refused(CoHostRules.senderGone))
    }

    func testOwnerControlIsToldAgainUntilTaken() async {
        var waits: [TimeInterval] = [], sends = 0
        let done = expectation(description: "taken")
        let teller = OwnerControlTell(sleep: { waits.append($0) })
        teller.tell {
            sends += 1
            if sends == 4 { done.fulfill(); return true }
            return false
        }
        await fulfillment(of: [done], timeout: 2)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(sends, 4)
        XCTAssertEqual(waits, [1, 2, 4])
        XCTAssertEqual(OwnerControlTell.delay(after: 12), 30)
    }

    func testANewerValueReplacesTheOneStillTrying() async {
        var old = 0, new = 0
        let teller = OwnerControlTell(sleep: { _ in await Task.yield() })
        teller.tell { old += 1; return false }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertGreaterThan(old, 1)
        let done = expectation(description: "new one taken")
        teller.tell { new += 1; done.fulfill(); return true }
        let before = old
        await fulfillment(of: [done], timeout: 2)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(old, before)
        XCTAssertEqual(new, 1)
        teller.stop()
    }

    func testWhoCountsAsInvited() {
        XCTAssertFalse(RoomWebOff.helpersInvited(people: [], inviteStates: []))
        XCTAssertFalse(RoomWebOff.helpersInvited(people: [person("o", owner: true), person("d", door: true)],
                                                 inviteStates: ["revoked", "cancelled"]))
        XCTAssertTrue(RoomWebOff.helpersInvited(people: [person("a")], inviteStates: []))
        XCTAssertTrue(RoomWebOff.helpersInvited(people: [], inviteStates: ["pending"]))
    }

    func testNothingIsSentForTheWebOnceItIsOff() {
        XCTAssertTrue(RoomWebOff.sends(switchOn: true, helpersInvited: false))
        XCTAssertTrue(RoomWebOff.sends(switchOn: false, helpersInvited: true))
        XCTAssertFalse(RoomWebOff.sends(switchOn: false, helpersInvited: false))
    }

    func testWhatEnds() {
        func ends(_ web: Bool, _ invited: Bool, _ laptop: Bool, _ questions: Bool) -> RoomWebOff.Ending {
            RoomWebOff.ending(madeForWeb: web, helpersInvited: invited, laptopAsked: laptop, questionsOn: questions)
        }
        XCTAssertEqual(ends(true, false, false, false), .end)
        XCTAssertEqual(ends(true, false, true, false), .letCrewGo)
        XCTAssertEqual(ends(true, false, false, true), .letCrewGo)
        XCTAssertEqual(ends(true, true, false, false), .keep)
        XCTAssertEqual(ends(false, false, false, false), .keep)
    }

    func testTheListingSaysWhoCameByTheCode() {
        let data = Data(#"{"cohosts":[{"id":"d","name":"D","door":true},{"id":"a","name":"A"}]}"#.utf8)
        XCTAssertEqual(CoHostRules.decodeListing(data)?.people.map(\.isDoor), [true, false])
    }

    private func goodbye(_ change: (inout RoomWebFacts) -> Void) -> [String: Any]? {
        var machine = RoomWebMachine(newID: { "room-1" })
        var facts = RoomWebFacts()
        facts.account = "token"
        facts.opening = 1
        _ = machine.step(facts, now: 10)
        change(&facts)
        for case .close(let body, _) in machine.step(facts, now: 20) {
            return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        }
        return nil
    }

    func testTheSwitchsGoodbyeSaysItIsOff() {
        let off = goodbye { $0.allowed = false }
        XCTAssertEqual(off?["closed"] as? Bool, true)
        XCTAssertEqual(off?["off"] as? Bool, true)
        // The room closing and signing out are a plain goodbye.
        XCTAssertNil(goodbye { $0.opening = nil }?["off"])
        XCTAssertNil(goodbye { $0.account = nil }?["off"])
    }

    /// The service drops a code helper after 2 minutes without a word from the Mac.
    func testNoWaitKeepsTheMacQuietForTwoMinutes() {
        let data = Data(#"{"retryMs":300000}"#.utf8)
        XCTAssertEqual(RoomWebAnswer.of(status: 429, data: data), .wait(seconds: 60))
        XCTAssertEqual(RoomWebAnswer.of(status: 503, data: data), .wait(seconds: 60))
        XCTAssertLessThanOrEqual(RoomWebMachine.longestBackOff + 40, 90)
    }
}
