//
//  CrewInviteRules.swift
//  Greenroom
//
//  Crew invites and scheduled sessions on the Mac (contract: docs/specs/one-session.md; `Plan` here is one scheduled session, or
//  the live room's session row). Pure, Foundation only, so the
//  test target compiles this file as it is: what the service's Upcoming list looks like (read forgivingly: a missing field is
//  a blank, never a crash), which sessions to offer at Start (scheduled, from 12 hours ago to 24 hours ahead), how a pasted
//  list of emails is split (and the bad ones named), the words for an invite's state and for the operator cap, and the
//  bodies the Mac sends.
//
import Foundation

enum CrewInviteRules {

    // MARK: The service's shapes

    struct Invite: Equatable, Identifiable {
        var id: String
        var email: String
        /// `operator`, `moderator` or `presenter` (a presenter is not crew: they walk into the presenter page).
        var role: String
        /// `pending`, `joined`, `revoked` or `expired`.
        var state: String
        /// `sent`, `not_set_up`, `needs_mail` or `failed`; nil when the service said nothing.
        var mail: String?
        /// The link, which the service shows only right after creating or resending an invite.
        var link: String?
        /// A name, when the person has joined and the service knows it.
        var name: String?
        /// The address the email left from, when it went out from the inviter's own Zoho Mail (shown only in the answer to the invite).
        var mailFrom: String? = nil
        /// When the email last left (the service's `sentAt`), and who sent the invite ("by Ravi"). Both only when the service said.
        var sentAt: Date? = nil
        var by: String? = nil
        /// `missed` ("Didn't join"): the session is over and nobody used the invite. Only the service decides it. True once the owner shared the recording with this person.
        var recordingShared = false
    }

    /// What the service says the plan's recording lets this account do for people who did not join.
    struct Recording: Equatable {
        var available: Bool
        var canShare: Bool
    }

    struct Plan: Equatable, Identifiable {
        var id: String
        var title: String
        var plannedAt: Date
        /// `scheduled`, `live`, `notEnded`, `unexpected`, `ended`, `missed` or `cancelled`: the service's word (one-session S6).
        var state: String
        var sessionCode: String?
        var invites: [Invite] = []
        /// Set when this plan is someone else's and the account is invited to it (role and the owner's name).
        var invitedTo: InvitedTo?
        /// The person who starts this plan, when the planner picked someone else (own plans: `host:{email,name}`); nil is the planner.
        var host: Host?
        /// When the named host first opened this scheduled session (the service's `hostSeenAt`); nil until they do.
        var hostSeenAt: Date?
        /// Set when the account hosts this plan but did not plan it: who planned it. The service lists these under `hosting`.
        var hostingFor: String?
        /// The service's own answer to "may this account start it" (hosting plans say `canStart`).
        var serviceCanStart: Bool?
        var recording: Recording?
        /// `stage` or `meeting`; a session scheduled with no mode reads as a Stage.
        var mode: String = modeStage
        /// The Zoom meeting this session runs in, "" when none.
        var zoomMeetingId: String = ""
    }

    struct Host: Equatable {
        var email: String
        var name: String
        /// The host's name, else their address.
        var shown: String { name.isEmpty ? email : name }
    }

    struct InvitedTo: Equatable {
        var role: String
        var ownerName: String
        /// `pending` or `joined`.
        var inviteState: String = "pending"
    }

    static let stateScheduled = "scheduled"
    static let stateLive = "live"
    static let modeStage = "stage"
    static let modeMeeting = "meeting"
    static let roleOperator = "operator"
    static let roleModerator = "moderator"
    static let rolePresenter = "presenter"
    /// The roles the Crew invite offers, in order. A presenter is not crew, so it is not here.
    static let roles = [roleModerator, roleOperator]
    /// The roles the planned-session editor offers: crew, then presenter (its list keeps them in their own group).
    static let planRoles = [roleModerator, roleOperator, rolePresenter]
    /// The crew among invites (operators and moderators); presenter invites are listed apart.
    static func crewInvites(_ invites: [Invite]) -> [Invite] { invites.filter { isCrew($0.role) } }
    static func presenterInvites(_ invites: [Invite]) -> [Invite] { invites.filter { !isCrew($0.role) } }

