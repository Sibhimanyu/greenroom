//
//  CrewInviteLive.swift
//  Greenroom
//
//  The live side of crew invites: the Co-hosts card's Invite row (`CrewInviteSection`), its sheet, the "Plan a session" sheet,
//  and the Start offer, all reading `CrewInviteClient.shared`. The decisions are `CrewInviteRules`; the drawing is
//  `CrewInviteViews.swift`. Contract: .context/plans/crew-invites.md.
//
import AppKit
import SwiftUI
import UserNotifications

// MARK: - Console: the Co-hosts card

struct CrewInviteSection: View {
    /// True: the Presenter card's "Invite a presenter" (role fixed, presenters listed); false: the Crew card's Invite (operator, moderator).
    var presenters = false
    @ObservedObject private var client = CrewInviteClient.shared
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var questions = QuestionsService.shared
    @State private var sheet = false

    private var livePlan: CrewPlan? { CrewInviteRules.livePlan(client.plans, code: questions.credentials?.code) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CrewInviteButtonRow(signedIn: account.isSignedIn, invite: { sheet = true }, signIn: { account.signIn() }, presenter: presenters)
            if let plan = livePlan { CrewInviteeLines(invites: plan.invites, presenters: presenters) }
        }
        .task(id: account.isSignedIn) {
            guard account.isSignedIn else { return }
            while !Task.isCancelled {
                await client.refresh()
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
        .sheet(isPresented: $sheet) { CrewInviteLiveSheet(forPresenter: presenters) { sheet = false } }
    }
}

struct CrewInviteLiveSheet: View {
    var forPresenter = false
    let done: () -> Void
    @ObservedObject private var client = CrewInviteClient.shared
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var questions = QuestionsService.shared
    @State private var notice: String?
    @State private var busy = false
    @State private var copiedID: String?

    private var livePlan: CrewPlan? { CrewInviteRules.livePlan(client.plans, code: questions.credentials?.code) }

    var body: some View {
        CrewInviteSheet(subtitle: livePlan?.title, signedIn: account.isSignedIn, invites: livePlan?.invites ?? [], links: client.links,
                        problem: client.problem, notice: notice, busy: busy, copiedID: copiedID, forPresenter: forPresenter,
                        send: { emails, role in Task { await send(emails, role) } },
                        copy: { i in copy(i) },
                        resend: { i in Task { await resend(i) } },
                        revoke: { i in Task { if let p = livePlan { _ = await client.revoke(planID: p.id, inviteID: i.id) } } },
                        signIn: { account.signIn() }, done: done)
            .task { await client.refresh() }
    }

    private func send(_ emails: [String], _ role: String) async {
        guard let creds = questions.credentials else { client.noteProblem(CrewInviteRules.didNotGoThrough); return }
        busy = true; defer { busy = false }
        var plan = livePlan
        // A live session with no plan: the plan is made and bound to this room in one call.
        if plan == nil {
            plan = await client.createLivePlan(title: CrewInviteRules.livePlanTitle(sessionName: CoordinatorController.shared?.className), code: creds.code, hostKey: creds.hostKey)
        }
        guard let plan else { return }
        let added = await client.invite(emails, role: forPresenter ? CrewInviteRules.rolePresenter : role, to: plan.id)
        notice = CrewInviteRules.sendResult(added.invites, failed: added.failed.count) ?? CrewInviteRules.sentSummary(sent: added.invites.filter { $0.mail == "sent" }.count,
                                             handOver: added.invites.filter(CrewInviteRules.needsHandOver).count, failed: added.failed.count,
                                             from: CrewInviteRules.sentFromLine(added.invites))
    }

    private func resend(_ i: CrewInvite) async {
        guard let p = livePlan, let fresh = await client.resend(planID: p.id, inviteID: i.id) else { return }
        if CrewInviteRules.needsHandOver(fresh), let l = client.link(for: fresh) { crewCopyToPasteboard(l); copiedID = i.id }
    }

