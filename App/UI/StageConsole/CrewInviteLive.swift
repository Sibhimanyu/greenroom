//
//  CrewInviteLive.swift
//  Greenroom
//
//  The live side of crew invites: the Co-hosts card's Invite row (`CrewInviteSection`), its sheet, the "Plan a session" sheet,
//  and the Start offer, all reading `CrewInviteClient.shared`. The decisions are `CrewInviteRules`; the drawing is
//  `CrewInviteViews.swift`. Contract: docs/specs/one-session.md.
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

    /// The session this Mac is running: its account row (an unscheduled session's invites are on it too; nothing is scheduled by them).
    private var live: CrewPlan? { questions.libraryRowID.flatMap { client.plan($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CrewInviteButtonRow(signedIn: account.isSignedIn, invite: { sheet = true }, signIn: { account.signIn() }, presenter: presenters)
            if let live { CrewInviteeLines(invites: live.invites, presenters: presenters) }
        }
        .task(id: "\(account.isSignedIn)|\(questions.libraryRowID ?? "")") {
            guard account.isSignedIn else { return }
            if let id = questions.libraryRowID { await client.watch(id) }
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

    private var rowID: String? { questions.libraryRowID }
    private var live: CrewPlan? { rowID.flatMap { client.plan($0) } }

    var body: some View {
        CrewInviteSheet(subtitle: live?.title, signedIn: account.isSignedIn, invites: live?.invites ?? [], links: client.links,
                        problem: client.problem, notice: notice, busy: busy, copiedID: copiedID, forPresenter: forPresenter,
                        send: { emails, role in Task { await send(emails, role) } },
                        copy: { i in copy(i) },
                        resend: { i in Task { await resend(i) } },
                        revoke: { i in Task { if let id = rowID { _ = await client.revoke(sessionID: id, inviteID: i.id) } } },
                        signIn: { account.signIn() }, done: done)
            .task(id: rowID) { if let id = rowID { await client.watch(id) } }
    }

    private func send(_ emails: [String], _ role: String) async {
        busy = true; defer { busy = false }
        // A session with no row yet (the start save never got through) gets it now.
        guard let id = await questions.ensureLibraryRow() else { client.noteProblem(CrewInviteRules.didNotGoThrough); return }
        await client.watch(id)
        let added = await client.invite(emails, role: forPresenter ? CrewInviteRules.rolePresenter : role, to: id)
        notice = CrewInviteRules.sendResult(added.invites, failed: added.failed.count) ?? CrewInviteRules.sentSummary(sent: added.invites.filter { $0.mail == "sent" }.count,
                                             handOver: added.invites.filter(CrewInviteRules.needsHandOver).count, failed: added.failed.count,
                                             from: CrewInviteRules.sentFromLine(added.invites))
    }

    private func resend(_ i: CrewInvite) async {
        guard let id = rowID, let fresh = await client.resend(sessionID: id, inviteID: i.id) else { return }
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

    /// Home's Start. Stage: signed in with sessions today, the person chooses; otherwise it just starts. Meeting: a scheduled session
    /// tied to the chosen Zoom meeting asks first when it is more than 15 minutes early. The list is the one already read (a refresh
    /// runs behind this press for the next one), so Start never waits on the network.
    func start(isStage: Bool, proceed: @escaping () -> Void) {
        let client = CrewInviteClient.shared
        client.chosenSessionID = nil
        guard client.signedIn else { proceed(); return }
        Task { await client.refresh() }
        guard isStage else { startMeeting(proceed: proceed); return }
        let offered = client.offered
        if offered.isEmpty { proceed(); return }
        self.proceed = proceed
        sheet = .offer(offered)
    }

    /// A start with no offer (the Return key, the global shortcut, the menu bar's New Meeting): only the early-start question can apply.
    func startDirectly(proceed: @escaping () -> Void) {
        CrewInviteClient.shared.chosenSessionID = nil
        startMeeting(proceed: proceed)
    }

    private func startMeeting(proceed: () -> Void) {
        let client = CrewInviteClient.shared
        if client.signedIn, let c = CoordinatorController.shared, c.meetingMode == .join,
           let s = CrewInviteRules.meetingSession(client.plans, zoomID: c.meetingNumberDigits, now: Date(), me: client.me),
           !confirmEarly(s.plannedAt) { return }
        proceed()
    }

    /// True to go on. Read at the press, from the planned time.
    private func confirmEarly(_ plannedAt: Date) -> Bool {
        guard let question = CrewInviteRules.earlyStartQuestion(plannedAt: plannedAt, now: Date()) else { return true }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = question
        alert.addButton(withTitle: CrewInviteRules.earlyStartTitle)
        alert.addButton(withTitle: CrewInviteRules.cancelTitle)
        return alert.runRoomsModal() == .alertFirstButtonReturn
    }

    func chose(_ plan: CrewPlan?) {
        sheet = nil
        let go = proceed; proceed = nil
        if let plan, !confirmEarly(plan.plannedAt) { return }
        CrewInviteClient.shared.chosenSessionID = plan?.id
        go?()
    }

    func cancelOffer() { sheet = nil; proceed = nil }

    /// A Start the person pressed on a session itself (Home's card, the menu bar, the notification): its mode, the session named, started.
    /// Like Home's own Start, it goes to Home to be fixed when Start is refused.
    func startPlan(_ id: String, coordinator: CoordinatorController) {
        // Before the mode is changed: entering Stage here would start its services behind the rooms window.
        if coordinator.sendStartToRooms() { return }
        guard let plan = CrewInviteClient.shared.plan(id), CrewUpcomingRules.canStart(plan, me: CrewInviteClient.shared.me) else { return }
        guard !coordinator.stageSessionUp, confirmEarly(plan.plannedAt) else { return }
        if plan.mode == CrewInviteRules.modeMeeting {
            if plan.zoomMeetingId.isEmpty { coordinator.meetingMode = .create }
            else { coordinator.meetingMode = .join; coordinator.meetingNumber = plan.zoomMeetingId }
        } else {
            coordinator.meetingMode = .stage
        }
        coordinator.mainPage = .home
        guard !coordinator.startActionDisabled else { return }
        CrewInviteClient.shared.chosenSessionID = id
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
    /// The main window's planning sheets: "Schedule a Stage session" and the Start offer.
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
                         upcoming: CrewInviteRules.ownPlans(client.plans).filter { $0.state == CrewInviteRules.stateScheduled }.sorted { $0.plannedAt < $1.plannedAt },
                         save: { title, date, host, emails, role in Task { await save(title, date, host, emails, role) } },
                         invite: { emails, role in Task { await invite(emails, role) } },
                         copy: { i in if let l = client.link(for: i) { crewCopyToPasteboard(l); copiedID = i.id } },
                         resend: { i in Task { if let p = savedID, let f = await client.resend(sessionID: p, inviteID: i.id), let l = client.link(for: f) { crewCopyToPasteboard(l); copiedID = i.id } } },
                         revoke: { i in Task { if let p = savedID { _ = await client.revoke(sessionID: p, inviteID: i.id) } } },
                         rename: { title, date in Task { if let p = savedID { _ = await client.rename(p, title: title, at: date, baseRev: LibraryClient.shared.unstarted.first { $0.id == p }?.rev) } } },
                         cancelPlan: { p in Task { _ = await client.cancel(p.id) } },
                         signIn: { account.signIn() }, done: done)
            .sharingRecording { i in Task { if let p = savedID { _ = await client.shareRecording(sessionID: p, inviteID: i.id) } } }
            .task(id: savedID) { if let id = savedID { await client.watch(id) } else { await client.refresh() } }
    }

    private func save(_ title: String, _ date: Date, _ host: String?, _ emails: [String], _ role: String) async {
        busy = true; defer { busy = false }
        guard let plan = await client.schedule(title: title, at: date, host: host) else { return }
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

/// One watcher for the app's life: reads the plan list at launch (the change feed keeps it true after that), and each 30 seconds
/// tells the person about a plan that starts in 10 minutes or less (once each, with a Start button). Plans made on the web show the same way.
@MainActor
final class CrewPlanWatch {
    static let shared = CrewPlanWatch()
    private var timer: Timer?
    private var told: Set<String> = []

    func start() {
        guard timer == nil else { return }
        Task { await read() }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in CrewPlanWatch.shared.tick() }
        }
    }

    private func tick() {
        let client = CrewInviteClient.shared
        guard client.signedIn else { return }
        for plan in CrewUpcomingRules.dueForNotice(client.plans, now: Date(), told: told, me: client.me) {
            told.insert(plan.id)
            PlanNotice.post(plan)
        }
    }

    func read() async {
        guard CrewInviteClient.shared.signedIn else { return }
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
    /// The sessions Home lists now (own and invited-to, live first, long-overdue ones left out).
    func homeUpcoming(now: Date = Date()) -> [CrewPlan] { signedIn ? CrewUpcomingRules.upcoming(shownPlans, now: now) : [] }
    /// The same, with the missed and cancelled ones the account's list holds (the service's words, never worked out here).
    func sessionsUpcoming(now: Date = Date()) -> [CrewPlan] {
        guard signedIn else { return [] }
        return CrewUpcomingRules.upcoming(shownPlans + CrewUpcomingRules.pastDue(LibraryClient.shared.unstarted, known: shownPlans), now: now, includeMissed: true)
    }
    /// Without the live session this Mac is hosting right now.
    private var shownPlans: [CrewPlan] {
        let q = QuestionsService.shared
        return CrewUpcomingRules.shown(plans, hostingCode: q.sessionStarted ? q.code : nil)   // the service decides lifecycle (one-truth D3); only the room this Mac hosts is left out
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

/// "Open crew page" for a plan the account is invited to and that is live: the web app's Sessions page, signed in as the same account, where the live session is listed (not the crew page itself: the Mac cannot hand the crew page its token).
private func openCrewPage(_ plan: CrewPlan) {
    if let url = URL(string: QuestionsRules.serviceOrigin + "/app/sessions/#upcoming") { NSWorkspace.shared.open(url) }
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
    @ObservedObject private var library = LibraryClient.shared   // the missed and cancelled sessions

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

/// Re-reads the sessions when the view that shows them appears. After that the change feed (`AccountChangeFeed`, topic `plans`) does
/// it: a plan the service ended, or one made on the web, reaches the card without a timer.
private struct KeepsUpcomingFresh: ViewModifier {
    func body(content: Content) -> some View {
        content
            .task { await CrewInviteClient.shared.refresh() }
    }
}

extension View {
    func keepsUpcomingFresh() -> some View { modifier(KeepsUpcomingFresh()) }
}
