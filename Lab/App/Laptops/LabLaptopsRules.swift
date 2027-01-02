//
//  LabLaptopsRules.swift
//
//  What the Laptops place shows (docs/specs/lab-web.md LW10, drawings 03 to 11): which of its screens, my booking on
//  top, each laptop's card, the dates a booking form asks for, and the words. Foundation only.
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
    case noAccess
    case waiting(LabSpan)
    case emptyLab
    /// With access and no booking now.
    case noBooking
    /// With my booking, or a running session, on top.
    case booked
}

/// A laptop as its card or row says it.
struct LabLaptopCard: Equatable, Identifiable {
    enum Dot: Equatable { case free, busy, away, warning }
    enum Action: Equatable {
        case none, book
        /// Mine now, no session yet.
        case start
        /// A session is running or starting.
        case open
    }
    var id: String
    var name: String
    var kind: String
    var dot: Dot
    var state: String
    /// Under the name: the kind, and when it is free.
    var line: String
    /// On the still picture.
    var still: String
    var symbol: String
    var action: Action
    /// The hub's id, when this laptop can be opened.
    var machine: String?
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

    static func screen(signedIn: Bool, loaded: Bool, failure: String?, org: LabOrg?, spans: [LabSpan], sessionRunning: Bool, now: Double) -> LabLaptopsScreen {
        guard signedIn else { return .signedOut }
        if !loaded { return failure.map(LabLaptopsScreen.problem) ?? .loading }
        guard let org else { return .noLab }
        let running = sessionRunning || !current(spans, now: now).isEmpty
        if org.role == .none && !running {
            if let asked = spans.first(where: { $0.state == .asked }) { return .waiting(asked) }
            return .noAccess
        }
        if running { return .booked }
        return org.laptops.isEmpty ? .emptyLab : .noBooking
    }

    /// The laptops I may start on now: those of my booking of now first, then what the server says I may use at once.
    static func startable(_ org: LabOrg?, spans: [LabSpan], now: Double) -> [String] {
        let booked = current(spans, now: now).flatMap(\.laptops)
        let free = (org?.laptops ?? []).filter { $0.allowed && !booked.contains($0.laptop) }.map(\.laptop)
        return booked + free
    }

    // MARK: Cards

    /// `row`: what this Mac knows of the laptop (only for those it may use). `mine`: my booking of it now.
    static func card(_ laptop: LabOrgLaptop, row: LabLaptopRow?, mine: LabSpan?, canBook: Bool, now: Double,
                     calendar: Calendar = .current) -> LabLaptopCard {
        var card = LabLaptopCard(id: laptop.laptop, name: laptop.name, kind: laptop.kind, dot: .free, state: "Free now", line: laptop.kind,
                                 still: "Nobody is using it", symbol: "laptopcomputer", action: canBook ? .book : .none, machine: nil)
        let until = laptop.freeAt > now ? "free from \(clock(laptop.freeAt, calendar))" : nil
        if let row, row.phase != .idle {
            card.dot = .free; card.state = row.phase == .connected ? "In your session" : "Connecting"
            card.still = "Your session"; card.action = .open; card.machine = row.id
        } else if case let needs = LabPlatformCopy.needs(missing: laptop.missing), !needs.isEmpty, laptop.state != .inUse {
            // Nothing starts on it; another day can still be booked.
            card.dot = .warning; card.state = "Not ready"; card.symbol = "exclamationmark.triangle"
            card.still = needs; card.line = "\(laptop.kind) \u{00B7} \(needs)"
        } else if let mine {
            card.dot = .free; card.state = "Yours now"; card.line = "\(laptop.kind) \u{00B7} yours until \(clock(mine.ends, calendar))"
            card.still = "Yours until \(clock(mine.ends, calendar))"; card.action = .start; card.machine = row?.id
            if let problem = row?.problem { apply(problem, to: &card) }
        } else if laptop.state == .inUse {
            card.dot = .busy; card.state = "In use"; card.still = "Somebody is using it"; card.symbol = "person"
            if let until { card.line = "\(laptop.kind) \u{00B7} \(until)" }
        } else if laptop.state == .notReady {
            card.dot = .away; card.state = "Offline"; card.still = "Switched off or asleep"; card.symbol = "moon"
        } else if laptop.allowed, let row, row.lab != nil {
            // No booking of now, and the server says it is mine to use at once: the owner or an admin (LA9).
            card.action = .start; card.machine = row.id
            if let problem = row.problem { apply(problem, to: &card) }
        } else if row?.problem == .notOnThisNetwork {
            card.dot = .warning; card.state = "Not on this network"; card.symbol = "wifi.slash"
            card.still = "Join its network to use it from this Mac"; card.line = "\(laptop.kind) \u{00B7} free now"
        }
        return card
    }