    private func copy(_ i: CrewInvite) {
        guard let l = client.link(for: i) else { return }
        crewCopyToPasteboard(l); copiedID = i.id
    }
}

// MARK: - Planning and the Start offer (main window)

@MainActor
final class CrewPlanningState: ObservableObject {
    static let shared = CrewPlanningState()
    enum Sheet: Identifiable {
        case plan, offer([CrewPlan]), manage(String)
        var id: String { switch self { case .plan: return "plan"; case .offer: return "offer"; case .manage(let id): return "manage-" + id } }
    }
    @Published var sheet: Sheet?
    private var proceed: (() -> Void)?

    /// Home's Start in Stage mode: signed in with plans today, the person chooses; otherwise it just starts. The plan list is the one
    /// already read (a refresh runs behind this press for the next one), so Start never waits on the network.
    func start(isStage: Bool, proceed: @escaping () -> Void) {
        let client = CrewInviteClient.shared
        client.chosenPlanID = nil
        guard isStage, client.signedIn else { proceed(); return }
        Task { await client.refresh() }
        let offered = client.offered
        if offered.isEmpty { proceed(); return }
        self.proceed = proceed
        sheet = .offer(offered)
    }

    func chose(_ plan: CrewPlan?) {
        CrewInviteClient.shared.chosenPlanID = plan?.id
        sheet = nil
        let go = proceed; proceed = nil
        go?()
    }

    func cancelOffer() { sheet = nil; proceed = nil }

    /// A Start the person pressed on a plan itself (Home's card, the menu bar, the notification): Stage mode, the plan bound, the session started.
    /// Like Home's own Start, it goes to Home to be fixed when Start is refused.
    func startPlan(_ id: String, coordinator: CoordinatorController) {
        guard let plan = CrewInviteClient.shared.plan(id), CrewUpcomingRules.canStart(plan, me: CrewInviteClient.shared.me) else { return }
        coordinator.meetingMode = .stage
        coordinator.mainPage = .home
        guard !coordinator.startActionDisabled, !coordinator.stageSessionUp else { return }
        CrewInviteClient.shared.chosenPlanID = id
        coordinator.start()
    }
}

private struct CrewPlanningModifier: ViewModifier {
    @ObservedObject private var state = CrewPlanningState.shared
    @ObservedObject private var account = AccountStore.shared

    func body(content: Content) -> some View {
        content
            .task(id: account.isSignedIn) { if account.isSignedIn { await CrewInviteClient.shared.refresh() } }
            .sheet(item: $state.sheet) { sheet in
                switch sheet {
                case .plan: PlanSessionLiveSheet(initialID: nil) { state.sheet = nil }
                case .manage(let id): PlanSessionLiveSheet(initialID: id) { state.sheet = nil }
                case .offer(let plans): CrewStartOffer(plans: plans, choose: { state.chose($0) }, cancel: { state.cancelOffer() })
                }
            }
    }
}

extension View {
    /// The main window's planning sheets: "Schedule a session" and the Start offer.
    func crewPlanning() -> some View { modifier(CrewPlanningModifier()) }
}

/// The toolbar's "Plan a session" (Stage mode on Home).
struct CrewPlanButton: View {
    var body: some View {
        Button { CrewPlanningState.shared.sheet = .plan } label: { Label(CrewInviteRules.planTitle, systemImage: "calendar.badge.plus") }
            .help(CrewInviteRules.planHelp)
    }
}

struct PlanSessionLiveSheet: View {
    let initialID: String?
    let done: () -> Void
    @ObservedObject private var client = CrewInviteClient.shared
    @ObservedObject private var account = AccountStore.shared
    @State private var savedID: String?
    @State private var notice: String?
    @State private var busy = false
    @State private var copiedID: String?

    init(initialID: String?, done: @escaping () -> Void) {
        self.initialID = initialID; self.done = done
        _savedID = State(initialValue: initialID)
    }

