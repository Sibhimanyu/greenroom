import XCTest

/// The rules of the Laptops place, the labs client's words and what a permit may not do.
final class LabLaptopsPlaceTests: XCTestCase {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let hour = 3_600_000.0
    /// Thursday 7 January 2027, 11:00 UTC.
    private let now = 1_799_319_600_000.0

    private func org(_ role: LabRole, laptops: Int = 1) -> LabOrg {
        LabOrg(place: "p", name: "Design lab", role: role, offered: .none, until: 0,
               laptops: (0..<laptops).map { LabOrgLaptop(laptop: "l\($0)", name: "Lab-0\($0 + 1)", kind: "MacBook Air", state: .free, freeAt: 0, allowed: true) })
    }

    private func request(_ id: String, _ rows: [(String, Double, Double, LabBookingRow.State)]) -> LabRequestOfMine {
        LabRequestOfMine(request: id, about: "checkout", rows: rows.enumerated().map { i, r in
            LabBookingRow(booking: "\(id)-\(i)", laptop: r.0, laptopName: r.0.uppercased(), starts: r.1, ends: r.2, state: r.3)
        })
    }

    func testLaptopsOfOneTimeAreOneSpan() {
        let spans = LabLaptopsRules.spans([request("r", [("a", now, now + hour, .held), ("b", now, now + hour, .held), ("a", now + 24 * hour, now + 25 * hour, .held)])])
        XCTAssertEqual(spans.map(\.laptops), [["a", "b"], ["a"]])
        XCTAssertEqual(LabLaptopsRules.current(spans, now: now).map(\.names), [["A", "B"]])
        XCTAssertEqual(LabLaptopsRules.next(spans, now: now)?.starts, now + 24 * hour)
        XCTAssertTrue(LabLaptopsRules.current(spans, now: now + hour).isEmpty, "the end is not part of it")
    }

    func testWhichScreen() {
        func screen(_ signedIn: Bool = true, loaded: Bool = true, failure: String? = nil, org: LabOrg?, _ mine: [LabRequestOfMine] = [], running: Bool = false) -> LabLaptopsScreen {
            LabLaptopsRules.screen(signedIn: signedIn, loaded: loaded, failure: failure, org: org, spans: LabLaptopsRules.spans(mine), sessionRunning: running, now: now)
        }
        XCTAssertEqual(screen(false, org: nil), .signedOut)
        XCTAssertEqual(screen(loaded: false, org: nil), .loading)
        XCTAssertEqual(screen(loaded: false, failure: "No.", org: nil), .problem("No."))
        XCTAssertEqual(screen(org: nil), .noLab)
        XCTAssertEqual(screen(org: org(.none)), .noAccess)
        guard case .waiting = screen(org: org(.none), [request("r", [("l0", now + hour, now + 2 * hour, .asked)])]) else { return XCTFail("waiting") }
        XCTAssertEqual(screen(org: org(.host, laptops: 0)), .emptyLab)
        XCTAssertEqual(screen(org: org(.host)), .noBooking)
        XCTAssertEqual(screen(org: org(.host), [request("r", [("l0", now - hour, now + hour, .held)])]), .booked)
        XCTAssertEqual(screen(org: org(.admin), running: true), .booked)
    }

    func testCardsNeverSayWho() {
        var laptop = org(.host).laptops[0]
        laptop.state = .inUse
        laptop.freeAt = now + hour
        let card = LabLaptopsRules.card(laptop, row: nil, mine: nil, canBook: false, now: now, calendar: utc)
        XCTAssertEqual(card.state, "In use")
        XCTAssertEqual(card.line, "MacBook Air \u{00B7} free from 12:00")
        XCTAssertEqual(card.action, .none)
        laptop.state = .free
        XCTAssertEqual(LabLaptopsRules.card(laptop, row: nil, mine: nil, canBook: true, now: now).action, .book)
    }

