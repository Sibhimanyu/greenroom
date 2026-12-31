//
//  CrewInviteClient.swift
//  Greenroom
//
//  This Mac's calls for crew invites and scheduled sessions (contract: docs/specs/one-session.md), through `ServiceClient`
//  (the account's device token; `.signedOut` for no token or a 401). One Upcoming store: Home, the Sessions group, the menu bar
//  and the notice all read `plans`, filled from `GET /api/schedule/upcoming`. A session's invites (the live room's row, or the one
//  open in a sheet) are read by id and kept in `details`. Foundation and Combine only: the tests drive it over a fake `ServiceTransport`.
//  `CrewInviteClient.shared` (CrewInviteClient+Shared.swift) is the app's.
//
import Foundation

@MainActor
final class CrewInviteClient: ObservableObject {
    typealias Plan = CrewInviteRules.Plan
    typealias Invite = CrewInviteRules.Invite

    /// The one Upcoming list: this account's scheduled and live scheduled sessions.
    @Published private(set) var plans: [Plan] = []
    @Published private(set) var loaded = false
    /// The next start of each Zoom meeting the service lists (for "Set up").
    private(set) var zoomStarts: [String: Date] = [:]
    /// Sessions read one by one with their invites: the live room's row, or the one open in a sheet.
    @Published private(set) var details: [String: Plan] = [:]
    private var watched: Set<String> = []
    /// One plain sentence when the last call did not work; cleared by the next one that does.
    @Published private(set) var problem: String?
    /// The scheduled session the person chose at Start; its id goes into the session's first save.
    @Published var chosenSessionID: String?
    /// Links the service showed us (it shows each only once), by invite id, kept so Copy link still works after a refresh.
    private(set) var links: [String: String] = [:]

    private let service: ServiceClient
    private let isSignedIn: () -> Bool
    private let now: () -> Date
    /// This account's address, to tell its own hosting from someone else's.
    private let email: () -> String?

    init(service: ServiceClient, isSignedIn: @escaping () -> Bool, now: @escaping () -> Date = { Date() }, email: @escaping () -> String? = { nil }) {
        self.service = service; self.isSignedIn = isSignedIn; self.now = now; self.email = email
    }

    var me: String? { let e = email(); return (e ?? "").isEmpty ? nil : e }

    var signedIn: Bool { isSignedIn() }

    func noteProblem(_ s: String) { problem = s }

    func clear() { plans = []; zoomStarts = [:]; details = [:]; watched = []; loaded = false; problem = nil; chosenSessionID = nil; links = [:] }

    /// The chosen session, once: whatever happens, a later session never inherits it.
    func takeChosen() -> String? { defer { chosenSessionID = nil }; return chosenSessionID }

    /// The Stage sessions offered at Start.
    var offered: [Plan] { CrewInviteRules.todayPlans(plans, now: now(), me: me).filter { $0.mode == CrewInviteRules.modeStage } }

    /// A session by id: its own read when there is one (it has the recording's word), with how this account relates to it from the list.
    func plan(_ id: String) -> Plan? {
        let listed = plans.first { $0.id == id }
        guard var d = details[id] else { return listed }
        if let l = listed { d.invitedTo = l.invitedTo; d.hostingFor = l.hostingFor; d.serviceCanStart = l.serviceCanStart }
        return d
    }

    /// Zoom meetings that have no scheduled session: these get "Set up".
    func canSetUp(zoomID: String) -> Bool { loaded && isSignedIn() && !zoomID.isEmpty && !plans.contains { $0.zoomMeetingId == zoomID } }

    func link(for invite: Invite) -> String? { invite.link ?? links[invite.id] }

    // MARK: Reading

    func refresh() async {
        guard isSignedIn() else { clear(); return }
        await readUpcoming()
        for id in watched { await readSession(id) }
    }

    /// Home's picker asks for the same list.
    func refreshUpcoming() async { await refresh() }

    private func readUpcoming() async {
        switch await service.call(UpcomingRules.path) {
        case .signedOut: clear()
        case .unreachable: problem = CrewInviteRules.couldNotReach; loaded = true
        case .refused: problem = CrewInviteRules.didNotGoThrough; loaded = true
        case .ok(let data):
            guard let list = CrewInviteRules.decodeUpcoming(data) else { problem = CrewInviteRules.didNotGoThrough; loaded = true; return }
            absorb(list.sessions)
            zoomStarts = list.zoomStarts
            problem = nil; loaded = true
        }
    }

    /// Keep this session's invites fresh (until `clear`); reads it once now.
    func watch(_ id: String) async {
        guard isSignedIn(), !id.isEmpty else { return }
        watched.insert(id)
        await readSession(id)
    }

    private func readSession(_ id: String) async {
        guard case .ok(let data) = await service.call(CrewInviteRules.sessionPath(id, "invites")), let s = CrewInviteRules.decodeSessionInvites(data) else { return }
        for i in s.invites { if let l = i.link { links[i.id] = l } }
        details[id] = s
    }

    private func absorb(_ list: [Plan]) {
        for plan in list { for i in plan.invites { if let l = i.link { links[i.id] = l } } }
        plans = list
    }

