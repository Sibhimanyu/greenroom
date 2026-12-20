//
//  CrewInviteRules.swift
//  Greenroom
//
//  Crew invites and planned sessions on the Mac (contract: .context/plans/crew-invites.md). Pure, Foundation only, so the
//  test target compiles this file as it is: what the service's plan list looks like (read forgivingly: a missing field is
//  a blank, never a crash), which plans to offer at Start (planned, from 12 hours ago to 24 hours ahead), how a pasted
//  list of emails is split (and the bad ones named), the words for an invite's state and for the operator cap, and the
//  bodies the Mac sends.
//
import Foundation

enum CrewInviteRules {

    // MARK: The service's shapes

    struct Invite: Equatable, Identifiable {
        var id: String
        var email: String
        /// `operator` or `moderator`.
        var role: String
        /// `pending`, `joined`, `revoked` or `expired`.
        var state: String
        /// `sent`, `not_set_up` or `failed`; nil when the service said nothing.
        var mail: String?
        /// The link, which the service shows only right after creating or resending an invite.
        var link: String?
        /// A name, when the person has joined and the service knows it.
        var name: String?
    }

    struct Plan: Equatable, Identifiable {
        var id: String
        var title: String
        var plannedAt: Date
        /// `planned`, `live`, `ended` or `canceled`.
        var state: String
        var sessionCode: String?
        var invites: [Invite] = []
        /// Set when this plan is someone else's and the account is invited to it (role and the owner's name).
        var invitedTo: InvitedTo?
    }

    struct InvitedTo: Equatable {
        var role: String
        var ownerName: String
    }

    static let statePlanned = "planned"
    static let stateLive = "live"
    static let roleOperator = "operator"
    static let roleModerator = "moderator"

    // MARK: Reading the service