    var body: some View {
        PlanSessionSheet(saved: savedID.flatMap { client.plan($0) }, signedIn: account.isSignedIn, links: client.links, problem: client.problem,
                         notice: notice, busy: busy, copiedID: copiedID,
                         upcoming: client.plans.filter { $0.state == CrewInviteRules.statePlanned }.sorted { $0.plannedAt < $1.plannedAt },
                         save: { title, date, host, emails, role in Task { await save(title, date, host, emails, role) } },
                         invite: { emails, role in Task { await invite(emails, role) } },
                         copy: { i in if let l = client.link(for: i) { crewCopyToPasteboard(l); copiedID = i.id } },
                         resend: { i in Task { if let p = savedID, let f = await client.resend(planID: p, inviteID: i.id), let l = client.link(for: f) { crewCopyToPasteboard(l); copiedID = i.id } } },
                         revoke: { i in Task { if let p = savedID { _ = await client.revoke(planID: p, inviteID: i.id) } } },
                         rename: { title, date in Task { if let p = savedID { _ = await client.rename(p, title: title, at: date) } } },
                         cancelPlan: { p in Task { _ = await client.cancel(p.id) } },
                         signIn: { account.signIn() }, done: done)
            .task { await client.refresh() }
    }

    private func save(_ title: String, _ date: Date, _ host: String?, _ emails: [String], _ role: String) async {
        busy = true; defer { busy = false }
        guard let plan = await client.createPlan(title: title, at: date, host: host) else { return }
        savedID = plan.id
        if !emails.isEmpty { await invite(emails, role) }
    }

    private func invite(_ emails: [String], _ role: String) async {
        guard let id = savedID else { return }
        busy = true; defer { busy = false }
        let added = await client.invite(emails, role: role, to: id)
        notice = CrewInviteRules.sendResult(added.invites, failed: added.failed.count) ?? CrewInviteRules.sentSummary(sent: added.invites.filter { $0.mail == "sent" }.count,
                                             handOver: added.invites.filter(CrewInviteRules.needsHandOver).count, failed: added.failed.count,
                                             from: CrewInviteRules.sentFromLine(added.invites))
    }
}

// MARK: - Keeping the plans fresh, and the 10-minute notice

/// One watcher for the app's life: reads the plan list at launch, every five minutes and when the app comes forward, and each 30 seconds
/// tells the person about a plan that starts in 10 minutes or less (once each, with a Start button). Plans made on the web show the same way.
@MainActor
final class CrewPlanWatch {
    static let shared = CrewPlanWatch()
    private var timer: Timer?
    private var lastRead = Date.distantPast
    private var told: Set<String> = []

    func start() {
        guard timer == nil else { return }
        Task { await read() }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in CrewPlanWatch.shared.tick() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await CrewPlanWatch.shared.read() }
        }
    }

    private func tick() {
        if Date().timeIntervalSince(lastRead) >= 5 * 60 { Task { await read() } }
        let client = CrewInviteClient.shared
        guard client.signedIn else { return }
        for plan in CrewUpcomingRules.dueForNotice(client.plans, now: Date(), told: told, me: client.me) {
            told.insert(plan.id)
            PlanNotice.post(plan)
        }
    }

    func read() async {
        guard CrewInviteClient.shared.signedIn else { return }
        lastRead = Date()
        await CrewInviteClient.shared.refresh()
    }
}

enum PlanNotice {
    static let category = "greenroom.plan.soon"
    static let startAction = "greenroom.plan.start"

    static var categoryDefinition: UNNotificationCategory {
        UNNotificationCategory(identifier: category,
                               actions: [UNNotificationAction(identifier: startAction, title: CrewUpcomingRules.noticeStartTitle, options: [.foreground])],
                               intentIdentifiers: [])
    }

    static func post(_ plan: CrewPlan) {
        let content = UNMutableNotificationContent()
        content.title = CrewUpcomingRules.noticeTitle(plan)
        content.body = CrewUpcomingRules.noticeBody
        content.categoryIdentifier = category
        content.userInfo = ["plan": plan.id]
        let request = UNNotificationRequest(identifier: "greenroom.plan.\(plan.id)", content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined: center.requestAuthorization(options: [.alert]) { granted, _ in if granted { center.add(request) } }
            case .authorized, .provisional: center.add(request)
            default: break
            }
        }
    }

    /// The banner's Start button (a click on the banner itself only brings Greenroom forward).
    @MainActor static func received(plan id: String, action: String) {
        NSApp.activate(ignoringOtherApps: true)
        guard action == startAction, let coordinator = CoordinatorController.shared else { return }
        CrewPlanningState.shared.startPlan(id, coordinator: coordinator)
    }
}

// MARK: - Upcoming on Home and Sessions (live)