    // MARK: Scheduling

    /// A new scheduled session, returned so a sheet can add people to it at once.
    func schedule(title: String, at: Date, host: String? = nil) async -> Plan? {
        guard let body = CrewInviteRules.scheduleBody(title: title, at: at, host: host) else { return nil }
        return await sessionCall(CrewInviteRules.schedulePath, method: "POST", body: body)
    }

    /// "Set up" on a Zoom meeting (S30): a scheduled Meeting session tied to its meeting id. Asking twice is the same session.
    func setUp(zoomID: String, title: String, at: Date) async -> Plan? {
        guard let body = CrewInviteRules.scheduleBody(title: title, at: at, mode: CrewInviteRules.modeMeeting, zoomMeetingId: zoomID) else { return nil }
        return await sessionCall(CrewInviteRules.schedulePath, method: "POST", body: body)
    }

    func rename(_ id: String, title: String, at: Date, baseRev: Int? = nil) async -> Bool {
        guard let body = CrewInviteRules.editBody(title: title, at: at, baseRev: baseRev) else { return false }
        return await sessionCall(CrewInviteRules.sessionPath(id), method: "PATCH", body: body) != nil
    }

    func cancel(_ id: String) async -> Bool {
        let ok = await okCall(CrewInviteRules.sessionPath(id, "cancel"), body: Data("{}".utf8))
        if ok { plans.removeAll { $0.id == id }; details[id] = nil; watched.remove(id); if chosenSessionID == id { chosenSessionID = nil } }
        return ok
    }

    // MARK: Inviting

    struct Added: Equatable { var invites: [Invite] = []; var failed: [String] = [] }

    /// One call per address (the contract's route takes one). Whoever fails is named; the rest go.
    func invite(_ emails: [String], role: String, to sessionID: String) async -> Added {
        var out = Added()
        for email in emails {
            guard let body = CrewInviteRules.inviteBody(email: email, role: role, room: RoomsSurface.isOn),
                  case .ok(let data) = await service.call(CrewInviteRules.sessionPath(sessionID, "invites"), method: "POST", json: body),
                  let invite = CrewInviteRules.decodeInvite(data) else { out.failed.append(email); continue }
            if let l = invite.link { links[invite.id] = l }
            out.invites.append(invite)
        }
        if !out.invites.isEmpty { await refresh() }
        return out
    }

    /// A new link (the old one stops working).
    func resend(sessionID: String, inviteID: String) async -> Invite? {
        let answer = await service.call(CrewInviteRules.invitePath(sessionID, inviteID, "resend"), method: "POST", json: Data((RoomsSurface.isOn ? #"{"room":true}"# : "{}").utf8))
        // The service allows one resend a minute per invite (429 with its own sentence); that sentence is what the person reads.
        if case .refused(_, let body) = answer { problem = CrewInviteRules.errorText(body) ?? CrewInviteRules.didNotGoThrough; return nil }
        guard case .ok(let data) = answer, let invite = CrewInviteRules.decodeInvite(data) else { problem = CrewInviteRules.didNotGoThrough; return nil }
        problem = nil
        if let l = invite.link { links[invite.id] = l }
        await refresh()
        return invite
    }

    /// Share the recording with someone who did not join: Can edit for an operator invite, Can view for the rest; the service sends the email. Never automatic.
    func shareRecording(sessionID: String, inviteID: String) async -> Bool {
        let answer = await service.call(CrewInviteRules.invitePath(sessionID, inviteID, "share-recording"), method: "POST", json: Data("{}".utf8))
        if case .refused(_, let body) = answer { problem = CrewInviteRules.errorText(body) ?? CrewInviteRules.didNotGoThrough; return false }
        guard case .ok = answer else { problem = CrewInviteRules.didNotGoThrough; return false }
        problem = nil
        await refresh()
        return true
    }

    func revoke(sessionID: String, inviteID: String) async -> Bool {
        let ok = await okCall(CrewInviteRules.invitePath(sessionID, inviteID, "revoke"), body: Data("{}".utf8))
        if ok { links[inviteID] = nil; await refresh() }
        return ok
    }

    // MARK: Calls

    private func sessionCall(_ path: String, method: String, body: Data) async -> Plan? {
        switch await service.call(path, method: method, json: body) {
        case .ok(let data):
            guard let plan = CrewInviteRules.decodePlan(data) else { problem = CrewInviteRules.didNotGoThrough; return nil }
            problem = nil
            await refresh()
            return self.plan(plan.id) ?? plan
        case .signedOut: clear(); return nil
        case .unreachable: problem = CrewInviteRules.couldNotReach; return nil
        case .refused(_, let data): problem = CrewInviteRules.errorText(data) ?? CrewInviteRules.didNotGoThrough; return nil
        }
    }

    private func okCall(_ path: String, body: Data) async -> Bool {
        switch await service.call(path, method: "POST", json: body) {
        case .ok: problem = nil; return true
        case .signedOut: clear(); return false
        case .unreachable: problem = CrewInviteRules.couldNotReach; return false
        case .refused: problem = CrewInviteRules.didNotGoThrough; return false
        }
    }
}
