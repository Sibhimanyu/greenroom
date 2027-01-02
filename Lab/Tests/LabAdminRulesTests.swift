import XCTest

final class LabAdminRulesTests: XCTestCase {
    private typealias R = LabAdminRules
    private func at(_ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Double { LabAdminSample.at(m, d, h, min) }
    private var now: Double { LabAdminSample.now }

    override func setUp() { R.calendar = LabAdminSample.utc() }

    private func decode<T: Decodable>(_ value: Any) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(LabAdminSample.json(value).utf8))
    }
    private func laptops() throws -> [LabAdminLaptopInfo] {
        let list: LabAdminLaptopList = try decode(LabAdminSample.laptops)
        return list.laptops
    }
    private func person(_ role: LabRole, offered: LabRole = .none, laptops: [String] = [], until: Double = 0, active: Bool = true) -> LabPerson {
        LabPerson(email: "lin@example.com", name: "Lin", role: role, offered: offered, laptops: laptops, until: until, active: active, signedIn: true)
    }

    func testDaysAtTheSameHours() {
        guard case .success(let days) = R.days(from: at(1, 4), to: at(1, 5), startMinute: 600, endMinute: 780, now: now) else { return XCTFail() }
        XCTAssertEqual(days, [LabSlot(starts: at(1, 4, 10), ends: at(1, 4, 13)), LabSlot(starts: at(1, 5, 10), ends: at(1, 5, 13))])
    }

    func testDaysRefused() {
        func words(_ from: Double, _ to: Double, _ s: Int, _ e: Int) -> String {
            if case .failure(let p) = R.days(from: from, to: to, startMinute: s, endMinute: e, now: now) { return p.words }
            return ""
        }
        XCTAssertEqual(words(at(1, 5), at(1, 4), 600, 700), "The last day is before the first day.")
        XCTAssertEqual(words(at(1, 4), at(1, 4), 700, 600), "The end time must be after the start time.")
        XCTAssertEqual(words(at(12, 30), at(12, 30), 600, 700), "That time has already passed.")
        XCTAssertEqual(words(at(1, 4), at(3, 4), 600, 700), "Ask for 31 days at most.")
    }

    func testDateRangeAndWeek() {
        XCTAssertEqual(R.dateRange([at(1, 4), at(1, 5), at(1, 6), at(1, 7), at(1, 8)]), "Mon 4 to Fri 8 Jan")
        XCTAssertEqual(R.dateRange([at(12, 30), at(12, 31), at(1, 1)]), "Wed 30 Dec to Fri 1 Jan")
        XCTAssertEqual(R.dateRange([at(1, 4), at(1, 6)]), "Mon 4, Wed 6 Jan")
        XCTAssertEqual(R.weekStart(now), at(12, 28))
        XCTAssertEqual(R.weekLabel(at(12, 28), now: now), "28 Dec 2026 to 3 Jan 2027")
        let weekOn = R.addDays(at(12, 28), 7), yearOn = at(12, 28) + 500 * 864e5
        XCTAssertEqual(R.weekLabel(weekOn, now: yearOn), "4 Jan to 10 Jan 2027", "not this year")
        XCTAssertEqual(R.weekLabel(weekOn, now: weekOn), "4 Jan to 10 Jan")
    }

    func testLaptopRows() throws {
        let l = try laptops()
        let rows = l.map { R.laptopRow($0, week: [], now: now) }
        XCTAssertEqual(rows.map(\.tag.word), ["In use", "Free", "Booked", "Offline", "Free"])
        XCTAssertEqual(rows[0].line, "Meera, until 1:00\u{00A0}PM. In a session now. Battery 82%, charging")
        XCTAssertTrue(rows[3].line.contains("Last seen 2 hours ago."), rows[3].line)
        XCTAssertFalse(rows[3].line.contains("Battery"), "offline: no battery")
        XCTAssertEqual(rows[4].warn, "The battery is low.")
        XCTAssertEqual(rows.map(\.canStart), [false, true, false, false, true])
    }

    func testStartSessionWordsForAnAdmin() {
        var lap = LabAdminLaptopInfo(laptop: "a", name: "Lab-01", online: true, state: "in_use")
        lap.using = LabAdminUsing(name: "Ada", email: "ada@example.com", mine: false)
        XCTAssertEqual(R.laptopRow(lap, week: [], now: now).line, "In use by Ada.")
        lap.using = nil
        lap.state = "free"
        let later = LabAdminBooking(booking: "b", request: "r", laptop: "a", starts: now + 3_600_000, ends: now + 7_200_000,
                                    state: "held", name: "Lin", email: "lin@example.com")
        let row = R.laptopRow(lap, week: [later], now: now)
        XCTAssertTrue(row.canStart)
        XCTAssertTrue(row.line.hasPrefix("Lin has it from "), row.line)
    }

    func testALaptopThatWentToSleep() {
        var lap = LabAdminLaptopInfo(laptop: "a", name: "Lab-01", online: true, state: "not_ready")
        lap.asleep = true
        let row = R.laptopRow(lap, week: [], now: now)
        XCTAssertEqual(row.tag.word, "Asleep")
        XCTAssertEqual(row.line, "Lab-01 is asleep. Open its lid or press a key.")
        XCTAssertFalse(row.canStart)
    }

    func testAnOfflineLowBatteryIsNotSaid() throws {
        var lap = try laptops()[3]
        lap.problem = "battery"
        lap.battery = 10
        let row = R.laptopRow(lap, week: nil, now: now)
        XCTAssertEqual(row.warn, "")
        XCTAssertFalse(row.line.contains("Battery"))
    }

    func testLaptopPageBlocksActionsDuringSomebodysBooking() throws {
        var data: LabAdminLaptopPageData = try decode(LabAdminSample.laptopPage)
        var page = R.laptopPage(data, now: now)
        XCTAssertEqual(page.actions, ["reset", "lock", "sleep", "restart"])
        XCTAssertTrue(page.restartAgent)
        XCTAssertEqual(page.update, "Update")
        XCTAssertEqual(page.health.last, .init(label: "Battery", value: "14%, not charging", good: false, warn: true))
        XCTAssertEqual(page.healthSummary, "164 GB free disk space.")
        data.laptop.now = LabAdminNow(booking: "b", name: "Ravi", email: "ravi@example.com", mine: false, starts: at(12, 31, 10), ends: at(12, 31, 13))
        page = R.laptopPage(data, now: now)
        XCTAssertEqual(page.actions, [])
        XCTAssertFalse(page.restartAgent)
        XCTAssertEqual(page.update, "Update when it is free")
        XCTAssertTrue(page.blocked.contains("during a booking"))
        XCTAssertEqual(page.using?.title, "Ravi is using it")
        // The admin's own booking stops nothing.
        data.laptop.now?.mine = true
        XCTAssertEqual(R.laptopPage(data, now: now).actions.count, 4)
    }

    func testLaptopPageOfflineOldAgentAndStarted() throws {
        var data: LabAdminLaptopPageData = try decode(LabAdminSample.laptopPage)
        data.laptop.online = false
        XCTAssertTrue(R.laptopPage(data, now: now).healthOld.hasPrefix("Old: from "))
        XCTAssertEqual(R.laptopPage(data, now: now).actions, [])
        data.laptop.online = true
        data.laptop.care = false
        XCTAssertTrue(R.laptopPage(data, now: now).install)
        XCTAssertNil(R.laptopPage(data, now: now).update)
        data.laptop.care = true
        data.requests = [LabAdminCare(id: "c", verb: "update", state: "started", asked: now, started: now)]
        let page = R.laptopPage(data, now: now)
        XCTAssertEqual(page.tag.word, "Updating")
        XCTAssertEqual(page.progress?.steps.count, 4)
        XCTAssertEqual(page.actions, [])
        XCTAssertEqual(page.blockedTitle, "Actions wait")
    }

    func testFailedUpdateStaysSaid() throws {
        var data: LabAdminLaptopPageData = try decode(LabAdminSample.laptopPage)
        data.requests = [LabAdminCare(id: "c", verb: "update", state: "failed", asked: now, done: now, reason: "checksum")]
        let page = R.laptopPage(data, now: now)
        XCTAssertEqual(page.update, "Try again")
        XCTAssertEqual(page.notes.first?.title, "The update to 0.1.13 did not work")
    }

    func testAsksFirstWhereTheWebDoes() {
        XCTAssertNil(R.ask("lock", laptop: "A"))
        XCTAssertNil(R.ask("sleep", laptop: "A"))
        XCTAssertNil(R.ask("update", laptop: "A"))
        XCTAssertEqual(R.ask("restart", laptop: "A")?.title, "Restart A?")
        XCTAssertEqual(R.ask("reset", laptop: "A")?.title, "Reset A for the next tester?")
        XCTAssertEqual(R.ask("restart_agent", laptop: "A")?.yes, "Restart agent")
    }

    func testUpdateAllWords() throws {
        let due = R.updatable(try laptops())
        XCTAssertEqual(due.map(\.name), ["Lab-04", "Lab-05"])
        XCTAssertEqual(R.updateAllWords(due), "Lab-05 updates now. Lab-04 is offline, so it updates when it is back, within 7 days.")
    }

    func testTheAdminListNamesWhatALaptopNeeds() {
        var lap = LabAdminLaptopInfo(laptop: "a", name: "Lab-01", online: true, state: "not_ready")
        lap.problem = "mic"
        lap.missing = ["mic", "input"]
        let row = R.laptopRow(lap, week: [], now: now)
        XCTAssertEqual(row.tag.word, "Not ready")
        XCTAssertEqual(row.warn, "", "said once")
        XCTAssertEqual(row.line, "Needs Microphone and Input Monitoring on that laptop.")
    }

    func testWhatMayBePressedOnAPerson() {
        XCTAssertEqual(R.personActions(person(.owner), iAmOwner: true, me: ""), [.handOver])
        XCTAssertEqual(R.personActions(person(.owner), iAmOwner: false, me: ""), [])
        XCTAssertEqual(R.personActions(person(.admin), iAmOwner: true, me: ""), [.removeAdmin, .remove])
        XCTAssertEqual(R.personActions(person(.admin), iAmOwner: false, me: ""), [])
        XCTAssertEqual(R.personActions(person(.admin), iAmOwner: true, me: "LIN@example.com"), [])
        XCTAssertEqual(R.personActions(person(.none, offered: .admin), iAmOwner: true, me: ""), [.takeBackOffer, .remove])
        XCTAssertEqual(R.personActions(person(.host), iAmOwner: true, me: ""), [.remove])
        XCTAssertEqual(R.personActions(person(.host), iAmOwner: false, me: ""), [.remove], "an admin may remove a host, as on the web")
        XCTAssertEqual(R.personActions(person(.host), iAmOwner: false, me: "LIN@example.com"), [])
        XCTAssertEqual(R.personActions(person(.host, offered: .admin), iAmOwner: true, me: ""), [.takeBackOffer, .remove])
        XCTAssertEqual(R.personActions(person(.host, offered: .admin), iAmOwner: false, me: ""), [], "the offer is the owner's")
    }

    private func next(starts: Double, ends: Double, running: Bool = false, whole: Bool = true) -> LabHostNext {
        LabHostNext(request: "r", booking: "b", laptop: "a", starts: starts, ends: ends, running: running, state: "held",
                    whole: whole ? LabAdminWhole(laptops: ["a"], days: []) : nil)
    }

    func testAHostsActionsAreTheBookings() {
        XCTAssertEqual(R.bookingActions(next(starts: now + 1000, ends: now + 2000), now: now), [.change, .give, .cancel])
        XCTAssertEqual(R.bookingActions(next(starts: now + 1000, ends: now + 2000, whole: false), now: now), [.cancel])
        XCTAssertEqual(R.bookingActions(next(starts: now - 1000, ends: now + 2000, running: true), now: now), [.freeUp])
        XCTAssertEqual(R.bookingActions(next(starts: now - 2000, ends: now - 1000), now: now), [])
        XCTAssertEqual(R.bookingActions(nil, now: now), [])
    }

    func testWhenAHostsBookingIs() {
        XCTAssertEqual(R.hostWhen(next(starts: at(1, 4, 10), ends: at(1, 4, 13)), now: now), "Next: \(R.day(at(1, 4, 10), now: now)), 10:00\u{00A0}AM to 1:00\u{00A0}PM")
        XCTAssertEqual(R.hostWhen(next(starts: now - 1000, ends: now + 60_000, running: true), now: now), "Booked now, until \(R.time(now + 60_000))")
        XCTAssertEqual(R.hostLaptops(person(.host, laptops: ["a", "b"]), names: ["a": "Lab-01", "b": "Lab-02"]), "Lab-01 and Lab-02")
    }


    func testHistoryWords() throws {
        let page: LabAdminHistoryPage = try decode(LabAdminSample.history)
        XCTAssertEqual(page.items.map(R.history), [
            "approved Meera on Lab-01 and Lab-02", "reset Lab-05. Done.", "locked Lab-05. Done.",
            "scheduled Lab-02 and Lab-03 for Divya, Mon 4 to Tue 5 Jan, 2:00\u{00A0}PM to 5:00\u{00A0}PM", "added Ravi as a host", "updated Lab-05. Done.", "added laptop Lab-04",
        ])
        let given = LabAdminHistoryItem(at: now, who: "a@example.com", what: "given",
                                        about: LabAdminHistoryAbout(name: "Lin", laptops: ["Lab-01"], fromName: "Ravi"))
        XCTAssertEqual(R.history(given), "gave a booking on Lab-01 from Ravi to Lin")
        let changed = LabAdminHistoryItem(at: now, who: "a@example.com", what: "changed",
                                          about: LabAdminHistoryAbout(name: "Lin", laptops: ["Lab-02"], days: [LabSlot(starts: at(1, 5, 10), ends: at(1, 5, 12))],
                                                                      wasLaptops: ["Lab-01"], wasDays: [LabSlot(starts: at(1, 4, 10), ends: at(1, 4, 12))]))
        XCTAssertEqual(R.history(changed), "changed a booking of Lin: now Lab-02, Tue 5 Jan, 10:00\u{00A0}AM to 12:00\u{00A0}PM (was Lab-01, Mon 4 Jan, 10:00\u{00A0}AM to 12:00\u{00A0}PM)")
        let claimed = LabAdminHistoryItem(at: now, who: "a@example.com", what: "laptop_claimed", about: LabAdminHistoryAbout(name: "Lab-06"))
        XCTAssertEqual(R.history(claimed), "entered the code for Lab-06")
    }

    func testUnevenDays() {
        func day(_ d: Int, _ from: Int = 10) -> LabSlot { LabSlot(starts: at(1, d, from), ends: at(1, d, 13)) }
        XCTAssertFalse(R.uneven([day(5), day(4)]))
        XCTAssertTrue(R.uneven([day(4), day(6)]))
        XCTAssertTrue(R.uneven([day(4), day(5, 11)]))
    }

    func testBookingWords() {
        var b = LabAdminBooking(booking: "b", request: "r", laptop: "l", starts: at(1, 1, 10), ends: at(1, 1, 12), state: "held", name: "Ravi", email: "ravi@example.com")
        XCTAssertTrue(R.canCancel(b, now: now))
        XCTAssertFalse(R.isRunning(b, now: now))
        XCTAssertEqual(R.cancelWords(b, laptop: "Lab-02", me: "priya@example.com"),
                       "Ravi: Lab-02, Fri 1 Jan, 10:00\u{00A0}AM to 12:00\u{00A0}PM. They get an email, and somebody else can then book the time.")
        XCTAssertTrue(R.cancelWords(b, laptop: "Lab-02", me: "RAVI@example.com").hasPrefix("Your booking: "))
        b.starts = at(12, 31, 10)
        b.ends = at(12, 31, 12)
        XCTAssertFalse(R.canCancel(b, now: now))
        XCTAssertTrue(R.isRunning(b, now: now))
        XCTAssertEqual(R.scheduledWords(by: "arun@example.com", name: "Arun", me: "p@example.com"), "Scheduled by Arun")
        XCTAssertEqual(R.scheduledWords(by: "arun@example.com", name: "", me: "p@example.com"), "Scheduled by arun@example.com")
        XCTAssertEqual(R.scheduledWords(by: nil, name: nil, me: ""), "")
    }

    func testApprovalWords() throws {
        let list: LabAdminRequests = try decode(LabAdminSample.requests)
        let body = LabAdminApproval(held: [.init(laptop: "l1")], notHeld: [.init(laptop: "l2", taken: [LabSlot(starts: at(1, 7, 10), ends: at(1, 7, 13))])], mail: "not_sent")
        XCTAssertEqual(R.approvalWords(list.requests[1], body),
                       "Approved Lab-01 for Divya. Lab-02 was not booked: it is taken on Thu 7 Jan. It is still waiting. The email to them could not be sent.")
    }

    func testWhoHearsOfAGivenBooking() {
        XCTAssertEqual(R.giveTold(from: "Ravi", fromMine: false, to: "", toMine: false), "Both of them get an email.")
        XCTAssertEqual(R.giveTold(from: "Ravi", fromMine: false, to: "Lin", toMine: false), "Ravi and Lin both get an email.")
        XCTAssertEqual(R.giveTold(from: "Priya", fromMine: true, to: "Lin", toMine: false), "Lin gets an email.")
        XCTAssertEqual(R.giveTold(from: "Priya", fromMine: true, to: "", toMine: false), "")
    }
}