extension CrewInviteClient {
    /// The plans Home lists now (own and invited-to, live first, the missed left out).
    func homeUpcoming(now: Date = Date()) -> [CrewPlan] { signedIn ? CrewUpcomingRules.upcoming(shownPlans, now: now) : [] }
    func sessionsUpcoming(now: Date = Date()) -> [CrewPlan] { signedIn ? CrewUpcomingRules.upcoming(shownPlans, now: now, includeMissed: true) : [] }
    /// Without the live plan of the session this Mac is hosting, and without the ones it just ended.
    private var shownPlans: [CrewPlan] {
        let q = QuestionsService.shared
        return CrewUpcomingRules.shown(plans, hostingCode: q.sessionStarted ? q.code : nil, endedCodes: endedCodes)
    }
}

/// How much taller Home's window is with the card: nothing outside Stage mode or with no plans.
enum CrewUpcomingLayout {
    @MainActor static func extraHeight(stage: Bool) -> CGFloat {
        guard stage else { return 0 }
        let h = CrewUpcomingRules.homeHeight(rows: CrewInviteClient.shared.homeUpcoming().count)
        return h == 0 ? 0 : h + 12
    }
}

/// "Open crew page" for a plan the account is invited to and that is live: the web app's Scheduled page, signed in as the same account, where the live session is listed (not the crew page itself: the Mac cannot hand the crew page its token).
private func openCrewPage(_ plan: CrewPlan) {
    if let url = URL(string: QuestionsRules.serviceOrigin + "/app/scheduled/") { NSWorkspace.shared.open(url) }
}

struct UpcomingHomeCard: View {
    let coordinator: CoordinatorController
    @ObservedObject private var client = CrewInviteClient.shared
    @ObservedObject private var account = AccountStore.shared

    @ObservedObject private var questions = QuestionsService.shared   // hosting here changes what the card lists

    var body: some View {
        let plans = account.isSignedIn ? client.homeUpcoming() : []
        Group {
            if !plans.isEmpty {
                UpcomingCard(plans: plans, me: client.me,
                             start: { CrewPlanningState.shared.startPlan($0.id, coordinator: coordinator) },
                             edit: { CrewPlanningState.shared.sheet = .manage($0.id) },
                             invite: { CrewPlanningState.shared.sheet = .manage($0.id) },
                             openCrew: openCrewPage)
            }
        }
        .keepsUpcomingFresh()
    }
}

struct UpcomingSessionsGroup: View {
    let coordinator: CoordinatorController
    @ObservedObject private var client = CrewInviteClient.shared
    @ObservedObject private var account = AccountStore.shared

    @ObservedObject private var questions = QuestionsService.shared

    var body: some View {
        let plans = account.isSignedIn ? client.sessionsUpcoming() : []
        Group {
            if !plans.isEmpty {
                UpcomingGroup(plans: plans, me: client.me,
                              start: { CrewPlanningState.shared.startPlan($0.id, coordinator: coordinator) },
                              edit: { CrewPlanningState.shared.sheet = .manage($0.id) },
                              invite: { CrewPlanningState.shared.sheet = .manage($0.id) },
                              openCrew: openCrewPage)
            }
        }
        .keepsUpcomingFresh()
    }
}

// MARK: - Keeping the list true

/// Re-reads the plans while the view that shows them is on screen: when it appears, every 60 s while the app is in front, when the
/// app comes to the front, and when the network returns. A plan the service ended meanwhile (End session on another Mac, the host
/// silent for 10 minutes) goes from the card without a restart.
private struct KeepsUpcomingFresh: ViewModifier {
    func body(content: Content) -> some View {
        content
            .task {
                while !Task.isCancelled {
                    if NSApp.isActive { await CrewInviteClient.shared.refresh() }
                    try? await Task.sleep(nanoseconds: UInt64(CrewUpcomingRules.refreshEvery * 1_000_000_000))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await CrewInviteClient.shared.refresh() }
            }
            .onReceive(NetworkPathWatch.shared.events) { event in
                if event.change != .none { Task { await CrewInviteClient.shared.refresh() } }
            }
    }
}

extension View {
    func keepsUpcomingFresh() -> some View { modifier(KeepsUpcomingFresh()) }
}
