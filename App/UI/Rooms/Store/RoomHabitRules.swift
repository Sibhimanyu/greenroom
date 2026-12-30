//
//  RoomHabitRules.swift
//  Greenroom Rooms
//
//  When each room is usually opened, and what the rooms page says about it (day 27). Careful, never a guess: a
//  habit has to have happened often enough, lately, and the line claims only what was found. Nothing here reads
//  the clock, keeps a log or leaves the Mac: `now`, the calendar and the locale are given.
//
import Foundation

/// `SavedRoom.openedAt` in rooms.json: not written while there is nothing in it.
@propertyWrapper struct RoomOpens: Codable, Equatable {
    var wrappedValue: [Date]

    init(wrappedValue: [Date]) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws { wrappedValue = try [Date](from: decoder) }
    func encode(to encoder: Encoder) throws { try wrappedValue.encode(to: encoder) }
}

extension KeyedEncodingContainer {
    mutating func encode(_ opens: RoomOpens, forKey key: Key) throws {
        if !opens.wrappedValue.isEmpty { try encode(opens.wrappedValue, forKey: key) }
    }
}

enum RoomHabitRules {
    /// The most opens a room keeps.
    static let kept = 60
    /// Opens of one room this close together are one.
    static let together: TimeInterval = 90 * 60
    /// A habit is offered this long before its time and this long after.
    static let before: TimeInterval = 60 * 60
    static let after: TimeInterval = 45 * 60
    /// How far from the middle time an open may be and still count.
    static let spread: TimeInterval = 45 * 60
    /// The longest line under the greeting.
    static let longestLine = 30

    enum Kind: Equatable {
        case daily, weekdays
        /// Calendar weekday of the usual time, 1 is Sunday.
        case weekly(Int)
    }

    struct Habit: Equatable {
        var kind: Kind
        /// The occurrence nearest to now.
        var slot: Date
        /// Not one missed: seven days, the last five weekdays, or the last four weeks.
        var unbroken: Bool
    }

    /// The room the page offers now, and the line that says why.
    struct Due: Equatable {
        var room: UUID
        var line: String
        var habit: Habit
    }

    // MARK: What is kept

    /// Newest first. An open soon after the last one is that one.
    static func adding(_ date: Date, to opens: [Date]) -> [Date] {
        if let last = opens.first, abs(date.timeIntervalSince(last)) < together { return opens }
        return Array(([date] + opens).prefix(kept))
    }

