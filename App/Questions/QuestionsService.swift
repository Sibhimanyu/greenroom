//
//  QuestionsService.swift
//  Greenroom
//
//  Audience questions in Stage mode (docs/specs/stage-mode.md S9, S14.7; stage-webrtc.md S12). The code and its host key
//  are this Mac's room, kept in the Keychain (`SecretStore`) across Stage visits. Entering Stage only makes sure the room
//  exists and its key works (`GET /session/:code/questions`, which answers even while the room is closed; a room the
//  service forgot, 403/404, is replaced with a new one), WITHOUT opening it: the code is shown and the presenter can
//  join, but the audience page waits. Start Session opens the room (`openSession()`: `POST /session/:code/open`, which
//  also empties the list for the visit) and starts the list; End session (`closeSession()`), leaving Stage and quitting
//  close it (`POST .../close`, which on the server also ends the presenter's stage room, so nothing calls it while a
//  session is only being set up). "Start fresh" opens it again, "New code" makes a new room and closes the old one.
//  The live list comes over Server-Sent Events (the stream only says "changed", so each signal re-reads the list); if
//  the stream fails the list is polled every 4 s, with growing waits while the service is unreachable. Nothing here
//  blocks the main thread: every call is async and the published values are updated on the main actor. What the room
//  sees (the shown question, the join card) is derived from the list and handed to `PresentationFeed.setCards`.
//  The decisions are in `QuestionsRules`.
//
//  The question log (stage-questions Q2): the list is replaced in ONE place (`setQuestions`), which compares the old and the
//  new list (`QuestionLogRules.events`) and hands what happened to the recorder through `logEvents`; nothing else keeps a
//  second count. A button press is logged at once, because the card is on the recording at once; if the service then refuses,
//  the list is read again, rolls the status back, and that roll-back is logged too. So the log says what the picture showed.
//
import Foundation

@MainActor
final class QuestionsService: ObservableObject {
    static let shared = QuestionsService()

    /// The AUDIENCE code: questions only (the room screen, the join card, the audience page).
    @Published private(set) var code: String?
    /// The TEAM code: presenters and co-hosts only. Never drawn on the room screen, the join card or the recording (S9.14).
    @Published private(set) var teamCode: String?
    @Published private(set) var questions: [AudienceQuestion] = []
    /// What this Mac has seen change: when each answered question was answered, and since when the one on screen has been up
    /// (Q4.4, Q4.6). Updated in `setQuestions` with the list.
    @Published private(set) var moments = QuestionMoments()
    /// One short line for the panel when the service cannot be reached or the session ended; nil when all is well.
    @Published private(set) var problem: String?
    @Published private(set) var isOpen = true
    /// "Everyone sees all questions" (S9.11): the service's value, off until someone turns it on.
    @Published private(set) var everyoneSees = false
    /// The session has started and its room is open: the list exists. False from entering Stage until Start Session,
    /// and again after End session (S14.7).
    @Published private(set) var sessionStarted = false
    /// A room's session that the service takes questions for before anything records (day 16). False with an older
    /// service, and in every other session.
    @Published private(set) var takesAnytime = false
    /// What the service last answered to a room, kept for the next one: nil until it has been asked.
    private(set) var serviceTakesAnytime: Bool?
    /// A room's Questions switch, and what the service was last told of it.
    private(set) var isAsking = true
    private var toldAsking: Bool?
    private var tellingAsking = false
    @Published var showJoinCard = false { didSet { if oldValue != showJoinCard { publishCards() } } }
    /// Whether "Show join card" would show anything now in that room; the helpers\u{2019} page is told.
    var roomJoinCardCanShow = false { willSet { if newValue != roomJoinCardCanShow { objectWillChange.send() } } }

    private var hostKey: String?
    /// A room's codes are the ones it had before the Mac died (RoomLeftovers): the people in it are kept.
    private(set) var carriedOn = false
    /// Who owns the session's pair of codes (S9.15): made on first need, kept from Home into the session, dropped at its end.
    private var ledger = SessionCodeLedger()
    private var title = QuestionsRules.defaultTitle
    private var running = false
    /// When Start Session opened the room (the visit's start), for the account's library record.
    private var openedAt: Date?
    /// The account's row of the running session (its id), once made: the live console invites on it.
    @Published private(set) var libraryRowID: String?
    /// The scheduled session this room's session is (one-session S14); nil for an unscheduled one.
    private var scheduledID: String?
    /// The clips and question spans of the take, read from the session folder just before End session and sent with the library save (RecordingFactsRules).
    var recordingFacts: [String: Any]?
    /// False for a room of Greenroom Rooms: its session folder is its one library row, so the questions visit
    /// saves none of its own.
    var savesVisit = true
    /// The code a room's row was asked for, for someone invited to help: from then on that row is finished too.
    private var rowAskedFor: String?
    /// The row is finished at the end of this session (RoomHelperRules.finishesRow). A room's only, when one was made.
    private var finishesRow: Bool {
        RoomHelperRules.finishesRow(savesVisit: savesVisit, rowMade: libraryRowID != nil, rowAsked: rowAskedFor != nil)
    }
    /// Open long enough to have its account row made.
    var isReadyForRow: Bool { code != nil && hostKey != nil && openedAt != nil }
    /// Start Session was pressed: the room is (to be) open. Survives a "New code", which opens the new room.
    private(set) var wanted = false
    /// The loop is still making sure of the room, so nothing is open yet.
    private var preparing = false
    private var generation = 0
    private var loop: Task<Void, Never>?
    private var pendingChanges = 0
    /// Settings presses in flight: the list read does not overwrite the toggle while one is.
    private var pendingSettings = 0
    /// Status changes run one after another in press order (the last link of the chain).
    private var changeChain: Task<Void, Never>?
    /// A pause still telling the service (`pauseSession`): an opening waits for it, so it cannot close what was just opened.
    private var pausing: Task<Void, Never>?
    /// The question this Mac pressed Show on last; wins if the service reports several shown.
    private var pressedShownID: String?
    /// Two people at once: who put the question and the join card on screen (the service's `slot` nudge), and the calm note shown
    /// when someone else got there first. A second Show on the same question while the note is up puts it on anyway.
    @Published private(set) var slotInfo: CoHostConcurrency.SlotInfo?
    @Published private(set) var slotNote: String?
    private var clashQuestionID: String?
    private var slotNoteTask: Task<Void, Never>?
    private var qrCache: (code: String, png: Data?)?
    /// Who typed each question the host or a co-host added (question id to author), for this session's list only.
    private var authors: [String: String] = [:]
    private var crewAuthors: [String: String] = [:]
    /// Questions whose words changed while this Mac was watching (the "Edited" mark; the service keeps no flag).
    private var editedIDs: Set<String> = []
    private let hostDeviceId = QuestionsRules.hostDeviceId(UUID().uuidString, room: RoomsSurface.isOn)