    /// The plans, from `{plans:[...]}` or a bare array. Nil only when the body is not JSON at all.
    static func decodePlans(_ data: Data) -> [Plan]? {
        guard let any = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let list: [Any]
        if let o = any as? [String: Any] {
            // Plans of other people the account is invited to may come as their own list; each is marked as invited-to.
            let invited = ((o["invitedTo"] as? [Any]) ?? (o["invited"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(plan(from:)) }
                .map { p -> Plan in var q = p; if q.invitedTo == nil { q.invitedTo = InvitedTo(role: roleModerator, ownerName: "") }; return q }
            return (((o["plans"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(plan(from:)) }) + invited
        }
        else if let a = any as? [Any] { list = a }
        else { return nil }
        return list.compactMap { ($0 as? [String: Any]).flatMap(plan(from:)) }
    }

    /// One plan from `{plan:{...}}` or the plan itself.
    static func decodePlan(_ data: Data) -> Plan? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return plan(from: (o["plan"] as? [String: Any]) ?? o)
    }

    /// One invite from `{invite:{...}}` or the invite itself.
    static func decodeInvite(_ data: Data) -> Invite? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return invite(from: (o["invite"] as? [String: Any]) ?? o)
    }

    static func plan(from o: [String: Any]) -> Plan? {
        guard let id = string(o["id"]) else { return nil }
        let invites = ((o["invites"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(invite(from:)) }
        var plan = Plan(id: id, title: string(o["title"]) ?? "", plannedAt: date(o["plannedAt"] ?? o["planned_at"]) ?? Date(timeIntervalSince1970: 0),
                        state: normalizedState(string(o["state"])), sessionCode: string(o["sessionCode"] ?? o["session_code"]), invites: invites)
        // `invitedTo` as an object ({role, ownerName}) or a flag beside `role` and `ownerName`/`owner`.
        let ownerName: (([String: Any]) -> String) = { string($0["ownerName"] ?? $0["owner_name"] ?? $0["owner"]) ?? "" }
        if let i = o["invitedTo"] as? [String: Any] {
            plan.invitedTo = InvitedTo(role: string(i["role"]) == roleOperator ? roleOperator : roleModerator, ownerName: ownerName(i))
        } else if (o["invitedTo"] as? Bool) == true {
            plan.invitedTo = InvitedTo(role: string(o["role"]) == roleOperator ? roleOperator : roleModerator, ownerName: ownerName(o))
        }
        return plan
    }

    static func invite(from o: [String: Any]) -> Invite? {
        guard let id = string(o["id"]), let email = string(o["email"]) else { return nil }
        let role = string(o["role"]) == roleOperator ? roleOperator : roleModerator
        return Invite(id: id, email: email, role: role, state: string(o["state"]) ?? "pending",
                      mail: string(o["mail"] ?? o["mailState"] ?? o["mail_state"]), link: string(o["link"]), name: string(o["name"]))
    }

    /// The service says `canceled`; `cancelled` is read the same.
    private static func normalizedState(_ s: String?) -> String { s == "cancelled" ? "canceled" : (s ?? statePlanned) }

    private static func string(_ v: Any?) -> String? {
        if let s = v as? String { return s.isEmpty ? nil : s }
        if let n = v as? NSNumber, !(v is Bool) { return n.stringValue }
        return nil
    }

    /// Milliseconds (the service's bigint), seconds (a smaller number), or an ISO 8601 string.
    static func date(_ v: Any?) -> Date? {
        if let n = v as? NSNumber, !(v is Bool) {
            let x = n.doubleValue
            return Date(timeIntervalSince1970: x > 100_000_000_000 ? x / 1000 : x)
        }
        if let s = v as? String {
            if let x = Double(s) { return date(NSNumber(value: x)) }
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = f.date(from: s) { return d }
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: s)
        }
        return nil
    }

    // MARK: Which plans to offer at Start

    /// Plans the Mac may start or edit: the account's own. Plans it is invited to are read-only.
    static func ownPlans(_ plans: [Plan]) -> [Plan] { plans.filter { $0.invitedTo == nil } }

    /// Plans that are still to be run and fall from 12 hours ago to 24 hours ahead, soonest first.
    static func todayPlans(_ plans: [Plan], now: Date) -> [Plan] {
        let from = now.addingTimeInterval(-12 * 3600), to = now.addingTimeInterval(24 * 3600)
        return ownPlans(plans).filter { $0.state == statePlanned && $0.plannedAt >= from && $0.plannedAt <= to }
            .sorted { $0.plannedAt < $1.plannedAt }
    }

    /// The plan the offer starts on: the only one, else none (the person chooses).
    static func preselected(_ offered: [Plan]) -> String? { offered.count == 1 ? offered[0].id : nil }

    /// The plan bound to this live room, if the service says so.
    static func livePlan(_ plans: [Plan], code: String?) -> Plan? {
        guard let code, !code.isEmpty else { return nil }
        return plans.first { $0.state == stateLive && $0.sessionCode == code }
    }

    // MARK: Emails

    struct ParsedEmails: Equatable {
        var good: [String] = []
        /// What was typed that is not an address, as typed, in order.
        var bad: [String] = []
    }

    /// A pasted list split on commas, semicolons, spaces and new lines. `Meera <meera@zoho.com>` is read as its address.
    /// Addresses are lower-cased and listed once; `existing` (people already invited) are skipped.
    static func parseEmails(_ text: String, existing: [String] = []) -> ParsedEmails {
        var out = ParsedEmails()
        var seen = Set(existing.map { $0.lowercased() })
        let separators = CharacterSet(charactersIn: ",;").union(.whitespacesAndNewlines)
        for raw in text.components(separatedBy: separators) {
            let token = raw.trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'()"))
            guard !token.isEmpty else { continue }
            if isEmail(token) {
                let e = token.lowercased()
                if seen.insert(e).inserted { out.good.append(e) }
            } else {
                // The name in front of an address ("Meera <a@b.c>") is not a mistake.
                if text.contains("<") && !token.contains("@") && !token.contains(".") { continue }
                out.bad.append(token)
            }
        }
        return out
    }

    /// One at, text each side, a dot in the domain that is not at its edge, no spaces.
    static func isEmail(_ s: String) -> Bool {
        let parts = s.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, s.count <= 120 else { return false }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".") && !domain.contains("..")
    }

    static func badEmailsLine(_ bad: [String]) -> String? {
        guard !bad.isEmpty else { return nil }
        let shown = bad.prefix(3).joined(separator: ", ") + (bad.count > 3 ? " and \(bad.count - 3) more" : "")
        return bad.count == 1 ? "\(shown) is not an email address." : "\(shown) are not email addresses."
    }

    // MARK: Words

    static let inviteTitle = "Invite"
    static let inviteHelp = "Email someone a link to run this session with you. They sign in with that email and walk straight in."
    static let sheetTitle = "Invite people"
    static let emailsLabel = "Emails"
    static let emailsPlaceholder = "meera@zoho.com, ravi@zoho.com"
    static let emailsHint = "Separate with commas, spaces or new lines."
    static let roleLabel = "They join as"
    static let sendTitle = "Send invites"
    static let signedOutLine = "Sign in to invite people"
    static let signedOutHelp = "Invites belong to your Greenroom account, so the link can say who invited them."
    static let signInTitle = "Sign in"
    static let nobodyInvited = "Nobody is invited yet."
    static let copyLinkTitle = "Copy link"
    static let copiedTitle = "Copied"
    static let resendTitle = "Resend"
    static let revokeTitle = "Revoke"
    static let doneTitle = "Done"
    static let linkGoneLine = "The link is shown once. Resend makes a new one."
    static let couldNotReach = "Couldn\u{2019}t reach Greenroom. Try again."
    static let didNotGoThrough = "That didn\u{2019}t go through. Try again."
    static let mailNotSetUpBanner = "Email isn\u{2019}t set up on this service yet. Copy each link and send it yourself."

    static func roleTitle(_ role: String) -> String { role == roleOperator ? "Operator" : "Moderator" }
    static func roleHelp(_ role: String) -> String {
        role == roleOperator ? "Runs the console with you: layouts, slides, questions." : "Helps with questions, notes and messages."
    }

    /// The word under a person: what happened to their invite.
    static func stateWords(_ i: Invite) -> String {
        switch i.state {
        case "joined": return "Joined"
        case "revoked": return "Revoked"
        case "expired": return "Expired"
        default:
            switch i.mail {
            case "sent": return "Sent"
            case "not_set_up": return "Email not set up"
            case "failed": return "Email did not send"
            default: return "Invited"
            }
        }
    }

    /// Whether the state asks the host to hand the link over themselves.
    static func needsHandOver(_ i: Invite) -> Bool { i.state == "pending" && (i.mail == "not_set_up" || i.mail == "failed") }
    static func canCopyLink(_ i: Invite) -> Bool { i.state == "pending" && !(i.link ?? "").isEmpty }
    static func canResend(_ i: Invite) -> Bool { i.state == "pending" || i.state == "expired" }
    static func canRevoke(_ i: Invite) -> Bool { i.state == "pending" || i.state == "joined" }

    /// "Ravi · joined" in the console: a name or the address's first part, then the state.
    static func consoleLine(_ i: Invite) -> String {
        let who = i.name ?? String(i.email.split(separator: "@").first ?? Substring(i.email))
        return "\(who) \u{00B7} \(stateWords(i).lowercased())"
    }

    /// Invites that still count (not revoked, not expired).
    static func active(_ invites: [Invite]) -> [Invite] { invites.filter { $0.state == "pending" || $0.state == "joined" } }

    static let operatorSeats = 2
    /// The seats line while more operators are invited than there are seats (the extra ones join as moderators).
    static func capWords(_ invites: [Invite]) -> String? {
        let operators = active(invites).filter { $0.role == roleOperator }.count
        guard operators > operatorSeats else { return nil }
        return "Only \(operatorSeats) operators can run a session at once. The others join as moderators, and you can promote them."
    }
    /// What an invited operator sees when the seats are full (the server's line, kept here so the host reads the same).
    static let seatsFullLine = "Operator seats are full. They join as a moderator."

    /// After Send: what went where, in one line.
    static func sentSummary(sent: Int, handOver: Int, failed: Int) -> String {
        var parts: [String] = []
        if sent > 0 { parts.append(sent == 1 ? "1 invite sent." : "\(sent) invites sent.") }
        if handOver > 0 { parts.append(handOver == 1 ? "1 needs its link copied." : "\(handOver) need their links copied.") }
        if failed > 0 { parts.append(failed == 1 ? "1 did not go through." : "\(failed) did not go through.") }
        return parts.joined(separator: " ")
    }

    // MARK: Plans: words

    static let planTitle = "Plan a session"
    static let planHelp = "Pick a title and a day, and invite the people who will run it. At Start, Greenroom offers the plan."
    static let titleLabel = "Title"
    static let titlePlaceholder = "Friday review"
    static let whenLabel = "When"
    static let savePlanTitle = "Save plan"
    static let planNeedsTitle = "Give it a title."
    static let offerTitle = "Start a planned session?"
    static let withoutPlanTitle = "Without a plan"
    static let withoutPlanHelp = "Starts a plain session. Nobody is invited from a plan."
    static let startPlanHelp = "The people invited to this plan can walk in when you start."
    static func startPlanTitle(_ p: Plan) -> String { "Start \(p.title.isEmpty ? "this session" : p.title)" }
    static let plannedHeader = "Planned"
    static let cancelPlanTitle = "Cancel plan"
    static let noPlans = "No planned sessions."

    /// A plan's title for the live room, when the host invites with no plan: the session's own name, else a plain one.
    static func livePlanTitle(sessionName: String?) -> String {
        let n = (sessionName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "Live session" : String(n.prefix(120))
    }

    /// "Today, 3:00 PM", "Tomorrow, 9:30 AM", "Mon 21 Dec, 3:00 PM"; a time from yesterday says so.
    static func dateLine(_ d: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = DateFormatter(); time.locale = locale; time.calendar = calendar; time.timeZone = calendar.timeZone
        time.dateStyle = .none; time.timeStyle = .short
        let day = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 0
        switch day {
        case 0: return "Today, " + time.string(from: d)
        case 1: return "Tomorrow, " + time.string(from: d)
        case -1: return "Yesterday, " + time.string(from: d)
        default:
            let f = DateFormatter(); f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate("EEEdMMM")
            return f.string(from: d) + ", " + time.string(from: d)
        }
    }

    /// "3 invited" under a plan.
    static func invitedCount(_ p: Plan) -> String {
        let n = active(p.invites).count
        return n == 0 ? "Nobody invited" : "\(n) invited"
    }

    // MARK: What the Mac sends

    private static func json(_ o: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) }

    static func createPlanBody(title: String, at: Date) -> Data? {
        json(["title": String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)), "plannedAt": Int((at.timeIntervalSince1970 * 1000).rounded())])
    }
    static func renameBody(title: String, at: Date) -> Data? { createPlanBody(title: title, at: at) }
    /// The live-console invite: create the plan and bind it to this room in one call (the host key goes in the header).
    static func livePlanBody(title: String, code: String) -> Data? { json(["title": title, "live": ["code": code]]) }
    static func inviteBody(email: String, role: String) -> Data? { json(["email": email, "role": role == roleOperator ? roleOperator : roleModerator, "send": true]) }
    static func startBody(code: String) -> Data? { json(["code": code]) }

    static let plansPath = "/api/plans"
    static func planPath(_ id: String, _ tail: String = "") -> String { "/api/plans/\(escaped(id))" + (tail.isEmpty ? "" : "/" + tail) }
    static func invitePath(_ plan: String, _ invite: String, _ tail: String) -> String { planPath(plan, "invites/\(escaped(invite))/\(tail)") }
    private static func escaped(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }
}