final class LabAdminSheetRulesTests: XCTestCase {
    override func setUp() { LabAdminRules.calendar = LabAdminSample.utc() }

    func testTheHoursASheetOpensWith() {
        let morning = LabAdminRules.firstHours(LabAdminSample.at(1, 4, 9, 10))
        XCTAssertEqual(morning.0, 9 * 60 + 30)
        XCTAssertEqual(morning.1, 11 * 60 + 30)
        let late = LabAdminRules.firstHours(LabAdminSample.at(1, 4, 21, 5))
        XCTAssertEqual(late.0, 10 * 60)
        XCTAssertEqual(late.1, 12 * 60)
    }

    func testTheCalendarOffersChangeAndGiveOnlyForAHostsBooking() {
        var booking = LabAdminBooking(booking: "b", request: "r", laptop: "l", starts: LabAdminSample.at(1, 5, 10),
                                      ends: LabAdminSample.at(1, 5, 12), state: "held", name: "Lin", email: "Lin@example.com")
        booking.whole = LabAdminWhole(laptops: ["l"], days: [LabSlot(starts: booking.starts, ends: booking.ends)])
        func person(_ role: LabRole) -> LabPerson {
            LabPerson(email: "lin@example.com", name: "Lin", role: role, offered: .none, laptops: [], until: 0, active: true, signedIn: true)
        }
        let now = LabAdminSample.at(1, 4, 9)
        XCTAssertTrue(LabAdminRules.canMove(booking, people: [person(.host)], now: now))
        XCTAssertTrue(LabAdminRules.canMove(booking, people: [], now: now))
        XCTAssertFalse(LabAdminRules.canMove(booking, people: [person(.admin)], now: now))
        XCTAssertFalse(LabAdminRules.canMove(booking, people: [person(.owner)], now: now))
        XCTAssertFalse(LabAdminRules.canMove(booking, people: [], now: LabAdminSample.at(1, 5, 11)), "running")
    }
}
