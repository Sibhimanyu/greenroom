//
//  LabLaptopsRules.swift
//
//  What Today shows (docs/specs/lab-admin.md LA13, LA14): which of its screens, my bookings of today and all of mine,
//  what an admin reads of the lab's day, the dates a booking form asks for, and the words. Foundation only.
//
import Foundation

/// One stretch of my time: the laptops of one request that share the same start and end.
struct LabSpan: Equatable, Identifiable {
    var request: String
    var about: String
    var state: LabBookingRow.State
    var starts: Double
    var ends: Double
    var laptops: [String]
    var names: [String]
    var bookings: [String]
    var id: String { "\(request)-\(Int(starts))-\(state.rawValue)" }

    func isNow(_ now: Double) -> Bool { state == .held && starts <= now && now < ends }
}

/// Which of the page's screens.
enum LabLaptopsScreen: Equatable {
    case signedOut
    case loading
    /// Words to show, with Try again.
    case problem(String)
    /// No lab anywhere yet.
    case noLab
    /// No role here: the lab's laptops, to ask for.
    case noAccess
    /// With a booking, now or not: my own day.
    case host
    /// The owner or an admin, who books nothing: the lab's day.
    case admin
}

enum LabDot: Equatable { case free, busy, away, warning }

/// One of my bookings of today, on one laptop.
struct LabTodayCard: Equatable, Identifiable {
    enum Action: Equatable {
        /// In a session: it is opened from "Live now".
        case none
        /// Mine now, no session yet.
        case start
        /// Later today.
        case cancel
    }
    /// What can be done about why it cannot start.
    enum Fix: Equatable { case none, lookAgain, systemSettings }
    var fix: Fix = .none
    var id: String
    /// The server's id of the laptop.
    var laptop: String
    var name: String
    var line: String
    var tag: String
    var dot: LabDot
    var action: Action
    /// Why Start cannot be pressed.
    var why: String?
    /// The hub's id, when this Mac knows the laptop.
    var machine: String?
    var request: String
    var booking: String
    /// The lab it is in.
    var place: String = ""
}

/// A request of mine that is not over, as "My bookings" lists it.
struct LabMyBooking: Equatable, Identifiable {
    var id: String
    var names: String
    var when: String
    var tag: String
    var dot: LabDot
    var scheduledBy: String = ""
    var held: Bool
    var asked: Bool
    /// One held booking is cancelled alone; a request that waits is cancelled whole.
    var booking: String? = nil
    var request: String = ""
    var place: String = ""
    var canCancel: Bool { held || asked }
}

/// Somebody invited as a session starts.
struct LabCrewInvite: Equatable, Identifiable {
    var email: String
    var role: LabLiveRole
    var id: String { email }
}

enum LabLaptopsRules {
    static func spans(_ mine: [LabRequestOfMine]) -> [LabSpan] {
        var out: [LabSpan] = []
        for request in mine {
            for row in request.rows {
                let state = row.state ?? .unknown
                if let i = out.firstIndex(where: { $0.request == request.request && $0.starts == row.starts && $0.ends == row.ends && $0.state == state }) {
                    out[i].laptops.append(row.laptop); out[i].names.append(row.laptopName ?? ""); out[i].bookings.append(row.booking)
                } else {
                    out.append(LabSpan(request: request.request, about: request.about, state: state, starts: row.starts, ends: row.ends,
                                       laptops: [row.laptop], names: [row.laptopName ?? ""], bookings: [row.booking]))
                }
            }
        }
        return out.sorted { ($0.starts, $0.request) < ($1.starts, $1.request) }
    }

    /// My booking of now: the one that ends first leads.
    static func current(_ spans: [LabSpan], now: Double) -> [LabSpan] { spans.filter { $0.isNow(now) }.sorted { $0.ends < $1.ends } }

    static func next(_ spans: [LabSpan], now: Double) -> LabSpan? { spans.first { $0.state == .held && $0.starts > now } }

    /// `all`: every lab I see, shown on the one page.
    static func screen(signedIn: Bool, loaded: Bool, failure: String?, org: LabOrg?, all: [LabOrg] = [], sessionRunning: Bool) -> LabLaptopsScreen {
        guard signedIn else { return .signedOut }
        if !loaded { return failure.map(LabLaptopsScreen.problem) ?? .loading }
        guard let org else { return .noLab }
        let labs = all.isEmpty ? [org] : all
        if labs.allSatisfy(\.role.isAdmin) { return .admin }
        return labs.count == 1 && org.role == .none && !sessionRunning ? .noAccess : .host
    }