    /// From before opens were kept: the date and time in a recording folder\u{2019}s name ("Hall - 2026-12-21 09-30").
    static func seeded(folders: [String], calendar: Calendar) -> [Date] {
        let dates = folders.compactMap { name -> Date? in
            guard let stamp = name.range(of: #" - \d{4}-\d{2}-\d{2} \d{2}-\d{2}( \(\d+\))?$"#,
                                         options: .regularExpression) else { return nil }
            let n = name[stamp].split { !$0.isNumber }.compactMap { Int($0) }
            guard n.count >= 5 else { return nil }
            return calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4]))
        }
        return dates.sorted().reduce(into: [Date]()) { opens, date in opens = adding(date, to: opens) }
    }

    // MARK: The habits

    /// The wall clock time `minute` on the day that starts at `day`. A time the clocks skip is the next one.
    private static func at(_ day: Date, _ minute: Int, _ calendar: Calendar) -> Date {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
    }

    private static func day(_ day: Date, back: Int, _ calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: -back, to: day) ?? day)
    }

    /// The day whose `minute` is nearest to now: yesterday, today or tomorrow, for times around midnight.
    private static func nearestDay(_ minute: Int, to now: Date, _ calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        return [1, 0, -1].map { day(today, back: $0, calendar) }
            .min { abs(at($0, minute, calendar).timeIntervalSince(now)) < abs(at($1, minute, calendar).timeIntervalSince(now)) }
            ?? today
    }

    /// How far from `minute` on that day the nearest open was; nil when none was near enough.
    private static func offset(_ day: Date, _ minute: Int, _ opens: [Date], _ calendar: Calendar) -> TimeInterval? {
        let time = at(day, minute, calendar)
        return opens.map { $0.timeIntervalSince(time) }.filter { abs($0) <= spread }.min { abs($0) < abs($1) }
    }

    private struct Found {
        var habit: Habit
        var minute: Int
        var hits: Int
        var off: TimeInterval
    }

    /// What the days before the occurrence nearest to now say about this time of day.
    private static func found(near guess: Int, _ opens: [Date], now: Date, _ calendar: Calendar) -> Found? {
        // The middle one of the times near the guess, to the nearest five minutes.
        var slotDay = nearestDay(guess, to: now, calendar)
        let near = (1...28).compactMap { offset(day(slotDay, back: $0, calendar), guess, opens, calendar) }.sorted()
        guard !near.isEmpty else { return nil }
        let middle = (near[(near.count - 1) / 2] + near[near.count / 2]) / 2
        let minute = ((guess + Int((middle / 300).rounded()) * 5) % 1440 + 1440) % 1440
        slotDay = nearestDay(minute, to: now, calendar)

        let past = (1...28).map { day(slotDay, back: $0, calendar) }
        func hits(_ days: [Date]) -> [TimeInterval] { days.compactMap { offset($0, minute, opens, calendar) } }
        let daily = hits(Array(past.prefix(7)))
        let atWeekends = hits(past.prefix(7).filter { calendar.isDateInWeekend($0) }).count
        let workdays = Array(past.filter { !calendar.isDateInWeekend($0) }.prefix(7))
        let working = hits(workdays)
        let weekly = hits([7, 14, 21, 28].map { past[$0 - 1] })

        let kind: Kind, matched: [TimeInterval], unbroken: Bool
        // "Every day" takes the weekend too (which days those are is the region's: here it may be Sunday alone).
        // Without it, it is weekdays; and a weekend day is only offered when that day was opened lately.
        let weekend = calendar.isDateInWeekend(slotDay)
        // A working day this room is never opened on (Saturday, where the region works Saturdays) is not offered.
        let weeksBack = [past[6], past[13]].filter { back in opens.contains { $0 < back } }
        let skipped = !weeksBack.isEmpty && hits(weeksBack).isEmpty
        if daily.count >= 4 && atWeekends > 0 && (!weekend || !hits([past[6], past[13]]).isEmpty) {
            (kind, matched, unbroken) = (.daily, daily, daily.count == 7)
        } else if !weekend && working.count >= 4 && !skipped {
            (kind, matched, unbroken) = (.weekdays, working, hits(Array(workdays.prefix(5))).count == 5)
        } else if weekly.count >= 3 {
            (kind, matched, unbroken) = (.weekly(calendar.component(.weekday, from: slotDay)), weekly, weekly.count == 4)
        } else {
            return nil
        }
        return Found(habit: Habit(kind: kind, slot: at(slotDay, minute, calendar), unbroken: unbroken), minute: minute,
                     hits: matched.count, off: matched.reduce(0) { $0 + abs($1) } / Double(matched.count))
    }

    /// Every time of day this room has a habit at, the surest first. One habit is counted once.
    static func habits(_ opens: [Date], now: Date, calendar: Calendar) -> [Habit] {
        let minutes = Set(opens.map { date -> Int in
            let c = calendar.dateComponents([.hour, .minute], from: date)
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
        let all = minutes.sorted().compactMap { found(near: $0, opens, now: now, calendar) }
            .sorted { ($0.hits, -$0.off, -$0.minute) > ($1.hits, -$1.off, -$1.minute) }
        var out: [Found] = []
        for one in all where !out.contains(where: { kept in
            let apart = abs(kept.minute - one.minute)
            return min(apart, 1440 - apart) <= 90
        }) {
            out.append(one)
        }
        return out.map(\.habit)
    }

    /// The room to offer now: its habit's time is near and it has not been opened for it. Of two, the nearer in
    /// time, then the one opened more.
    static func due(_ rooms: [SavedRoom], now: Date, calendar: Calendar, locale: Locale) -> Due? {
        var best: (room: SavedRoom, habit: Habit, apart: TimeInterval)?
        for room in rooms {
            for habit in habits(room.openedAt, now: now, calendar: calendar) {
                let start = habit.slot.addingTimeInterval(-before)
                guard now >= start, now <= habit.slot.addingTimeInterval(after),
                      !(room.openedAt + [room.lastUsed].compactMap { $0 }).contains(where: { $0 >= start }) else { continue }
                let apart = abs(habit.slot.timeIntervalSince(now))
                if let had = best, (had.apart, -had.room.openedAt.count) <= (apart, -room.openedAt.count) { continue }
                best = (room, habit, apart)
            }
        }
        return best.map { Due(room: $0.room.id, line: line($0.habit, now: now, calendar: calendar, locale: locale),
                              habit: $0.habit) }
    }

    // MARK: The words

    /// 9:30 as this Mac writes it, 12 or 24 hours.
    static func time(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter.string(from: date)
    }

    private static let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// The line under the greeting. One of a few, by the date, so it is the same all day.
    static func line(_ habit: Habit, now: Date, calendar: Calendar, locale: Locale) -> String {
        let time = Self.time(habit.slot, calendar: calendar, locale: locale)
        let early = now < habit.slot.addingTimeInterval(-10 * 60)
        let late = now > habit.slot.addingTimeInterval(10 * 60)
        var lines: [String]
        if case .weekly = habit.kind {
            // Just after midnight is still the night of the day before.
            let felt = calendar.date(byAdding: .hour, value: -4, to: habit.slot) ?? habit.slot
            let day = days[(calendar.component(.weekday, from: felt) - 1) % 7]
            let hour = calendar.component(.hour, from: habit.slot)
            let part = hour < 4 || hour >= 22 ? "night" : hour < 12 ? "morning" : hour < 17 ? "afternoon" : "evening"
            lines = early ? ["Your \(day) \(part), soon.", "\(day) \(part) is near.", "Nearly \(time), \(day)."]
                : [habit.unbroken ? "\(day) \(part), as always." : "\(day) \(part), as usual.",
                   "It\u{2019}s \(day) \(part).", "Your \(day) \(part)."]
        } else if early {
            lines = ["Your \(time) is coming up.", "Nearly \(time).", "\(time) is just ahead."]
        } else {
            lines = late ? ["Your usual \(time).", "Usually around \(time).", "\(time) is your time."]
                : ["\(time). Right on time.", "\(time). Here we are.", "\(time), like clockwork."]
            if habit.unbroken {
                lines += habit.kind == .daily ? ["Every day this week. Nice.", "Seven days running. Nice."]
                    : ["Every weekday lately. Nice.", "Five weekdays running. Nice."]
            }
        }
        // A long day's name drops the longer ways of saying it.
        let fits = lines.filter { $0.count <= longestLine }
        let date = calendar.ordinality(of: .day, in: .era, for: now) ?? 0
        return fits.isEmpty ? "\(time)." : fits[date % fits.count]
    }

    /// The button under the line.
    static func openWords(_ name: String) -> String {
        "Open " + (name.count > 28 ? name.prefix(27).trimmingCharacters(in: .whitespaces) + "\u{2026}" : name)
    }
}