    /// Under "No booking today". "Start" is only spoken of while a free laptop below has it.
    static func noBookingLine(isAdmin: Bool, cards: [LabLaptopCard]) -> String {
        guard isAdmin else { return "Ask for a time. It shows here once an admin says yes." }
        return cards.contains { $0.action == .start && $0.dot == .free }
            ? "Start on a free laptop now, or book one for later." : "Book a laptop for later."
    }

    // MARK: A lab that stops being there while the app is open

    /// The chosen lab, when the list no longer has it and it was not me who left or deleted it.
    static func gone(_ chosen: LabOrg?, from labs: [LabOrg], left: Set<String>) -> LabOrg? {
        guard let chosen, !left.contains(chosen.place), !labs.contains(where: { $0.place == chosen.place }) else { return nil }
        return chosen
    }

    static func goneLine(_ name: String) -> String { "\(name) is no longer available." }

    private static func apply(_ problem: LabLaptopProblem, to card: inout LabLaptopCard) {
        card.still = words(problem)
        switch problem {
        case .offline: card.dot = .away; card.state = "Offline"; card.symbol = "moon"
        case .notOnThisNetwork: card.dot = .warning; card.state = "Not on this network"; card.symbol = "wifi.slash"
        case .busy: card.dot = .busy; card.state = "In use"; card.symbol = "person"
        case .oldAgent: card.dot = .warning; card.state = "Needs an update"; card.symbol = "arrow.down.circle"
        case .bookingOver, .accessTaken, .serverUnreachable, .failed, .permissions: card.dot = .warning; card.state = "Not ready"; card.symbol = "exclamationmark.triangle"
        }
    }

    static func words(_ problem: LabLaptopProblem) -> String {
        switch problem {
        case .offline: return "Switched off or asleep"
        case .notOnThisNetwork: return "Join its network to use it from this Mac"
        case .busy: return "Somebody else is using it"
        case .oldAgent: return "Its Lab agent needs an update"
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

    static func clock(_ ms: Double, _ calendar: Calendar = .current) -> String { text(ms, "HH:mm", calendar) }
    static func day(_ ms: Double, _ calendar: Calendar = .current) -> String { text(ms, "EEE d MMM", calendar) }
    static func weekday(_ ms: Double, _ calendar: Calendar = .current) -> String { text(ms, "EEE", calendar) }
    static func dayNumber(_ ms: Double, _ calendar: Calendar = .current) -> String { text(ms, "d", calendar) }
    static func hours(_ span: LabSpan, _ calendar: Calendar = .current) -> String { "\(clock(span.starts, calendar)) to \(clock(span.ends, calendar))" }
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

    static let warnBefore: Double = 5 * 60_000
    /// Whole minutes left, while there are five or fewer.
    static func endingSoon(ends: Double?, now: Double) -> Int? {
        guard let ends, ends > now, ends - now <= warnBefore else { return nil }
        return Int(((ends - now) / 60_000).rounded(.up))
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

    static func clockWords(minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60) }

    /// Which laptops are in the way, and when, under the server's sentence.
    static func takenLines(_ taken: [LabTakenSlot], name: (String) -> String, calendar: Calendar = .current) -> [String] {
        taken.prefix(4).map { "\(name($0.laptop ?? "")) \(day($0.starts, calendar)), \(clock($0.starts, calendar)) to \(clock($0.ends, calendar))" }
    }

    static func mailNote(_ mail: String?) -> String? { mail == "not_sent" ? "Done, but the email could not be sent. Tell the admins yourself." : nil }
}