    /// The recorder's door for the question log: takes a batch of events, true when a take kept them (false: no take is
    /// recording, so nothing is logged, Q2.4). Set once by the coordinator.
    var logEvents: (([QuestionLogEvent]) -> Bool)?
    /// Seconds into the take now (the log's own clock), nil when nothing records. Set once by the coordinator.
    var takeClock: (() -> Double?)?
    /// The questions this take's log has introduced, so an event about one it has not seen gets its `asked` first.
    private(set) var loggedIDs: Set<String> = []
    /// A room's questions that were waiting when this take began: not in its log unless put on screen or answered in it.
    private var unstored: Set<String> = []
    /// Who is pressing: the host, or a co-host while their command runs (`acting(as:)`).
    private var actor = QuestionsRules.hostAuthor

    /// Rides through a Wi-Fi change (stage-mode S18): cuts the waiting stream and the backoff when the network returns.
    private lazy var kick = NetworkKick(onLost: { [weak self] in self?.networkLost() }, onBack: { [weak self] in self?.networkBack() })
    private static let unreachableLine = "Can\u{2019}t reach the questions service. Trying again."

    private let base: URL
    private let session: URLSession
    private let streamSession: URLSession

    init(base: URL = QuestionsRules.apiBase) {
        self.base = base
        let normal = URLSessionConfiguration.ephemeral
        normal.timeoutIntervalForRequest = 15
        normal.waitsForConnectivity = false
        session = URLSession(configuration: normal)
        let live = URLSessionConfiguration.ephemeral
        live.timeoutIntervalForRequest = QuestionsRules.streamIdleTimeout   // the service beats every 20 s; a hung stream is cut after a minute
        live.timeoutIntervalForResource = 24 * 3600
        streamSession = URLSession(configuration: live)
    }

    /// The audience code and the host key of the running session, for the presenter's signalling (S11: the same key
    /// proves the Mac owns the session). Nil until a session exists.
    var credentials: (code: String, hostKey: String, teamCode: String)? {
        guard let code, let hostKey, let teamCode else { return nil }
        return (code, hostKey, teamCode)
    }

    var joinLink: String? { code.map { QuestionsRules.joinLink(code: $0, base: base) } }
    var joinAddress: String? { code.map { QuestionsRules.joinAddress(code: $0, base: base) } }
    var shown: AudienceQuestion? { QuestionsRules.shown(in: questions, preferring: pressedShownID) }

    // MARK: The question log

    /// A take begins (Q2.3): what is open now, written as already there, and `shown` for the one on screen. Called as the
    /// take is prepared; the recorder writes it at second 0.
    /// `room`: a room stores nothing asked while nothing recorded, so what waits is left out; the one on screen is in the
    /// picture, so it is in.
    func beginTakeLog(room: Bool = false) -> [QuestionLogEvent] {
        let taken = RoomQuestionStorage.begin(questions, onScreen: shown?.id, room: room)
        unstored = taken.unstored
        let seed = RoomTeamQuestionRules.unsigned(QuestionLogRules.seed(taken.seeded), room: room)
        loggedIDs = Set(seed.map(\.id))
        return seed
    }

    /// Runs `body` with a co-host's name as the one who pressed (their command goes through the same buttons as the host's).
    func acting<T>(as name: String, _ body: () -> T) -> T {
        let before = actor
        actor = name
        defer { actor = before }
        return body()
    }

    private func emit(_ events: [QuestionLogEvent], lookup: [AudienceQuestion]) {
        let kept = RoomQuestionStorage.keeping(events, unstored: unstored)
        guard !kept.events.isEmpty, let logEvents else { return }
        let full = QuestionLogRules.completing(kept.events, known: loggedIDs, lookup: lookup)
        if logEvents(RoomTeamQuestionRules.unsigned(full.events, room: RoomsSurface.isOn)) { loggedIDs = full.known; unstored = kept.unstored }
    }

    /// THE one place the list is replaced: what changed is logged, then the list is swapped. `by` is nil when the change
    /// came back from the service (a co-host's, or a roll-back) and is not known.
    private func setQuestions(_ new: [AudienceQuestion], by: String?) {
        emit(QuestionLogRules.events(from: questions, to: new, by: by), lookup: questions + new)
        let changed = QuestionsRules.editedIDs(from: questions, to: new)
        if !changed.isEmpty { editedIDs.formUnion(changed) }
        let new = QuestionsRules.markingEdited(new, editedIDs)
        var seen = moments
        seen.observe(from: questions, to: new, take: takeClock?(), now: Date())
        if seen != moments { moments = seen }
        questions = new
    }

    // MARK: Lifecycle