    /// The laptops I may start on now: those of my booking of now first, then what the server says I may use (for the
    /// owner and admins, who book nothing: every free one).
    static func startable(_ org: LabOrg?, spans: [LabSpan], now: Double) -> [String] {
        let booked = current(spans, now: now).flatMap(\.laptops)
        let free = (org?.laptops ?? []).filter { $0.allowed && !booked.contains($0.laptop) }.map(\.laptop)
        return booked + free
    }

    // MARK: Today

    /// The first moment of tomorrow.
    static func tomorrow(_ now: Double, _ calendar: Calendar = .current) -> Double {
        let start = calendar.startOfDay(for: date(now))
        return milliseconds(calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400))
    }

    /// Held, not over, and begun before the day ends: running now or later today.
    static func today(_ spans: [LabSpan], now: Double, calendar: Calendar = .current) -> [LabSpan] {
        let end = tomorrow(now, calendar)
        return spans.filter { $0.state == .held && $0.ends > now && $0.starts < end }
    }

    /// An end: "4:00 PM", or with its day when that is not today. Midnight belongs to the day it ends.
    static func moment(_ ms: Double, now: Double, _ calendar: Calendar = .current) -> String {
        isToday(ms - 1, now: now, calendar) ? until(ms, calendar) : "\(until(ms, calendar)) on \(day(ms - 1, calendar))"
    }

    /// One card for each laptop of each booking of today.
    static func todayCards(_ spans: [LabSpan], laptops: [LabOrgLaptop], rows: [LabLaptopRow], now: Double,
                           calendar: Calendar = .current) -> [LabTodayCard] {
        today(spans, now: now, calendar: calendar).flatMap { span in
            span.laptops.enumerated().map { i, id in
                let org = laptops.first { $0.laptop == id }
                let row = rows.first { $0.lab?.laptop == id }
                let name = i < span.names.count && !span.names[i].isEmpty ? span.names[i] : org?.name ?? "Laptop"
                let asleep = org?.asleep == true
                let needs = asleep ? LabWords.asleep(name) : LabPlatformCopy.needs(missing: org?.missing)
                var card = LabTodayCard(id: "\(span.bookings[i])", laptop: id, name: name, line: "", tag: "Booked", dot: .free,
                                        action: .cancel, machine: row?.id, request: span.request, booking: span.bookings[i])
                guard span.starts <= now else {
                    let from = clock(span.starts, calendar)
                    card.line = "\(from) to \(moment(span.ends, now: now, calendar)). You can start at \(from)."
                    if !needs.isEmpty { card.line += " \(needs)." }
                    return card
                }
                card.line = "Yours until \(moment(span.ends, now: now, calendar))"
                if asleep { card.line += ". \(needs)." }
                card.tag = "Ready"
                card.action = .start
                if let row, row.phase != .idle {
                    card.action = .none
                    card.tag = "In a session"
                    card.dot = .busy
                    return card
                }
                func block(_ tag: String, _ dot: LabDot, _ why: String) { card.tag = tag; card.dot = dot; card.why = why }
                if asleep {
                    block("Asleep", .away, needs)
                } else if !needs.isEmpty {
                    block(needs, .warning, needs)
                } else if row?.problem == .looking {
                    block(words(.looking), .away, words(.looking))
                } else if row?.problem == .notOnThisNetwork {
                    let said = "This Mac can\u{2019}t find it on this network. Check both are on the same Wi-Fi and the laptop is awake."
                    block("Not found on this network", .warning, said)
                    card.line += ". " + said
                    card.fix = .lookAgain
                } else if row?.problem == .localNetworkOff {
                    let said = words(.localNetworkOff)
                    block("Local Network is off", .warning, said)
                    card.line += ". " + said
                    card.fix = .systemSettings
                } else if let problem = row?.problem {
                    let said = words(problem)
                    block(said, problem == .busy ? .busy : problem == .offline ? .away : .warning, said)
                } else if org?.state == .notReady {
                    block("Not connected", .away, "\(name) is not connected.")
                } else if row == nil || (row?.paired == false && row?.canStart == false) {
                    block("Not reached yet", .away, "\(name) can\u{2019}t be reached yet.")
                }
                // Said on a card that can start, as the website says it.
                if card.why == nil && org?.onBattery == true { card.line += ". \(LabWords.onBattery)" }
                return card
            }
        }
    }

    /// Under "Nothing booked today": the next booking, else the way to one.
    static func nothingLine(_ spans: [LabSpan], now: Double, calendar: Calendar = .current) -> String {
        let end = tomorrow(now, calendar)
        guard let next = spans.first(where: { $0.state == .held && $0.starts >= end }) else { return "Book a laptop to run a test." }
        return "Next: \(names(next.names)), \(day(next.starts, calendar)), \(clock(next.starts, calendar)) to \(until(next.ends, calendar))."
    }

    /// Every request of mine that is not over, as the website lists them.
    static func myBookings(_ mine: [LabRequestOfMine], calendar: Calendar = .current) -> [LabMyBooking] {
        mine.compactMap { request in
            guard !request.rows.isEmpty else { return nil }
            let asked = request.rows.contains { $0.state == .asked }, held = request.rows.contains { $0.state == .held }
            var seen = Set<String>()
            let laptops = request.rows.compactMap(\.laptopName).filter { !$0.isEmpty && seen.insert($0).inserted }
            let by = request.rows.first { $0.scheduledBy?.isEmpty == false }
            var booking = LabMyBooking(id: request.request, names: names(laptops), when: range(request.rows, calendar),
                                       tag: asked ? "Waiting" : held ? "Booked" : "Declined",
                                       dot: asked ? .warning : held ? .free : .busy, held: held, asked: asked)
            if let by { booking.scheduledBy = "Scheduled by \(by.scheduledByName.flatMap { $0.isEmpty ? nil : $0 } ?? by.scheduledBy ?? "")" }
            return booking
        }
    }

    /// "My bookings" as the website lists it: a line for each booking held (but those a card above shows), and one for the
    /// rest of a request, waiting or declined.
    static func bookingLines(_ mine: [LabRequestOfMine], shown: Set<String> = [], place: String = "", calendar: Calendar = .current) -> [LabMyBooking] {
        mine.flatMap { request -> [LabMyBooking] in
            var lines: [LabMyBooking] = []
            for row in request.rows where row.state == .held && !shown.contains(row.booking) {
                var one = request
                one.rows = [row]
                lines += myBookings([one], calendar: calendar).map { line in
                    var line = line
                    line.id = row.booking; line.booking = row.booking
                    return line
                }
            }
            var rest = request
            rest.rows = request.rows.filter { $0.state != .held }
            lines += myBookings([rest], calendar: calendar)
            return lines.map { line in var line = line; line.place = place; line.request = request.request; return line }
        }
    }

    /// "Mon 4 to Fri 8 Jan, 9:00 to 17:00"
    static func range(_ rows: [LabBookingRow], _ calendar: Calendar = .current) -> String {
        var days: [Date] = []
        for day in rows.map({ calendar.startOfDay(for: date($0.starts)) }).sorted() where days.last != day { days.append(day) }
        guard let first = days.first, let last = days.last else { return "" }
        func short(_ d: Date) -> String { text(milliseconds(d), "EEE d", calendar) }
        func month(_ d: Date) -> String { text(milliseconds(d), "MMM", calendar) }
        let dates: String
        if days.count == 1 {
            dates = "\(short(first)) \(month(first))"
        } else if zip(days, days.dropFirst()).allSatisfy({ calendar.date(byAdding: .day, value: 1, to: $0) == $1 }) {
            dates = short(first) + (month(first) == month(last) ? "" : " " + month(first)) + " to \(short(last)) \(month(last))"
        } else if days.count > 5 {
            dates = "\(days.count) days between \(short(first)) \(month(first)) and \(short(last)) \(month(last))"
        } else {
            dates = days.enumerated().map { i, d in
                short(d) + (i == days.count - 1 || month(days[i + 1]) != month(d) ? " " + month(d) : "")
            }.joined(separator: ", ")
        }
        var hours: [String] = []
        for row in rows {
            let h = "\(clock(row.starts, calendar)) to \(until(row.ends, calendar))"
            if !hours.contains(h) { hours.append(h) }
        }
        return dates + ", " + (hours.count > 1 ? "different each day" : hours.first ?? "")
    }

    /// Under a laptop of a lab one has no role in (the website's words).
    static func freeLine(_ laptop: LabOrgLaptop, now: Double, calendar: Calendar = .current) -> String {
        if laptop.asleep == true { return LabWords.asleep(laptop.name) + ". You can still ask for a later day." }
        if laptop.state == .inUse {
            guard laptop.freeAt > now else { return "Being used now." }
            let today = isToday(laptop.freeAt - 1, now: now, calendar) ? " today" : ""
            return "Free from \(moment(laptop.freeAt, now: now, calendar))\(today)."
        }
        if laptop.state == .notReady {
            let needs = LabPlatformCopy.needs(missing: laptop.missing)
            return (needs.isEmpty ? "Switched off or offline" : needs) + ". You can still ask for a later day."
        }
        return "Nobody has it right now."
    }

    // MARK: The lab's day (the owner and admins, LA13)

    /// Every booking held for today that is not over.
    static func bookedToday(_ bookings: [LabAdminBooking], now: Double, calendar: Calendar = .current) -> [LabAdminBooking] {
        let end = tomorrow(now, calendar)
        return bookings.filter { $0.state == "held" && $0.ends > now && $0.starts < end }.sorted { ($0.starts, $0.booking) < ($1.starts, $1.booking) }
    }

    /// "Lin has it from 16:00": somebody else's booking of this laptop, later today.
    static func takenLater(_ laptop: String, bookings: [LabAdminBooking], me: String, now: Double, calendar: Calendar = .current) -> String? {
        bookedToday(bookings, now: now, calendar: calendar)
            .first { $0.laptop == laptop && $0.starts > now && $0.email.lowercased() != me.lowercased() }
            .map { "\($0.who) has it from \(clock($0.starts, calendar))" }
    }

    // MARK: A lab that stops being there while the app is open

    /// The chosen lab, when the list no longer has it and it was not me who left or deleted it.
    static func gone(_ chosen: LabOrg?, from labs: [LabOrg], left: Set<String>) -> LabOrg? {
        guard let chosen, !left.contains(chosen.place), !labs.contains(where: { $0.place == chosen.place }) else { return nil }
        return chosen
    }

    static func goneLine(_ name: String) -> String { "\(name) is no longer available." }

    static func words(_ problem: LabLaptopProblem) -> String {
        switch problem {
        case .offline: return "Not heard"
        case .notOnThisNetwork: return "This Mac can\u{2019}t find it on this network. Check both are on the same Wi-Fi and the laptop is awake."
        case .looking: return "Looking for it on this network\u{2026}"
        case .localNetworkOff: return "Local Network is off for Greenroom Lab in System Settings."
        case .busy: return "In another session"
        case .oldAgent: return "Needs a newer agent"
        case .bookingOver: return "Your booking is over"
        case .accessTaken: return "Your access to it was taken away"
        case .serverUnreachable: return "The server could not be reached"
        case .failed: return "That did not work. Try again."
        case .permissions(let missing):
            let words = LabPlatformCopy.needs(missing: missing)
            return words.isEmpty ? "Missing a permission" : words
        }
    }

    // MARK: Words

    static func names(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    static func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }
    static func milliseconds(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }

    private static func text(_ ms: Double, _ format: String, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = calendar.timeZone
        f.calendar = calendar
        f.dateFormat = format
        return f.string(from: date(ms))
    }

    static func clock(_ ms: Double, _ calendar: Calendar = .current) -> String { LabTime.words(date(ms), calendar: calendar) }
    /// A time something ends: a day's end is "midnight".
    static func until(_ ms: Double, _ calendar: Calendar = .current) -> String { LabTime.words(date(ms), calendar: calendar, end: true) }
    static func day(_ ms: Double, _ calendar: Calendar = .current) -> String { text(ms, "EEE d MMM", calendar) }
    static func weekday(_ ms: Double, _ calendar: Calendar = .current) -> String { text(ms, "EEE", calendar) }
    static func dayNumber(_ ms: Double, _ calendar: Calendar = .current) -> String { text(ms, "d", calendar) }
    static func hours(_ span: LabSpan, _ calendar: Calendar = .current) -> String { "\(clock(span.starts, calendar)) to \(until(span.ends, calendar))" }
    static func isToday(_ ms: Double, now: Double, _ calendar: Calendar = .current) -> Bool { calendar.isDate(date(ms), inSameDayAs: date(now)) }

    /// "1 h 20 min", rounded up so the last minute is not "0 min".
    static func left(until ends: Double, now: Double) -> String {
        let minutes = max(0, Int(((ends - now) / 60_000).rounded(.up)))
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func progress(_ span: LabSpan, now: Double) -> Double {
        guard span.ends > span.starts else { return 0 }
        return min(1, max(0, (now - span.starts) / (span.ends - span.starts)))
    }

    /// The notice shows once at ten minutes or fewer and again at two or fewer, as on the website: 10, 2 or nil.
    static func endingSoon(ends: Double?, now: Double) -> Int? {
        guard let ends, ends > now, ends - now <= 10 * 60_000 else { return nil }
        return ends - now <= 2 * 60_000 ? 2 : 10
    }

    // MARK: Starting a session

    static let badWebsite = "The website must start with http:// or https:// and have no user name or password in it."
    static let mostLaptops = 10

    /// Nothing, or an address a session may open (at most 500 characters).
    static func websiteOK(_ typed: String) -> Bool {
        let site = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return site.isEmpty || (site.count <= 500 && LabWebLink.check(site).url != nil)
    }

    /// Chosen when the start step opens: the one it was opened for, else every one that can be (at most ten).
    static func initialChosen(usable: [String], asked: String?) -> [String] {
        if let asked, usable.contains(asked) { return [asked] }
        return Array(usable.prefix(mostLaptops))
    }

    /// What stops Start, in the website's order and words. A bare address is given https:// rather than refused.
    static func startProblem(chosen: Int, name: String, website: String) -> String? {
        if chosen == 0 { return "Choose at least one laptop." }
        if chosen > mostLaptops { return "At most 10 laptops." }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give the session a name." }
        let site = website.trimmingCharacters(in: .whitespacesAndNewlines)
        if !websiteOK(site) { return badWebsite }
        return nil
    }

    // MARK: The crew a session starts with

    struct CrewProblem: Error, Equatable { var words: String }

    static let mostCrew = 12

    /// The website's rules and words for "Add": an empty field adds nothing and is fine.
    static func addCrew(_ typed: String, me: String, to crew: [LabCrewInvite]) -> Result<[LabCrewInvite], CrewProblem> {
        let email = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if email.isEmpty { return .success(crew) }
        if email.range(of: #"^[^\s@,]+@[^\s@,]+\.[^\s@,]+$"#, options: .regularExpression) == nil { return .failure(CrewProblem(words: "Type one email address.")) }
        if email == me.lowercased() { return .failure(CrewProblem(words: "You are the host already.")) }
        if crew.count >= mostCrew { return .failure(CrewProblem(words: "At most 12 people.")) }
        if crew.contains(where: { $0.email == email }) { return .success(crew) }
        return .success(crew + [LabCrewInvite(email: email, role: .moderator)])
    }

    // MARK: The booking form

    static let maxDays = 31

    enum Slots: Equatable {
        case ok([LabSlot])
        case problem(String)
    }

    /// The same hours on every day from `from` to `to`; a day that is already over is left out.
    static func slots(from: Date, to: Date, startMinutes: Int, endMinutes: Int, now: Double, calendar: Calendar = .current) -> Slots {
        guard endMinutes > startMinutes else { return .problem("The end has to be after the start.") }
        var day = calendar.startOfDay(for: from)
        let last = calendar.startOfDay(for: to)
        guard last >= day else { return .problem("The last day is before the first.") }
        var out: [LabSlot] = []
        var count = 0
        while day <= last {
            count += 1
            if count > maxDays { return .problem("Book \(maxDays) days at most at a time.") }
            func at(_ minutes: Int) -> Date? {
                minutes >= 24 * 60 ? calendar.date(byAdding: .day, value: 1, to: day)
                    : calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
            }
            if let a = at(startMinutes), let b = at(endMinutes), milliseconds(b) > now {
                out.append(LabSlot(starts: milliseconds(a), ends: milliseconds(b)))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out.isEmpty ? .problem("That time is already over.") : .ok(out)
    }

    /// The line under a laptop's name on the booking form, as the website writes it.
    static func bookingLine(_ laptop: LabOrgLaptop) -> String {
        let parts = [laptop.kind, LabPlatformCopy.needs(missing: laptop.missing), laptop.onBattery == true ? LabWords.onBattery : ""].filter { !$0.isEmpty }
        // One full stop between the parts; the last keeps its own, as on the website.
        return parts.enumerated().map { i, part in i < parts.count - 1 && part.hasSuffix(".") ? String(part.dropLast()) : part }.joined(separator: ". ")
    }

    static func clockWords(minutes: Int) -> String { LabTime.words(minutes: minutes) }

    /// Which laptops are in the way, and when, under the server's sentence.
    static func takenLines(_ taken: [LabTakenSlot], name: (String) -> String, calendar: Calendar = .current) -> [String] {
        taken.prefix(4).map { "\(name($0.laptop ?? "")) \(day($0.starts, calendar)), \(clock($0.starts, calendar)) to \(until($0.ends, calendar))" }
    }

    static func mailNote(_ mail: String?) -> String? { mail == "not_sent" ? "Done, but the email could not be sent. Tell the admins yourself." : nil }
}
