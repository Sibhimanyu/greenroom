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
    /// Home and the menu bar stop offering a plan this long after its time (a choice about what to show). Whether it is "Missed" is the service's
    /// word (`expired`, one-truth D4): this file never decides that.
    static let dueWindow: TimeInterval = 12 * 3600

    /// "In 3 hours", "Tomorrow, 4:00 PM", "Due 20 min ago", "Live now"... A line-for-line copy of the server's `countdown` (plans-rules.js; the
    /// cases are `server/questions/test/plan-countdown-fixtures.json`). `tzOffsetMin` is JavaScript's `getTimezoneOffset()` (minutes behind UTC);
    /// the default is this Mac's zone.
    static func words(plannedAt: Date, now: Date, state: String, tzOffsetMin: Int? = nil, expired: Bool = false) -> String {
        switch state {
        case "live": return "Live now"
        case "notEnded": return "Not ended"
        case "ended": return "Ended"
        case "canceled", "cancelled": return "Cancelled"
        default: break
        }
        if expired { return "Missed" }   // the service's own flag (plans `expired`): no hour counting here
        let min = 60_000.0, hour = 3_600_000.0, day = 86_400_000.0
        let nowMs = (now.timeIntervalSince1970 * 1000).rounded(), atMs = (plannedAt.timeIntervalSince1970 * 1000).rounded()
        let off = Double(tzOffsetMin ?? -(TimeZone.current.secondsFromGMT(for: now) / 60))
        let diff = atMs - nowMs
        func dayOf(_ ms: Double) -> Double { ((ms - off * min) / day).rounded(.down) }
        if diff < 0 {
            let age = -diff
            if age < min { return "Due now" }
            if age < hour { return "Due \(Int((age / min).rounded(.down))) min ago" }
            let h = Int((age / hour).rounded(.down))
            return "Due \(h) " + (h == 1 ? "hour ago" : "hours ago")
        }
        if diff <= 10 * min { return "Starting soon" }
        if diff < hour { return "In \(Int((diff / min).rounded(.up))) min" }
        let days = Int(dayOf(atMs) - dayOf(nowMs))
        if days == 0 {
            let h = Int((diff / hour).rounded())
            return "In \(h) " + (h == 1 ? "hour" : "hours")
        }
        if days == 1 {
            let local = Int(((atMs - off * min) / min).rounded(.down))   // minutes since the local epoch
            let minuteOfDay = ((local % 1440) + 1440) % 1440
            let h = minuteOfDay / 60, m = minuteOfDay % 60
            return "Tomorrow, \(h % 12 == 0 ? 12 : h % 12):" + String(format: "%02d", m) + (h < 12 ? " AM" : " PM")
        }
        return "In \(days) days"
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

    /// What Upcoming shows of the plans it was given: a live plan is left out while THIS Mac hosts its session (`hostingCode`: the
    /// console is where it is invited to) and once this Mac ended that session (`endedCodes`), without waiting for the service to say so.
    /// Live plans hosted elsewhere stay ("Live now").
    static func shown(_ plans: [Plan], hostingCode: String?, endedCodes: Set<String>) -> [Plan] {
        plans.filter { p in
            guard p.state == "live", let code = p.sessionCode, !code.isEmpty else { return true }
            return code != hostingCode && !endedCodes.contains(code)
        }
    }

    /// Seconds between refreshes of the plan list while Home or Sessions shows it.
    static let refreshEvery: TimeInterval = 60

    /// The Start button: the account's own plans that have not started.
    static func canStart(_ p: Plan, me: String?) -> Bool { CrewInviteRules.canStart(p, me: me) }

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
    static func next(_ plans: [Plan], now: Date, me: String? = nil) -> Plan? {
        CrewInviteRules.startable(plans, me: me).filter { $0.state == "planned" && $0.plannedAt >= now.addingTimeInterval(-PlanCountdown.dueWindow) }
            .min { $0.plannedAt < $1.plannedAt }
    }

    struct MenuLine: Equatable {
        var text: String
        /// 10 minutes or less (or due): the line has Start.
        var startable: Bool
        var planID: String
    }

    /// The menu bar's line: "Next: Friday review · In 2 hours", or "Starting soon · Friday review" with Start.
    static func menuLine(_ plans: [Plan], now: Date, me: String? = nil) -> MenuLine? {
        guard let p = next(plans, now: now, me: me) else { return nil }
        let title = p.title.isEmpty ? "Untitled session" : p.title
        let soon = p.plannedAt.timeIntervalSince(now) <= PlanCountdown.soonSeconds
        let words = PlanCountdown.words(plannedAt: p.plannedAt, now: now, state: p.state, expired: p.expired)
        return MenuLine(text: soon ? "\(words) \u{00B7} \(title)" : "Next: \(title) \u{00B7} \(words)", startable: soon, planID: p.id)
    }

    /// Plans to tell the person about now: their own, planned, from 10 minutes ahead (a minute of slack either side of a 30 s tick)
    /// and not told before.
    static func dueForNotice(_ plans: [Plan], now: Date, told: Set<String>, me: String? = nil) -> [Plan] {
        CrewInviteRules.startable(plans, me: me).filter { p in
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