    /// Stage mode entered: makes sure this Mac's room exists and works, without opening it (a second call while one
    /// runs does nothing).
    func start(title name: String? = nil) {
        guard !running else { return }
        running = true
        kick.attach()
        title = QuestionsRules.sessionTitle(name)
        begin(forceNew: false, replacing: nil)
    }

    /// Stage mode left: closes the room at the service (the room itself is kept) and empties the room's cards.
    func stop() {
        guard running else { return }
        running = false
        wanted = false
        kick.detach()
        let closing = (code, hostKey)
        // A room's row for someone invited: kept with its record, saved first and then closed, by the queue of closes.
        if !savesVisit && finishesRow && openedAt != nil && keptClose(closing) != nil {
            reset()
            Task { await PendingCloses.queue.kick() }
            return
        }
        reset()
        if let code = closing.0, let key = closing.1 {
            PendingCloses.queue.add(PendingCloseRules.Item(code: code, hostKey: key, at: Date()))
            forgetLeftover(code)
            Task { [base, session] in
                let status = await Self.close(code: code, key: key, base: base, session: session, timeout: 15)
                PendingCloses.queue.report(code: code, closeStatus: status, saved: false)
            }
        }
    }

    /// App quit: closes the room now and waits for the answer, but never longer than `timeout` seconds.
    func closeForQuit(timeout: TimeInterval = 1.5) async {
        guard running else { return }
        running = false
        wanted = false
        kick.detach()
        let closing = (code, hostKey)
        // A normal quit counts as End session (live-truth.md LT25): the account's row gets its end too, or it would stay Live until the service gives up.
        var saved = false
        let pending = keptClose(closing)
        if finishesRow, let code = closing.0, let key = closing.1, let started = openedAt, AccountStore.shared.isSignedIn {
            let crew = CoHostService.shared.panel.people.map { AccountRules.CrewName(name: $0.name, role: $0.role) }
            await LibraryClient.shared.saveEnded(code: code, hostKey: key, title: title, started: started, ended: pending?.save?.ended ?? Date(), crew: crew, recording: recordingFacts, session: scheduledID, retryDelay: 200_000_000)
            saved = LibraryClient.shared.saveProblem == nil
        }
        recordingFacts = nil
        openedAt = nil
        scheduledID = nil
        reset()
        guard let code = closing.0, let key = closing.1 else { return }
        let status = await Self.close(code: code, key: key, base: base, session: session, timeout: timeout)
        PendingCloses.queue.report(code: code, closeStatus: status, saved: saved)
    }

    /// Start Session (S14.7): opens the room, a fresh empty list, and starts reading it. If the room is still being made
    /// sure of, it opens as soon as it is ready.
    func openSession() {
        guard running, !wanted else { return }
        wanted = true
        if !preparing { begin(forceNew: false, replacing: nil) }
    }

    /// Try again, pressed: opens the session if it isn't, and a waiting retry goes at once. The codes stay.
    func retryNow() {
        guard running else { return }
        openSession()
        kick.now()
    }

    /// End session (S9.15): the session is over for good. The service forgets BOTH codes (`end`), the list and the join card's
    /// question go, and the pair is dropped here; a fresh pair is made for whatever comes next (Home's presenter panel, the next
    /// session). Returns once the service has answered (or timed out).
    /// `reason`: said to the service with the close (`RoomWebOff.closeReason`); nil is an end.
    func closeSession(reason: String? = nil) async {
        guard wanted else { return }
        wanted = false
        guard !preparing else { return }   // nothing was opened yet, so nothing to close
        let closing = (code, hostKey)
        let mine = generation
        // A signed-in Mac keeps the ended session in its account (accounts.md A4), before the room closes: the service still knows the crew.
        // Both are kept until the service has them (live safety LS7).
        var saved = false
        let pending = keptClose(closing, reason: reason)
        if finishesRow, let code = closing.0, let key = closing.1, let started = openedAt, AccountStore.shared.isSignedIn {
            let crew = CoHostService.shared.panel.people.map { AccountRules.CrewName(name: $0.name, role: $0.role) }
            await LibraryClient.shared.saveEnded(code: code, hostKey: key, title: title, started: started, ended: pending?.save?.ended ?? Date(), crew: crew, recording: recordingFacts, session: scheduledID)
            saved = LibraryClient.shared.saveProblem == nil
        }
        // Stopped while that was waiting (a room that gave up on a dead network): a newer session is left alone.
        guard mine == generation else { return }
        recordingFacts = nil
        openedAt = nil
        scheduledID = nil
        let wasLive = sessionStarted
        reset()
        if let code = closing.0, let key = closing.1 {
            let status = await Self.close(code: code, key: key, base: base, session: session, timeout: 15, reason: reason)
            PendingCloses.queue.report(code: code, closeStatus: status, saved: saved)
        }
        if wasLive { Task { await CrewInviteClient.shared.refresh() } }   // the service has ended the plan by now
        if running { begin(forceNew: false, replacing: nil) }
    }

    /// Asking stops and the codes are kept, so the next `openSession` has the same link (a room with guests, at
    /// Stop: plans/rooms/briefs/step9-design.md). Only for a session with no presenter and no crew, which a close
    /// puts out. The next opening starts with an empty list.
    func pauseSession() async {
        guard wanted else { return }
        wanted = false
        guard !preparing, let code, let key = hostKey else { return }   // nothing was opened yet
        generation += 1
        loop?.cancel(); loop = nil
        emit(QuestionLogRules.sessionEnded(questions), lookup: questions)
        takesAnytime = false; toldAsking = nil
        questions = []; problem = nil; sessionStarted = false; pendingChanges = 0; pendingSettings = 0; openedAt = nil
        pressedShownID = nil; changeChain = nil; authors = [:]; crewAuthors = [:]; editedIDs = []
        publishCards()
        let (base, session, mine) = (self.base, self.session, generation)
        let call = Task { [weak self] in
            let status = await Self.close(code: code, key: key, base: base, session: session, timeout: 15, end: false)
            guard let self, self.generation == mine, !(200..<300).contains(status ?? 0) else { return }
            self.problem = "That didn\u{2019}t go through. Check the connection."
        }
        pausing = call
        await call.value
    }

