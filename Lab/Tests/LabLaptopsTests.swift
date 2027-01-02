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

    func testCrewInvitedBeforeStarting() {
        func add(_ typed: String, to list: [LabCrewInvite] = []) -> Result<[LabCrewInvite], LabLaptopsRules.CrewProblem> {
            LabLaptopsRules.addCrew(typed, me: "me@example.com", to: list)
        }
        XCTAssertEqual(try add(" Grace@example.com ").get().map(\.role), [.moderator])
        XCTAssertThrowsError(try add("me@example.com").get())
        XCTAssertThrowsError(try add("grace").get())
        XCTAssertThrowsError(try add("a@x.org b@x.org").get())
        let full = (1...LabLaptopsRules.mostCrew).map { LabCrewInvite(email: "p\($0)@example.com", role: .moderator) }
        XCTAssertThrowsError(try add("one@example.com", to: full).get())
    }

    func testLaptopsOfOneTimeAreOneSpan() {
        let spans = LabLaptopsRules.spans([request("r", [("a", now, now + hour, .held), ("b", now, now + hour, .held), ("a", now + 24 * hour, now + 25 * hour, .held)])])
        XCTAssertEqual(spans.map(\.laptops), [["a", "b"], ["a"]])
        XCTAssertEqual(LabLaptopsRules.current(spans, now: now).map(\.names), [["A", "B"]])
        XCTAssertEqual(LabLaptopsRules.next(spans, now: now)?.starts, now + 24 * hour)
        XCTAssertTrue(LabLaptopsRules.current(spans, now: now + hour).isEmpty, "the end is not part of it")
    }

    func testWhichScreen() {
        func screen(_ signedIn: Bool = true, loaded: Bool = true, failure: String? = nil, org: LabOrg?, running: Bool = false) -> LabLaptopsScreen {
            LabLaptopsRules.screen(signedIn: signedIn, loaded: loaded, failure: failure, org: org, sessionRunning: running)
        }
        XCTAssertEqual(screen(false, org: nil), .signedOut)
        XCTAssertEqual(screen(loaded: false, org: nil), .loading)
        XCTAssertEqual(screen(loaded: false, failure: "No.", org: nil), .problem("No."))
        XCTAssertEqual(screen(org: nil), .noLab)
        XCTAssertEqual(screen(org: org(.none)), .noAccess)
        XCTAssertEqual(screen(org: org(.none), running: true), .host)
        XCTAssertEqual(screen(org: org(.host)), .host)
        XCTAssertEqual(screen(org: org(.admin)), .admin)
        XCTAssertEqual(screen(org: org(.owner)), .admin)
    }

    func testEveryLabIsOnTheOnePage() {
        func screen(_ chosen: LabRole, _ all: [LabRole]) -> LabLaptopsScreen {
            LabLaptopsRules.screen(signedIn: true, loaded: true, failure: nil, org: org(chosen), all: all.map { org($0) }, sessionRunning: false)
        }
        XCTAssertEqual(screen(.admin, [.admin, .owner]), .admin)
        XCTAssertEqual(screen(.admin, [.admin, .host]), .host, "I book in one of them")
        XCTAssertEqual(screen(.none, [.none]), .noAccess)
        XCTAssertEqual(screen(.none, [.none, .none]), .host)
    }

    func testMyBookingsHaveALineForEachBookingHeld() {
        let mine = [request("r", [("a", now, now + hour, .held), ("b", now + 24 * hour, now + 25 * hour, .held)]),
                    request("q", [("a", now, now + hour, .asked), ("b", now, now + hour, .asked)])]
        let lines = LabLaptopsRules.bookingLines(mine, shown: ["r-0"], place: "p", calendar: utc)
        XCTAssertEqual(lines.map(\.id), ["r-1", "q"])
        XCTAssertEqual(lines.map(\.booking), ["r-1", nil], "a request that waits is cancelled whole")
        XCTAssertEqual(lines.map(\.request), ["r", "q"])
        XCTAssertEqual(lines.map(\.tag), ["Booked", "Waiting"])
        XCTAssertEqual(lines.map(\.place), ["p", "p"])
    }

    private func calendar(_ zone: String) -> Calendar { var c = utc; c.timeZone = TimeZone(identifier: zone)!; return c }
    private func held(_ from: Double, _ to: Double) -> [LabSpan] { LabLaptopsRules.spans([request("r", [("l0", from, to, .held)])]) }

    /// At 15:5x the page said "No booking today" under a booking at 16:00 of the same day.
    func testABookingLaterTodayIsTodays() {
        for zone in ["UTC", "Asia/Kolkata", "America/Los_Angeles", "Pacific/Kiritimati"] {
            let c = calendar(zone)
            let midnight = LabLaptopsRules.tomorrow(now, c)
            let later = held(midnight - hour, midnight)
            let cards = LabLaptopsRules.todayCards(later, laptops: org(.host).laptops, rows: [], now: midnight - hour - 600_000, calendar: c)
            XCTAssertEqual(cards.map(\.action), [.cancel], zone)
            XCTAssertEqual(cards.map(\.line), ["11:00\u{00A0}PM to midnight. You can start at 11:00\u{00A0}PM."], zone)
            XCTAssertTrue(LabLaptopsRules.todayCards(held(midnight, midnight + hour), laptops: [], rows: [], now: midnight - 1, calendar: c).isEmpty, "tomorrow: \(zone)")
            XCTAssertEqual(LabLaptopsRules.todayCards(held(midnight, midnight + hour), laptops: [], rows: [], now: midnight, calendar: c).count, 1, zone)
        }
    }

    func testTheDayTurnsWhereThePersonIs() {
        let kolkata = calendar("Asia/Kolkata")
        // 11:00 UTC is 16:30 there; 19:00 UTC is already tomorrow.
        let span = held(now + 8 * hour, now + 9 * hour)
        XCTAssertTrue(LabLaptopsRules.today(span, now: now, calendar: kolkata).isEmpty)
        XCTAssertEqual(LabLaptopsRules.today(span, now: now, calendar: utc).count, 1)
        XCTAssertEqual(LabLaptopsRules.nothingLine(span, now: now, calendar: kolkata), "Next: L0, Fri 8 Jan, 12:30\u{00A0}AM to 1:30\u{00A0}AM.")
        XCTAssertEqual(LabLaptopsRules.nothingLine([], now: now), "Book a laptop to run a test.")
    }

    private func server(_ id: String = "l0", ready: Bool = true) -> LabLaptopRow {
        LabLaptopRow(id: "hub", name: "Lab-01", paired: false,
                     lab: LabServerLaptop(place: "p", lab: "Lab", laptop: id, name: "Lab-01", kind: "MacBook Air", online: true,
                                          ready: ready, why: "", until: 0, bonjour: ""))
    }

    func testARunningBookingCanBeStartedAndSaysWhyNot() {
        let lab = org(.host)
        func card(_ laptops: [LabOrgLaptop], _ rows: [LabLaptopRow]) -> LabTodayCard {
            LabLaptopsRules.todayCards(held(now - hour, now + hour), laptops: laptops, rows: rows, now: now, calendar: utc)[0]
        }
        var row = server()
        XCTAssertEqual(card(lab.laptops, [row]).tag, "Not reached yet", "it may not be started yet")
        var missing = lab.laptops
        missing[0].state = .notReady
        missing[0].missing = ["accessibility"]
        XCTAssertEqual(card(missing, [row]).tag, "Needs Accessibility on that laptop")
        XCTAssertNotNil(card(missing, [row]).why)
        row.problem = .notOnThisNetwork
        XCTAssertEqual(card(lab.laptops, [row]).fix, .lookAgain)
        XCTAssertFalse(card(lab.laptops, [row]).line.contains("Join its network"))
        row.problem = .looking
        XCTAssertEqual(card(lab.laptops, [row]).fix, .none)
        XCTAssertEqual(card(lab.laptops, [row]).tag, "Looking for it on this network\u{2026}")
    }

    func testTheOwnerAndAdminsStartOnAFreeLaptopAndReadWhoHasItNext() {
        var lab = org(.admin)
        XCTAssertEqual(LabLaptopsRules.startable(lab, spans: [], now: now), ["l0"])
        lab.laptops[0].allowed = false
        XCTAssertEqual(LabLaptopsRules.startable(lab, spans: [], now: now), [])
        XCTAssertEqual(LabLaptopsRules.startable(lab, spans: held(now - hour, now + hour), now: now), ["l0"])
        func booking(_ id: String, _ who: String, _ from: Double) -> LabAdminBooking {
            LabAdminBooking(booking: id, request: id, laptop: "l0", starts: from, ends: from + hour, state: "held",
                            name: who.capitalized, email: "\(who)@example.com")
        }
        let day = [booking("a", "lin", now + 2 * hour), booking("b", "sam", now + 30 * hour)]
        XCTAssertEqual(LabLaptopsRules.takenLater("l0", bookings: day, me: "ada@example.com", now: now, calendar: utc), "Lin has it from 1:00\u{00A0}PM")
        XCTAssertNil(LabLaptopsRules.takenLater("l0", bookings: day, me: "lin@example.com", now: now, calendar: utc))
        XCTAssertEqual(LabLaptopsRules.bookedToday(day, now: now, calendar: utc).map(\.booking), ["a"])
    }

    func testALabOneHasNoRoleInSaysFreeOrInUseNeverWho() {
        var laptop = org(.host).laptops[0]
        XCTAssertEqual(LabLaptopsRules.freeLine(laptop, now: now, calendar: utc), "Nobody has it right now.")
        laptop.state = .inUse
        laptop.freeAt = now + hour
        XCTAssertEqual(LabLaptopsRules.freeLine(laptop, now: now, calendar: utc), "Free from 12:00\u{00A0}PM today.")
        laptop.asleep = true
        laptop.name = "Lab-01"
        XCTAssertEqual(LabLaptopsRules.freeLine(laptop, now: now, calendar: utc), "Lab-01 is asleep. Open its lid or press a key. You can still ask for a later day.")
    }

    func testTimeLeftAndTheFiveMinutes() {
        XCTAssertEqual(LabLaptopsRules.left(until: now + 80 * 60_000, now: now), "1 h 20 min")
        XCTAssertEqual(LabLaptopsRules.left(until: now + 30_000, now: now), "1 min")
        XCTAssertNil(LabLaptopsRules.endingSoon(ends: now + 11 * 60_000, now: now))
        XCTAssertEqual(LabLaptopsRules.endingSoon(ends: now + 10 * 60_000, now: now), 10)
        XCTAssertEqual(LabLaptopsRules.endingSoon(ends: now + 3 * 60_000, now: now), 10)
        XCTAssertEqual(LabLaptopsRules.endingSoon(ends: now + 2 * 60_000, now: now), 2)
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
        for command in [LabCommand.shutDown, .logOut] { XCTAssertTrue(LabPermitRules.refuses(command)) }
        for command in [LabCommand.lock, .sleep, .restart] { XCTAssertFalse(LabPermitRules.refuses(command)) }
    }

    func testTheClientSaysTheServersWords() {
        XCTAssertEqual(LabLabsError.refused(status: 409, code: "taken", message: "Somebody has that time.", taken: []).errorDescription, "Somebody has that time.")
        XCTAssertEqual(LabLabsError.refused(status: 500, code: "", message: "forbidden", taken: []).errorDescription, "That did not work (500).")
    }
}
