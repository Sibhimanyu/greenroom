import XCTest

/// Day 29: the one value behind Zoom's mark beside the room's name and its card.
final class RoomCallStatusTests: XCTestCase {

    private let room = SavedRoom(name: "Physics, period 3")
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func facts(_ change: (inout RoomScreenFacts) -> Void = { _ in }) -> RoomScreenFacts {
        var facts = RoomScreenFacts()
        facts.isUp = true
        facts.accountReady = true
        change(&facts)
        return facts
    }

    private func visit(_ guests: RoomGuests = .none, wasOn: Bool = false, why: String? = nil) -> RoomVisitState {
        var visit = RoomVisitState()
        visit.guests = guests
        visit.guestsWhy = why
        if wasOn {
            visit.callSeen.follow(isCall: true, now: start)
            visit.callSeen.follow(isCall: false, now: start)
        }
        return visit
    }

    private func status(_ facts: RoomScreenFacts, _ visit: RoomVisitState, link: String? = nil) -> RoomCallStatus? {
        RoomCallStatus.make(room, facts: facts, visit: visit, link: link)
    }

    func testARoomWithNoCallShowsNothing() {
        XCTAssertNil(status(facts(), visit()))
    }

    func testNothingBeforeTheCallIsOn() {
        for guests in [RoomGuests.wanted(thenRecord: false), .joining(thenRecord: false), .retrying, .comingBack] {
            XCTAssertNil(status(facts(), visit(guests)), "\(guests)")
        }
        XCTAssertNil(status(facts { $0.isUp = false; $0.accountReady = false }, visit(.wanted(thenRecord: false))))
        // A first try that failed: the room\u{2019}s own line says so.
        XCTAssertNil(status(facts(), visit(.failed, why: "No network.")))
        XCTAssertNil(status(facts(), visit(.notBack)))
    }

    func testOnAndBeingFoundAgain() {
        let on = status(facts { $0.isCall = true }, visit(), link: "https://example.test/j/1?pwd=x")
        XCTAssertEqual(on?.state, .on)
        XCTAssertEqual(on?.title, "Zoom call is on")
        XCTAssertEqual(on?.shortLink, "example.test/j/\u{2026}")
        XCTAssertNil(on?.again)
        XCTAssertEqual(RoomCallStatus(state: .on, link: "https://us05web.example.test/j/82916390348?pwd=x").shortLink,
                       "us05web.example.test/j/\u{2026}")
        let again = status(facts { $0.isCall = true; $0.reconnecting = true }, visit(wasOn: true))
        XCTAssertEqual(again?.state, .reconnecting)
    }

    func testStartingAgainAfterItWasOn() {
        for guests in [RoomGuests.wanted(thenRecord: false), .joining(thenRecord: false), .retrying, .comingBack] {
            let status = status(facts(), visit(guests, wasOn: true))
            XCTAssertEqual(status?.state, .starting, "\(guests)")
            XCTAssertNil(status?.again)
        }
    }

    func testTheCounts() {
        let made = status(facts {
            $0.isCall = true
            $0.callGuests = (1...4).map { RoomScreenFacts.Guest(id: UInt32($0), name: "P\($0)") }
            $0.callWaiting = [.init(id: 9, name: "W"), .init(id: 10, name: "V")]
            $0.directCount = 1
        }, visit())!
        XCTAssertEqual(made.peopleWords, "4 participants")
        XCTAssertEqual(made.waitingWords, "2 waiting")
        XCTAssertEqual(made.directWords, "1 on the room link")
        let alone = status(facts { $0.isCall = true }, visit())!
        XCTAssertNil(alone.waitingWords)
        XCTAssertNil(alone.directWords)
        var one = alone
        one.people = 1
        XCTAssertEqual(one.peopleWords, "1 participant")
    }

    func testOffWithWhyFromTheOneTable() {
        let ended = facts { $0.callEnd = .timeLimit; $0.directCount = 2 }
        for guests in [RoomGuests.dropped, .none] {
            let off = status(ended, visit(guests, wasOn: true), link: "https://example.test/j/1")!
            XCTAssertEqual(off.state, .off)
            XCTAssertEqual(off.why, "Zoom\u{2019}s free time limit ended it.")
            XCTAssertEqual(off.again, RoomCallWords.restart)
            XCTAssertNil(off.shortLink)
            XCTAssertEqual(off.direct, 2)
        }
        let refused = status(facts(), visit(.notBack, wasOn: true, why: "The call was refused."))
        XCTAssertEqual(refused?.why, "The call was refused.")
        XCTAssertEqual(refused?.again, RoomCallWords.restart)
        // Restart call was pressed and failed; and a drop the beat never saw as on.
        let never = status(facts(), visit(.failed, wasOn: true, why: "No network."))
        XCTAssertEqual(never?.why, "No network.")
        XCTAssertEqual(never?.again, "Try again")
    }

    func testSinceWhen() {
        var seen = RoomCallSeen()
        seen.follow(isCall: true, now: start)
        seen.follow(isCall: true, now: start.addingTimeInterval(90))
        XCTAssertEqual(seen.since, start)
        seen.follow(isCall: false, now: start.addingTimeInterval(100))
        XCTAssertNil(seen.since)
        XCTAssertTrue(seen.was)
        XCTAssertEqual(RoomCallStatus.forWords(20), "Just started")
        XCTAssertEqual(RoomCallStatus.forWords(60), "For 1 minute")
        XCTAssertEqual(RoomCallStatus.forWords(12 * 60 + 40), "For 12 minutes")
        XCTAssertEqual(RoomCallStatus.forWords(3600), "For 1 hour")
        XCTAssertEqual(RoomCallStatus.forWords(2 * 3600 + 5 * 60), "For 2 hours 5 minutes")
    }

    func testTheTopLines() {
        var on = RoomCallStatus(state: .on, since: start)
        XCTAssertEqual(on.header(now: start.addingTimeInterval(120)), ["Zoom call is on", "For 2 minutes"])
        on.endsAt = start.addingTimeInterval(420)
        on.account = "maya@example.com"
        XCTAssertEqual(on.header(now: start.addingTimeInterval(120)),
                       ["Zoom call is on", "For 2 minutes", "About 5 minutes left", "Hosted by maya@example.com"])
        for end in RoomCallEnd.allCases {
            let off = status(facts { $0.callEnd = end }, visit(.dropped, wasOn: true))!
            XCTAssertEqual(off.header(now: start), ["Zoom call is off", end.brief])
            XCTAssertLessThanOrEqual(end.brief.count, 42, end.brief)
        }
        XCTAssertEqual(RoomCallEnd.allCases.map(\.brief),
                       ["Zoom\u{2019}s free time limit ended it.", "It was ended from another device.",
                        "Your account started another meeting.", "The connection was lost.", "The call ended."])
    }

    func testTheAccountAndTheTimeComeOnlyWithTheCall() {
        let with = facts {
            $0.isCall = true
            $0.callAccount = "maya@example.com"
            $0.callEndsAt = start
        }
        XCTAssertEqual(status(with, visit())?.account, "maya@example.com")
        XCTAssertEqual(status(with, visit())?.endsAt, start)
        var gone = with
        gone.isCall = false
        XCTAssertEqual(status(gone, visit(.dropped))?.state, .off)
        XCTAssertNil(status(gone, visit(.dropped))?.account)
        XCTAssertNil(status(gone, visit(.dropped))?.endsAt)
    }
}