    /// Greenroom Rooms: the account\u{2019}s row was ended or deleted from the web while the room stays open. This visit is
    /// let go without being saved (a save would find that row, or bring back a deleted one), and a new one opens with a
    /// new start time.
    func startOverVisit() {
        guard running, wanted, !preparing, !savesVisit else { return }
        let closing = (code, hostKey)
        recordingFacts = nil
        scheduledID = nil
        wanted = false
        reset()
        if let code = closing.0, let key = closing.1 {
            PendingCloses.queue.add(PendingCloseRules.Item(code: code, hostKey: key, at: Date()))
            forgetLeftover(code)
            Task { [base, session] in
                let status = await Self.close(code: code, key: key, base: base, session: session, timeout: 15)
                PendingCloses.queue.report(code: code, closeStatus: status, saved: false)
            }
        }
        openSession()
    }

    /// Keeps the close (and, signed in, the account's record) before either is tried.
    private func keptClose(_ closing: (String?, String?), reason: String? = nil) -> PendingCloseRules.Item? {
        guard let code = closing.0, let key = closing.1 else { return nil }
        var item = PendingCloseRules.Item(code: code, hostKey: key, at: Date())
        item.reason = reason
        if finishesRow, let started = openedAt, AccountStore.shared.isSignedIn {
            item.save = PendingCloseRules.Save(title: title, started: started, ended: item.at,
                                               crew: CoHostService.shared.panel.people.map { [$0.name, $0.role] },
                                               recording: PendingCloseRules.recordingText(recordingFacts), session: scheduledID,
                                               account: AccountStore.shared.profile?.email ?? "")
        }
        PendingCloses.queue.add(item)
        forgetLeftover(code)   // the close is kept from here
        return item
    }

    /// A room's codes closed the usual way are no crash's leftover.
    private func forgetLeftover(_ code: String) {
        if !savesVisit { RoomLeftovers.shared.ended(code: code) }
    }

    /// "New code" (S9.14): the TEAM code is replaced, in the same session. The old code stops working for new joins; the
    /// presenter and the co-hosts already let in stay (the service keys their rooms by the session, not by the code).
    /// The audience code, the list and everything else are untouched.
    func newCode() {
        guard running, !preparing, let code, let key = hostKey, let url = QuestionsRules.teamCodeURL(code, base: base) else { return }
        let mine = generation
        Task { [weak self] in
            guard let self else { return }
            guard let (data, status) = try? await self.send(url, method: "POST", key: key, json: [:]),
                  (200..<300).contains(status), let fresh = QuestionsRules.decodeTeamCode(data) else {
                if mine == self.generation { self.problem = QuestionsRules.addFailed }
                return
            }
            guard mine == self.generation else { return }
            if !self.savesVisit { RoomLeftovers.shared.made(code: code, hostKey: key, teamCode: fresh) }
            self.teamCode = fresh
        }
    }

