import XCTest

/// The rooms page's habits (day 27): what is found, what is offered when, and the few words said about it.
final class RoomHabitTests: XCTestCase {
    private var calendar = Calendar(identifier: .gregorian)
    private let locale = Locale(identifier: "en_US_POSIX")

    override func setUp() {
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        // Saturday and Sunday: the region says which days are the weekend.
        calendar.locale = Locale(identifier: "en_GB")
    }

    /// December 2026: the 3rd, 10th, 17th, 24th and 31st are Thursdays; the 26th and 27th are a weekend.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func room(_ name: String, _ opens: [Date]) -> SavedRoom {
        var room = SavedRoom(name: name)
        for one in opens.sorted() { room.opened(at: one) }
        return room
    }

    private func due(_ rooms: [SavedRoom], _ now: Date) -> RoomHabitRules.Due? {
        RoomHabitRules.due(rooms, now: now, calendar: calendar, locale: locale)
    }

    private func daily(_ days: [Int], _ hour: Int = 9, _ minute: Int = 30) -> SavedRoom {
        room("Book Reading", days.map { date($0, hour, minute) })
    }

    // MARK: The habits

    func testEveryDay() {
        let found = due([daily(Array(20...26))], date(27, 9, 25))
        XCTAssertEqual(found?.habit.kind, .daily)
        XCTAssertEqual(found?.habit.slot, date(27, 9, 30))
        XCTAssertEqual(found?.habit.unbroken, true)
    }

    func testFourDaysOfSevenAreEnoughAndThreeAreNot() {
        XCTAssertEqual(due([daily([21, 22, 26, 27])], date(28, 9))?.habit.kind, .daily)
        XCTAssertNil(due([daily([22, 26, 27])], date(28, 9)))
    }

    func testWeekdaysAreNotOfferedAtTheWeekend() {
        let work = daily([14, 15, 16, 17, 18, 21, 22, 23, 24, 25])
        XCTAssertEqual(due([work], date(28, 9))?.habit.kind, .weekdays)
        XCTAssertEqual(due([work], date(28, 9))?.habit.unbroken, true)
        XCTAssertNil(due([work], date(26, 9, 30)))
        XCTAssertNil(due([work], date(27, 9, 30)))
    }

    func testWhereOnlySundayIsTheWeekend() {
        calendar.locale = Locale(identifier: "en_IN")
        XCTAssertTrue(!calendar.isDateInWeekend(date(26, 9)), "Saturday is a working day here")
        // One week of every day is enough.
        XCTAssertEqual(due([daily(Array(20...26))], date(27, 9, 30))?.habit.kind, .daily)
        // Monday to Saturday: weekdays, and quiet on Sunday.
        let six = daily([14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26])
        XCTAssertEqual(due([six], date(28, 9))?.habit.kind, .weekdays)
        XCTAssertNil(due([six], date(27, 9, 30)))
    }

    func testASaturdayNeverOpenedIsNotOfferedWhereItIsAWorkingDay() {
        calendar.locale = Locale(identifier: "en_IN")
        let five = daily([14, 15, 16, 17, 18, 21, 22, 23, 24, 25])
        XCTAssertNil(due([five], date(26, 9, 30)))
        XCTAssertEqual(due([five], date(28, 9))?.habit.kind, .weekdays)
        // The first week says nothing of a day it has not reached yet.
        XCTAssertEqual(due([daily([21, 22, 23, 24])], date(25, 9))?.habit.kind, .weekdays)
    }

    func testOneOddWeekendOpenDoesNotOfferTheOtherDay() {
        let work = daily([14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25])
        XCTAssertNil(due([work], date(27, 9, 30)), "a Saturday once says nothing of Sunday")
    }

    func testWeekly() {
        let hall = room("Hall", [3, 10, 17].map { date($0, 19) })
        let found = due([hall], date(24, 18, 30))
        XCTAssertEqual(found?.habit.kind, .weekly(5))
        XCTAssertEqual(found?.habit.unbroken, false)
        XCTAssertNil(due([hall], date(23, 19)), "a Wednesday")
        XCTAssertNil(due([room("Hall", [10, 17].map { date($0, 19) })], date(24, 19)), "twice is not a habit")
    }

    func testTheTimesMustBeNearTheirMiddle() {
        XCTAssertNil(due([room("Loose", [date(20, 7), date(21, 9), date(22, 11), date(23, 13)])], date(24, 10)))
        let near = room("Near", [date(19, 9, 5), date(20, 9, 30), date(21, 9, 32), date(22, 10, 10)])
        XCTAssertEqual(due([near], date(23, 9, 30))?.habit.slot, date(23, 9, 30))
    }

    func testAStoppedHabitGoesQuiet() {
        XCTAssertNil(due([daily(Array(14...21))], date(26, 9, 30)))
        XCTAssertNil(due([room("Hall", [date(26, 19, month: 11), date(3, 19), date(10, 19)])], date(31, 19)))
    }

    func testOfferedFromAnHourBeforeToThreeQuartersAfter() {
        let book = daily(Array(20...26))
        XCTAssertNil(due([book], date(27, 8, 29)))
        XCTAssertNotNil(due([book], date(27, 8, 30)))
        XCTAssertNotNil(due([book], date(27, 10, 15)))
        XCTAssertNil(due([book], date(27, 10, 16)))
    }

    func testNotWhenAlreadyOpenedForIt() {
        var book = daily(Array(20...26))
        book.opened(at: date(27, 8, 40))
        XCTAssertNil(due([book], date(27, 9, 30)))
        // Opened at eight and again at a quarter to nine: one open, but the second was for it.
        var twice = daily(Array(20...26))
        twice.opened(at: date(27, 8))
        twice.opened(at: date(27, 8, 45))
        XCTAssertNil(due([twice], date(27, 9, 30)))
        var early = daily(Array(20...26))
        early.opened(at: date(27, 6))
        XCTAssertNotNil(due([early], date(27, 9, 30)), "hours before is not for it")
    }

    func testTwoAtOnceTheNearerThenTheOneOpenedMore() {
        let nine = daily(Array(20...26), 9, 0), half = daily(Array(20...26))
        XCTAssertEqual(due([nine, half], date(27, 9, 25))?.room, half.id)
        XCTAssertEqual(due([nine, half], date(27, 9, 5))?.room, nine.id)
        let more = daily(Array(10...26))
        XCTAssertEqual(due([half, more], date(27, 9, 30))?.room, more.id)
    }

    func testOneRoomWithTwoTimes() {
        let both = room("Both", (20...26).flatMap { [date($0, 9), date($0, 19)] })
        XCTAssertEqual(due([both], date(27, 9))?.habit.slot, date(27, 9))
        XCTAssertEqual(due([both], date(27, 19))?.habit.slot, date(27, 19))
        XCTAssertNil(due([both], date(27, 14)))
    }

    func testAroundMidnight() {
        let late = room("Late", [date(19, 23, 50), date(21, 0, 10), date(21, 23, 55), date(23, 0, 5), date(23, 23, 55)])
        let before = due([late], date(24, 23, 30))
        XCTAssertEqual(before?.habit.slot, date(24, 23, 55))
        XCTAssertNotNil(due([late], date(25, 0, 20)))
        let night = room("Night", [4, 11, 18].map { date($0, 0, 30) })
        let found = due([night], date(25, 0, 30))
        XCTAssertEqual(found?.habit.kind, .weekly(6))
        XCTAssertTrue(found?.line.contains("Thursday night") == true, found?.line ?? "nothing")
    }

    func testAClockChangeKeepsTheWallClockTime() {
        // London goes forward on 29 March 2026.
        let book = room("Book", (22...28).map { date($0, 9, 30, month: 3) })
        XCTAssertEqual(due([book], date(29, 9, 30, month: 3))?.habit.slot, date(29, 9, 30, month: 3))
        XCTAssertEqual(due([book], date(30, 9, 30, month: 3))?.habit.slot, date(30, 9, 30, month: 3))
        // A time the clocks skip does not trap or vanish.
        let skipped = room("Skip", (22...28).map { date($0, 1, 30, month: 3) })
        XCTAssertNotNil(due([skipped], date(29, 2, 0, month: 3)))
    }

    // MARK: What is kept

    func testShortReopensAreOneAndOnlySixtyAreKept() {
        var room = SavedRoom(name: "Hall")
        room.opened(at: date(1, 9))
        room.opened(at: date(1, 10, 29))
        XCTAssertEqual(room.openedAt, [date(1, 9)])
        XCTAssertEqual(room.lastUsed, date(1, 10, 29))
        room.opened(at: date(1, 10, 30))
        XCTAssertEqual(room.openedAt, [date(1, 10, 30), date(1, 9)])
        for n in 0..<80 { room.opened(at: date(2, 0).addingTimeInterval(Double(n) * 7200)) }
        XCTAssertEqual(room.openedAt.count, RoomHabitRules.kept)
        XCTAssertGreaterThan(room.openedAt[0], room.openedAt[1])
    }

    func testAnOldFileReadsAsEmptyAndAnEmptyListIsNotWritten() throws {
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","name":"Hall","sessionIDs":["a take"]}"#
        let room = try JSONDecoder().decode(SavedRoom.self, from: Data(old.utf8))
        XCTAssertEqual(room.openedAt, [])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(room), as: UTF8.self).contains("openedAt"))
        var opened = room
        opened.opened(at: date(27, 9))
        let data = try JSONEncoder().encode(opened)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"openedAt\":["))
        XCTAssertEqual(try JSONDecoder().decode(SavedRoom.self, from: data), opened)
    }

    func testOpensAreSeededOnceFromTheRecordingsNames() throws {
        let names = ["Hall - 2026-12-21 09-30 (2)", "Hall - 2026-12-21 09-45", "Hall - 2026-12-22 09-30", "a take"]
        calendar = .current
        XCTAssertEqual(RoomHabitRules.seeded(folders: names, calendar: calendar), [date(22, 9, 30), date(21, 9, 30)])
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","sessionIDs":["Hall - 2026-12-22 09-30"]}"#
        XCTAssertEqual(try JSONDecoder().decode(SavedRoom.self, from: Data(old.utf8)).openedAt, [date(22, 9, 30)])
        let kept = #"{"id":"00000000-0000-0000-0000-000000000001","openedAt":[1000],"sessionIDs":["Hall - 2026-12-22 09-30"]}"#
        XCTAssertEqual(try JSONDecoder().decode(SavedRoom.self, from: Data(kept.utf8)).openedAt,
                       [Date(timeIntervalSinceReferenceDate: 1000)])
    }

    func testACopiedRoomStartsWithNone() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var library = RoomLibrary(folder: folder, firstName: "Hall")
        let id = library.rooms[0].id
        library.update(id) { $0.opened(at: Date()) }
        XCTAssertEqual(library.duplicate(id)?.openedAt, [])
    }

    // MARK: The words

    func testEveryLineIsShortAndCalm() {
        let kinds: [RoomHabitRules.Kind] = [.daily, .weekdays] + (1...7).map { .weekly($0) }
        for twelve in ["en_US", "en_GB"] {
            for kind in kinds {
                for hour in 0..<24 {
                    for apart in [-50, 0, 30] {
                        for unbroken in [false, true] {
                            for day in 20...26 {
                                let slot = date(day, hour, 45)
                                let line = RoomHabitRules.line(
                                    .init(kind: kind, slot: slot, unbroken: unbroken),
                                    now: slot.addingTimeInterval(Double(apart) * 60), calendar: calendar,
                                    locale: Locale(identifier: twelve))
                                XCTAssertLessThanOrEqual(line.count, RoomHabitRules.longestLine, line)
                                XCTAssertFalse(line.contains("!"), line)
                                if !unbroken { XCTAssertFalse(line.contains("always") || line.contains("Every "), line) }
                            }
                        }
                    }
                }
            }
        }
    }

    func testTheLineIsTheSameAllDayAndFollowsTheClockSetting() {
        let habit = RoomHabitRules.Habit(kind: .daily, slot: date(27, 9, 30), unbroken: false)
        let line = { RoomHabitRules.line(habit, now: $0, calendar: self.calendar, locale: self.locale) }
        XCTAssertEqual(line(date(27, 9, 25)), line(date(27, 9, 35)))
        XCTAssertEqual(RoomHabitRules.time(date(27, 21, 30), calendar: calendar, locale: Locale(identifier: "en_GB")), "21:30")
        XCTAssertTrue(RoomHabitRules.time(date(27, 21, 30), calendar: calendar, locale: Locale(identifier: "en_US"))
            .hasPrefix("9:30"))
    }

    func testALongNameIsCutOnTheButton() {
        XCTAssertEqual(RoomHabitRules.openWords("Book Reading"), "Open Book Reading")
        let long = RoomHabitRules.openWords(String(repeating: "Very long ", count: 9))
        XCTAssertLessThanOrEqual(long.count, "Open ".count + 28)
        XCTAssertTrue(long.hasSuffix("\u{2026}"))
    }
}