    /// An unknown or missing word reads as a moderator (the least a person can do); `presenter` is kept.
    static func normalizedRole(_ s: String?) -> String { s == roleOperator || s == rolePresenter ? s! : roleModerator }
    /// Crew (operator, moderator) sign in and join only by invite; a presenter is not crew.
    static func isCrew(_ role: String) -> Bool { role != rolePresenter }

    // MARK: Reading the service

    /// `GET /api/schedule/upcoming` (S28): every `kind:'session'` item as this account sees it (mine, hosting or invited to), and the
    /// next start of each Zoom meeting the service lists. Nil when the body is not what the route answers.
    static func decodeUpcoming(_ data: Data) -> (sessions: [Plan], zoomStarts: [String: Date])? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let items = o["items"] as? [Any] else { return nil }
        var sessions: [Plan] = [], zoomStarts: [String: Date] = [:]
        for case let d as [String: Any] in items {
            switch d["kind"] as? String {
            case "session":
                switch d["relation"] as? String {
                case "owner": if let p = plan(from: d) { sessions.append(p) }
                case "hosting": if let p = hostingPlan(from: d) { sessions.append(p) }
                case "invited": if let p = invitedPlan(from: d) { sessions.append(p) }
                default: break
                }
            case "zoom":
                if let id = string(d["zoomMeetingId"]), let start = date(d["start"]), zoomStarts[id] == nil { zoomStarts[id] = start }
            default: break
            }
        }
        return (sessions, zoomStarts)
    }

    /// `GET /api/library/sessions/<id>/invites`: `{session, invites, canInvite, recording?}`.
    static func decodeSessionInvites(_ data: Data) -> Plan? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], var s = o["session"] as? [String: Any], let list = o["invites"] as? [Any] else { return nil }
        s["invites"] = list
        s["recording"] = o["recording"]
        return plan(from: s)
    }

    /// One session from `{session:{...}}` or the session itself.
    static func decodePlan(_ data: Data) -> Plan? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return plan(from: (o["session"] as? [String: Any]) ?? o)
    }

    /// One invite from `{invite:{...}}` or the invite itself.
    static func decodeInvite(_ data: Data) -> Invite? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return invite(from: (o["invite"] as? [String: Any]) ?? o)
    }

    static func plan(from o: [String: Any]) -> Plan? {
        guard let id = string(o["id"]) else { return nil }
        let invites = ((o["invites"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(invite(from:)) }
        var plan = Plan(id: id, title: string(o["title"]) ?? "", plannedAt: date(o["plannedAt"] ?? o["planned_at"] ?? o["start"]) ?? Date(timeIntervalSince1970: 0),
                        state: normalizedState(string(o["state"])), sessionCode: string(o["sessionCode"] ?? o["session_code"]), invites: invites)
        plan.mode = string(o["mode"]) == modeMeeting ? modeMeeting : modeStage
        plan.zoomMeetingId = string(o["zoomMeetingId"]) ?? ""
        if let r = o["recording"] as? [String: Any] { plan.recording = Recording(available: (r["available"] as? Bool) == true, canShare: (r["canShare"] as? Bool) == true) }
        if let h = o["host"] as? [String: Any], let email = string(h["email"]) { plan.host = Host(email: email.lowercased(), name: string(h["name"]) ?? "") }
        plan.hostSeenAt = date(o["hostSeenAt"])
        // `invitedTo` as an object ({role, ownerName}) or a flag beside `role` and `ownerName`/`owner`.
        let ownerName: (([String: Any]) -> String) = { string($0["ownerName"] ?? $0["owner_name"] ?? $0["owner"]) ?? "" }
        if let i = o["invitedTo"] as? [String: Any] {
            plan.invitedTo = InvitedTo(role: normalizedRole(string(i["role"])), ownerName: ownerName(i))
        } else if (o["invitedTo"] as? Bool) == true {
            plan.invitedTo = InvitedTo(role: normalizedRole(string(o["role"])), ownerName: ownerName(o))
        }
        return plan
    }

    static func invite(from o: [String: Any]) -> Invite? {
        guard let id = string(o["id"]), let email = string(o["email"]) else { return nil }
        let role = normalizedRole(string(o["role"]))
        return Invite(id: id, email: email, role: role, state: string(o["state"]) ?? "pending",
                      mail: string(o["mail"] ?? o["mailState"] ?? o["mail_state"]), link: string(o["link"]), name: string(o["name"]), mailFrom: string(o["mailFrom"]),
                      sentAt: date(o["sentAt"]), by: string(o["by"]), recordingShared: (o["recordingShared"] as? Bool) == true)
    }

    /// A plan the account hosts but did not plan: `{id, title, plannedAt, state, ownerName, invites, canStart}`.
    static func hostingPlan(from o: [String: Any]) -> Plan? {
        guard var p = plan(from: o) else { return nil }
        p.hostingFor = string(o["ownerName"] ?? o["owner_name"]) ?? ""
        p.serviceCanStart = o["canStart"] as? Bool
        return p
    }

    static func invitedPlan(from o: [String: Any]) -> Plan? {
        guard var p = plan(from: o) else { return nil }
        p.invitedTo = InvitedTo(role: normalizedRole(string(o["role"])),
                                ownerName: string(o["ownerName"] ?? o["owner_name"]) ?? "", inviteState: string(o["inviteState"]) ?? "pending")
        return p
    }

    /// The service says `cancelled`; `canceled` is read the same.
    private static func normalizedState(_ s: String?) -> String { s == "canceled" ? "cancelled" : (s ?? stateScheduled) }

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
    static func ownPlans(_ plans: [Plan]) -> [Plan] { plans.filter { $0.invitedTo == nil && $0.hostingFor == nil } }

    /// May this account start the plan? Its own, when the planner is the host (no host picked, or this account); or one it hosts. Never a plan
    /// it is only invited to, and never one that has begun.
    static func canStart(_ p: Plan, me: String?) -> Bool {
        guard p.state == stateScheduled, p.invitedTo == nil else { return false }
        if p.hostingFor != nil { return p.serviceCanStart ?? true }
        guard let host = p.host else { return true }
        return me != nil && host.email.lowercased() == me!.lowercased()
    }
    /// Title, date, host and Cancel belong to the planner, and only before it starts.
    static func canEdit(_ p: Plan) -> Bool { p.state == stateScheduled && p.invitedTo == nil && p.hostingFor == nil }
    /// The planner and the host both invite, resend and revoke. A Meeting has no crew (S27).
    static func canInvite(_ p: Plan) -> Bool { (p.state == stateScheduled || p.state == stateLive) && p.mode != modeMeeting && p.invitedTo == nil }
    /// Plans this account may start from the Mac.
    static func startable(_ plans: [Plan], me: String?) -> [Plan] { plans.filter { canStart($0, me: me) } }

    static func hostingLine(_ p: Plan) -> String? {
        guard let by = p.hostingFor else { return nil }
        return by.isEmpty ? "You\u{2019}re hosting" : "You\u{2019}re hosting \u{00B7} scheduled by \(by)"
    }
    /// "Host: Meera" on the planner's own card when someone else hosts.
    static func hostLine(_ p: Plan, me: String?) -> String? {
        guard p.hostingFor == nil, p.invitedTo == nil, let h = p.host else { return nil }
        return h.email.lowercased() == (me ?? "").lowercased() ? nil : "Host: \(h.shown)"
    }
    /// "Not opened yet" until the named host first opens the scheduled session, then "Opened 5 min ago". Only on the planner's own card, while it is planned or live.
    static func hostSeenLine(_ p: Plan, now: Date) -> String? {
        guard p.hostingFor == nil, p.invitedTo == nil, p.host != nil, p.state == stateScheduled || p.state == stateLive else { return nil }
        guard let at = p.hostSeenAt else { return "Not opened yet" }
        let minutes = Int(max(0, now.timeIntervalSince(at)) / 60), hours = minutes / 60, days = hours / 24
        if minutes < 1 { return "Opened just now" }
        if minutes < 60 { return "Opened \(minutes) min ago" }
        if hours < 24 { return "Opened \(hours) \(hours == 1 ? "hour" : "hours") ago" }
        return "Opened \(days) \(days == 1 ? "day" : "days") ago"
    }
    /// What stands where Start would be, when the host is someone else.
    static func startsElsewhere(_ p: Plan, me: String?) -> String? {
        guard p.state == stateScheduled, p.hostingFor == nil, p.invitedTo == nil, let h = p.host, !canStart(p, me: me) else { return nil }
        return "\(h.shown) starts this on their own Mac"
    }

    /// Plans that are still to be run and fall from 12 hours ago to 24 hours ahead, soonest first.
    static func todayPlans(_ plans: [Plan], now: Date, me: String? = nil) -> [Plan] {
        let from = now.addingTimeInterval(-12 * 3600), to = now.addingTimeInterval(24 * 3600)
        return startable(plans, me: me).filter { $0.state == stateScheduled && $0.plannedAt >= from && $0.plannedAt <= to }
            .sorted { $0.plannedAt < $1.plannedAt }
    }

    /// The plan the offer starts on: the only one, else none (the person chooses).
    static func preselected(_ offered: [Plan]) -> String? { offered.count == 1 ? offered[0].id : nil }

    /// The scheduled Meeting session a Zoom meeting started now belongs to (the service's S17 rule: same meeting id, planned within 12 hours).
    static func meetingSession(_ plans: [Plan], zoomID: String, now: Date, me: String?) -> Plan? {
        guard !zoomID.isEmpty else { return nil }
        return startable(plans, me: me)
            .filter { $0.mode == modeMeeting && $0.zoomMeetingId == zoomID && abs($0.plannedAt.timeIntervalSince(now)) <= 12 * 3600 }
            .min { abs($0.plannedAt.timeIntervalSince(now)) < abs($1.plannedAt.timeIntervalSince(now)) }
    }

    // MARK: Starting early

    /// More than this before its time, a Start asks first (the service mails the invitees "started early" past the same line).
    static let earlyStartSeconds: TimeInterval = 15 * 60
    static let earlyStartTitle = "Start now"
    /// The question at the moment of the press, from the planned time itself; nil when there is nothing to ask.
    static func earlyStartQuestion(plannedAt: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard plannedAt.timeIntervalSince(now) > earlyStartSeconds else { return nil }
        let time = DateFormatter(); time.locale = locale; time.calendar = calendar; time.timeZone = calendar.timeZone
        time.dateStyle = .none; time.timeStyle = .short
        let when = calendar.isDate(plannedAt, inSameDayAs: now) ? time.string(from: plannedAt) : dateLine(plannedAt, now: now, calendar: calendar, locale: locale)
        return "This is scheduled for \(when). Start now?"
    }

    /// "Stage", "Meeting \u{00B7} Zoom", or "Meeting" for one with no Zoom meeting yet.
    static func tag(mode: String, zoomMeetingId: String) -> String {
        mode == modeMeeting ? (zoomMeetingId.isEmpty ? "Meeting" : "Meeting \u{00B7} Zoom") : "Stage"
    }
    static func tag(_ p: Plan) -> String { tag(mode: p.mode, zoomMeetingId: p.zoomMeetingId) }

    static let setUpTitle = "Set up"
    static let setUpHelp = "Schedules this Zoom meeting in Greenroom, so its recording lands on one session."
    static let meetingNoCrewLine = "A Meeting has no crew. Share the recording with people after it."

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
    static let inviteHelp = "Email someone a link to join this session. They sign in with that email and walk straight in: crew only join this way."
    static let sheetTitle = "Invite crew"
    static let presenterInviteTitle = "Invite a presenter"
    static let presenterInviteHelp = "Email someone a link to present their screen. They are not crew: they open the presenter page and you do not have to let them in."
    static let presenterSheetTitle = "Invite a presenter"
    static let presenterEmailsLabel = "Person"
    static let presenterSendTitle = "Send invite"
    static let nobodyPresenterInvited = "No presenter is invited yet."
    static let crewHeader = "Crew"
    static let presentersHeader = "Presenters"
    static let emailsLabel = "Person"
    static let emailsPlaceholder = "meera@zoho.com, ravi@zoho.com"
    static let emailsHint = "Separate with commas, spaces or new lines."
    static let roleLabel = "Role"
    static let sendTitle = "Send invite"
    static let signedOutLine = "Sign in to invite people"
    static let signedOutHelp = "Invites belong to your Greenroom account, so the link can say who invited them."
    static let signInTitle = "Sign in"
    static let nobodyInvited = "Nobody is invited yet."
    static let copyLinkTitle = "Copy link"
    static let copiedTitle = "Copied"
    static let resendTitle = "Resend"
    static let revokeTitle = "Revoke"
    static let doneTitle = "Done"
    static let cancelTitle = "Cancel"
    static let sentAgainTitle = "Sent again"
    static let revokeAsk = "Withdraw this invite?"
    static let revokeKeepTitle = "Keep"
    static let revokeConfirmTitle = "Withdraw"
    /// A resend is allowed once a minute per invite (the service says so with a 429; this is the Mac\u{2019}s own pre-check).
    static let resendCooldown: TimeInterval = 60
    static func resendWait(_ i: Invite, now: Date) -> Int {
        guard let at = i.sentAt else { return 0 }
        let left = resendCooldown - now.timeIntervalSince(at)
        return left > 0 ? Int(left.rounded(.up)) : 0
    }
    static let linkGoneLine = "The link is shown once. Resend makes a new one."
    static let couldNotReach = "Couldn\u{2019}t reach Greenroom. Try again."
    static let didNotGoThrough = "That didn\u{2019}t go through. Try again."
    /// Pending invites that did not leave from the sender's own address: what "Resend from my address" sends again.
    static func resendFromMine(_ invites: [Invite]) -> [Invite] { invites.filter { $0.state == "pending" && $0.mail != "sent" } }
    static let copyLinkBanner = "Some invites were not emailed. Copy each link and send it yourself."
    static let mailNotSetUpBanner = "Email isn\u{2019}t set up on this service yet. Copy each link and send it yourself."

    static func roleTitle(_ role: String) -> String {
        switch role { case roleOperator: return "Operator"; case rolePresenter: return "Presenter"; default: return "Moderator" }
    }
    static func roleHelp(_ role: String) -> String {
        switch role {
        case roleOperator: return "Runs the console with you: layouts, slides, questions. Signs in to join."
        case rolePresenter: return "Presents their screen. Not crew: they open the presenter page and you do not have to let them in."
        default: return "Helps with questions, notes and messages. Signs in to join."
        }
    }

    /// The word under a person: what happened to their invite.
    static func stateWords(_ i: Invite) -> String {
        switch i.state {
        case "joined": return i.recordingShared ? "Recording shared" : "Joined"
        case "revoked": return "Revoked"
        case "expired": return "Expired"
        case "cancelled": return "Cancelled"
        case "missed": return i.recordingShared ? "Recording shared" : "Didn\u{2019}t join"
        default:
            switch i.mail {
            case "not_set_up", "needs_mail", "failed": return "Email not sent"
            default: return "Invited \u{00B7} not joined yet"
            }
        }
    }

    /// The service's own sentence for a refused call (`{error}`), or nil.
    static func errorText(_ data: Data) -> String? {
        (((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// "5 min ago", "2 hours ago", "3 days ago", "just now" (the same words as the web console).
    static func ago(_ at: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(at)))
        if s < 45 { return "just now" }
        let m = Int((Double(s) / 60).rounded()); if m < 60 { return "\(m) min ago" }
        let h = Int((Double(m) / 60).rounded()); if h < 24 { return h == 1 ? "1 hour ago" : "\(h) hours ago" }
        let d = Int((Double(h) / 24).rounded()); return d == 1 ? "1 day ago" : "\(d) days ago"
    }
    /// "sent 5 min ago \u{00B7} by Ravi"; nil when the service said neither.
    static func sentLine(_ i: Invite, now: Date) -> String? {
        let parts = [i.sentAt.map { "sent " + ago($0, now: now) }, (i.by ?? "").isEmpty ? nil : "by " + (i.by ?? "")].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }
    /// After Send, for one person: the same two sentences as the web dialog.
    static func sendResult(_ added: [Invite], failed: Int, wanted: Bool = true) -> String? {
        guard added.count == 1, failed == 0, let i = added.first else { return nil }
        if i.mail == "sent" { return "Invite sent to \(i.email)" }
        let why = i.mail == "failed" ? "the email did not go out" : i.mail == "needs_mail" ? "your Zoho Mail is not allowed yet" : "email is not set up on this server"
        return "Invite added. Email not sent: \(why)"
    }

    /// Whether the state asks the host to hand the link over themselves.
    static func needsHandOver(_ i: Invite) -> Bool { i.state == "pending" && (i.mail == "not_set_up" || i.mail == "failed" || i.mail == "needs_mail") }
    /// "Sent from ada@x.org" for the mail that left from the inviter's own address; nil otherwise.
    static func sentFromLine(_ invites: [Invite]) -> String? {
        let from = Array(Set(invites.filter { $0.mail == "sent" }.compactMap { ($0.mailFrom ?? "").isEmpty ? nil : $0.mailFrom })).sorted()
        return from.isEmpty ? nil : "Sent from \(from.joined(separator: ", "))"
    }
    static func canCopyLink(_ i: Invite) -> Bool { i.state == "pending" && !(i.link ?? "").isEmpty }
    static func canResend(_ i: Invite) -> Bool { i.state == "pending" || i.state == "expired" }
    static func canRevoke(_ i: Invite) -> Bool { i.state == "pending" || i.state == "joined" }
    /// The "Didn't join" rows: the session is over and nobody used the invite (the service says `missed`; no Resend).
    static let missedHeader = "Didn\u{2019}t join"
    static let shareRecordingTitle = "Share recording"
    static let removeTitle = "Remove"
    static func isMissed(_ i: Invite) -> Bool { i.state == "missed" }
    static func pendingInvites(_ invites: [Invite]) -> [Invite] { invites.filter { !isMissed($0) } }
    static func missedInvites(_ invites: [Invite]) -> [Invite] { invites.filter(isMissed) }
    /// Share recording: for who did not join, and for a presenter who joined (they get no access by themselves, S25/S26). Only for someone who
    /// may share, only with a recording (the service says both only once the session is over), only until it is shared. Never automatic.
    static func canShareRecording(_ i: Invite, _ r: Recording?) -> Bool {
        (isMissed(i) || (i.state == "joined" && i.role == rolePresenter)) && !i.recordingShared && r?.available == true && r?.canShare == true
    }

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
    static func sentSummary(sent: Int, handOver: Int, failed: Int, from: String? = nil) -> String {
        var parts: [String] = []
        if sent > 0 { parts.append(sent == 1 ? "1 invite sent." : "\(sent) invites sent.") }
        if sent > 0, let from, !from.isEmpty { parts.append("\(from).") }
        if handOver > 0 { parts.append(handOver == 1 ? "1 needs its link copied." : "\(handOver) need their links copied.") }
        if failed > 0 { parts.append(failed == 1 ? "1 did not go through." : "\(failed) did not go through.") }
        return parts.joined(separator: " ")
    }

    // MARK: Plans: words

    static let planTitle = "Schedule a Stage session"
    static let planHelp = "Pick a title and a day, and invite the people who will run it. At Start, Greenroom offers the scheduled session."
    static let hostLabel = "Host"
    static let hostYou = "You"
    static let hostSomeone = "Someone else"
    static let hostPlaceholder = "host@zoho.com"
    static let hostHelp = "The host starts the session on their own Mac. You can still invite people."
    static let hostBadLine = "That is not an email address."
    static let titleLabel = "Title"
    static let titlePlaceholder = "Friday review"
    static let whenLabel = "When"
    static let savePlanTitle = "Save"
    static let planNeedsTitle = "Give it a title."
    static let offerTitle = "Start a scheduled session?"
    static let withoutPlanTitle = "Without a scheduled session"
    static let withoutPlanHelp = "Starts a plain session. Nobody is invited from a scheduled one."
    static let startPlanHelp = "The people invited to this session can walk in when you start."
    static func startPlanTitle(_ p: Plan) -> String { "Start \(p.title.isEmpty ? "this session" : p.title)" }
    static let plannedHeader = "Scheduled"
    static let cancelPlanTitle = "Cancel session"
    static let cancelPlanKeep = "Keep it"
    static func cancelPlanConfirm(_ p: Plan) -> String { "Cancel \u{201C}\(p.title)\u{201D}?" }
    /// S34: cancelling emails the host and everyone invited, so the Mac asks first.
    static let cancelPlanDetail = "It will not start, and the host and everyone invited are emailed."
    static let noPlans = "No scheduled sessions."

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

    static func scheduleBody(title: String, at: Date, host: String? = nil, mode: String = modeStage, zoomMeetingId: String? = nil) -> Data? {
        var o: [String: Any] = ["title": String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)),
                                "plannedAt": Int((at.timeIntervalSince1970 * 1000).rounded()), "mode": mode]
        if let host, isEmail(host) { o["host"] = ["email": host.lowercased()] }
        if let zoomMeetingId, !zoomMeetingId.isEmpty { o["zoomMeetingId"] = zoomMeetingId }
        return json(o)
    }
    /// `PATCH /api/library/sessions/<id>`: a new title and time (scheduled only). `baseRev` is the row's revision when this Mac knows it.
    static func editBody(title: String, at: Date, baseRev: Int? = nil) -> Data? {
        var o: [String: Any] = ["title": String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)), "plannedAt": Int((at.timeIntervalSince1970 * 1000).rounded())]
        if let baseRev { o["baseRev"] = baseRev }
        return json(o)
    }
    /// `room`: sent from Greenroom Rooms, so the email and the pages use a room\u{2019}s words.
    static func inviteBody(email: String, role: String, room: Bool = false) -> Data? {
        var o: [String: Any] = ["email": email, "role": normalizedRole(role), "send": true]
        if room { o["room"] = true }
        return json(o)
    }

    static let schedulePath = "/api/library/sessions/schedule"
    static func sessionPath(_ id: String, _ tail: String = "") -> String { "/api/library/sessions/\(escaped(id))" + (tail.isEmpty ? "" : "/" + tail) }
    static func invitePath(_ session: String, _ invite: String, _ tail: String) -> String { sessionPath(session, "invites/\(escaped(invite))/\(tail)") }
    private static func escaped(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }
}