    /// "Start fresh": the same code, an empty list (a second `open` begins a new visit).
    func startFresh() {
        guard running, sessionStarted, let code, let key = hostKey else { return }
        let mine = generation
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.open(code: code, key: key)
            guard mine == self.generation else { return }
            switch outcome {
            case .opened:
                self.openedAt = Date()
                self.setQuestions([], by: self.actor); self.pressedShownID = nil; self.problem = nil; self.authors = [:]; self.crewAuthors = [:]; self.editedIDs = []
                self.publishCards()
                _ = await self.refresh(code: code, key: key, generation: mine)
            case .newRoom: self.roomLost(generation: mine)
            case .retry: self.problem = QuestionsRules.startFreshFailed
            }
        }
    }

    /// The session is in the account from its start (session-ledger.md L10): a signed-in Mac makes the library row now. End session finishes the same row.
    private func listFromStart(code: String, key: String) {
        // A room's recordings have their own rows; its questions visit makes none.
        guard savesVisit, AccountStore.shared.isSignedIn, let started = openedAt else { return }
        Task { _ = await makeRow(code: code, key: key, started: started) }
    }

    /// The row's id goes into the session folder's session.json (one-truth Phase A), so the grid joins by it.
    private func makeRow(code: String, key: String, started: Date) async -> String? {
        let mine = generation
        guard case .made(let id) = await LibraryClient.shared.makeRoomRow(code: code, hostKey: key, title: title, started: started, session: scheduledID) else { return nil }
        if savesVisit {
            libraryRowID = id
            SessionLibrary.shared.roomRowMade(id: id)
        } else if mine == generation {
            // A room's row is no recording's: no session folder is tied to it.
            libraryRowID = id
        }
        await LibraryClient.shared.refresh()
        return id
    }

    /// The running session's row, made now if it never got through (the console's Invite needs it).
    /// `title`: a room's name, for its row.
    func ensureLibraryRow(title name: String? = nil) async -> String? {
        if let libraryRowID { return libraryRowID }
        guard AccountStore.shared.isSignedIn, let code, let key = hostKey, let started = openedAt else { return nil }
        if !savesVisit {
            title = QuestionsRules.sessionTitle(name)
            rowAskedFor = code
        }
        let id = await makeRow(code: code, key: key, started: started)
        if id == nil && libraryRowID == nil && rowAskedFor == code { rowAskedFor = nil }
        return id
    }

    private func reset() {
        generation += 1
        loop?.cancel(); loop = nil
        ledger.drop()
        carriedOn = false
        emit(QuestionLogRules.sessionEnded(questions), lookup: questions)
        takesAnytime = false; toldAsking = nil; tellingAsking = false
        code = nil; hostKey = nil; teamCode = nil; questions = []; problem = nil; isOpen = true; everyoneSees = false; pendingSettings = 0; sessionStarted = false; preparing = false; pendingChanges = 0; openedAt = nil; libraryRowID = nil; rowAskedFor = nil
        pressedShownID = nil; changeChain = nil; authors = [:]; crewAuthors = [:]; editedIDs = []
        publishCards()
    }

    private func begin(forceNew: Bool, replacing old: (String, String)?) {
        let mine = generation
        preparing = true
        loop = Task { [weak self] in await self?.run(generation: mine, forceNew: forceNew, replacing: old) }
    }

    /// The room the service no longer knows: forget it and start the run again (a new room is made, and opened if the
    /// session had started).
    private func roomLost(generation mine: Int) {
        guard mine == generation, running else { return }
        if !savesVisit, let code { RoomLeftovers.shared.refused(code: code) }   // closed in the background; new codes now
        if sessionStarted, code != nil { Task { await CrewInviteClient.shared.refresh() } }   // the service ended it
        reset()
        begin(forceNew: false, replacing: nil)
    }

    // MARK: The loop

    private func run(generation mine: Int, forceNew: Bool, replacing old: (String, String)?) async {
        var failures = 0
        var forceNew = forceNew
        // 1. the room, made sure of but not opened (retried with growing waits while the service is unreachable)
        while !Task.isCancelled, mine == generation, code == nil {
            if await ensureRoom(generation: mine, forceNew: forceNew, replacing: old) { break }
            if mine != generation { return }   // Stage was left meanwhile: no stale problem line
            forceNew = false   // a room made but not yet checked is stored: the next try checks it
            failures += 1
            problem = NetworkChangeRules.line(own: Self.unreachableLine, offline: kick.isOffline)
            if await kick.nap(QuestionsRules.retryDelay(failures: failures)) { failures = QuestionsRules.failuresAfterNetworkChange(failures, reconnects: true) }
        }
        guard !Task.isCancelled, mine == generation else { return }
        // No suspension between here and `openSession`'s read of `preparing`, so one of the two always sees the other.
        preparing = false
        problem = nil
        guard wanted else { return }
        await pausing?.value
        guard !Task.isCancelled, mine == generation else { return }
        // 2. Start Session: the room opens (the list begins empty)
        failures = 0
        while !Task.isCancelled, mine == generation, !sessionStarted, wanted, let code, let key = hostKey {
            switch await open(code: code, key: key) {
            case .opened:
                guard mine == generation else { return }
                sessionStarted = true; problem = nil; openedAt = Date()
                publishCards()
                tellAsking()
                if let chosen = CrewInviteClient.shared.takeChosen() { scheduledID = chosen }   // the session chosen at Start goes in the room save
                listFromStart(code: code, key: key)
                Task { await CrewInviteClient.shared.refresh() }
            case .newRoom:
                roomLost(generation: mine)
                return
            case .retry:
                if mine != generation { return }
                failures += 1
                problem = NetworkChangeRules.line(own: Self.unreachableLine, offline: kick.isOffline)
                if await kick.nap(QuestionsRules.retryDelay(failures: failures)) { failures = QuestionsRules.failuresAfterNetworkChange(failures, reconnects: true) }
            }
        }
        // 3. the live list
        failures = 0
        while !Task.isCancelled, mine == generation, let code, let key = hostKey {
            // A Wi-Fi switch cuts the read instead of letting it wait out its timeout.
            let read = await kick.interruptible { [self] in await refresh(code: code, key: key, generation: mine) }
            if Task.isCancelled || mine != generation { return }
            if read.kicked { failures = QuestionsRules.failuresAfterNetworkChange(failures, reconnects: true); continue }
            guard let result = read.value else { continue }
            switch result {
            case .ok: failures = 0; problem = nil; tellAsking()
            case .failed: failures += 1; problem = NetworkChangeRules.line(own: Self.unreachableLine, offline: kick.isOffline)
            case .gone:
                roomLost(generation: mine)   // the code stopped working: a new room (opened again if the session started)
                return
            }
            if Task.isCancelled || mine != generation { return }
            var kicked = false
            if failures == 0 { kicked = await kick.interruptible { [self] in await listen(code: code, key: key, generation: mine) }.kicked }   // returns when the stream drops
            if Task.isCancelled || mine != generation { return }
            // The network changed under the stream: read the list and open the stream again at once.
            if kicked { failures = QuestionsRules.failuresAfterNetworkChange(failures, reconnects: true); continue }
            if await kick.nap(QuestionsRules.retryDelay(failures: failures)) { failures = QuestionsRules.failuresAfterNetworkChange(failures, reconnects: true) }
        }
    }

    /// Makes sure this Stage session has its pair of codes (S9.15): the held pair serves (Home asked first, pressing Start keeps
    /// it); otherwise a fresh one is made. Nothing is stored for later: a pair belongs to one session. Nothing is opened.
    /// True once there is a pair.
    private func ensureRoom(generation mine: Int, forceNew: Bool, replacing old: (String, String)?) async -> Bool {
        guard ledger.need() else { return code != nil }
        if !savesVisit, let had = RoomLeftovers.shared.take() {
            // The open call asks the service: one it refuses ends in `roomLost`, and new codes are made.
            ledger.made()
            carriedOn = true   // before the team code, which the presenter's run follows
            code = had.code; hostKey = had.hostKey; teamCode = had.teamCode
            problem = nil
            publishCards()
            return true
        }
        guard let made = await createRoom() else { return false }
        guard mine == generation else {
            // Stage was left (or another code asked for) while the create was in flight: close what was just made.
            let (base, session) = (self.base, self.session)
            Task { await Self.close(code: made.code, key: made.hostKey, base: base, session: session, timeout: 15) }
            return false
        }
        ledger.made()
        if let old, old.0 != made.code {
            let (base, session) = (self.base, self.session)
            // Presenters and co-hosts hear `bye rotated`.
            Task { await Self.close(code: old.0, key: old.1, base: base, session: session, timeout: 15, reason: "rotated") }
        }
        if !savesVisit { RoomLeftovers.shared.made(code: made.code, hostKey: made.hostKey, teamCode: made.teamCode) }
        code = made.code; hostKey = made.hostKey; teamCode = made.teamCode
        problem = nil
        publishCards()
        return true
    }

    private func createRoom() async -> (code: String, hostKey: String, teamCode: String)? {
        guard let url = QuestionsRules.url(base: base, path: ["session"]),
              let (data, status) = try? await send(url, method: "POST", key: nil, json: QuestionsRules.createBody(title: title)),
              (200..<300).contains(status) else { return nil }
        return QuestionsRules.decodeSession(data)
    }

    private func open(code: String, key: String) async -> QuestionsRules.OpenOutcome {
        let (mine, room, asking) = (generation, !savesVisit, isAsking)
        guard let url = QuestionsRules.sessionURL(code, "open", base: base),
              let (data, status) = try? await send(url, method: "POST", key: key, json: QuestionsRules.openBody(room: room, asking: asking)) else { return .retry }
        // Codes from before a crash that are over count as refused.
        let outcome = carriedOn && status == 410 ? .newRoom : QuestionsRules.openOutcome(status: status)
        if outcome == .opened, room, mine == generation {
            takesAnytime = QuestionsRules.takesAnytime(data)
            serviceTakesAnytime = takesAnytime
            toldAsking = asking
        }
        return outcome
    }

    /// A room's Questions, switched on or off. Only a service that takes questions any time needs telling.
    func setAsking(_ on: Bool) {
        guard isAsking != on else { return }
        isAsking = on
        tellAsking()
    }

    /// Opening again keeps the list (a room's questions are one visit). One at a time; one that fails goes again
    /// with the next read of the list.
    private func tellAsking() {
        guard sessionStarted, takesAnytime, !tellingAsking, toldAsking != isAsking, let code, let key = hostKey else { return }
        tellingAsking = true
        let mine = generation
        Task { [weak self] in
            var went = true
            while let self, went, mine == self.generation, self.toldAsking != self.isAsking {
                went = await self.open(code: code, key: key) == .opened
            }
            guard let self, mine == self.generation else { return }
            self.tellingAsking = false
            if !went { self.problem = "That didn\u{2019}t go through. Check the connection." }
        }
    }

    private enum Refresh { case ok, failed, gone }

    private func refresh(code: String, key: String, generation mine: Int) async -> Refresh {
        guard let url = QuestionsRules.sessionURL(code, "questions", base: base) else { return .failed }
        guard let (data, status) = try? await send(url, method: "GET", key: key, json: nil) else { return .failed }
        if QuestionsRules.isFatal(status: status) { return .gone }
        guard (200..<300).contains(status), let listing = QuestionsRules.decodeListing(data) else { return .failed }
        guard mine == generation, pendingChanges == 0 else { return .ok }   // a button press in flight owns the list until it lands
        isOpen = listing.open
        if pendingSettings == 0 { everyoneSees = listing.everyoneSees }
        let crew = QuestionsRules.withCrewAuthors(listing.questions, known: crewAuthors)
        crewAuthors = crew.known
        let merged = QuestionsRules.markingEdited(QuestionsRules.withAuthors(crew.list, authors), editedIDs)
        if merged != questions { setQuestions(merged, by: nil); publishCards() }
        return .ok
    }

    /// The live stream: one connection; every "change" re-reads the list. Returns when it ends or fails.
    private func listen(code: String, key: String, generation mine: Int) async {
        guard let url = QuestionsRules.sessionURL(code, "stream", base: base) else { return }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = QuestionsRules.streamIdleTimeout
        do {
            let (bytes, response) = try await streamSession.greenroomBytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            for try await line in bytes.lines {
                if Task.isCancelled || mine != generation { return }
                if QuestionsRules.eventName(ofLine: line) == "change" {
                    if await refresh(code: code, key: key, generation: mine) != .ok { return }
                }
            }
        } catch {
            // Falls back to polling in `run`.
        }
    }

    // MARK: A change of network (stage-mode S18)

    private func networkLost() {
        guard running, code != nil else { return }
        problem = NetworkChangeRules.noNetworkLine
    }

    private func networkBack() {
        guard running else { return }
        problem = NetworkChangeRules.clearing(problem, own: Self.unreachableLine)
    }

    // MARK: Buttons

    func setSlotInfo(_ info: CoHostConcurrency.SlotInfo) { if slotInfo != info { slotInfo = info } }

    /// "Shown by Meera S · 4:12" for the question on screen / the join card, when a crew member did it.
    var shownByLine: String? { CoHostConcurrency.shownByLine(slotInfo, shownID: shown?.id) }
    var joinCardByLine: String? { CoHostConcurrency.joinCardLine(slotInfo, isOn: showJoinCard) }

    private func setSlotNote(_ text: String?, for id: String?) {
        slotNoteTask?.cancel()
        slotNote = text
        clashQuestionID = text == nil ? nil : id
        guard text != nil else { return }
        slotNoteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(CoHostConcurrency.clashNoteSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.slotNote = nil; self?.clashQuestionID = nil
        }
    }

    func perform(_ action: QuestionAction, on id: String) {
        if action == .show || action == .hide, CoHostService.shared.canCallQuestions, hostKey != nil {
            applyThroughService(action, id: id)
            return
        }
        apply(QuestionsRules.changes(action, id: id, in: questions))
    }

    /// The host's, or a co-host's, own question (S9.10): into the same list as the audience's, through the same endpoint, with
    /// no name (so no card shows one); the author is kept here for the lists. With a `name` it is a guest's question the host
    /// put in for them (a call's chat line): it carries that name, as a phone's question does. Returns the words for a refusal, nil when it
    /// went in. Empty text is ignored (nil). `quiet` (a room's box): the refusal is said under the box, never as the panel's problem.
    @discardableResult
    func addQuestion(_ raw: String, author: String = QuestionsRules.hostAuthor, name: String = "", quiet: Bool = false) async -> String? {
        let text: String
        switch QuestionsRules.cleanQuestion(raw) {
        case .empty: return nil
        case .tooLong: return QuestionsRules.addTooLong
        case .ok(let t): text = t
        }
        guard sessionStarted, let code, let key = hostKey, let url = QuestionsRules.sessionURL(code, "question", base: base) else { return QuestionsRules.addNotOpen }
        let mine = generation
        let asker = QuestionsRules.askerName(name)
        guard let (data, status) = try? await send(url, method: "POST", key: key, json: QuestionsRules.addBody(text: text, deviceId: hostDeviceId, name: asker)) else {
            if !quiet { problem = QuestionsRules.addFailed }
            return QuestionsRules.addFailed
        }
        if let why = QuestionsRules.addOutcome(status: status) { if !quiet { problem = why }; return why }
        guard mine == generation else { return nil }
        if asker.isEmpty, let id = QuestionsRules.decodeCreatedId(data) { authors[id] = author }   // a named one reads by its name
        _ = await refresh(code: code, key: key, generation: mine)
        return nil
    }

    /// "Everyone sees all questions": held by the service (one value for the console, the co-hosts and the audience pages).
    /// Returns the words for a refusal, nil when it took.
    @discardableResult
    func setEveryoneSees(_ on: Bool) async -> String? {
        guard let code, let key = hostKey, let url = QuestionsRules.settingsURL(code, base: base) else { return QuestionsRules.addNotOpen }
        let mine = generation
        let was = everyoneSees
        everyoneSees = on
        pendingSettings += 1
        let result = try? await send(url, method: "POST", key: key, json: QuestionsRules.settingsBody(everyoneSees: on))
        guard mine == generation else { return nil }
        pendingSettings -= 1
        guard let status = result?.1, (200..<300).contains(status) else {
            everyoneSees = was
            problem = QuestionsRules.addFailed
            return QuestionsRules.addFailed
        }
        _ = await refresh(code: code, key: key, generation: mine)
        return nil
    }

    /// A private reply to the person who asked (empty text takes it back). Returns the words for a refusal, nil when it went in.
    @discardableResult
    func reply(to id: String, _ raw: String) async -> String? {
        let text: String
        switch QuestionsRules.cleanReply(raw) {
        case .tooLong: return QuestionsRules.addTooLong
        case .ok(let t): text = t
        }
        guard let code, let key = hostKey, let url = QuestionsRules.replyURL(id, base: base) else { return QuestionsRules.addNotOpen }
        let mine = generation
        guard let (_, status) = try? await send(url, method: "POST", key: key, json: QuestionsRules.replyBody(text)) else {
            problem = QuestionsRules.addFailed
            return QuestionsRules.addFailed
        }
        if !(200..<300).contains(status) { problem = QuestionsRules.addFailed; return QuestionsRules.addFailed }
        guard mine == generation else { return nil }
        _ = await refresh(code: code, key: key, generation: mine)
        return nil
    }

    /// New words for a question, from the host or a co-host (docs/specs/stage-questions.md Q1.9). The list takes them at
    /// once, so the room card, the lists and the log follow; the service confirms in the same press order as the status
    /// buttons, and a refusal puts the old words back. Returns the words for a refusal, nil when it went in (or changed nothing).
    @discardableResult
    func editQuestion(id: String, text raw: String, by author: String? = nil) async -> String? {
        let text: String
        switch QuestionsRules.cleanQuestion(raw) {
        case .empty: return QuestionsRules.editEmpty
        case .tooLong: return QuestionsRules.addTooLong
        case .ok(let t): text = t
        }
        guard hostKey != nil, let old = questions.first(where: { $0.id == id })?.text else { return QuestionsRules.addNotOpen }
        guard old != text else { return nil }
        let mine = generation
        setQuestions(QuestionsRules.editing(id: id, to: text, in: questions), by: author ?? actor)   // at once; the service confirms below
        publishCards()
        pendingChanges += 1
        let previous = changeChain
        let run = Task { [weak self] () -> Bool in
            await previous?.value
            guard let self else { return false }
            guard let key = self.hostKey, mine == self.generation,
                  let url = QuestionsRules.editURL(id, base: self.base),
                  let (_, status) = try? await self.send(url, method: "POST", key: key, json: QuestionsRules.editBody(text)),
                  (200..<300).contains(status) else { return false }
            return true
        }
        changeChain = Task { _ = await run.value }
        let ok = await run.value
        guard mine == generation else { return nil }
        pendingChanges -= 1
        if !ok {
            if questions.first(where: { $0.id == id })?.text == text {
                setQuestions(QuestionsRules.editing(id: id, to: old, in: questions), by: nil)
                publishCards()
            }
            problem = QuestionsRules.editFailed
        }
        if pendingChanges == 0, let code, let key = hostKey { _ = await refresh(code: code, key: key, generation: mine) }
        return ok ? nil : QuestionsRules.editFailed
    }

    /// "Clear": nothing is shown.
    func clear() { apply(QuestionsRules.clearChanges(in: questions)) }

    /// Reopen: an answered question goes back to Open (not on screen).
    func reopen(_ id: String) { apply(QuestionLogRules.reopenChanges(id: id, in: questions)) }

    /// Restore: a deleted question goes back to Open (the Undo of Delete).
    func restore(_ id: String) { apply(QuestionLogRules.restoreChanges(id: id, in: questions)) }

    private func apply(_ changes: [QuestionStatusChange]) {
        guard !changes.isEmpty, hostKey != nil else { return }
        let mine = generation
        setQuestions(QuestionsRules.applying(changes, to: questions), by: actor)   // at once; the service confirms below
        for change in changes {
            if change.status == .shown { pressedShownID = change.id }
            else if change.id == pressedShownID { pressedShownID = nil }
        }
        publishCards()
        pendingChanges += 1
        // One chain, in press order: a press waits for the one before it, and one press (show B = A back to new, then
        // B shown) is a single ordered run inside it.
        let previous = changeChain
        changeChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            var failed = false
            for change in changes {
                guard let key = self.hostKey, mine == self.generation,
                      let url = QuestionsRules.statusURL(change.id, base: self.base),
                      let (_, status) = try? await self.send(url, method: "POST", key: key, json: ["status": change.status.rawValue]),
                      (200..<300).contains(status) else { failed = true; break }
            }
            guard mine == self.generation else { return }
            self.pendingChanges -= 1
            if failed { self.problem = "That didn\u{2019}t go through. Check the connection." }
            if self.pendingChanges == 0, let code = self.code, let key = self.hostKey { _ = await self.refresh(code: code, key: key, generation: mine) }
        }
    }

    /// The host's Show and Hide go through the same door as the crew's (`POST .../question`): the service checks the screen is as the
    /// host last saw it. If someone else got there first the list is put back and a note says who; pressing Show again forces it.
    private func applyThroughService(_ action: QuestionAction, id: String) {
        let changes = QuestionsRules.changes(action, id: id, in: questions)
        guard !changes.isEmpty else { return }
        let mine = generation
        let expect = shown?.id
        let force = action == .show && clashQuestionID == id
        setSlotNote(nil, for: nil)
        setQuestions(QuestionsRules.applying(changes, to: questions), by: actor)
        for change in changes {
            if change.status == .shown { pressedShownID = change.id } else if change.id == pressedShownID { pressedShownID = nil }
        }
        publishCards()
        pendingChanges += 1
        let body = action == .show ? CoHostConcurrency.showBody(id: id, onScreen: expect, force: force) : CoHostConcurrency.hideBody(id: id)
        let previous = changeChain
        changeChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            let result = await CoHostService.shared.questionCall(body)
            guard mine == self.generation else { return }
            self.pendingChanges -= 1
            if let (data, status) = result, let clash = CoHostConcurrency.clash(status: status, body: data) {
                self.pressedShownID = nil
                self.setSlotNote(clash.text, for: id)
            } else if let (_, status) = result, (200..<300).contains(status) {
                // done; the list below confirms it
            } else {
                self.pressedShownID = nil
                self.problem = "That didn\u{2019}t go through. Check the connection."
            }
            if self.pendingChanges == 0, let code = self.code, let key = self.hostKey { _ = await self.refresh(code: code, key: key, generation: mine) }
        }
    }

    // MARK: What the room sees

    private func publishCards() {
        var cards = StageCards()
        if let q = shown, code != nil {
            cards.question = .init(text: q.text, name: q.name, noAskerLine: RoomsSurface.isOn && RoomTeamQuestionRules.noAskerLine(q))
        }
        if showJoinCard, let code, let link = joinLink, let address = joinAddress {
            if qrCache?.code != code { qrCache = (code, QRCodeImage.pngData(link)) }
            cards.join = .init(address: address, code: code, qrPNG: qrCache?.png)
        }
        PresentationFeed.shared.setCards(cards)
    }

    // MARK: Network

    private func send(_ url: URL, method: String, key: String?, json: [String: Any]?) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = method
        if let key { request.setValue(key, forHTTPHeaderField: "X-Host-Key") }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await session.greenroomData(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// The service's answer (nil: not reached).
    @discardableResult
    fileprivate nonisolated static func close(code: String, key: String, base: URL, session: URLSession, timeout: TimeInterval, reason: String? = nil, end: Bool = true) async -> Int? {
        guard let url = QuestionsRules.sessionURL(code, "close", base: base) else { return nil }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // `end`: the session is over, so the service forgets both codes now (S9.15).
        let ending = reason.map { "{\"end\":true,\"reason\":\"\($0)\"}" } ?? "{\"end\":true}"
        request.httpBody = Data((end ? ending : "{}").utf8)
        let response = try? await session.greenroomData(for: request).1
        return (response as? HTTPURLResponse)?.statusCode
    }
}