    func testTheServerSaysWhatMayBeStartedAtOnce() {
        var lab = org(.admin)
        lab.laptops[0].state = .free
        lab.laptops[0].allowed = true
        let row = LabLaptopRow(id: "hub", name: "Lab-01", paired: false,
                               lab: LabServerLaptop(place: "p", lab: "Lab", laptop: "l0", name: "Lab-01", kind: "MacBook Air", online: true,
                                                    ready: true, why: "", until: 0, bonjour: ""))
        let free = LabLaptopsRules.card(lab.laptops[0], row: row, mine: nil, canBook: true, now: now)
        XCTAssertEqual(free.action, .start)
        XCTAssertEqual(LabLaptopsRules.noBookingLine(isAdmin: true, cards: [free]), "Start on a free laptop now, or book one for later.")
        XCTAssertEqual(LabLaptopsRules.noBookingLine(isAdmin: true, cards: []), "Book a laptop for later.", "nothing to start")
        XCTAssertEqual(LabLaptopsRules.noBookingLine(isAdmin: false, cards: [free]), "Ask for a time. It shows here once an admin says yes.")
        XCTAssertEqual(LabLaptopsRules.startable(lab, spans: [], now: now), ["l0"])
        lab.laptops[0].allowed = false
        XCTAssertEqual(LabLaptopsRules.card(lab.laptops[0], row: row, mine: nil, canBook: true, now: now).action, .book)
        XCTAssertEqual(LabLaptopsRules.startable(lab, spans: [], now: now), [])
        let booked = LabLaptopsRules.spans([request("r", [("l0", now - hour, now + hour, .held)])])
        XCTAssertEqual(LabLaptopsRules.startable(lab, spans: booked, now: now), ["l0"])
    }

    func testALaptopWithoutAPermissionIsNotReadyAndNothingStarts() {
        var laptop = org(.admin).laptops[0]
        laptop.state = .notReady
        laptop.missing = ["accessibility"]
        let card = LabLaptopsRules.card(laptop, row: nil, mine: nil, canBook: true, now: now)
        XCTAssertEqual(card.state, "Not ready")
        XCTAssertEqual(card.still, "Needs Accessibility on that laptop")
        XCTAssertEqual(card.action, .book, "another day stays possible")
    }

    func testTimeLeftAndTheFiveMinutes() {
        XCTAssertEqual(LabLaptopsRules.left(until: now + 80 * 60_000, now: now), "1 h 20 min")
        XCTAssertEqual(LabLaptopsRules.left(until: now + 30_000, now: now), "1 min")
        XCTAssertNil(LabLaptopsRules.endingSoon(ends: now + 6 * 60_000, now: now))
        XCTAssertEqual(LabLaptopsRules.endingSoon(ends: now + 5 * 60_000, now: now), 5)
        XCTAssertNil(LabLaptopsRules.endingSoon(ends: now, now: now))
        XCTAssertNil(LabLaptopsRules.endingSoon(ends: nil, now: now))
    }

    func testTheDatesAFormAsksFor() {
        let today = LabLaptopsRules.date(now)
        let later = utc.date(byAdding: .day, value: 2, to: today)!
        guard case .ok(let days) = LabLaptopsRules.slots(from: today, to: later, startMinutes: 600, endMinutes: 660, now: now, calendar: utc) else { return XCTFail() }
        XCTAssertEqual(days.count, 2, "today's hour is over at 11:00")
        XCTAssertEqual(LabLaptopsRules.slots(from: today, to: today, startMinutes: 660, endMinutes: 660, now: now, calendar: utc), .problem("The end has to be after the start."))
        XCTAssertEqual(LabLaptopsRules.slots(from: later, to: today, startMinutes: 600, endMinutes: 660, now: now, calendar: utc), .problem("The last day is before the first."))
        let far = utc.date(byAdding: .day, value: 40, to: today)!
        XCTAssertEqual(LabLaptopsRules.slots(from: today, to: far, startMinutes: 720, endMinutes: 780, now: now, calendar: utc), .problem("Book 31 days at most at a time."))
    }

    func testAPermitCannotDoWhatTheAgentRefuses() {
        for command in [LabCommand.sleep, .restart, .shutDown, .logOut] { XCTAssertTrue(LabPermitRules.refuses(command)) }
        XCTAssertFalse(LabPermitRules.refuses(.lock))
    }

    func testTheClientSaysTheServersWords() {
        XCTAssertEqual(LabLabsError.refused(status: 409, code: "taken", message: "Somebody has that time.", taken: []).errorDescription, "Somebody has that time.")
        XCTAssertEqual(LabLabsError.refused(status: 500, code: "", message: "forbidden", taken: []).errorDescription, "That did not work (500).")
    }
}
