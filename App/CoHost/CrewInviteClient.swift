//
//  CrewInviteClient.swift
//  Greenroom
//
//  This Mac's calls for crew invites and planned sessions (contract: .context/plans/crew-invites.md), through `ServiceClient`
//  (the account's device token; `.signedOut` for no token or a 401). The live-room calls (/start, and a plan made on the fly)
//  also send the room's host key. Foundation and Combine only: the tests drive it over a fake `ServiceTransport`.
//  `CrewInviteClient.shared` (CrewInviteClient+Shared.swift) is the app's.
//
import Foundation

@MainActor
final class CrewInviteClient: ObservableObject {
    typealias Plan = CrewInviteRules.Plan
    typealias Invite = CrewInviteRules.Invite

    @Published private(set) var plans: [Plan] = []
    @Published private(set) var loaded = false
    /// My Stage sessions still to come, from the merged Upcoming route (Home's My Meetings lists them beside the Zoom meetings).
    @Published private(set) var upcomingStage: [UpcomingRules.StageRow] = []
    /// One plain sentence when the last call did not work; cleared by the next one that does.
    @Published private(set) var problem: String?
    /// The plan the person chose at Start; bound to the room once it is up.
    @Published var chosenPlanID: String?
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

    func clear() { plans = []; upcomingStage = []; loaded = false; problem = nil; chosenPlanID = nil; links = [:] }

    /// The plans offered at Start.
    var offered: [Plan] { CrewInviteRules.todayPlans(plans, now: now(), me: me) }

    func plan(_ id: String) -> Plan? { plans.first { $0.id == id } }

    func link(for invite: Invite) -> String? { invite.link ?? links[invite.id] }

    // MARK: Reading

    /// The plans and Home's merged upcoming are one store: reading one reads the other, so they never disagree (one-truth M3 and M4).
    func refresh() async {
        guard isSignedIn() else { clear(); return }
        await readPlans()
        await refreshUpcoming()
    }

    private func readPlans() async {
        switch await service.call(CrewInviteRules.plansPath) {
        case .signedOut: clear()
        case .unreachable: problem = CrewInviteRules.couldNotReach; loaded = true
        case .refused: problem = CrewInviteRules.didNotGoThrough; loaded = true
        case .ok(let data):
            guard let list = CrewInviteRules.decodePlans(data) else { problem = CrewInviteRules.didNotGoThrough; loaded = true; return }
            absorb(list)
            problem = nil; loaded = true
        }
    }

    /// GET /api/schedule/upcoming, keeping only the Stage sessions (this Mac reads its Zoom meetings itself). A failure keeps the last list.
    func refreshUpcoming() async {
        guard isSignedIn() else { upcomingStage = []; return }
        switch await service.call(UpcomingRules.path) {
        case .signedOut: upcomingStage = []
        case .unreachable, .refused: break
        case .ok(let data): if let rows = UpcomingRules.decode(data) { upcomingStage = rows }
        }
    }

    private func absorb(_ list: [Plan]) {
        for plan in list { for i in plan.invites { if let l = i.link { links[i.id] = l } } }
        plans = list
    }

    // MARK: Planning

    /// A new plan, returned so a sheet can add people to it at once.
    func createPlan(title: String, at: Date, host: String? = nil) async -> Plan? {
        guard let body = CrewInviteRules.createPlanBody(title: title, at: at, host: host) else { return nil }
        return await planCall(CrewInviteRules.plansPath, body: body, hostKey: nil)
    }

    /// The live-console invite with no plan: the plan is made and bound to this room in one call.
    func createLivePlan(title: String, code: String, hostKey: String) async -> Plan? {
        guard let body = CrewInviteRules.livePlanBody(title: title, code: code) else { return nil }
        return await planCall(CrewInviteRules.plansPath, body: body, hostKey: hostKey, headers: CrewInviteRules.liveHeaders)
    }

    func rename(_ id: String, title: String, at: Date) async -> Bool {
        guard let body = CrewInviteRules.renameBody(title: title, at: at) else { return false }
        return await planCall(CrewInviteRules.planPath(id, "rename"), body: body, hostKey: nil) != nil
    }

    func cancel(_ id: String) async -> Bool {
        let ok = await okCall(CrewInviteRules.planPath(id, "cancel"), body: Data("{}".utf8))
        if ok { plans.removeAll { $0.id == id }; if chosenPlanID == id { chosenPlanID = nil } }
        return ok
    }