/// The closes the service has not confirmed (live safety LS7): kept in the Keychain, tried again with backoff, when the network returns
/// and at launch (`resume`). Beside the running session: a new one never waits for it.
@MainActor
enum PendingCloses {
    static let queue = PendingCloseQueue(
        stored: SecretStore.get(PendingCloseRules.storeKey),
        write: { SecretStore.set($0, forKey: PendingCloseRules.storeKey) },
        close: { await QuestionsService.close(code: $0.code, key: $0.hostKey, base: QuestionsRules.apiBase, session: .shared, timeout: 15, reason: $0.reason) },
        save: { item in
            guard let save = item.save, AccountStore.shared.isSignedIn, AccountStore.shared.profile?.email == save.account else { return false }
            let crew = save.crew.compactMap { $0.count == 2 ? AccountRules.CrewName(name: $0[0], role: $0[1]) : nil }
            await LibraryClient.shared.saveEnded(code: item.code, hostKey: item.hostKey, title: save.title, started: save.started, ended: save.ended,
                                                 crew: crew, recording: PendingCloseRules.recordingFacts(save.recording), session: save.session)
            return LibraryClient.shared.saveProblem == nil
        })

    private static let kick = NetworkKick(onBack: { Task { @MainActor in await queue.kick() } })

    static func resume() {
        kick.attach()
        Task { await queue.kick() }
    }
}
