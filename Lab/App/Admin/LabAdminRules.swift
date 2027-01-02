//
//  LabAdminRules.swift
//
//  The words and sums of the Admin screens: the web panel's `server/lab/web/lab-rules.js`, said the same way here.
//  No view and no network. Tested in Lab/Tests/LabAdminRulesTests.swift.
//

import Foundation

/// How many finished recordings are still on a laptop or a lab's laptops, as far as the dialog knows.
enum LabUnsent: Equatable {
    case checking, unknown
    case known(Int)
}

enum LabAdminRules {
    static var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .autoupdatingCurrent
        return c
    }()

    private static let weekdaysShort = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let monthsShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                                 "October", "November", "December"]

    // MARK: Days and hours

    static func date(_ ms: LabMs) -> Date { Date(timeIntervalSince1970: ms / 1000) }
    static func ms(_ date: Date) -> LabMs { (date.timeIntervalSince1970 * 1000).rounded() }
    private static func parts(_ ms: LabMs) -> (year: Int, month: Int, day: Int, weekday: Int, hour: Int, minute: Int) {
        let c = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute], from: date(ms))
        return (c.year ?? 2000, (c.month ?? 1) - 1, c.day ?? 1, (c.weekday ?? 1) - 1, c.hour ?? 0, c.minute ?? 0)
    }

    static func dayStart(_ t: LabMs) -> LabMs { ms(calendar.startOfDay(for: date(t))) }
    /// By the calendar, so a day with a clock change still moves one day.
    static func addDays(_ t: LabMs, _ n: Int) -> LabMs { ms(calendar.date(byAdding: .day, value: n, to: date(t)) ?? date(t)) }
    /// Monday.
    static func weekStart(_ t: LabMs) -> LabMs {
        let start = dayStart(t)
        return addDays(start, -((parts(start).weekday + 6) % 7))
    }
    static func weekDays(_ from: LabMs) -> [LabMs] { (0..<7).map { addDays(from, $0) } }

    static func time(_ t: LabMs) -> String { LabTime.words(date(t), calendar: calendar) }
    /// A time something ends: a day's end is "midnight".
    static func end(_ t: LabMs) -> String { LabTime.words(date(t), calendar: calendar, end: true) }
    static func minutes(_ t: LabMs) -> Int { parts(t).hour * 60 + parts(t).minute }
    static func clock(_ minutes: Int) -> String { LabTime.words(minutes: minutes) }
    static func weekdayShort(_ t: LabMs) -> String { weekdaysShort[parts(t).weekday] }
    static func dayNumber(_ t: LabMs) -> Int { parts(t).day }
    static func monthShort(_ t: LabMs) -> String { monthsShort[parts(t).month] }
    static func monthName(_ t: LabMs) -> String { months[parts(t).month] + " \(parts(t).year)" }
    /// "Mon 4 Jan"; the year is added when it is far from `now`.
    static func day(_ t: LabMs, now: LabMs? = nil) -> String {
        let p = parts(t)
        let year = now.map { abs(t - $0) > 300 * 864e5 } == true ? " \(p.year)" : ""
        return "\(weekdaysShort[p.weekday]) \(p.day) \(monthsShort[p.month])" + year
    }
    static func longDay(_ t: LabMs) -> String {
        let p = parts(t)
        return "\(weekdays[p.weekday]) \(p.day) \(months[p.month])"
    }
    static func shortDate(_ t: LabMs) -> String { "\(parts(t).day) \(monthsShort[parts(t).month])" }
    private static func daysBetween(_ t: LabMs, _ now: LabMs) -> Int { Int(((dayStart(now) - dayStart(t)) / 864e5).rounded()) }
    /// "today, 9:12", "yesterday, 17:05", "28 Dec, 11:20"
    static func when(_ t: LabMs, now: LabMs) -> String {
        let diff = daysBetween(t, now)
        return (diff == 0 ? "today" : diff == 1 ? "yesterday" : shortDate(t)) + ", " + time(t)
    }
    static func cap(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
    /// "28 Dec to 3 Jan"; with years when the week crosses one and is not the one we are in.
    static func weekLabel(_ from: LabMs, now: LabMs = Date().timeIntervalSince1970 * 1000) -> String {
        let last = addDays(from, 6), first = parts(from).year, second = parts(last).year
        if first != second { return "\(shortDate(from)) \(first) to \(shortDate(last)) \(second)" }
        return shortDate(from) + " to " + shortDate(last) + (first == parts(now).year ? "" : " \(first)")
    }
    /// A day's heading in History: "Today", "Tue 29 December".
    static func historyDay(_ t: LabMs, now: LabMs) -> String {
        let diff = daysBetween(t, now)
        if diff == 0 { return "Today" }
        if diff == 1 { return "Yesterday" }
        let p = parts(t)
        return "\(weekdaysShort[p.weekday]) \(p.day) \(months[p.month])" + (p.year == parts(now).year || now - t < 60 * 864e5 ? "" : " \(p.year)")
    }

    // MARK: Asked days

    /// The hours a sheet opens with, as on the website: two hours from the next half hour, or 10 AM late in the day.
    static func firstHours(_ now: LabMs) -> (Int, Int) {
        let from = (minutes(now) / 30 + 1) * 30
        return from > 21 * 60 ? (10 * 60, 12 * 60) : (from, from + 120)
    }

    /// One {starts, ends} for each day from..to at the same hours, or what is wrong with them.
    static func days(from: LabMs, to: LabMs, startMinute: Int, endMinute: Int, now: LabMs) -> Result<[LabSlot], LabAdminProblem> {
        func fail(_ words: String) -> Result<[LabSlot], LabAdminProblem> { .failure(LabAdminProblem(words)) }
        guard from > 0, to > 0 else { return fail("Choose the first and the last day.") }
        let a = dayStart(from), b = dayStart(to)
        if b < a { return fail("The last day is before the first day.") }
        if endMinute <= startMinute { return fail("The end time must be after the start time.") }
        var list: [LabSlot] = []
        var t = a
        while t <= b {
            func at(_ m: Int) -> LabMs {
                ms(calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: date(t)) ?? date(t))
            }
            let day = LabSlot(starts: at(startMinute), ends: endMinute >= 24 * 60 ? addDays(t, 1) : at(endMinute))
            if day.ends > now { list.append(day) }
            if list.count > 31 { return fail("Ask for 31 days at most.") }
            t = addDays(t, 1)
        }
        if list.isEmpty { return fail("That time has already passed.") }
        if list[0].starts > addDays(now, 366) { return fail("Choose a day within a year from now.") }
        return .success(list)
    }

    // MARK: Reading rows back

    static func unique<T: Hashable>(_ list: [T]) -> [T] {
        var seen = Set<T>()
        return list.filter { seen.insert($0).inserted }
    }
    static func laptopNames(_ rows: [LabAdminRow]) -> [String] { unique(rows.compactMap(\.laptopName).filter { !$0.isEmpty }) }
    /// "Mon 4 to Fri 8 Jan", "Mon 4 Jan", "Mon 4, Wed 6 Jan"
    static func dateRange(_ starts: [LabMs]) -> String {
        let days = unique(starts.map(dayStart)).sorted()
        guard let first = days.first, let last = days.last else { return "" }
        func short(_ t: LabMs) -> String { "\(weekdayShort(t)) \(dayNumber(t))" }
        if days.count == 1 { return short(first) + " " + monthShort(first) }
        if days.indices.dropFirst().allSatisfy({ addDays(days[$0 - 1], 1) == days[$0] }) {
            return short(first) + (monthShort(first) == monthShort(last) ? "" : " " + monthShort(first)) + " to " + short(last) + " " + monthShort(last)
        }
        if days.count > 5 {
            return "\(days.count) days between \(short(first)) \(monthShort(first)) and \(short(last)) \(monthShort(last))"
        }
        return days.enumerated().map { i, t in
            short(t) + (i == days.count - 1 || monthShort(days[i + 1]) != monthShort(t) ? " " + monthShort(t) : "")
        }.joined(separator: ", ")
    }
    static func hoursLabel(_ rows: [LabAdminRow]) -> String {
        let all = unique(rows.map { time($0.starts) + " to " + end($0.ends) })
        return all.count > 1 ? "different each day" : all.first ?? ""
    }
    static func hoursLabel(_ slots: [LabSlot]) -> String {
        let all = unique(slots.map { time($0.starts) + " to " + end($0.ends) })
        return all.count > 1 ? "different each day" : all.first ?? ""
    }
    static func list(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    // MARK: Laptops

    private static func until(_ t: LabMs, _ now: LabMs) -> String {
        dayStart(t - 1) == dayStart(now) ? end(t) + " today" : end(t) + " on " + day(t - 1)
    }
    static func ago(_ t: LabMs, now: LabMs) -> String {
        let m = Int(((now - t) / 60000).rounded(.down))
        func n(_ k: Int, _ word: String) -> String { "\(k) \(word)\(k == 1 ? "" : "s") ago" }
        if m < 1 { return "just now" }
        if m < 60 { return n(m, "minute") }
        if m < 60 * 24 { return n(m / 60, "hour") }
        return n(m / 1440, "day")
    }

    struct Verb {
        let a: String, the: String, cap: String, doing: String, did: String
    }
    private static let verbs: [String: Verb] = [
        "update": Verb(a: "an update", the: "the update", cap: "Update", doing: "Updating", did: "updated it"),
        "restart_agent": Verb(a: "an agent restart", the: "the agent restart", cap: "Agent restart", doing: "Restarting the agent", did: "restarted the agent"),
        "restart": Verb(a: "a restart", the: "the restart", cap: "Restart", doing: "Restarting", did: "restarted it"),
        "lock": Verb(a: "a lock", the: "the lock", cap: "Lock", doing: "Locking", did: "locked it"),
        "sleep": Verb(a: "sleep", the: "sleep", cap: "Sleep", doing: "Going to sleep", did: "put it to sleep"),
        "reset": Verb(a: "a reset", the: "the reset", cap: "Reset", doing: "Resetting", did: "reset it"),
    ]
    static func verb(_ v: String) -> Verb { verbs[v] ?? Verb(a: "a request", the: "the request", cap: "Request", doing: "Working", did: "did it") }

    private static let problems = [
        "screen": "\(LabWords.permission("screen")) is off.", "camera": "Camera is off.", "mic": "Microphone is off.",
        "accessibility": "Accessibility is off.", "input": "\(LabWords.permission("input")) is off.",
        "update": "The last update did not work.", "battery": "The battery is low.",
    ]
    static func problem(_ code: String?, laptop: String) -> String {
        code == "disk" ? "The disk is almost full." : problems[code ?? ""] ?? ""
    }

    struct Tag: Equatable {
        enum Dot { case live, busy, off, amber }
        var word: String
        var dot: Dot
        var amber = false
    }

    /// One row of the laptops list (LA13): about the lab only.
    struct LaptopRow: Equatable {
        var tag: Tag
        var line: String
        var warn: String
        /// "Start session": free and ready, or booked by me.
        var canStart: Bool
    }

    /// `week`: this week's bookings, or nil when they could not be read. `me`: my address.
    static func laptopRow(_ lap: LabAdminLaptopInfo, week: [LabAdminBooking]?, me: String = "", now: LabMs) -> LaptopRow {
        // The website's row, part for part (`lab-rules.js`, adminLaptop).
        let session = lap.session == true, asleep = lap.asleep == true
        let needs = LabPlatformCopy.needs(missing: lap.missing)
        let mine = lap.now.map { $0.mine == true || (!me.isEmpty && $0.email.lowercased() == me.lowercased()) } ?? false
        let ready = lap.online && needs.isEmpty && !asleep
        let taken = session || (lap.now == nil && lap.state == "in_use")
        let tag = asleep ? Tag(word: "Asleep", dot: .off) : !needs.isEmpty ? Tag(word: "Not ready", dot: .off)
            : taken ? Tag(word: "In use", dot: .busy) : lap.now != nil ? Tag(word: "Booked", dot: .amber)
            : lap.online ? Tag(word: "Free", dot: .live) : Tag(word: "Offline", dot: .off)
        // A missing permission is said in the line, and an offline laptop's battery is old news.
        let warn = (!lap.online && lap.problem == "battery") || (lap.missing ?? []).contains(lap.problem ?? "") ? "" : problem(lap.problem, laptop: lap.name)
        var said: [String] = []
        if let n = lap.now {
            var when = until(n.ends, now)
            if when.hasSuffix(" today") { when.removeLast(" today".count) }
            said.append("\(n.who), until \(when).")
        }
        if !needs.isEmpty { said.append(needs + ".") }
        if let u = lap.using { said.append("In use by \(u.name.flatMap { $0.isEmpty ? nil : $0 } ?? u.email).") }
        else if session { said.append("In a session now.") }
        said += LabWords.reach(lap.name, locked: lap.locked, screenOff: lap.screenOff, onBattery: lap.onBattery)
        if asleep { said.append(LabWords.asleep(lap.name) + ".") }
        else if !lap.online { said.append(lap.seen.map { $0 > 0 ? "Last seen " + ago($0, now: now) + "." : "Not seen yet." } ?? "Not seen yet.") }
        let next = week?.filter { $0.laptop == lap.laptop && $0.state == "held" && $0.starts > now }.min { $0.starts < $1.starts }
        if let next, ready || taken {
            said.append(dayStart(next.starts) == dayStart(now) ? "\(next.who) has it from \(time(next.starts))."
                                                              : "Next: \(next.who), \(day(next.starts, now: now)), \(time(next.starts)).")
        } else if ready, lap.now == nil, !taken {
            said.append("No bookings coming up.")
        }
        let open = lap.requests?.first { $0.state == "started" } ?? lap.requests?.first
        if let open { said.append(open.state == "started" ? verb(open.verb).doing + " now." : verb(open.verb).cap + " waiting.") }
        if lap.online, let battery = lap.battery { said.append("Battery \(Int(battery))%" + (lap.charging == true ? ", charging" : "")) }
        let canStart = ready && !session && (lap.now != nil ? mine : lap.state != "in_use")
        return LaptopRow(tag: tag, line: said.joined(separator: " "), warn: warn, canStart: canStart)
    }

    // MARK: One laptop (LA7)

    struct HealthItem: Equatable {
        var label: String
        var value: String
        var good: Bool
        var warn: Bool
    }
    /// Only what the laptop reports is shown: a PC has other permissions.
    static func health(_ h: LabAdminHealth?) -> (items: [HealthItem], summary: String) {
        var items = LabWords.permissions.compactMap { key, label -> HealthItem? in
            guard let on = h?.permissions?[key] else { return nil }
            return HealthItem(label: label, value: on ? "On" : "Off", good: on, warn: !on)
        }
        if let battery = h?.battery {
            let charging = h?.charging.map { $0 ? ", charging" : ", not charging" } ?? ""
            let low = battery < 20 && h?.charging != true
            items.append(HealthItem(label: "Battery", value: "\(Int(battery))%" + charging, good: false, warn: low))
        }
        var lines: [String] = []
        if let free = h?.disk_free { lines.append("\(Int(free / 1e9)) GB free disk space.") }
        if h?.session == true { lines.append("A session is running.") }
        let waiting = LabWords.waitingUpload(h?.waiting)
        if !waiting.isEmpty { lines.append(waiting) }
        return (items, lines.joined(separator: " "))
    }

    private static func at(_ t: LabMs, _ now: LabMs) -> String {
        when(t, now: now).replacingOccurrences(of: ", ", with: " at ")
    }
    private static func by(_ t: LabMs, _ now: LabMs) -> String {
        dayStart(t) == dayStart(now) ? time(t) : day(t, now: now) + ", " + time(t)
    }

    private static let why = [
        "download": "The laptop could not download the new version. Check its internet connection.",
        "checksum": "The download did not match the official release, so it was not installed.",
        "start": "The new version did not start. It went back to the old one by itself and works as before.",
        "newest": "The laptop found nothing newer to install.",
        "not_installed": "The agent on the laptop is not installed as a service. Run the install command there.",
        "no_helper": "The helper app is not running on the laptop. Restart the laptop, or open Greenroom Lab Helper there.",
        "unknown": "The agent does not know this request yet. Update it first.",
        "signature": LabWords.unsignedUpdate,
    ]

    struct Note: Equatable {
        var update = false
        var bad = false
        var title: String
        var text: String
    }
    /// What to say about the last thing that did not go as asked. A failed update stays said while the laptop is still behind.
    static func careNotes(_ page: LabAdminLaptopPageData, now: LabMs) -> [Note] {
        let reqs = page.requests ?? [], lap = page.laptop
        var notes: [Note] = []
        let openUpdate = reqs.contains { $0.verb == "update" && ($0.state == "waiting" || $0.state == "started") }
        let finished = reqs.filter { ($0.done ?? 0) > 0 && !["cancelled", "waiting", "started"].contains($0.state) }
            .sorted { ($0.done ?? 0) > ($1.done ?? 0) }
        let update = finished.first { $0.verb == "update" }
        let selfSaid = page.health?.update_failed
        if !openUpdate, lap.behind == true, update?.state == "failed" || (update == nil && selfSaid != nil) {
            let reason = update.map { $0.reason ?? "" } ?? selfSaid ?? ""
            notes.append(Note(update: true, bad: true, title: "The update to \(page.newest ?? "the newest version") did not work",
                              text: reason == "no_answer" ? "The laptop did not say how it went for 15 minutes. Check that it is on, then try again."
                                : why[reason] ?? "It stays on \(lap.version ?? "the old version") and works as before."))
        }
        guard let last = finished.first, now - (last.done ?? 0) <= 864e5,
              !reqs.contains(where: { $0.state == "started" || ($0.state == "waiting" && $0.verb != "update") }) else { return notes }
        let v = verb(last.verb)
        if last.state == "dropped" {
            if last.reason == "busy" { notes.append(Note(title: "The laptop was busy", text: "\(v.cap) was not done. Try again.")) }
            else {
                notes.append(Note(update: last.verb == "update", title: "\(v.cap) ran out of time",
                                  text: (last.verb == "update" ? "The laptop was not free within 7 days." : "The laptop did not take it within 10 minutes.") + " Nothing was done."))
            }
        } else if last.state == "failed" && last.verb != "update" {
            if last.reason == "no_answer" {
                notes.append(Note(bad: true, title: "No answer about \(v.the)",
                                  text: "The laptop took it and said nothing for 15 minutes. Check the laptop, then try again."))
            } else {
                notes.append(Note(bad: true, title: "\(v.cap) did not work", text: why[last.reason ?? ""] ?? "The laptop could not do it."))
            }
        } else if last.state == "done", let open = last.leftOpen, !open.isEmpty {
            notes.append(Note(title: "Left open after the reset: \(list(open))",
                              text: "An app with unsaved work is not quit. Save or close it on the laptop."))
        }
        return notes
    }

    struct Queued: Equatable, Identifiable {
        var id: String
        var title: String
        var button: String
        var text: String
    }
    struct Using: Equatable {
        var title: String
        var line: String
        var name: String
    }
    struct Progress: Equatable {
        var title: String
        var line: String
        var steps: [String]
    }
    /// Everything a laptop's own page shows. A button that cannot work is not there.
    struct LaptopPage: Equatable {
        var tag: Tag
        var sub: String
        var using: Using?
        var progress: Progress?
        var queued: [Queued]
        var update: String?
        var words: String
        var blocked: String
        var blockedTitle: String
        var restartAgent: Bool
        var actions: [String]
        var install: Bool
        var unknown: Bool
        var behind: String
        var notes: [Note]
        var health: [HealthItem]
        var healthSummary: String
        var healthOld: String
        /// Only while it is online: an older figure says nothing about now.
        var lowDisk = ""
        /// Reaching it (LA15): what it says of itself, and what can be tried.
        var states: [String] = []
        var wakeScreen = false
        var tryWake = false
        var waking = ""
        var windows = ""
        var stayOnline: Bool?
    }

    static func laptopPage(_ page: LabAdminLaptopPageData, now: LabMs) -> LaptopPage {
        let lap = page.laptop, reqs = page.requests ?? [], newest = page.newest ?? ""
        let started = reqs.first { $0.state == "started" }
        let waitingUpdate = reqs.first { $0.state == "waiting" && $0.verb == "update" }
        let waiting = reqs.first { $0.state == "waiting" && $0.verb != "update" }
        // Somebody else's booking: the admin's own stops nothing.
        let booked = lap.now != nil && lap.now?.mine != true
        let agent = lap.care == true, behind = lap.behind == true, session = lap.session == true

        let needs = LabPlatformCopy.needs(missing: lap.missing)
        let tag = started.map { Tag(word: verb($0.verb).doing, dot: .amber, amber: true) }
            ?? (lap.state == "in_use" ? Tag(word: "In use", dot: .busy) : lap.asleep == true ? Tag(word: "Asleep", dot: .off) : !needs.isEmpty ? Tag(word: "Not ready", dot: .off) : lap.online ? Tag(word: "Online", dot: .live) : Tag(word: "Offline", dot: .off))
        let when: String
        if lap.asleep == true { when = LabWords.asleep(lap.name) }
        else if let n = lap.now { when = "Booked until " + until(n.ends, now) }
        else if !lap.online { when = (lap.seen ?? 0) > 0 ? "Last seen " + at(lap.seen!, now) + ", " + ago(lap.seen!, now: now) : "Not seen yet" }
        else if let next = page.next { when = "Next booking: \(person(next.name, next.email)), \(day(next.starts, now: now)), \(time(next.starts))" }
        else { when = "No bookings coming up" }
        let sub = [lap.kind, lap.os, when].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")

        let using = lap.now.map { n in
            Using(title: n.mine == true ? "You have it booked" : "\(n.who) is using it",
                  line: "Today, until \(end(n.ends))." + (session ? " A session is running." : ""), name: n.who)
        }

        let waits = booked ? "the booking ends" : session ? "the session ends" : !lap.online ? "it is back" : ""
        var update: String?
        if agent, behind, started == nil, waitingUpdate == nil {
            let failed = careNotes(page, now: now).contains { $0.title.hasPrefix("The update to ") }
            update = booked || session ? "Update when it is free" : !lap.online ? "Update when it is back" : failed ? "Try again" : "Update"
        }

        let words = !agent ? "" : newest.isEmpty ? "The newest version cannot be checked just now."
            : !behind ? "This is the newest version."
            : booked || session ? "It can update by itself when \(waits)."
            : !lap.online ? "The update can wait for this laptop, for up to 7 days." : "The agent is the Lab program on this laptop."

        let rest = "Reset, lock, sleep, restart and Restart agent"
        let blocked: String
        if !agent { blocked = lap.care == false ? "They need the newer agent." : "They show once the laptop has checked in." }
        else if let started { blocked = "\(rest) come back when \(verb(started.verb).the) is done." }
        else if booked { blocked = "\(rest) are not available during a booking, so a test is never interrupted." }
        else if session { blocked = "\(rest) are not available during a session, so a test is never interrupted." }
        else if !lap.online { blocked = "\(rest) need the laptop to be online." }
        else if let waiting { blocked = "\(rest) come back when \(verb(waiting.verb).the) is done or cancelled." }
        else { blocked = "" }

        let progress = started.map { s -> Progress in
            let u = s.verb == "update"
            return Progress(title: u ? "Updating" + (newest.isEmpty ? "" : " to " + newest) : verb(s.verb).doing,
                            line: "Started \(at(s.started ?? s.asked, now)). " + (u ? "Usually a few minutes." : "Usually under a minute."),
                            steps: u ? ["Downloads the new version", "Checks that it is the official release", "Installs it and starts again",
                                        "Goes back to \(lap.version ?? "the old version") if anything goes wrong"] : [])
        }
        var queued: [Queued] = []
        if let waiting {
            queued.append(Queued(id: waiting.id, title: verb(waiting.verb).cap + " is waiting", button: "Cancel " + verb(waiting.verb).the,
                                 text: (lap.online ? "The laptop takes it the next time it checks in, within a minute." : "The laptop is offline.")
                                    + (waiting.expires.map { " It is given up at \(by($0, now))." } ?? "")))
        }
        if let waitingUpdate {
            queued.append(Queued(id: waitingUpdate.id, title: "Update waiting", button: "Cancel the update",
                                 text: (waits.isEmpty ? "It installs the next time the laptop checks in." : "It installs when \(waits).")
                                    + (waitingUpdate.expires.map { " It is given up on \(day($0, now: now)) at \(time($0))." } ?? "")))
        }
        let h = health(page.health)
        let windows = (lap.os ?? "").lowercased().hasPrefix("windows")
        var made = LaptopPage(
            tag: tag, sub: sub, using: using, progress: progress, queued: queued, update: update, words: words, blocked: blocked,
            blockedTitle: started != nil ? "Actions wait" : "Actions", restartAgent: agent && blocked.isEmpty,
            actions: blocked.isEmpty ? ["reset", "lock", "sleep", "restart"] : [],
            install: lap.care == false, unknown: lap.care == nil, behind: behind ? "Update available" + (newest.isEmpty ? "" : ": " + newest) : "",
            notes: (needs.isEmpty ? [] : [Note(bad: true, title: needs, text: "Nothing can be started on it until then.")]) + careNotes(page, now: now),
            health: h.items, healthSummary: h.summary,
            healthOld: page.health != nil && !lap.online ? "Old: from " + by(page.healthAt ?? now, now) : "")
        if lap.online, let free = page.health?.disk_free, free <= LabWords.lowDiskFrom { made.lowDisk = LabWords.lowDisk(lap.name, freeBytes: free) }
        made.states = LabWords.reach(lap.name, locked: lap.locked, screenOff: lap.screenOff, onBattery: lap.onBattery)
        made.wakeScreen = lap.screenOff == true && !windows
        made.tryWake = lap.canWake == true && lap.waking != "trying"
        made.waking = LabWords.waking(lap.name, lap.waking)
        made.windows = windows ? LabWords.windowsReach : ""
        made.stayOnline = lap.stayOnline
        return made
    }

    /// One line of a laptop's recent history, after the name of who asked.
    /// Of `screen_on` and `wake` only that they were asked is in History.
    static let reached = ["screen_on": "turned on the screen of ", "wake": "tried to wake "]

    static func careSaid(_ r: LabAdminCare) -> String {
        let v = verb(r.verb)
        if r.state == "done" { return v.did + ". Done." }
        let how = ["waiting": "Waiting.", "started": "Started.", "failed": "Failed.", "cancelled": "Cancelled.",
                   "dropped": r.reason == "busy" ? "Not done: it was busy." : "Ran out of time."][r.state] ?? ""
        return "asked for \(v.a). \(how)"
    }

    /// The words of a card's rows of actions: name, what it does, its button.
    static func action(_ verb: String) -> (name: String, what: String, button: String) {
        switch verb {
        case "reset": return ("Reset for next tester", "Quits open apps and empties the clipboard. No files are deleted.", "Reset")
        case "lock": return ("Lock", "Locks the screen. The password is needed to get back in.", "Lock")
        case "sleep": return ("Sleep", "Puts it to sleep. It takes no requests until it wakes.", "Sleep")
        case "restart": return ("Restart laptop", "Closes everything and starts the laptop again.", "Restart")
        default: return (verb, "", verb)
        }
    }

    struct Ask: Equatable {
        var title: String
        var words: String
        var yes: String
        var destructive = false
    }
    /// What removing a laptop (`name`), or deleting the lab (nil), says first about recordings not yet uploaded (M3), in
    /// the web Admin's words (`lab-rules.js`, `unsentWords`). nil when there is nothing to say.
    static func unsentWords(_ unsent: LabUnsent, laptop name: String?) -> String? {
        switch unsent {
        case .checking: return "Checking for recordings that are not uploaded yet\u{2026}"
        case .unknown: return "Lab could not check for recordings still on \(name ?? "the lab\u{2019}s laptops")."
        case .known(let n):
            guard n > 0 else { return nil }
            let one = n == 1
            return "\(n) finished recording\(one ? "" : "s") \(name.map { "on " + $0 } ?? "on this lab\u{2019}s laptops") \(one ? "is" : "are") not uploaded yet. "
                + "\(name == nil ? "Deleting" : "Removing it") now leaves \(one ? "it" : "them") \(name == nil ? "on those laptops" : "on that laptop"), "
                + "and \(one ? "it will not reach its host" : "they will not reach their hosts"). "
                + "Leave \(name == nil ? "the laptops" : "it") on until \(one ? "it is" : "they are") uploaded."
        }
    }
    /// The requests that ask first, in the web's words; nil: it is sent at once.
    static func ask(_ verb: String, laptop n: String) -> Ask? {
        switch verb {
        case "reset":
            return Ask(title: "Reset \(n) for the next tester?",
                       words: "Open apps are quit. An app with unsaved work is left open, and this page names it.\nThe clipboard is emptied.\nNo files are deleted.", yes: "Reset")
        case "restart":
            return Ask(title: "Restart \(n)?", words: "Everything open on it closes, and work that is not saved may be lost. It is offline for a few minutes.",
                       yes: "Restart", destructive: true)
        case "restart_agent":
            return Ask(title: "Restart the agent on \(n)?", words: "The laptop stays on. It may show as offline for a moment.", yes: "Restart agent")
        default: return nil
        }
    }

    /// How soon to read a laptop page again, in seconds; 0: not by itself.
    static func pace(_ requests: [(state: String, online: Bool)], joining: Bool) -> Double {
        if joining || requests.contains(where: { $0.state == "started" || ($0.state == "waiting" && $0.online) }) { return 5 }
        return requests.contains { $0.state == "waiting" } ? 30 : 0
    }

    // MARK: Update all

    static func updatable(_ laptops: [LabAdminLaptopInfo]) -> [LabAdminLaptopInfo] {
        laptops.filter { p in p.behind == true && p.care == true && !(p.requests ?? []).contains { $0.verb == "update" || $0.state == "started" } }
    }
    static func updateAllWords(_ laptops: [LabAdminLaptopInfo]) -> String {
        func say(_ laps: [LabAdminLaptopInfo], _ one: String, _ many: String) -> [String] {
            laps.isEmpty ? [] : [list(laps.map(\.name)) + " " + (laps.count == 1 ? one : many)]
        }
        let later = laptops.filter { !$0.online }
        let busy = laptops.filter { $0.online && (($0.now != nil && $0.now?.mine != true) || $0.session == true) }
        let now = laptops.filter { p in !later.contains(p) && !busy.contains(p) }
        return (say(now, "updates now.", "update now.")
            + say(busy, "is in use, so it updates when it is free.", "are in use, so they update when they are free.")
            + say(later, "is offline, so it updates when it is back, within 7 days.", "are offline, so they update when they are back, within 7 days."))
            .joined(separator: " ")
    }

    // MARK: People

    static func person(_ name: String?, _ email: String) -> String { (name?.isEmpty == false) ? name! : email }
    static func roleName(_ role: LabRole) -> String { [.owner: "Owner", .admin: "Admin", .host: "Host"][role] ?? "Invited" }
    /// A host's laptops, by name. `names`: laptop id to name.
    static func hostLaptops(_ p: LabPerson, names: [String: String]) -> String {
        let laps = p.laptops.compactMap { names[$0] }
        return laps.isEmpty ? "A laptop" : list(laps)
    }
    /// "Booked now, until 13:00", else "Next: Mon 4 Jan, 10:00 to 13:00".
    static func hostWhen(_ next: LabHostNext, now: LabMs) -> String {
        if next.running { return "Booked now, until " + (dayStart(next.ends - 1) == dayStart(now) ? "" : day(next.ends - 1, now: now) + ", ") + end(next.ends) }
        return "Next: \(day(next.starts, now: now)), \(time(next.starts)) to \(end(next.ends))"
    }
    /// A host's booking as the calendar's dialogs take it.
    static func booking(of p: LabPerson) -> LabAdminBooking? {
        guard let n = p.next else { return nil }
        return LabAdminBooking(booking: n.booking, request: n.request, laptop: n.laptop, starts: n.starts, ends: n.ends, state: n.state,
                               name: p.name, email: p.email, about: n.about, scheduledBy: n.scheduledBy,
                               scheduledByName: n.scheduledByName, whole: n.whole)
    }
    /// A host's actions are the booking's. A running one can only be freed.
    enum BookingAction: Equatable { case freeUp, change, give, cancel }
    static func bookingActions(_ next: LabHostNext?, now: LabMs) -> [BookingAction] {
        guard let next, next.state == "held", next.ends > now else { return [] }
        if next.running || next.starts <= now { return [.freeUp] }
        return (next.whole != nil ? [.change, .give] : []) + [.cancel]
    }
    /// What may be pressed about somebody's membership: the owner's alone (LA9). The server decides; this only leaves out
    /// what it would refuse.
    enum PersonAction: Equatable { case handOver, takeBackOffer, removeAdmin, remove }
    static func personActions(_ p: LabPerson, iAmOwner: Bool, me: String) -> [PersonAction] {
        let isMe = p.email.lowercased() == me.lowercased()
        if p.role == .host {
            // After the booking's actions, as on the web: any admin may remove a host, but only the owner one who is offered admin.
            var out: [PersonAction] = iAmOwner && p.offered != .none ? [.takeBackOffer] : []
            if !isMe, iAmOwner || p.offered == .none { out.append(.remove) }
            return out
        }
        guard iAmOwner else { return [] }
        if p.role == .owner { return [.handOver] }
        var out: [PersonAction] = p.offered != .none ? [.takeBackOffer] : []
        if isMe { return out }
        if p.role == .admin { out.append(.removeAdmin) }
        out.append(.remove)
        return out
    }
    static func isEmail(_ text: String) -> Bool {
        text.range(of: "^[^\\s@,]+@[^\\s@,]+\\.[^\\s@,]+$", options: .regularExpression) != nil
    }
    /// The colour of somebody's circle, the same one everywhere (the web's `tone`).
    /// Two letters, as the website's avatars.
    static func initials(_ name: String?, _ email: String) -> String {
        let words = (name ?? "").split(whereSeparator: \.isWhitespace)
        if words.count >= 2 { return "\(words[0].prefix(1))\(words[words.count - 1].prefix(1))".uppercased() }
        if let one = words.first { return one.prefix(2).uppercased() }
        return email.isEmpty ? "?" : email.prefix(1).uppercased()
    }

    static func tone(_ s: String) -> Int {
        var h: UInt32 = 0
        for c in s.utf16 { h = h &* 31 &+ UInt32(c) }
        return Int(h % 4)
    }

    // MARK: Bookings

    /// Only one that is held and has not started. A running one is for Free up, a waiting one for Decline.
    /// The calendar's card offers Change and Give only for a whole booking of somebody who is not the owner or an admin.
    static func canMove(_ b: LabAdminBooking, people: [LabPerson], now: LabMs) -> Bool {
        canCancel(b, now: now) && b.whole != nil && !people.contains { $0.email.lowercased() == b.email.lowercased() && $0.role.isAdmin }
    }
    static func canCancel(_ b: LabAdminBooking, now: LabMs) -> Bool { b.state == "held" && b.starts > now }
    static func isRunning(_ b: LabAdminBooking, now: LabMs) -> Bool { b.state == "held" && b.starts <= now && b.ends > now }
    static func cancelWords(_ b: LabAdminBooking, laptop: String, me: String) -> String {
        let when = "\(laptop), \(day(b.starts)), \(time(b.starts)) to \(end(b.ends))."
        return !me.isEmpty && b.email.lowercased() == me.lowercased()
            ? "Your booking: \(when) Only this one time is cancelled. Your other times stay."
            : "\(b.who): \(when) They get an email, and somebody else can then book the time."
    }

    /// What an approval did, in words: what was held, and what was not and why.
    static func approvalWords(_ q: LabAdminRequest, _ body: LabAdminApproval) -> String {
        func name(_ id: String) -> String { q.rows.first { $0.laptop == id }?.laptopName ?? "a laptop" }
        var said: [String] = []
        if !body.held.isEmpty { said.append("Approved \(list(body.held.map { name($0.laptop) })) for \(q.who).") }
        for n in body.notHeld ?? [] {
            said.append("\(name(n.laptop)) was not booked: it is taken on \(dateRange((n.taken ?? []).map(\.starts))). It is still waiting.")
        }
        if body.mail == "not_sent" { said.append("The email to them could not be sent.") }
        return said.joined(separator: " ")
    }

    /// "Scheduled by Arun", or "" for a booking the person made.
    static func scheduledWords(by email: String?, name: String?, me: String) -> String {
        guard let email, !email.isEmpty else { return "" }
        return "Scheduled by " + (!me.isEmpty && email.lowercased() == me.lowercased() ? "you" : person(name, email))
    }

    /// Why nothing was scheduled or changed (`done`): who has what when.
    static func scheduleTaken(_ taken: [LabAdminTaken], done: String = "scheduled", nameOf: (String) -> String) -> String {
        guard let t = taken.first else { return "Nothing was \(done): some of that time is taken. Change the laptops, days or hours." }
        let lap = nameOf(t.laptop ?? "")
        let starts = t.held?.starts ?? t.starts, ends = t.held?.ends ?? t.ends
        let when: String = "\(day(starts)), \(time(starts)) to \(end(ends))"
        let first: String = t.held.map { "\($0.who) has \(lap) on \(when)." } ?? "\(lap) is taken on \(when)."
        var more = ""
        if taken.count > 1 { more = taken.count == 2 ? " 1 more time is taken too." : " \(taken.count - 1) more times are taken too." }
        return "Nothing was \(done). " + first + more + " Change the laptops, days or hours."
    }

    /// A booking whose days are not in a row or not at the same hours, so one From, To and Hours cannot say it.
    static func uneven(_ days: [LabSlot]) -> Bool {
        let sorted = days.sorted { $0.starts < $1.starts }
        return hoursLabel(sorted) == "different each day"
            || sorted.indices.dropFirst().contains { addDays(dayStart(sorted[$0 - 1].starts), 1) != dayStart(sorted[$0].starts) }
    }

    /// Who hears of a booking that is given on. An admin is not mailed about their own.
    /// `to` is empty until an address is typed.
    static func giveTold(from: String, fromMine: Bool, to: String, toMine: Bool) -> String {
        if to.isEmpty && !fromMine { return "Both of them get an email." }
        let told = [fromMine ? "" : from, !to.isEmpty && !toMine ? to : ""].filter { !$0.isEmpty }
        return told.isEmpty ? "" : told.count == 2 ? "\(told[0]) and \(told[1]) both get an email." : "\(told[0]) gets an email."
    }

    static func mailWords(_ mail: String?) -> String { mail == "not_sent" ? " The email to them could not be sent." : "" }

    // MARK: History: what an admin did, after their name

    static func history(_ item: LabAdminHistoryItem) -> String {
        let a = item.about ?? LabAdminHistoryAbout()
        let who = a.name ?? a.person ?? "someone"
        let laps = list((a.laptops ?? []).filter { !$0.isEmpty })
        let on = laps.isEmpty ? "" : " on " + laps
        let lap = a.name ?? "a laptop"
        let role = a.role == "owner" ? "the owner" : a.role == "admin" ? "an admin" : "a host"
        switch item.what {
        case "lab_created": return "created the lab"
        case "lab_renamed": return "renamed the lab" + (a.from.map { " from " + $0 } ?? "") + (a.lab.map { " to " + $0 } ?? "")
        case "lab_deleted": return "deleted the lab"
        case "asked": return "asked to use " + (laps.isEmpty ? "laptops" : laps)
        case "booked": return "booked " + (laps.isEmpty ? "laptops" : laps)
        case "cancelled": return a.person != nil ? "cancelled a booking of \(who)\(on)" : "cancelled a booking" + on
        case "approved": return "approved \(who)\(on)"
        case "declined": return "declined \(who)\(on)"
        case "scheduled": return "scheduled \(laps.isEmpty ? "laptops" : laps) for \(who)" + historyDays(a.days)
        case "given":
            let from = [a.fromName, a.from].compactMap { $0 }.first { !$0.isEmpty } ?? "someone"
            return "gave a booking\(on) from \(from) to \(who)" + historyDays(a.days)
        case "changed":
            let was = list((a.wasLaptops ?? []).filter { !$0.isEmpty })
            return "changed a booking of \(who): now \(laps)" + historyDays(a.days) + " (was \(was)" + historyDays(a.wasDays) + ")"
        case "laptop_claimed": return "entered the code for " + lap
        case "laptop_added": return "added laptop " + lap
        case "laptop_removed": return "removed laptop " + lap
        case "laptop_left": return "Laptop \(lap) left the lab"
        case "laptop_renamed": return "renamed " + (a.from.map { "laptop " + $0 } ?? "a laptop") + " to " + lap
        case "laptop_freed": return "freed up " + lap
        case "care":
            if let said = reached[a.verb ?? ""] { return said + lap }
            let v = verb(a.verb ?? "")
            if a.result == "asked" { return "asked for \(v.a) of \(lap)" }
            if a.result == "done" {
                let did = v.did.replacingOccurrences(of: "\\bit\\b", with: NSRegularExpression.escapedTemplate(for: lap), options: .regularExpression)
                return did + (a.verb == "restart_agent" ? " on " + lap : "") + ". Done."
            }
            if a.result == "cancelled" { return "cancelled \(v.a) of \(lap)" }
            let how = a.result == "failed" ? "Failed." : a.reason == "busy" ? "Not done: it was busy." : "Ran out of time."
            return "asked for \(v.a) of \(lap). \(how)"
        case "person_added": return "added \(who) as \(role)"
        case "person_changed": return "changed access for " + who
        case "person_removed": return "removed " + who
        case "person_left": return "left the lab"
        case "role_offered": return "asked \(who) to be \(role)"
        case "role_accepted": return "accepted being " + role
        case "role_refused": return "said no to being " + role
        default: return "changed something"
        }
    }
    private static func historyDays(_ days: [LabSlot]?) -> String {
        guard let days, !days.isEmpty else { return "" }
        return ", " + dateRange(days.map(\.starts)) + ", " + hoursLabel(days)
    }
}

/// Words to show when something the person typed or chose cannot be used.
struct LabAdminProblem: Error, Equatable {
    var words: String
    init(_ words: String) { self.words = words }
}
