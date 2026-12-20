//
//  PlanCountdown.swift
//  Greenroom
//
//  How far off a planned session is, in words, and which plans the Mac shows as "Upcoming" (Home's card, the Sessions group, the
//  menu bar line, the 10-minute notice). `PlanCountdown.words` mirrors the server's `countdown(plannedAt, now, state)`; the rules are
//  the owner's, 2026-12-20. Foundation only, so the test target compiles this file as it is.
//
import Foundation

enum PlanCountdown {
    /// Starting soon is this close, in seconds, and the notice goes out this early.
    static let soonSeconds: TimeInterval = 10 * 60
    /// A plan still startable this long after its time; after it, "Missed".
    static let dueWindow: TimeInterval = 12 * 3600

    /// "In 3 hours", "Tomorrow, 4:00 PM", "Due 20 min ago", "Live now"...
    static func words(plannedAt: Date, now: Date, state: String, calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch state {
        case "live": return "Live now"
        case "ended": return "Ended"
        case "canceled", "cancelled": return "Cancelled"
        default: break
        }
        let diff = plannedAt.timeIntervalSince(now)
        if diff < 0 {
            let ago = -diff
            if ago > dueWindow { return "Missed" }
            let minutes = max(1, Int(ago / 60))
            return minutes < 60 ? "Due \(minutes) min ago" : "Due \(minutes / 60) \(minutes / 60 == 1 ? "hour" : "hours") ago"
        }
        if diff <= soonSeconds { return "Starting soon" }
        if diff < 3600 { return "In \(Int((diff / 60).rounded(.up))) min" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: plannedAt)).day ?? 0
        if diff > 48 * 3600 || days >= 2 { return "In \(max(days, 2)) days" }
        if days == 1 {
            let t = DateFormatter(); t.locale = locale; t.calendar = calendar; t.timeZone = calendar.timeZone; t.dateStyle = .none; t.timeStyle = .short
            return "Tomorrow, " + t.string(from: plannedAt)
        }
        let hours = max(1, Int(diff / 3600))
        return "In \(hours) \(hours == 1 ? "hour" : "hours")"
    }

    /// True for the words that ask for attention (the plan is due or missed): drawn amber.
    static func isLate(plannedAt: Date, now: Date, state: String) -> Bool {
        state == "planned" && plannedAt < now
    }
    static func isSoon(plannedAt: Date, now: Date, state: String) -> Bool {
        state == "planned" && plannedAt >= now && plannedAt.timeIntervalSince(now) <= soonSeconds
    }
}

enum CrewUpcomingRules {
    typealias Plan = CrewInviteRules.Plan

    /// What Home and Sessions list: live plans first, then planned ones by time, the missed ones left out of Home (`includeMissed`
    /// keeps them for Sessions). Ended and cancelled plans are never upcoming.
    static func upcoming(_ plans: [Plan], now: Date, includeMissed: Bool = false) -> [Plan] {
        plans.filter { p in
            switch p.state {
            case "live": return true
            case "planned": return includeMissed || p.plannedAt >= now.addingTimeInterval(-PlanCountdown.dueWindow)
            default: return false
            }
        }
        .sorted { a, b in
            if (a.state == "live") != (b.state == "live") { return a.state == "live" }
            return a.plannedAt < b.plannedAt
        }
    }

    /// The Start button: the account's own plans that have not started.
    static func canStart(_ p: Plan) -> Bool { p.invitedTo == nil && p.state == "planned" }

    /// "Invited · Operator · Meera"
    static func invitedLine(_ p: Plan) -> String? {
        guard let i = p.invitedTo else { return nil }
        return (["Invited", CrewInviteRules.roleTitle(i.role)] + (i.ownerName.isEmpty ? [] : [i.ownerName])).joined(separator: " \u{00B7} ")
    }
    static let openCrewPageTitle = "Open crew page"
    static func canOpenCrewPage(_ p: Plan) -> Bool { p.invitedTo != nil && p.state == "live" }

    static let upcomingTitle = "Upcoming"
    static let startTitle = "Start"
    static let editTitle = "Edit"
    static let inviteTitle = "Invite"

    /// The next plan to run from this Mac: the earliest of its own, not yet missed.
    static func next(_ plans: [Plan], now: Date) -> Plan? {
        CrewInviteRules.ownPlans(plans).filter { $0.state == "planned" && $0.plannedAt >= now.addingTimeInterval(-PlanCountdown.dueWindow) }
            .min { $0.plannedAt < $1.plannedAt }
    }

    struct MenuLine: Equatable {
        var text: String
        /// 10 minutes or less (or due): the line has Start.
        var startable: Bool
        var planID: String
    }

    /// The menu bar's line: "Next: Friday review · In 2 hours", or "Starting soon · Friday review" with Start.
    static func menuLine(_ plans: [Plan], now: Date, calendar: Calendar = .current, locale: Locale = .current) -> MenuLine? {
        guard let p = next(plans, now: now) else { return nil }
        let title = p.title.isEmpty ? "Untitled session" : p.title
        let soon = p.plannedAt.timeIntervalSince(now) <= PlanCountdown.soonSeconds
        let words = PlanCountdown.words(plannedAt: p.plannedAt, now: now, state: p.state, calendar: calendar, locale: locale)
        return MenuLine(text: soon ? "\(words) \u{00B7} \(title)" : "Next: \(title) \u{00B7} \(words)", startable: soon, planID: p.id)
    }

    /// Plans to tell the person about now: their own, planned, from 10 minutes ahead (a minute of slack either side of a 30 s tick)
    /// and not told before.
    static func dueForNotice(_ plans: [Plan], now: Date, told: Set<String>) -> [Plan] {
        CrewInviteRules.ownPlans(plans).filter { p in
            let d = p.plannedAt.timeIntervalSince(now)
            return p.state == "planned" && d <= PlanCountdown.soonSeconds && d > -60 && !told.contains(p.id)
        }
    }
    static func noticeTitle(_ p: Plan) -> String { "\(p.title.isEmpty ? "Your session" : p.title) starts in 10 minutes" }
    static let noticeBody = "Start it from Greenroom to let the people you invited walk in."
    static let noticeStartTitle = "Start"

    // MARK: Home's card

    static let maxOnHome = 2
    static let rowHeight: CGFloat = 64
    static let rowGap: CGFloat = 10
    static let cardPadding: CGFloat = 12
    static let headerHeight: CGFloat = 22
    /// Home's card height for this many rows (0 for none): the window grows by it plus the 12 pt gap.
    static func homeHeight(rows: Int) -> CGFloat {
        guard rows > 0 else { return 0 }
        let n = CGFloat(min(rows, maxOnHome))
        return cardPadding * 2 + headerHeight + n * rowHeight + (n - 1) * rowGap
    }
}