    /// Starting binds the plan to the live room. Quiet about the screen: a failure leaves a sentence in `problem`.
    @discardableResult
    func start(_ id: String, code: String, hostKey: String) async -> Bool {
        guard let body = CrewInviteRules.startBody(code: code) else { return false }
        let ok = await okCall(CrewInviteRules.planPath(id, "start"), body: body, hostKey: hostKey, headers: CrewInviteRules.liveHeaders)
        if ok { await refresh() }
        return ok
    }

    /// The Start the person chose: bind it once the room has a code. Cleared whatever happens, so a later session never inherits it.
    func bindChosen(code: String, hostKey: String) async {
        guard let id = chosenPlanID else { return }
        chosenPlanID = nil
        await start(id, code: code, hostKey: hostKey)
    }

    // MARK: Inviting

    struct Added: Equatable { var invites: [Invite] = []; var failed: [String] = [] }

    /// One call per address (the contract's route takes one). Whoever fails is named; the rest go.
    func invite(_ emails: [String], role: String, to planID: String) async -> Added {
        var out = Added()
        for email in emails {
            guard let body = CrewInviteRules.inviteBody(email: email, role: role),
                  case .ok(let data) = await service.call(CrewInviteRules.planPath(planID, "invites"), method: "POST", json: body),
                  let invite = CrewInviteRules.decodeInvite(data) else { out.failed.append(email); continue }
            if let l = invite.link { links[invite.id] = l }
            out.invites.append(invite)
        }
        if !out.invites.isEmpty { await refresh() }
        return out
    }

    /// A new link (the old one stops working).
    func resend(planID: String, inviteID: String) async -> Invite? {
        let answer = await service.call(CrewInviteRules.invitePath(planID, inviteID, "resend"), method: "POST", json: Data("{}".utf8))
        // The service allows one resend a minute per invite (429 with its own sentence); that sentence is what the person reads.
        if case .refused(_, let body) = answer { problem = CrewInviteRules.errorText(body) ?? CrewInviteRules.didNotGoThrough; return nil }
        guard case .ok(let data) = answer, let invite = CrewInviteRules.decodeInvite(data) else { problem = CrewInviteRules.didNotGoThrough; return nil }
        problem = nil
        if let l = invite.link { links[invite.id] = l }
        await refresh()
        return invite
    }

    /// Share the recording with someone who did not join: Can edit for an operator invite, Can view for the rest; the service sends the email. Never automatic.
    func shareRecording(planID: String, inviteID: String) async -> Bool {
        let answer = await service.call(CrewInviteRules.invitePath(planID, inviteID, "share-recording"), method: "POST", json: Data("{}".utf8))
        if case .refused(_, let body) = answer { problem = CrewInviteRules.errorText(body) ?? CrewInviteRules.didNotGoThrough; return false }
        guard case .ok = answer else { problem = CrewInviteRules.didNotGoThrough; return false }
        problem = nil
        await refresh()
        return true
    }

    func revoke(planID: String, inviteID: String) async -> Bool {
        let ok = await okCall(CrewInviteRules.invitePath(planID, inviteID, "revoke"), body: Data("{}".utf8))
        if ok { links[inviteID] = nil; await refresh() }
        return ok
    }

    // MARK: Calls

    private func planCall(_ path: String, body: Data, hostKey: String?, headers: [String: String] = [:]) async -> Plan? {
        switch await service.call(path, method: "POST", json: body, hostKey: hostKey, headers: headers) {
        case .ok(let data):
            guard let plan = CrewInviteRules.decodePlan(data) else { problem = CrewInviteRules.didNotGoThrough; return nil }
            problem = nil
            await refresh()
            return self.plan(plan.id) ?? plan
        case .signedOut: clear(); return nil
        case .unreachable: problem = CrewInviteRules.couldNotReach; return nil
        case .refused: problem = CrewInviteRules.didNotGoThrough; return nil
        }
    }

    private func okCall(_ path: String, body: Data, hostKey: String? = nil, headers: [String: String] = [:]) async -> Bool {
        switch await service.call(path, method: "POST", json: body, hostKey: hostKey, headers: headers) {
        case .ok: problem = nil; return true
        case .signedOut: clear(); return false
        case .unreachable: problem = CrewInviteRules.couldNotReach; return false
        case .refused: problem = CrewInviteRules.didNotGoThrough; return false
        }
    }
}
