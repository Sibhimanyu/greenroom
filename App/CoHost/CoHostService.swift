//
//  CoHostService.swift
//  Greenroom
//
//  The Mac's side of the co-host path (docs/specs/stage-cohost.md C1 to C7). A co-host is a helper who runs the Stage console
//  from a browser; this Mac stays the one source of truth. While a Stage session runs the service:
//
//   - opens the co-host room for the session code (`POST /<code>/open`, idempotent; co-hosts join with the same code as the
//     audience and presenters, and each knock needs the host's Allow), lists who is in and who knocks, answers knocks and
//     removals;
//   - publishes ONE snapshot of the console (`CoHostRules.snapshot`, built from the same `StageConsoleModel` values the
//     console draws) whenever something a co-host can see changes, coalesced about 150 ms, with thumbnails uploaded first;
//   - while a co-host watches only: the program picture as a small JPEG about once a second, and sound levels 4 a second;
//   - reads the host's stream (SSE; polling when it is down) and runs every action through `StageConsoleFeed.actions`, the
//     very closures the console's buttons call, acknowledging each one and writing it to the session log.
//
//  Decisions (what an action means, what is too old, the snapshot, the words) are in `CoHostRules`; this file is plumbing.
//  Main actor for state; the network is async. Nothing here runs without a Stage session.
//
import AppKit
import Combine
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CoHostService: ObservableObject {
    static let shared = CoHostService()

    /// What the console's Co-hosts section shows.
    @Published private(set) var panel = CoHostRules.Panel()
    /// Greenroom Rooms: for `RoomFaceLoader` alone (`CoHostRules.decodeAddresses`). Memory only.
    private(set) var faceAddresses: [String: String] = [:]
    /// The section running now ("Now: Asha's talk"); the console and the crew page say it. Sections run only inside a take and reset at its stop.
    @Published private(set) var sectionNow: String?
    /// The recording clock (ms) the running section began at, for "from 12:04".
    @Published private(set) var sectionStartMs: Int?
    /// The section waiting for the recording (sections.md SC26): asked for here or on the crew page, held by the service, opens the next take.
    @Published private(set) var sectionQueued: SectionRules.Queued?
    private var lastAutoSectionAt: TimeInterval?
    private var lastAutoSection: (eid: String, slot: Int?, startMs: Int?, takeNo: Int)?
    private var sectionCount = 0

    private weak var feed: StageConsoleFeed?
    private var bag: Set<AnyCancellable> = []
    private var evaluateTask: Task<Void, Never>?

    // The run
    private var running = false
    private var runCode: String?
    private var runKey: String?
    private var generation = 0
    private var loop: Task<Void, Never>?
    private var roomReady = false
    private var lastSeq = 0
    private var requests: [CoHostRules.Request] = []
    private var people: [CoHostRules.Person] = []
    private var problem: String?
    /// The service\u{2019}s "no" to a press (admit, role, remove); only Greenroom Rooms listens.
    let refused = PassthroughSubject<String, Never>()
    /// "Allow owner remote control" (L11, session-ledger.md): the owner may open this session's console from the web. Remembered on this Mac, on unless switched off.
    private(set) var ownerControl: Bool = CoHostRules.ownerControlAllowed(stored: UserDefaults.standard.object(forKey: CoHostRules.ownerControlKey) as? Bool)
    /// Rooms: what the open room says of its owner\u{2019}s web console ("Control from the web"). Nil elsewhere, where the
    /// saved switch holds.
    private(set) var roomOwnerAllowed: Bool?
    private var allowsOwner: Bool { roomOwnerAllowed ?? ownerControl }
    /// Rooms: the open room\u{2019}s switch read at the press, not at the last beat. Set only with Rooms on.
    var roomWebAllowed: (() -> Bool)?
    /// Rooms: keeps telling the service the switch until it is taken.
    private let ownerTell = OwnerControlTell()
    /// People whose removal is on its way to the service: their late presses are refused.
    private var removing: Set<String> = []
    /// A first snapshot is up, so a web console has something to draw.
    var hasPublished: Bool { lastPublished != nil }
    /// Rides through a Wi-Fi change (stage-mode S18): cuts the waiting stream and the backoff when the network returns.
    private lazy var kick = NetworkKick(onLost: { [weak self] in self?.networkLost() }, onBack: { [weak self] in self?.networkBack() })
    /// Since when the service has been unreachable (uptime seconds), nil while it answers.
    private var failingSince: TimeInterval?
    private var watching = 0
    private var skew = CoHostRules.ClockSkew()
    /// The session name the service has (K10): what it was made with, what the Mac last sent, or what a crew rename brought.
    private var reactionStore = ReactionStore()
    private var reactionsPulling = false
    private var reactionsAgain = false
    private var titleSynced = QuestionsRules.defaultTitle

    // Publishing
    private var rev = 0
    private var lastPublished: CoHostRules.Snapshot?
    private var roomTold = false
    private var clock: CoHostRules.TakeClock?
    private var publishTask: Task<Void, Never>?
    private var dirty = false
    private var forcePending = false
    private struct Thumb { var content: String; var rev: Int }
    private var thumbs: [String: Thumb] = [:]
    private var thumbsRefused: Set<String> = []
    /// The presenter thumbnail last uploaded (by identity: `PresenterThumbnail` makes a new one only when the picture moved).
    private var presenterThumbSent: CGImage?
    private var lastPresenterJPEG: Data?

    /// Thumbnails go up beside the snapshot, never in front of it (K6.3).
    private var thumbTask: Task<Void, Never>?

    // The loop's watchdog (K6.4): the phase it is in, and when it last did or heard anything (system uptime)
    private var phase = CoHostRules.LoopPhase.openingRoom
    private var lastActivity = ProcessInfo.processInfo.systemUptime
    private var housekeeping: Task<Void, Never>?

    // The crew's records (crew-catalyst-sync K2 to K4, K7)
    private let crew = CrewStore()
    /// What the crew has written, as last pulled (a room's Feedback tab).
    var crewNotes: [CrewRules.Note] { crew.isAnother(room: QuestionsService.shared.credentials?.hostKey) ? [] : crew.file.notes }
    /// The rolling recording, as a page numbers it.
    private var roomTakes = CoHostConcurrency.RoomTakes()
    private var crewFolder: URL? {
        crew.folderNow(feed?.coordinator.sessionFolder, inRoom: feed?.coordinator.roomIsOpen == true, rolling: feed?.coordinator.isRecording == true)
    }
    /// The session ledger's files: the mirror of what the service holds and the outbox of what this Mac makes (session-ledger.md L2, L3).
    private let ledger = LedgerStore()
    private var recSeen: LedgerRules.RecState?
    /// Pauses that ended, for the snapshot's `pausedTotalMs` (the page clock stops on pause).
    private var pauseClock = LiveTruthRules.PauseClock()
    /// The recording clock last seen, ms: a `rec.stop` is sent after the recorder has gone, when the clock reads nothing.
    private var lastElapsedMs: Int64?
    private var pingTask: Task<Void, Never>?
    /// The end sequence has begun: the take is over for the ledger, whatever the console still draws while its file closes.
    private var ending = false
    private var outboxFlushing = false
    private var pullChain: Task<Void, Never>?
    private var pullWaiting = false

    // Actions
    private var actionChain: Task<Void, Never>?
    private var handled = CoHostRules.ActionMemory()
    /// Two people at once: the highest service number run per control, and who last changed the recording ("Already stopped by Ravi").
    private var appliedSeq: [String: Int] = [:]
    private var lastRecordChange: CoHostConcurrency.LastChange?

    // While watched
    private var levelsTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    /// A Rooms room: the pictures operators are looking at (nil: the service does not say), whether this Mac draws the
    /// audience screen, and the last of each that was sent.
    private var askedPictures: Set<String>?
    private var audienceDrawnHere = false
    private var sentPictures: [String: AnyObject] = [:]
    private lazy var pictureContext = CIContext(options: [.cacheIntermediates: false])
    private var lastLevels: (Double, Double?)?
    private var lastPhoneLevel: Double?

    private let origin: String
    private let session: URLSession
    private let streamSession: URLSession

    init(origin: String = QuestionsRules.serviceOrigin) {
        self.origin = origin
        let normal = URLSessionConfiguration.ephemeral
        normal.timeoutIntervalForRequest = 15
        session = URLSession(configuration: normal)
        let live = URLSessionConfiguration.ephemeral
        live.timeoutIntervalForRequest = StageSignalRules.streamIdleTimeout   // the service sends a keep-alive every 5 s
        live.timeoutIntervalForResource = 24 * 3600
        streamSession = URLSession(configuration: live)
    }

    // MARK: A Rooms room's web controls (nil anywhere else; `CoordinatorController+RoomWeb` sets them)

    var roomControls: (() -> CoHostRules.WebRoom?)?
    var roomPress: ((CoHostRules.RoomCommand, CoHostRules.RoomSender) -> CoHostRules.RoomOutcome)?
    var roomClose: (() -> Void)?
    /// The questions page’s taps, for the open room.
    var roomTaps: (([String: Int]) -> Void)?
    /// Rooms: a helper's line to a presenter (words, seat, conversation, message id). Answered once the presenter's
    /// page has it, or with why it does not.
    var roomPresenterSay: ((String, String, String, String, @escaping (String?) -> Void) -> Void)?

    /// The room as the web page draws it changed: published now. `changed()` waits to gather a run of console changes, and
    /// this has been gathered already (the store publishes at most ten times a second, and `drain` sends one at a time).
    func roomControlsChanged() { if running, roomReady { schedulePublish() } else { changed() } }

    // MARK: Lifecycle

    /// Stage was entered: follows the console's changes from now on. Safe to call again.
    func attach(feed: StageConsoleFeed) {
        guard self.feed == nil else { return }
        self.feed = feed
        feed.changes.sink { [weak self] in
            // Recording start / stop / pause / resume go out at once, one event per transition, not behind the publish debounce (live-truth B).
            self?.noteRecStateNow()
            self?.changed()
        }.store(in: &bag)
        // A new presenter thumbnail (about every 3 s while the picture moves) goes out with the next snapshot.
        PresenterThumbnail.shared.$image.dropFirst().sink { [weak self] _ in self?.changed() }.store(in: &bag)
        changed()
    }

    /// The Stage services were taken down.
    func detach() {
        stop()
        bag.removeAll()
        feed = nil
        updatePanel()
    }

    private func changed() {
        guard evaluateTask == nil else { return }
        evaluateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(CoHostRules.publishDelay * 1e9))
            guard let self, !Task.isCancelled else { return }
            self.evaluateTask = nil
            self.evaluate()
        }
    }

    /// Whether the service should run, started or stopped to match; then a publish when it runs.
    private func evaluate() {
        guard let feed else { return }
        let questions = QuestionsService.shared
        let creds = questions.credentials
        let should = CoHostRules.runs(sessionUp: feed.coordinator.sessionHostsPeople, questionsStarted: questions.sessionStarted, hasRoom: creds != nil)
        if should, let creds {
            // Another session (a different host key) is a new room. A new team code on the SAME session keeps everyone who is in:
            // the service keeps the room, so the loop is only pointed at the new code.
            if running, QuestionsRules.teamCodeChange(heldKey: runKey, heldCode: runCode, nowKey: creds.hostKey, nowCode: creds.teamCode) != .none { stop() }
            if !running {
                titleSynced = QuestionsRules.sessionTitle(feed.coordinator.className)
                start(code: creds.teamCode, key: creds.hostKey)
            }
            sendTitleIfRenamed(code: creds.teamCode, key: creds.hostKey, name: feed.coordinator.className)
            schedulePublish()
        } else if running {
            stop()
        }
        updatePanel()
    }

    /// The host renamed the session on the Mac: tell the service so the ask page and the crew page follow (K10). The service's
    /// echo (`by.id == "host"`) is ignored, so there is no loop; a failed call is tried again at the next change.
    private func sendTitleIfRenamed(code: String, key: String, name: String) {
        guard let title = CoHostRules.titleToSend(name: name, synced: titleSynced) else { return }
        titleSynced = title
        let mine = generation
        Task { [weak self] in
            guard let self, let body = try? JSONSerialization.data(withJSONObject: ["title": title]) else { return }
            let r = await self.call(code: code, key: key, path: ["title"], json: body)
            guard mine == self.generation else { return }
            if r == nil || !(200..<300).contains(r!.1), self.titleSynced == title { self.titleSynced = "" }   // try again next time
        }
    }

    private func start(code: String, key: String) {
        running = true
        runCode = code; runKey = key
        ledger.enter(LiveTruthRules.Room(code: code, hostKey: key))
        if crew.enter(room: key) { reactionStore = ReactionStore(); roomTakes = .init() }
        kick.attach()
        generation += 1
        let mine = generation
        feed?.refreshDevices()
        OwnSlides.shared.loadIfNeeded()
        enter(.openingRoom)
        loop = Task { [weak self] in await self?.run(generation: mine, code: code, key: key) }
        housekeeping = Task { [weak self] in await self?.keepHouse(generation: mine) }
        pingTask = Task { [weak self] in await self?.pingLoop(generation: mine) }
    }

    private func stop() {
        guard running else { return }
        ownerTell.stop(); removing = []
        housekeeping?.cancel(); housekeeping = nil
        pingTask?.cancel(); pingTask = nil
        thumbTask?.cancel(); thumbTask = nil
        pullChain = nil; pullWaiting = false
        running = false
        generation += 1
        kick.detach()
        loop?.cancel(); loop = nil
        publishTask?.cancel(); publishTask = nil
        actionChain?.cancel(); actionChain = nil
        roomReady = false
        lastPublished = nil; clock = nil; dirty = false; forcePending = false; roomTold = false
        resetSections(); sectionQueued = nil; pauseClock.reset(); lastElapsedMs = nil
        thumbs = [:]; thumbsRefused = []; presenterThumbSent = nil; lastPresenterJPEG = nil
        PresenterThumbnail.shared.want("cohost", false)
        requests = []; people = []; faceAddresses = [:]; problem = nil; failingSince = nil; lastSeq = 0; appliedSeq = [:]; lastRecordChange = nil; recSeen = nil; ledger.leave(); handled = CoHostRules.ActionMemory(); ending = false
        setWatching(0)
        runCode = nil; runKey = nil
    }

    func forgetFaceAddresses() { faceAddresses = [:] }

    private func updatePanel() {
        // The presenter's live picture is only made while a co-host is in (no work for nobody).
        PresenterThumbnail.shared.want("cohost", running && roomReady && !people.isEmpty)
        let next = CoHostRules.Panel(code: runCode, ready: roomReady, requests: requests, people: people, problem: problem, ownerControl: ownerControl)
        if next != panel { panel = next }
    }

    // MARK: The console's buttons

    /// Allow or decline a co-host who knocked. The knock leaves the list once the service took the answer.
    /// `makeOperator`: the host chose "Make operator" (C10); otherwise the new person is a moderator.
    func admit(_ id: String, allow: Bool, makeOperator: Bool = false) {
        guard running, roomReady, let code = runCode, let key = runKey else { return }
        let mine = generation
        let role = CoHostRules.admitRole(makeOperator: makeOperator, people: people)
        let body = CoHostRules.admitBody(id: id, allow: allow, role: role) ?? Data("{}".utf8)
        Task { [weak self] in
            guard let self else { return }
            let result = await self.call(code: code, key: key, path: ["admit"], json: body)
            guard mine == self.generation else { return }
            let status = result?.1 ?? 0
            if (200..<300).contains(status) || status == 404 {
                self.requests = CoHostRules.applying(.knockGone(id), to: self.requests)
                self.problem = nil
                await self.refreshListing(generation: mine)
            } else {
                self.problem = CoHostRules.problemText(status: status, data: result?.0 ?? Data())
                self.refused.send(self.problem ?? "")
            }
            self.updatePanel()
        }
    }

    /// Promote or demote someone who is in (C10). The list is read again once the service has taken it.
    func setRole(_ id: String, role: String) {
        guard running, roomReady, let code = runCode, let key = runKey, let body = CoHostRules.roleBody(id: id, role: role) else { return }
        let mine = generation
        Task { [weak self] in
            guard let self else { return }
            let result = await self.call(code: code, key: key, path: ["role"], json: body)
            guard mine == self.generation else { return }
            if let status = result?.1, (200..<300).contains(status) {
                self.problem = nil
                await self.refreshListing(generation: mine)
            } else {
                self.problem = CoHostRules.problemText(status: result?.1 ?? 0, data: result?.0 ?? Data())
                self.refused.send(self.problem ?? "")
            }
            self.updatePanel()
        }
    }

    /// The "Allow owner remote control" switch. Off removes every web console of the owner and refuses new ones; on lets them open again from the web.
    func setOwnerControl(_ on: Bool) {
        guard on != ownerControl else { return }
        ownerControl = on
        UserDefaults.standard.set(on, forKey: CoHostRules.ownerControlKey)
        ownerSwitchMoved()
    }

    /// The room\u{2019}s own switch, never saved here.
    func setRoomOwnerAllowed(_ allowed: Bool?) {
        guard allowed != roomOwnerAllowed else { return }
        let before = allowsOwner
        roomOwnerAllowed = allowed
        if allowsOwner != before { ownerSwitchMoved() }
    }

    private func ownerSwitchMoved() {
        if !allowsOwner { people = CoHostRules.withoutOwner(people) }
        // Rooms, switch off: the service drops who came with the helper code, and says nothing here.
        if roomOwnerAllowed == false { people = CoHostRules.withoutDoor(people) }
        updatePanel()
        guard running, let code = runCode, let key = runKey else { return }
        let mine = generation
        // A room\u{2019}s switch is told however long it takes; a room not up yet is reached by a later try.
        if inOpenRoom { tellOwnerControl(code: code, key: key, generation: mine) }
        guard roomReady else { return }
        let told = inOpenRoom
        Task { [weak self] in
            guard let self else { return }
            if told { _ = await self.refreshListing(generation: mine); return }
            await self.sendOwnerControl(code: code, key: key, generation: mine)
            await self.refreshListing(generation: mine)
        }
    }

    private var inOpenRoom: Bool { RoomsSurface.isOn && feed?.coordinator.roomIsOpen == true }

    private func tellOwnerControl(code: String, key: String, generation mine: Int) {
        ownerTell.tell { [weak self] in
            guard let self, mine == self.generation else { return true }
            let body = CoHostRules.ownerControlBody(allow: self.allowsOwner) ?? Data("{}".utf8)
            let result = await self.call(code: code, key: key, path: ["owner-control"], json: body)
            guard mine == self.generation, !Task.isCancelled else { return true }
            let taken = result.map { (200..<300).contains($0.1) } ?? false
            if !taken { self.problem = CoHostRules.didNotGoThrough }
            else if self.problem == CoHostRules.didNotGoThrough { self.problem = nil }
            self.updatePanel()
            return taken
        }
    }

    /// Tells the service the switch (a room made new starts with it on, so it is sent after the room opens when it is off, and again after every change).
    private func sendOwnerControl(code: String, key: String, generation mine: Int) async {
        let result = await call(code: code, key: key, path: ["owner-control"], json: CoHostRules.ownerControlBody(allow: allowsOwner) ?? Data("{}".utf8))
        guard mine == generation else { return }
        if let status = result?.1, !(200..<300).contains(status) { problem = CoHostRules.didNotGoThrough; updatePanel() }
    }

    func remove(_ id: String) {
        guard running, roomReady, let code = runCode, let key = runKey else { return }
        let mine = generation
        let body = (try? JSONSerialization.data(withJSONObject: ["id": id])) ?? Data("{}".utf8)
        removing.insert(id)
        Task { [weak self] in
            guard let self else { return }
            defer { if mine == self.generation { self.removing.remove(id) } }
            let result = await self.call(code: code, key: key, path: ["remove"], json: body)
            guard mine == self.generation else { return }
            if let status = result?.1, (200..<300).contains(status) || status == 404 {
                self.people.removeAll { $0.id == id }
                self.problem = nil
                await self.refreshListing(generation: mine)
            } else {
                self.problem = CoHostRules.didNotGoThrough
                self.refused.send(CoHostRules.didNotGoThrough)
            }
            self.updatePanel()
        }
    }

    // MARK: The loop

    private func run(generation mine: Int, code: String, key: String) async {
        var failures = 0
        while !Task.isCancelled, mine == generation {
            // 1. the room, opened (again after a restart of the service)
            // A Wi-Fi switch cuts the request instead of letting it wait out its timeout.
            enter(.openingRoom)
            let opened = await kick.interruptible { [self] in await openRoom(code: code, key: key) }
            if opened.kicked, mine == generation, !Task.isCancelled {
                failures = StageSignalRules.failuresAfterNetworkChange(failures, reconnects: true)
                continue
            }
            if opened.value != .ready {
                guard mine == generation else { return }
                failures += 1
                reachFailed()
                if let tried = recreateFailures {
                    // Making the room again after a restart: at once, then 1, 2, 5, 15 s (S22).
                    let wait = StageRecoveryRules.delay(attempt: tried + 1)
                    log(StageRecoveryRules.logLine(what: "Co-host", attempt: tried, status: lastOpenStatus, waiting: wait))
                    recreateFailures = tried + 1
                    enter(.waiting, "\(Int(wait)) s")
                    if await kick.nap(wait) { recreateFailures = 0 }
                } else {
                    let wait = StageSignalRules.retryDelay(failures: failures)
                    enter(.waiting, "\(Int(wait)) s, the room call answered \(lastOpenStatus)")
                    if await kick.nap(wait) { failures = StageSignalRules.failuresAfterNetworkChange(failures, reconnects: true) }
                }
                continue
            }
            guard mine == generation else { return }
            failures = 0
            if let made = lastOpenMade {
                // A room made new counts its signals again; one the service still had keeps its place (S22).
                if StageRecoveryRules.cohostResend(made).resetSequence { lastSeq = 0; appliedSeq = [:] }
                if recreateFailures != nil { log("the room is back under code \(code)\(made.existed == true ? " (the service still had it)" : "")") }
            }
            recreateFailures = nil
            roomReady = true; problem = nil; failingSince = nil
            lastPublished = nil; thumbs = [:]; thumbsRefused = []; presenterThumbSent = nil; lastPresenterJPEG = nil
            updatePanel()
            enter(.roomReady)
            if inOpenRoom {
                if !allowsOwner { tellOwnerControl(code: code, key: key, generation: mine) }
            } else if !allowsOwner { await sendOwnerControl(code: code, key: key, generation: mine) }
            await refreshListing(generation: mine)
            schedulePublish(force: true)
            requestPull()
            requestReactionsPull(readSet: true)
            // 2. what the co-hosts do: the stream, then polling while it is down
            var heard = await kick.interruptible { [self] in await listen(code: code, key: key, generation: mine) }
            // The other end closes a healthy stream about every 45 s: open it again at once (it replays from `lastSeq`),
            // with no polling spell and without redoing the room.
            while heard.value == .reopen, !heard.kicked, !Task.isCancelled, mine == generation {
                try? await Task.sleep(nanoseconds: UInt64(StageSignalRules.reconnectAfterClose * 1e9))
                guard !Task.isCancelled, mine == generation else { return }
                touch()
                heard = await kick.interruptible { [self] in await listen(code: code, key: key, generation: mine) }
            }
            guard !Task.isCancelled, mine == generation else { return }
            // The network changed: open the room and the stream again at once (the room call also sends a fresh snapshot).
            if heard.kicked { failures = StageSignalRules.failuresAfterNetworkChange(failures, reconnects: true); continue }
            guard let outcome = heard.value else { continue }
            switch outcome {
            case .reopen: break
            case .gone:
                // The service forgot the room (a restart): open it again at once under the same code; the code stays shown (S22).
                roomReady = false; recreateFailures = 0; updatePanel()
                log("the service no longer has the room; \(StageRecoveryRules.logLine(what: "Co-host", attempt: 0, status: nil, waiting: 0))")
                continue
            case .dropped: failures += 1; reachFailed()
            case .ended: failures = 0
            }
            enter(.waiting, "\(Int(StageSignalRules.retryDelay(failures: failures))) s")
            if await kick.nap(StageSignalRules.retryDelay(failures: failures)) { failures = StageSignalRules.failuresAfterNetworkChange(failures, reconnects: true) }
        }
    }

    // MARK: The watchdog (K6.4)

    private func enter(_ next: CoHostRules.LoopPhase, _ detail: String? = nil, said: Bool = true) {
        phase = next
        touch()
        if said { log(CoHostRules.phaseLine(next, detail: detail)) }
    }

    private func touch() { lastActivity = ProcessInfo.processInfo.systemUptime }

    /// Once every few seconds: the watchdog, the safety-net pull of the crew's records.
    private func keepHouse(generation mine: Int) async {
        var sincePull: TimeInterval = 0
        while !Task.isCancelled, mine == generation {
            try? await Task.sleep(nanoseconds: UInt64(CoHostRules.watchdogTick * 1e9))
            guard !Task.isCancelled, mine == generation else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if CoHostRules.watchdogExpired(lastActivity: lastActivity, now: now) {
                restartLoop(silentFor: now - lastActivity)
                return
            }
            sincePull += CoHostRules.watchdogTick
            if sincePull >= CrewRules.safetyPullInterval, roomReady { sincePull = 0; requestPull() }
        }
    }

    /// The loop is stuck (it neither heard nor did anything for `watchdogLimit`): cancel it and start it again, keeping the
    /// place in the host stream so no action is replayed or missed.
    private func restartLoop(silentFor: TimeInterval) {
        guard running, let code = runCode, let key = runKey else { return }
        log(CoHostRules.watchdogLine(silentFor: silentFor, phase: phase))
        let seq = lastSeq
        stop()
        start(code: code, key: key)
        lastSeq = seq
        phase = .restarted
        touch()
        schedulePublish(force: true)
        updatePanel()
    }

    // MARK: A change of network (stage-mode S18)

    /// The service did not answer. Once that has lasted `outageWarnAfter` (or at once when the Mac has no network at all) the host
    /// gets a line in the Co-hosts section; a blink shorter than that does not.
    private func reachFailed() {
        let now = ProcessInfo.processInfo.systemUptime
        if failingSince == nil { failingSince = now }
        if kick.isOffline || StageSignalRules.outageIsLong(since: failingSince, now: now) {
            problem = NetworkChangeRules.line(own: CoHostRules.unreachable, offline: kick.isOffline)
            updatePanel()
        }
    }

    private func reachOK() {
        failingSince = nil
        let next = NetworkChangeRules.clearing(problem, own: CoHostRules.unreachable)
        if next != problem { problem = next; updatePanel() }
    }

    private func networkLost() {
        guard running else { return }
        problem = NetworkChangeRules.noNetworkLine; updatePanel()
    }

    private func networkBack() {
        guard running else { return }
        reachOK()
        log("the network changed; reconnecting at once")
    }

    /// The ONE call that depends on how co-hosts get in: `POST /<code>/open` makes the room for the session code.
    private func openRoom(code: String, key: String) async -> CoHostRules.OpenOutcome {
        reopening.trouble()   // the room is made again (a new network, a restart): its stream is news
        lastOpenStatus = 0; lastOpenMade = nil
        guard let (data, status) = await call(code: code, key: key, path: ["open"], json: Data("{}".utf8)) else { return .retry }
        lastOpenStatus = status
        let outcome = CoHostRules.openOutcome(status: status)
        if outcome == .ready { lastOpenMade = StageRecoveryRules.decodeCohostMade(data) }
        return outcome
    }
    /// What the last `open` call answered (S22): the status for the log, and whether the service had the room already.
    private var lastOpenStatus = 0
    private var reopening = StreamReopenLog(quiet: RoomsSurface.isOn)
    private var lastOpenMade: StageRecoveryRules.Made?
    /// Set when the service forgot the room: the number of tries at making it again that failed since (nil = not recovering).
    private var recreateFailures: Int?

    private enum Outcome { case gone, dropped, ended, reopen }

    private func listen(code: String, key: String, generation mine: Int) async -> Outcome {
        switch await stream(code: code, key: key, generation: mine) {
        case .gone: return .gone
        case .ended: return .ended
        case .reopen: return .reopen
        case .dropped:
            var polls = 0
            enter(.polling)
            while !Task.isCancelled, mine == generation, polls < StageSignalRules.pollsBeforeStreamRetry {
                switch await poll(code: code, key: key, generation: mine) {
                case .gone: return .gone
                case .ended, .reopen: break
                case .dropped: return .dropped
                }
                polls += 1
                try? await Task.sleep(nanoseconds: UInt64(CoHostRules.pollInterval * 1e9))
            }
            return .ended
        }
    }

    private func stream(code: String, key: String, generation mine: Int) async -> Outcome {
        guard let url = CoHostRules.url(origin: origin, code: code, path: ["host", "stream"], query: [("after", String(lastSeq))]) else { return .dropped }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = StageSignalRules.streamIdleTimeout
        do {
            let (bytes, response) = try await streamSession.greenroomBytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if CoHostRules.isGone(status: status) { return .gone }
            guard status == 200 else {
                if reopening.trouble() { log("the co-host stream did not open again (HTTP \(status))") }
                return .dropped
            }
            problem = nil; failingSince = nil; updatePanel()
            let openedAt = Date()
            let say = reopening.opened(code)
            enter(.streamOpen, said: say)
            if say { log("listening for co-hosts") }
            var parser = SSEParser()
            var line = [UInt8]()
            for try await byte in bytes {
                if Task.isCancelled || mine != generation { return .ended }
                touch()   // any byte, a keep-alive too: the stream is alive
                if byte == 10 {
                    if line.last == 13 { line.removeLast() }
                    let text = String(decoding: line, as: UTF8.self)
                    line.removeAll(keepingCapacity: true)
                    if let event = parser.feed(text), event.name == "host",
                       let decoded = CoHostRules.decodeHostEvent(Data(event.data.utf8), fallbackSeq: event.id.flatMap(Int.init)) {
                        handle(decoded, generation: mine)
                    }
                } else {
                    line.append(byte)
                    if line.count > 400_000 { return .dropped }
                }
            }
            let openFor = Date().timeIntervalSince(openedAt)
            let healthy = StageSignalRules.isHealthyClose(openFor: openFor)
            if !healthy { reopening.trouble() }
            let sayCut = !healthy || reopening.closedHealthy()
            enter(.streamClosed, "after \(Int(openFor)) s", said: sayCut)
            if healthy {
                if sayCut { log("the co-host stream was closed after \(Int(openFor)) s; listening again at once") }
                return .reopen
            }
            return .dropped
        } catch {
            if !Task.isCancelled { reopening.trouble(); enter(.streamClosed, "went quiet or failed") }
            return Task.isCancelled ? .ended : .dropped
        }
    }

    private func poll(code: String, key: String, generation mine: Int) async -> Outcome {
        guard let result = await call(code: code, key: key, path: ["host", "actions"], query: [("after", String(lastSeq))], method: "GET") else { return .dropped }
        if CoHostRules.isGone(status: result.1) { return .gone }
        guard (200..<300).contains(result.1) else { return .dropped }
        guard mine == generation else { return .ended }
        reachOK()
        touch()
        let decoded = CoHostRules.decodePoll(result.0)
        for event in decoded.events { handle(event, generation: mine) }
        if let last = decoded.last { lastSeq = max(lastSeq, last) }
        return .ended
    }

    // MARK: Events in

    private func handle(_ event: CoHostRules.HostEvent, generation mine: Int) {
        guard mine == generation else { return }
        if case .record = event.payload {
            // A crew note or message was written. Pulling is idempotent, so a replay does no harm; the event's own number is NOT
            // taken as a place in the action stream (it may count records, not actions).
            requestPull()
            return
        }
        // Nudges carry seq 0 and no SSE id (K9.4, K10): they never move the action position, so they are handled before the check.
        switch event.payload {
        case .reactions:
            requestReactionsPull()
            return
        case .taps(let taps):
            roomTaps?(taps)
            return
        case .invites:
            Task { await CrewInviteClient.shared.refresh() }
            return
        case .reactionSet(let chosen):
            reactionStore.use(folder: feed?.coordinator.sessionFolder)
            reactionStore.set(chosen)
            return
        case .slot(let info):
            QuestionsService.shared.setSlotInfo(info)
            return
        default: break
        }
        if event.title != nil {
            if let change = event.title, !change.byHost { titleSynced = change.title }   // the service has it: do not send it back
            CrewLink.shared.handleTitle(event, coordinator: feed?.coordinator)
            return
        }
        guard event.seq > lastSeq else {
            // An older number that reaches us late and was never run: it still gets an answer. If a newer action on the same control
            // already ran it is dropped as overtaken; otherwise it runs (nothing newer is in its way).
            if case .action(let incoming) = event.payload, !handled.contains(incoming.id) { enqueue(incoming, generation: mine) }
            return
        }
        lastSeq = event.seq
        skew.observe(macNow: Self.nowMs, serverAt: event.at)
        switch event.payload {
        case .knock, .knockGone:
            let next = CoHostRules.applying(event.payload, to: requests)
            if next != requests { requests = next; updatePanel() }
        case .joined:
            Task { [weak self] in await self?.refreshListing(generation: mine) }
            feed?.refreshDevices()
            schedulePublish(force: true)   // a co-host who just came in sees the whole console at once
        case .watching(let count):
            if let pictures = event.pictures { askedPictures = pictures }
            setWatching(count)
            Task { [weak self] in await self?.refreshListing(generation: mine) }
        case .action(let incoming):
            enqueue(incoming, generation: mine)
        case .record, .reactions, .taps, .reactionSet, .slot, .invites, .other: break   // a crew rename (C10) arrives as .other with a title
        }
    }

    /// True when the list was read.
    @discardableResult
    private func refreshListing(generation mine: Int) async -> Bool {
        guard let code = runCode, let key = runKey,
              let (data, status) = await call(code: code, key: key, path: ["cohosts"], method: "GET"),
              mine == generation, (200..<300).contains(status), let listing = CoHostRules.decodeListing(data) else { return false }
        // Rooms, switch off: the owner\u{2019}s console is not taken back into the list.
        faceAddresses = RoomsSurface.isOn ? CoHostRules.decodeAddresses(data) : [:]   // before the panel redraws
        people = roomOwnerAllowed == false ? CoHostRules.withoutDoor(CoHostRules.withoutOwner(listing.people)) : listing.people
        requests = listing.requests
        if let pictures = listing.pictures { askedPictures = pictures }
        setWatching(listing.watching)
        updatePanel()
        return true
    }

    /// Rooms: who pressed, checked here whatever the service says. Somebody not in the list is looked up once more
    /// before being refused, so a helper who has just joined is not turned away.
    private func checkSender(of action: CoHostRules.Incoming, generation mine: Int) async -> CoHostRules.RoomSenderVerdict {
        func verdict() -> CoHostRules.RoomSenderVerdict {
            CoHostRules.roomSender(id: action.fromID, fromOwner: action.fromOwner, people: people, removing: removing,
                                   ownerAllowed: allowsOwner && (roomWebAllowed?() ?? true))
        }
        let first = verdict()
        guard first == .unlisted else { return first }
        let read = await refreshListing(generation: mine)
        let second = verdict()
        guard second == .unlisted else { return second }
        return .refused(read ? CoHostRules.senderGone : CoHostRules.senderUnchecked)
    }

    // MARK: Watching: the picture and the levels

    /// Levels and the picture go only while a co-host has a stream open (C3.2).
    private func setWatching(_ count: Int) {
        let before = watching
        watching = count
        feed?.coordinator.setProgramViewer(.cohost, present: count > 0 && running)
        if count > 0, running {
            if levelsTask == nil { startSampling() }
            if before == 0 { lastLevels = nil; lastPhoneLevel = nil }
        } else {
            levelsTask?.cancel(); levelsTask = nil
            previewTask?.cancel(); previewTask = nil
            askedPictures = nil
            sentPictures = [:]
        }
    }

    private func startSampling() {
        let mine = generation
        levelsTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, mine == self.generation, self.watching > 0 else { return }
                await self.sendLevels(generation: mine)
                try? await Task.sleep(nanoseconds: UInt64(CoHostRules.levelsInterval * 1e9))
            }
        }
        sentPictures = [:]
        previewTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, mine == self.generation, self.watching > 0 else { return }
                await self.sendPictures(generation: mine)
                try? await Task.sleep(nanoseconds: UInt64(CoHostRules.previewInterval * 1e9))
            }
        }
    }

    /// Each picture somebody looks at, when it is a new one. Outside a Rooms room there is one, the host\u{2019}s view.
    private func sendPictures(generation mine: Int) async {
        guard let c = feed?.coordinator else { return }
        let rooms = RoomsSurface.isOn && c.roomIsOpen
        let wanted = rooms ? CoHostRules.picturesToSend(asked: askedPictures, audienceDrawnHere: audienceDrawnHere)
            : [CoHostRules.recordingPicture]
        c.wantCohostRecording(wanted.contains(CoHostRules.recordingPicture))
        sentPictures = sentPictures.filter { wanted.contains($0.key) }   // looked at again: sent at once
        for name in wanted {
            let picture: AnyObject?
            if name == CoHostRules.audiencePicture {
                picture = RoomAudienceFeed.shared.lastFrame
            } else {
                picture = (rooms ? c.cohostRecordingPreview : c.cohostPreview).feed.image
            }
            guard let picture, picture !== sentPictures[name], mine == generation else { continue }
            sentPictures[name] = picture
            let cg: CGImage?
            if let image = picture as? NSImage {
                cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            } else {
                let whole = CIImage(cvPixelBuffer: picture as! CVPixelBuffer)
                cg = pictureContext.createCGImage(whole, from: whole.extent)
            }
            if let cg { await sendPreview(cg, name: name, generation: mine) }
        }
    }

    private func sendLevels(generation mine: Int) async {
        guard let feed, let code = runCode, let key = runKey else { return }
        let mac: Double? = feed.coordinator.recordsMacSound ? feed.meterTarget(.macSound) : nil
        let mic = feed.meterTarget(.microphone)
        let phone: Double? = feed.coordinator.wifiCamera.phoneMic() != nil ? feed.meterTarget(.phoneMic) : nil   // R122
        guard let body = CoHostRules.levelsBody(microphone: mic, macSound: mac, phoneMic: phone, previousPhone: lastPhoneLevel,
                                                previous: lastLevels) else { return }
        lastLevels = (CoHostRules.level(mic), mac.map(CoHostRules.level))
        lastPhoneLevel = phone.map(CoHostRules.level)
        if let (data, status) = await call(code: code, key: key, path: ["levels"], json: body), mine == generation, (200..<300).contains(status) {
            heardWatching(data)
        }
    }

    private func sendPreview(_ image: CGImage, name: String, generation mine: Int) async {
        guard let code = runCode, let key = runKey,
              let jpeg = JPEGFit.data(image, maxWidth: CoHostRules.previewWidth, maxBytes: CoHostRules.previewMaxBytes) else { return }
        let query = name == CoHostRules.audiencePicture ? [("pic", name)] : []
        if let (data, status) = await call(code: code, key: key, path: ["preview"], query: query, raw: jpeg), mine == generation,
           (200..<300).contains(status) { heardWatching(data) }
    }

    /// An answer\u{2019}s count of watchers, and in a Rooms room the pictures they look at.
    private func heardWatching(_ data: Data) {
        guard let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let count = answer["watching"] as? Int else { return }
        if let asked = CoHostRules.askedPictures(answer["pictures"]) { askedPictures = asked }
        setWatching(count)
    }

    // MARK: Publishing the snapshot

    /// `force`: send even when nothing changed (a new room, a co-host who just came in).
    private func schedulePublish(force: Bool = false) {
        if force { forcePending = true }
        dirty = true
        guard publishTask == nil, running, roomReady else { return }
        publishTask = Task { [weak self] in await self?.drain() }
    }

    private func drain() async {
        let mine = generation
        while dirty, running, roomReady, !Task.isCancelled, mine == generation {
            dirty = false
            let force = forcePending
            forcePending = false
            let retry = await publishOnce(force: force, generation: mine)
            guard mine == generation else { return }
            if let delay = retry {
                dirty = true; forcePending = true
                try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
            } else {
                try? await Task.sleep(nanoseconds: 60_000_000)   // the service takes one snapshot every 50 ms
            }
        }
        publishTask = nil
    }

    /// The input the console draws from, as plain values (one source of truth with the console).
    private func currentInput() -> (CoHostRules.Input, elapsedMs: Int64?)? {
        guard let feed else { return nil }
        let model = feed.model()
        let now = Date()
        let elapsed = model.elapsed(now).map { Int64(($0 * 1000).rounded()) }
        var input = model.coHostInput(questionsLink: feed.questionsLink, macSound: feed.macSoundSetting)
        input.hostName = AccountRules.hostName(AccountStore.shared.profile)
        // A room's questions, taken before anything records: the helpers' page doesn't wait for a take to add one.
        if QuestionsService.shared.takesAnytime {
            input.questionsAnytime = true
            if !QuestionsService.shared.isAsking { input.questionsOff = true }
        }
        let c = feed.coordinator
        if c.roomIsOpen {
            let shown = c.shareTarget.kind == .presentation
            let take = StageRoomFacts.make(recording: c.isRecording, shown: shown,
                                           separate: c.roomViewChoice.separate, mode: c.roomViewChoice.mode)
            input = CoHostRules.inRoom(input, shown: shown, inTake: take.taken)
            input.joinCardCan = QuestionsService.shared.roomJoinCardCanShow
            input.joinCardBy = QuestionsService.shared.joinCardByLine
            if RoomsSurface.isOn {
                input.web = roomControls?()
                audienceDrawnHere = input.web?.previews?.contains(CoHostRules.audiencePicture) == true
                if !c.roomQuestionsOn { input.questionsOff = true }
            }
        }
        return (input, elapsed)
    }

    private var thumbRevs: [String: Int] { thumbs.mapValues(\.rev) }

    /// One snapshot, sent. Nil: done (or nothing to send); a number: try again after that many seconds.
    private func publishOnce(force: Bool, generation mine: Int) async -> TimeInterval? {
        guard let code = runCode, let key = runKey, let (input, elapsed) = currentInput() else { return nil }
        noteRecState(recording: input.recording, paused: input.paused, elapsedMs: elapsed)
        if CoHostRules.holdsBack(input, roomTold: roomTold) { return nil }
        // K6.3: the snapshot goes first with the thumbnails already up there; new ones are uploaded beside it afterwards, and a second
        // snapshot names them. Recording, pause and layout state never wait behind an upload.
        startThumbs(input, code: code, key: key, generation: mine)
        let nowMs = Self.nowMs
        let nextClock = CoHostRules.takeClock(previous: clock, nowMs: nowMs, elapsedMs: elapsed, paused: input.paused,
                                              pausedTotalMs: pauseClock.total, pausedAtHint: pauseClock.pausedAt)
        let snapshot = CoHostRules.snapshot(input, clock: nextClock, nowMs: nowMs, thumbs: thumbRevs, pausedTotalMs: pauseClock.total)
        if !force, let last = lastPublished, snapshot.sameAs(last) { return nil }
        guard let body = CoHostRules.encode(snapshot, rev: rev + 1) else {
            problem = CoHostRules.didNotGoThrough; updatePanel()
            return nil   // a snapshot that cannot be made small enough is a bug, not a thing to retry
        }
        guard let (data, status) = await call(code: code, key: key, path: ["state"], json: body) else { return 2 }
        guard mine == generation else { return nil }
        switch status {
        case 200..<300:
            rev += 1; clock = nextClock; lastPublished = snapshot
            roomTold = input.room
            heardWatching(data)
            return nil
        case 409:
            // Stale: the service has a newer rev (this Mac restarted): carry on from there.
            if let last = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["rev"] as? Int { rev = max(rev, last) } else { rev += 1 }
            return 0.06
        case 429:
            let wait = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["retryMs"] as? Double ?? 100
            return max(0.06, wait / 1000)
        case 403, 404:
            roomReady = false; updatePanel()   // the room is gone: the run restores it
            loop?.cancel()
            let m = generation
            loop = Task { [weak self] in await self?.run(generation: m, code: code, key: key) }
            return nil
        default:
            return 2
        }
    }

    // MARK: Thumbnails (uploaded beside the snapshot; a second snapshot names them)

    /// Uploads what is missing in a task of its own (one at a time) and asks for another snapshot when the thumbnails changed.
    private func startThumbs(_ input: CoHostRules.Input, code: String, key: String, generation mine: Int) {
        guard thumbTask == nil else { return }
        let before = thumbRevs
        thumbTask = Task { [weak self] in
            guard let self else { return }
            await self.uploadThumbs(input, code: code, key: key, generation: mine)
            guard mine == self.generation else { return }
            self.thumbTask = nil
            if self.thumbRevs != before { self.schedulePublish() }
        }
    }

    private func uploadThumbs(_ input: CoHostRules.Input, code: String, key: String, generation mine: Int) async {
        let shape = RecordingCameraShape(rawValue: input.cameraShape) ?? .rounded
        for card in input.layoutCards {
            let thumbKey = CoHostRules.thumbKey("layout", card.id)
            let content = shape.rawValue + "|" + Self.json(card.design)
            guard needs(thumbKey, content) else { continue }
            guard let image = Self.render(card.design, shape: shape),
                  let jpeg = JPEGFit.data(image, maxWidth: CoHostRules.thumbWidth, maxBytes: CoHostRules.thumbMaxBytes) else { thumbsRefused.insert(thumbKey + content); continue }
            await upload(jpeg, key: thumbKey, content: content, code: code, hostKey: key, generation: mine)
            guard mine == generation else { return }
        }
        await uploadPresenterThumb(code: code, key: key, generation: mine)
        guard mine == generation else { return }
        for card in input.slideCards where !card.isPresenter {
            let thumbKey = CoHostRules.thumbKey("slide", card.id)
            guard needs(thumbKey, card.id), let image = OwnSlides.shared.thumbnails[card.id] else { continue }   // not decoded yet: no thumb for now
            guard let jpeg = JPEGFit.data(image, maxWidth: CoHostRules.thumbWidth, maxBytes: CoHostRules.thumbMaxBytes) else { thumbsRefused.insert(thumbKey + card.id); continue }
            await upload(jpeg, key: thumbKey, content: card.id, code: code, hostKey: key, generation: mine)
            guard mine == generation else { return }
        }
    }

    /// The presenter's screen as a thumbnail under `slide-presenter`: uploaded when `PresenterThumbnail` has a new one, dropped (so the
    /// page shows its labelled icon) when the picture is gone. The JPEG is made off the main thread; a picture that comes out the
    /// same bytes as the last one is not sent again.
    private func uploadPresenterThumb(code: String, key: String, generation mine: Int) async {
        let thumbKey = CoHostRules.presenterThumbKey
        guard !people.isEmpty else { return }
        guard let image = PresenterThumbnail.shared.image else {
            if thumbs[thumbKey] != nil { thumbs[thumbKey] = nil; presenterThumbSent = nil; lastPresenterJPEG = nil }
            return
        }
        guard image !== presenterThumbSent, thumbs[thumbKey] != nil || thumbs.count < CoHostRules.maxThumbs else { return }
        let jpeg = await Task.detached(priority: .utility) {
            JPEGFit.data(image, maxWidth: CoHostRules.thumbWidth, maxBytes: CoHostRules.thumbMaxBytes)
        }.value
        guard mine == generation, let jpeg else { presenterThumbSent = image; return }
        presenterThumbSent = image
        if jpeg == lastPresenterJPEG, thumbs[thumbKey] != nil { return }
        await upload(jpeg, key: thumbKey, content: "live", code: code, hostKey: key, generation: mine)
        if mine == generation, thumbs[thumbKey] != nil { lastPresenterJPEG = jpeg }
    }

    /// The picture is not up there yet (or changed), the service has room for it, and it has not already failed.
    private func needs(_ key: String, _ content: String) -> Bool {
        if thumbs[key]?.content == content { return false }
        if thumbsRefused.contains(key + content) { return false }
        return thumbs[key] != nil || thumbs.count < CoHostRules.maxThumbs
    }

    private func upload(_ jpeg: Data, key thumbKey: String, content: String, code: String, hostKey: String, generation mine: Int) async {
        let result = await call(code: code, key: hostKey, path: ["thumb", thumbKey], raw: jpeg)
        guard mine == generation else { return }
        if let status = result?.1, (200..<300).contains(status) {
            thumbs[thumbKey] = Thumb(content: content, rev: (thumbs[thumbKey]?.rev ?? 0) + 1)
        } else if let status = result?.1, status != 429, status < 500 {
            thumbsRefused.insert(thumbKey + content)   // refused for good (too big, too many): do not ask again
        }
    }

    private static func json(_ design: ShotDesign) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(design)).flatMap { String(data: $0, encoding: .utf8) } ?? design.id
    }

    /// The layout card's own drawing (the one the console shows), at the size of a thumbnail.
    private static func render(_ design: ShotDesign, shape: RecordingCameraShape) -> CGImage? {
        let view = SceneSchematic(design: design)
            .environment(\.recordingCameraShape, shape)
            .environment(\.colorScheme, .light)
            .frame(width: CoHostRules.thumbWidth, height: CoHostRules.thumbWidth * 9 / 16)
            .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return renderer.cgImage
    }

    // MARK: Actions in (C7.4): one entry point, the console's own closures

    private func enqueue(_ action: CoHostRules.Incoming, generation mine: Int) {
        // A retry, a replay or the page asking again never runs twice: it is answered with what was answered before (LS4).
        switch handled.arrive(action.id) {
        case .run: break
        case .running:
            if CoHostRules.sendsReceivedAck { Task { [weak self] in await self?.ack(action.id, received: true, generation: mine) } }
            return
        case .answered(let body):
            Task { [weak self] in await self?.deliver(body, generation: mine) }
            return
        }
        // K6.1: "received" at once, before anything runs. Off until the service can tell it from the final answer.
        if CoHostRules.sendsReceivedAck {
            Task { [weak self] in await self?.ack(action.id, received: true, generation: mine) }
        }
        // K6.2: slow commands run beside the queue; console commands keep their arrival order.
        if case .command(let command) = action.decoded, CoHostRules.runsBesideQueue(command) {
            Task { [weak self] in
                guard let self, !Task.isCancelled, mine == self.generation else { return }
                await self.run(action, generation: mine)
            }
            return
        }
        let previous = actionChain
        actionChain = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, mine == self.generation else { return }
            await self.run(action, generation: mine)
        }
    }

    private func run(_ action: CoHostRules.Incoming, generation mine: Int) async {
        let name = action.fromName
        if skew.isStale(macNow: Self.nowMs, serverAt: action.at) {
            log(CoHostRules.refusedLogLine(name: name, type: action.type, why: CoHostRules.tooOld))
            await ack(action.id, error: CoHostRules.tooOld, generation: mine)
            return
        }
        if case .command(let c) = action.decoded, CoHostConcurrency.overtaken(target: CoHostConcurrency.target(of: c), seq: action.seq, applied: appliedSeq) {
            log(CoHostRules.refusedLogLine(name: name, type: action.type, why: "overtaken"))
            await ack(action.id, error: CoHostConcurrency.overtakenText, generation: mine)
            return
        }
        var sender: CoHostRules.RoomSender?
        if inOpenRoom {
            // The service checked the role; checked again with who is in now.
            let verdict = await checkSender(of: action, generation: mine)
            guard mine == generation else { return }
            switch verdict {
            case .allowed(let who):
                sender = who
                sender?.name = name
            case .refused(let why):
                log(CoHostRules.refusedLogLine(name: name, type: action.type, why: why))
                await ack(action.id, error: why, generation: mine)
                return
            case .unlisted: return   // `checkSender` never answers it
            }
        }
        if let room = action.room, let sender, inOpenRoom, let press = roomPress {
            log("Co-host \(name): \(room.logName)")
            // Answered when the presenter's page does; nothing else waits for it.
            if case .presenterChat(let to, let text) = room, let say = roomPresenterSay {
                say(text, action.fromID, to, action.id) { [weak self] why in
                    Task { await self?.ack(action.id, error: why, generation: mine) }
                    self?.schedulePublish()
                }
                return
            }
            let outcome = press(room, sender)
            schedulePublish()
            switch outcome {
            case .done: await ack(action.id, error: nil, generation: mine)
            case .refused(let why):
                log(CoHostRules.refusedLogLine(name: name, type: action.type, why: why))
                await ack(action.id, error: why, generation: mine)
            case .close:
                await ack(action.id, error: nil, generation: mine)
                roomClose?()
            }
            return
        }
        switch action.decoded {
        case .refused(let why):
            log(CoHostRules.refusedLogLine(name: name, type: action.type, why: why))
            await ack(action.id, error: why, generation: mine)
        case .command(let command):
            if let why = precondition(command) {
                log(CoHostRules.refusedLogLine(name: name, type: action.type, why: why))
                await ack(action.id, error: why, generation: mine)
                return
            }
            // Set, never toggled: a control that is already where this action wants it is a success that changes nothing, and the
            // recording controls say who got there first.
            if let (input, _) = currentInput() {
                let snapshot = CoHostRules.snapshot(input, clock: nil, nowMs: Self.nowMs, thumbs: [:])
                let facts = CoHostConcurrency.Facts(snapshot)
                switch CoHostConcurrency.verdict(command, facts: facts, last: lastRecordChange,
                                                 stopFor: action.take, take: roomTakes.current(countingDown: facts.countingDown && !facts.recording)) {
                case .refuse(let why):
                    log(CoHostRules.refusedLogLine(name: name, type: action.type, why: why))
                    await ack(action.id, error: why, generation: mine)
                    return
                case .alreadyDone(let words):
                    log("Co-host \(name): \(command.logName) (already so)")
                    appliedSeq = CoHostConcurrency.marking(CoHostConcurrency.target(of: command), seq: action.seq, in: appliedSeq)
                    await ack(action.id, error: nil, message: words, generation: mine)
                    return
                case .perform:
                    if CoHostConcurrency.alreadyThere(command, snapshot: snapshot) {
                        log("Co-host \(name): \(command.logName) (already so)")
                        appliedSeq = CoHostConcurrency.marking(CoHostConcurrency.target(of: command), seq: action.seq, in: appliedSeq)
                        await ack(action.id, error: nil, generation: mine)
                        return
                    }
                }
                if let change = CoHostConcurrency.change(of: command, facts: facts) { lastRecordChange = .init(change: change, by: name) }
            }
            appliedSeq = CoHostConcurrency.marking(CoHostConcurrency.target(of: command), seq: action.seq, in: appliedSeq)
            log(CoHostRules.logLine(name: name, command: command))
            if case .addSlide(let uploadId, let fileName, _, let mime) = command {
                // A room shows laptops\u{2019} screens, not slides of its own.
                if feed?.coordinator.roomIsOpen == true {
                    if let code = runCode, let key = runKey { await drop(uploadId, code: code, key: key) }
                    await ack(action.id, error: "Slides can\u{2019}t be added in a room.", generation: mine)
                    return
                }
                // The fetch is slow: it does not hold up the actions behind it.
                Task { [weak self] in await self?.importUpload(id: action.id, uploadId: uploadId, name: fileName, mime: mime, generation: mine) }
                return
            }
            if case .setJoinCard(true) = command, feed?.coordinator.roomIsOpen == true,
               !QuestionsService.shared.roomJoinCardCanShow {
                await ack(action.id, error: "There is no audience screen for the join card.", generation: mine)
                return
            }
            if case .addQuestion(let text) = command {
                // The service answers over the network: the co-host's page hears how it went.
                let error = await QuestionsService.shared.addQuestion(text, author: QuestionsRules.author(coHostName: name))
                await ack(action.id, error: error, generation: mine)
                return
            }
            if case .clip(let minutes) = command {
                // The Mac's own clip, and the ack says how it went (`ClipRules.sentence`), so the page shows what the Mac's toast says.
                guard let feed else { await ack(action.id, error: "The session is not running.", generation: mine); return }
                let outcome = await feed.actions.clip(minutes)
                let words = ClipRules.sentence(outcome)
                await ack(action.id, error: outcome.succeeded ? nil : words, message: outcome.succeeded ? words : nil, generation: mine)
                return
            }
            if case .setEveryoneSees(let on) = command {
                let error = await QuestionsService.shared.setEveryoneSees(on)
                await ack(action.id, error: error, generation: mine)
                return
            }
            if case .replyQuestion(let id, let text) = command {
                let error = await QuestionsService.shared.reply(to: id, text)
                await ack(action.id, error: error, generation: mine)
                return
            }
            if case .editQuestion(let id, let text) = command {
                let error = await QuestionsService.shared.editQuestion(id: id, text: text, by: QuestionsRules.author(coHostName: name))
                await ack(action.id, error: error, generation: mine)
                return
            }
            let error = QuestionsService.shared.acting(as: QuestionsRules.author(coHostName: name)) { perform(command, by: name) }
            await ack(action.id, error: error, generation: mine)
        }
    }

    /// Whether what the command names is still there, read from the snapshot the console and the co-hosts share.
    private func precondition(_ command: CoHostRules.Command) -> String? {
        guard let (input, _) = currentInput() else { return "The session is not running." }
        let snapshot = CoHostRules.snapshot(input, clock: nil, nowMs: Self.nowMs, thumbs: [:])
        return CoHostRules.check(command, against: snapshot)
    }

    /// The ONE place a co-host's action reaches the console: the same `StageConsoleActions` the console's buttons call.
    private func perform(_ command: CoHostRules.Command, by name: String) -> String? {
        guard let feed else { return "The session is not running." }
        let a = feed.actions
        // A room has its own door for a laptop\u{2019}s screen; the Stage\u{2019}s source switch leaves it off the picture.
        if feed.coordinator.roomIsOpen {
            // What would change the person\u{2019}s own settings goes the room\u{2019}s way instead.
            switch RoomWebPress.perform(command, on: feed.coordinator) {
            case .done: return nil
            case .refused(let why): return why
            case .notMine: break
            }
            switch command {
            case .usePresentation: feed.coordinator.shareRoomLaptop(PresenterRTC.shared.onAirSlot ?? 1); return nil
            case .pickSlide(let id):
                if let slot = HotSwitchRules.slot(role: id) { feed.coordinator.shareRoomLaptop(slot) }
                return nil
            case .stopPresenting:
                if feed.coordinator.shareTarget.kind == .presentation { feed.coordinator.stopRoomShare() }
                return nil
            default: break
            }
        }
        switch command {
        case .record:
            a.record()
            // A full disk is known at once: the page is told the Mac\u{2019}s words, not "done".
            if feed.coordinator.roomIsOpen, feed.coordinator.roomStoppedWords == RoomsFolderRules.fullAtRecord {
                return RoomsFolderRules.fullAtRecord
            }
        case .togglePause: a.togglePause()
        case .stopRecording:
            // The crew page already asked (hold to confirm), so this is a confirmed stop: a press that only armed the Mac's own
            // "Stop recording?" is pressed again at once, and the crew are never asked twice.
            a.stopRecording()
            if feed.model().endAsk != nil { a.stopRecording() }
        case .keepRecording: a.keepRecording()
        case .pickLayout(let id):
            guard feed.model().layoutCards.contains(where: { $0.id == id }) else { return "That layout is not here any more." }
            a.pickLayout(id)
        case .toggleCamera(let id), .setCamera(let id, _): a.toggleCamera(id)   // `run` has already checked a set one is not where it wants to be
        case .setPaused: a.togglePause()
        case .setProjector: a.toggleProjector()
        case .usePresentation: a.usePresentation()
        case .stopPresenting: a.stopPresenting()
        case .removePresenter(let slot):
            if let slot { a.removePresenterSlot(slot) } else { a.removePresenter() }
        case .goToSlide(let to): a.goToSlide(to)
        case .setJoinCard(let on): a.setJoinCard(on)
        case .clearQuestion: a.clearQuestion()
        case .startFresh: a.startFresh()
        case .question(let action, let id): a.perform(action, id)
        case .allowKnock(let id): a.allowKnock(id)
        case .declineKnock(let id): a.declineKnock(id)
        case .pickMic(let id): a.pickMic(id)
        case .setMacSound(let on): a.setMacSound(on)
        case .toggleProjector: a.toggleProjector()
        case .pickSlide(let id): a.pickSlide(id)
        case .removeSlide(let id): a.removeSlide(id)
        case .note(let text):
            if !SessionNotes.shared.addNote(text, by: name) { return "The Mac couldn\u{2019}t save the feedback." }
        case .addQuestion, .setEveryoneSees, .replyQuestion, .editQuestion, .clip: break   // `run` answers these after the service has
        case .addSlide: break   // `run` sends it to `importUpload`
        }
        return nil
    }

    // MARK: Slides sent from a phone or laptop (C4)

    /// Fetches the finished upload, imports it like a dropped file, deletes it at the service, then answers.
    private func importUpload(id: String, uploadId: String, name: String, mime: String, generation mine: Int) async {
        guard let code = runCode, let key = runKey, let feed else { return }
        func fail(_ why: String) async { await ack(id, error: why, generation: mine) }
        guard let ext = CoHostRules.uploadExtension(name: name, mime: mime) else {
            await drop(uploadId, code: code, key: key)
            await fail(CoHostRules.unusableUploadError); return
        }
        guard let result = await call(code: code, key: key, path: ["upload", uploadId], method: "GET", timeout: 90),
              (200..<300).contains(result.1), !result.0.isEmpty, mine == generation else {
            await fail("The Mac couldn\u{2019}t fetch the file. Try sending it again."); return
        }
        let folder = AppIdentity.temporaryFolder("greenroom-cohost")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(CoHostRules.uploadFileName(uploadId: uploadId, name: name, ext: ext))
        guard (try? result.0.write(to: file, options: .atomic)) != nil else { await fail("The Mac couldn\u{2019}t save the file."); return }
        feed.actions.dropSlides([file])
        await drop(uploadId, code: code, key: key)
        await ack(id, error: nil, generation: mine)
        // `OwnSlides.add` copies the file on its own queue: the temp copy goes a little later.
        Task.detached { try? await Task.sleep(nanoseconds: 120 * 1_000_000_000); try? FileManager.default.removeItem(at: file) }
    }

    private func drop(_ uploadId: String, code: String, key: String) async {
        _ = await call(code: code, key: key, path: ["upload", uploadId, "delete"], json: Data("{}".utf8))
    }

    // MARK: The host's Show goes through the crew's door

    /// Whether the room is up, so the host's Show can go through the service and be checked against what the crew did.
    var canCallQuestions: Bool { running && roomReady }

    /// `POST .../question` with the host key: the same compare-and-set and the same attribution as a crew member's call.
    func questionCall(_ body: [String: Any]) async -> (Data, Int)? {
        guard running, roomReady, let code = runCode, let key = runKey,
              let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return nil }
        return await call(code: code, key: key, path: ["question"], json: data)
    }

    // MARK: Network

    /// `POST /ack`: every action gets one answer (ok, or the words the co-host's page shows).
    /// `message` is what happened when it worked (a clip says which), shown by the page in place of its fixed line.
    private func ack(_ id: String, error: String? = nil, message: String? = nil, received: Bool = false, generation mine: Int) async {
        guard mine == generation, let code = runCode, let key = runKey,
              let data = CoHostRules.ackBody(id: id, error: error, message: message, received: received) else { return }
        if received { _ = await call(code: code, key: key, path: ["ack"], json: data); return }
        handled.finish(id, answer: data)
        // Beside the queue: the retries never hold up the next action.
        Task { [weak self] in await self?.deliver(data, generation: mine) }
    }

    /// The final ack, tried again after about 1, 2 and 4 s (same session only).
    private func deliver(_ data: Data, generation mine: Int) async {
        await CoHostRules.deliverAck(
            send: { [weak self] in
                guard let self, let code = self.runCode, let key = self.runKey else { return nil }
                return await self.call(code: code, key: key, path: ["ack"], json: data)?.1
            },
            wait: { try? await Task.sleep(nanoseconds: UInt64($0 * 1e9)) },
            sameSession: { [weak self] in mine == self?.generation })
    }

    // MARK: The crew's records (crew-catalyst-sync K2 to K4, K7)

    /// Notes written at this Mac can go to the service while the room is up.
    var canPostNotes: Bool { running && roomReady }

    /// A pull, soon: after a `record` event, on entering the room and every few seconds. Pulls run one after another; one that is
    /// already waiting its turn covers a second request.
    private func requestPull() {
        flushLedgerOutbox()
        guard running, !pullWaiting else { return }
        pullWaiting = true
        let previous = pullChain
        let mine = generation
        pullChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            self.pullWaiting = false
            guard mine == self.generation else { return }
            _ = await self.pullOnce(generation: mine)
        }
    }

    /// Pulls `records?after=lastSeq` until an answer is empty, saves after each. Returns how many records it took in.
    @discardableResult
    private func pullOnce(generation mine: Int) async -> Int {
        guard let code = runCode, let key = runKey, let feed else { return 0 }
        crew.use(folder: crewFolder)
        ledger.use(folder: feed.coordinator.sessionFolder)
        var total = 0, rounds = 0, count = 0
        repeat {
            let cursor = crew.lastSeq
            guard let (data, status) = await call(code: code, key: key, path: ["records"], query: CrewRules.recordsQuery(after: cursor), method: "GET"),
                  mine == generation, (200..<300).contains(status), let answer = CrewRules.decodeRecords(data) else { return total }
            // Every kind goes into the mirror (ledger.jsonl). The answer repeats the newest rows on purpose (a row that committed late can sit
            // below the cursor), so only rows past the cursor count as news, or this loop would never see an empty answer (S2).
            ledger.mirror(data)
            count = LedgerRules.newCount(seqs: LedgerRules.seqs(in: data), cursor: cursor)
            if count > 0 { refreshQueued() }
            total += count
            rounds += 1
            crew.apply(answer.records, last: answer.last)
        } while CrewRules.pullContinues(lastCount: count, rounds: rounds)
        return total
    }

    // MARK: The Mac as a producer (session-ledger.md L2, L4)

    /// The recorder's own state, read now (no model, no debounce).
    private func noteRecStateNow() {
        guard running, let c = feed?.coordinator else { return }
        let elapsed = c.recordingElapsed().map { Int64(($0 * 1000).rounded()) }
        noteRecState(recording: c.isRecording, paused: c.isRecordingPaused, elapsedMs: elapsed)
    }

    /// Recording state changes become rec.start / rec.pause / rec.resume / rec.stop in the outbox, then go to the service in order, each
    /// the moment it happens and each as its own event (a stop and a start close together are two events). The same client id on a retry
    /// makes the same event, so a flaky link never duplicates one.
    private func noteRecState(recording: Bool, paused: Bool, elapsedMs: Int64?) {
        guard !ending else { return }
        let now = LedgerRules.recState(recording: recording, paused: paused)
        if let e = elapsedMs { lastElapsedMs = e }
        let kinds = LedgerRules.transitions(from: recSeen, to: now)
        recSeen = now
        guard !kinds.isEmpty else { return }
        enqueueRec(kinds, now: now, elapsedMs: elapsedMs ?? (now == .off ? lastElapsedMs : nil))
    }

    private func enqueueRec(_ kinds: [String], now: LedgerRules.RecState, elapsedMs: Int64?) {
        let at = Self.nowMs
        if kinds.contains("rec.start") { pauseClock.reset() }
        pauseClock.advance(to: now, nowMs: at)
        ledger.use(folder: feed?.coordinator.sessionFolder)
        if let code = runCode, let key = runKey { ledger.enter(LiveTruthRules.Room(code: code, hostKey: key)) }
        let takeNo = kinds.contains("rec.start") ? ledger.takes + 1 : max(1, ledger.takes)
        let file = feed?.coordinator.recorder?.recordingURL?.lastPathComponent
        ledger.enqueue(LedgerRules.items(for: kinds, takeMs: elapsedMs.map { Int($0) }, takeNo: takeNo, macAt: at, file: file) { UUID().uuidString })
        if kinds.contains("rec.start") { roomTakes.began(cid: ledger.outbox.last { $0.kind == "rec.start" }?.cid) }
        if crew.rooms, kinds.contains("rec.start") {
            crew.use(folder: crewFolder)   // a recording with no pull during it still gets its folder
        }
        if kinds.contains("rec.start") { startTakeSection(takeNo: takeNo) }
        if kinds.contains("rec.stop") { roomTakes.ended(); resetSections() }
        flushLedgerOutbox()
    }

    /// The take number the notes of this moment belong to: the open take's, nil with nothing recording.
    var currentTakeNo: Int? { recSeen == .running || recSeen == .paused ? max(1, ledger.takes) : nil }

    /// Takes begun so far this session (the console's notes box says "restarts" once there has been one).
    var takesSoFar: Int { ledger.takes }

    // MARK: Sections (sections.md SC5 to SC8; live-truth D)

    /// A take ended: no section carries over (a section never spans takes).
    private func resetSections() {
        sectionNow = nil; sectionStartMs = nil; lastAutoSectionAt = nil; lastAutoSection = nil; sectionCount = 0
    }

    /// A take began: its first section starts at 0. The queued one (SC26, asked for here or on the crew page) is it; else one named after
    /// whoever is on air, else "Part N". Every take has one.
    private func startTakeSection(takeNo: Int) {
        refreshQueued()
        if let q = sectionQueued {
            // The service turns the queue into this take's first section at the rec.start (the queue item went out before it). Nothing else is
            // sent, and no slip window is opened: a presenter change soon after starts a new section, it never renames the person's.
            sectionQueued = nil
            sectionCount += 1; sectionNow = q.name; sectionStartMs = 0
            lastAutoSectionAt = nil; lastAutoSection = nil
            return
        }
        let on = PresenterRTC.shared.onAirSlot.flatMap { slot in PresenterRTC.shared.presenters.first { $0.slot == slot } }
        let who = on.map { SectionRules.Presenter(slot: $0.slot, name: $0.name) }
        if case .start(let name, let slot) = SectionRules.openingAction(onAir: who, part: takeNo) {
            enqueueSection(eid: SectionRules.newEid(), name: name, slot: slot == 0 ? nil : slot, source: .auto, takeMs: 0, takeNo: takeNo)
            lastAutoSectionAt = ProcessInfo.processInfo.systemUptime
        }
    }

    /// The queue as it is now: what this Mac has not sent yet, else what the ledger mirror holds (a section queued on the crew page shows here too).
    private func refreshQueued() {
        let next = SectionRules.currentQueue(mirror: SectionRules.queued(ledgerText: ledger.mirrorText()),
                                             outbox: LedgerRules.queuedSection(in: ledger.outbox))
        if next != sectionQueued { sectionQueued = next }
    }

    private func enqueueSection(eid: String, name: String, slot: Int?, source: SectionRules.Source, takeMs: Int?, takeNo: Int) {
        ledger.use(folder: feed?.coordinator.sessionFolder)
        sectionCount += 1
        sectionNow = name
        sectionStartMs = takeMs
        if source == .auto { lastAutoSection = (eid, slot, takeMs, takeNo) }
        ledger.enqueue([LedgerRules.sectionItem(eid: eid, name: name, source: source, slot: slot, takeMs: takeMs, takeNo: takeNo,
                                                macAt: Self.nowMs, cid: UUID().uuidString)])
        flushLedgerOutbox()
    }

    /// Starts a section (the host's button, key N, ⌃⌥⌘N). Recording: now. Not recording: it is queued and becomes the first section of the take
    /// the moment recording starts, the same as on the crew page (SC26); asking again replaces the queue. `name` empty: the default "Section N".
    /// Answers the name used, empty when nothing started or was queued.
    @discardableResult
    func startSection(name: String, slot: Int? = nil, source: SectionRules.Source = .manual) -> String {
        let recording = recSeen == .running || recSeen == .paused
        if SectionRules.startsNow(recording: recording) {
            let used = SectionRules.name(typed: name, existing: sectionCount)
            let takeNo = max(1, ledger.takes)
            let elapsed = feed.map { $0.model().elapsed(Date()) }.flatMap { $0 }.map { Int(($0 * 1000).rounded()) }
            enqueueSection(eid: SectionRules.newEid(), name: used, slot: slot, source: source, takeMs: elapsed, takeNo: takeNo)
            return used
        }
        guard source == .manual, !ending else { return "" }
        ledger.use(folder: feed?.coordinator.sessionFolder)
        let existing = SectionRules.sections(ledgerText: ledger.mirrorText()).count
        let used = SectionRules.name(typed: name, existing: existing)
        ledger.enqueue([LedgerRules.queuedSectionItem(eid: SectionRules.newEid(), name: used, slot: slot, takeNo: ledger.takes + 1,
                                                      macAt: Self.nowMs, cid: UUID().uuidString)])
        refreshQueued()
        flushLedgerOutbox()
        return used
    }

    /// The on-air presenter changed (from `CoordinatorController+Sections`): start, or rename the one a slip just made (SC5).
    func presenterChanged(prev: SectionRules.Presenter?, next: SectionRules.Presenter?) {
        let recording = recSeen == .running || recSeen == .paused
        let now = ProcessInfo.processInfo.systemUptime
        switch SectionRules.autoAction(prev: prev, next: next, lastAutoAt: lastAutoSectionAt, now: now, recording: recording,
                                       enabled: SectionSettings.autoStart) {
        case .none: return
        case .start(let name, let slot):
            lastAutoSectionAt = now
            let takeNo = max(1, ledger.takes)
            let elapsed = feed.map { $0.model().elapsed(Date()) }.flatMap { $0 }.map { Int(($0 * 1000).rounded()) }
            enqueueSection(eid: SectionRules.newEid(), name: name, slot: slot, source: .auto, takeMs: elapsed, takeNo: takeNo)
        case .renameLast(let name, let slot):
            guard let last = lastAutoSection else { return }
            lastAutoSectionAt = now
            ledger.use(folder: feed?.coordinator.sessionFolder)
            sectionNow = name
            lastAutoSection = (last.eid, slot, last.startMs, last.takeNo)
            // A rename is a new version of the same section: the same start, the whole state again.
            ledger.enqueue([LedgerRules.sectionItem(kind: "section.edit", eid: last.eid, name: name, source: .auto, slot: slot,
                                                    takeMs: last.startMs, takeNo: last.takeNo, macAt: Self.nowMs, cid: UUID().uuidString)])
            flushLedgerOutbox()
        }
    }

    /// Sends what is waiting, oldest first; the first one that does not get through stops the line (the next call tries it again).
    private func flushLedgerOutbox() {
        guard running, roomReady, !outboxFlushing, !ledger.outbox.isEmpty else { return }
        let mine = generation
        Task { [weak self] in await self?.flushOutbox(generation: mine) }
    }

    private func flushOutbox(generation mine: Int) async {
        guard running, roomReady, !outboxFlushing, let code = runCode, let key = runKey else { return }
        outboxFlushing = true
        defer { outboxFlushing = false }
        while mine == generation, let item = ledger.outbox.first {
            guard let body = LedgerRules.eventBody(item),
                  let (data, status) = await call(code: code, key: key, path: ["event"], json: body),
                  LedgerRules.settles(status: status, kind: item.kind, data: data) else { return }
            if (200..<300).contains(status) {
                if item.kind == "rec.start" { keepTakeNo(from: data, for: item) }
                if item.kind == "section.start" { adoptEid(from: data, for: item) }
            } else {
                log("The service refused a \(item.kind) (\(status)); it is left out.")
            }
            ledger.settle(cid: item.cid)
        }
    }

    /// The service had already made this section (the take's opening): later renames and the section running now use its eid.
    private func adoptEid(from data: Data, for item: LedgerRules.OutboxItem) {
        guard let old = item.eid, let stored = LedgerRules.storedEid(inAnswer: data), stored != old else { return }
        ledger.renaming(eid: old, to: stored)
        if lastAutoSection?.eid == old { lastAutoSection?.eid = stored }
    }

    /// The service numbered the take it just stored (`take_no`): kept against the take's file in `session.json`, and the count follows it.
    private func keepTakeNo(from data: Data, for item: LedgerRules.OutboxItem) {
        guard let n = LiveTruthRules.takeNo(inAnswer: data) else { return }
        ledger.adoptTakeNo(n)
        roomTakes.numbered(n, cid: item.cid)
        guard let folder = ledger.folder(of: item), let file = item.file ?? feed?.coordinator.recorder?.recordingURL?.lastPathComponent else { return }
        var meta = SessionMetadata.load(in: folder)
        meta.takes = LiveTruthRules.setting(meta.takes ?? [], file: file, takeNo: n)
        meta.save(in: folder)
    }

    // MARK: The heartbeat (live-truth A)

    /// `POST .../ping` every 5 s while the room runs: the service judges the host by the last call it heard.
    private func pingLoop(generation mine: Int) async {
        while !Task.isCancelled, mine == generation {
            try? await Task.sleep(nanoseconds: UInt64(LiveTruthRules.pingInterval * 1e9))
            guard !Task.isCancelled, mine == generation else { return }
            guard roomReady, let code = runCode, let key = runKey else { continue }
            _ = await call(code: code, key: key, path: LiveTruthRules.pingPath, json: LiveTruthRules.pingBody(state: recSeen, takeNo: ledger.takes), timeout: 4)
        }
    }

    // MARK: The end of a session (End session and quit; live-truth A)

    /// Final snapshot, `rec.stop` if a take was open (the take itself is finished by the caller first), the outbox flushed. The room is closed
    /// by the caller AFTER this returns. Every step is one call; quit bounds the whole thing (`LiveTruthRules.quitWait`).
    func finishForEnd() async {
        guard running, roomReady else { return }
        let mine = generation
        ending = true
        // A take the console still says is rolling is stopped here: the stop must reach the service before the room closes.
        if recSeen == .running || recSeen == .paused {
            let kinds = LiveTruthRules.forcedStop(from: recSeen)
            recSeen = .off
            enqueueRec(kinds, now: .off, elapsedMs: lastElapsedMs)
        }
        await publishTask?.value
        guard mine == generation else { return }
        _ = await publishOnce(force: true, generation: mine)
        while outboxFlushing, mine == generation { try? await Task.sleep(nanoseconds: 40_000_000) }
        await flushOutbox(generation: mine)
    }

    // MARK: Audience reactions (K9.3, K9.4)

    /// A pull of the closed buckets, soon. Pulls run one at a time; one asked for meanwhile runs again once when it ends.
    private func requestReactionsPull(readSet: Bool = false) {
        guard running, roomReady else { return }
        if reactionsPulling { reactionsAgain = true; return }
        reactionsPulling = true
        let mine = generation
        Task { [weak self] in
            guard let self else { return }
            if readSet { await self.readReactionSet(generation: mine) }
            repeat {
                self.reactionsAgain = false
                await self.pullReactions(generation: mine, final: false)
            } while self.reactionsAgain && mine == self.generation
            self.reactionsPulling = false
        }
    }

    /// Greenroom Rooms: the 10-second totals as they stand, into the session folder\u{2019}s `reactions.json`, after any pull
    /// under way.
    func pullReactionsNow() async {
        guard running, roomReady else { return }
        await pullReactions(generation: generation, final: false)
    }

    private func readReactionSet(generation mine: Int) async {
        guard let code = runCode, let key = runKey,
              let (data, status) = await call(code: code, key: key, path: ["reaction-set"], method: "GET"),
              mine == generation, (200..<300).contains(status),
              let chosen = ReactionsRules.decodeSet((try? JSONSerialization.jsonObject(with: data))) else { return }
        reactionStore.use(folder: feed?.coordinator.sessionFolder)
        reactionStore.set(chosen)
    }

    /// Pulls `reactions?after=lastT` until the answer says there is no more, saving after each; at End session also the open bucket.
    private func pullReactions(generation mine: Int, final: Bool) async {
        guard let code = runCode, let key = runKey, let feed else { return }
        reactionStore.use(folder: feed.coordinator.sessionFolder)
        var rounds = 0
        while rounds < ReactionsRules.maxRounds {
            guard let (data, status) = await call(code: code, key: key, path: ["reactions"], query: ReactionsRules.query(after: reactionStore.file.lastT), method: "GET"),
                  mine == generation, (200..<300).contains(status), let answer = ReactionsRules.decodeAnswer(data) else { return }
            rounds += 1
            reactionStore.apply(answer.buckets, last: answer.last, open: (final && !answer.more) ? answer.open : nil)
            if !answer.more { return }
        }
    }

    /// A note the host wrote on this Mac, sent to the service (it comes back through the pull). False when it did not go through,
    /// so the caller keeps it itself.
    func postHostNote(_ text: String, take: Double?) async -> Bool {
        guard running, roomReady, let code = runCode, let key = runKey,
              let body = CrewRules.noteBody(cid: UUID().uuidString, text: text, take: take) else { return false }
        let mine = generation
        guard let (data, status) = await call(code: code, key: key, path: ["note"], json: body), (200..<300).contains(status) else { return false }
        if mine == generation, let record = CrewRules.decodeRecordAnswer(data) {
            crew.use(folder: crewFolder)
            crew.apply([record], last: nil)
        }
        return true
    }

    /// The host changing or removing a note the service has. False when it did not go through.
    func changeHostNote(_ id: String, text: String?) async -> Bool {
        guard running, roomReady, let code = runCode, let key = runKey,
              let body = CrewRules.noteChangeBody(cid: UUID().uuidString, text: text) else { return false }
        let mine = generation
        guard let (data, status) = await call(code: code, key: key, path: ["note", id], json: body),
              (200..<300).contains(status) else { return false }
        if mine == generation, let record = CrewRules.decodeRecordAnswer(data) {
            crew.use(folder: crewFolder)
            crew.apply([record], last: nil)
        }
        return true
    }

    /// End session (K7.3): pull until nothing is left (at most 10 s), then tell the service the Mac has it all. Called before the room
    /// is closed.
    func finishCrewRecords() async {
        guard running, roomReady, let code = runCode, let key = runKey else { return }
        let mine = generation
        await pullChain?.value
        let started = Date()
        var count = 0
        repeat {
            count = await pullOnce(generation: mine)
        } while mine == generation && CrewRules.endPullContinues(lastCount: count, elapsed: Date().timeIntervalSince(started))
        await pullReactions(generation: mine, final: true)
        guard mine == generation, let body = CrewRules.doneBody(seq: crew.lastSeq) else { return }
        _ = await call(code: code, key: key, path: ["records", "done"], json: body)
        log("crew records saved up to \(crew.lastSeq)")
    }

    /// One host call: the host key on it, JSON or raw bytes (a picture) in the body. Nil when the service could not be reached.
    private func call(code: String, key: String, path: [String], query: [(String, String)] = [], method: String? = nil,
                      json: Data? = nil, raw: Data? = nil, timeout: TimeInterval = 15) async -> (Data, Int)? {
        guard let url = CoHostRules.url(origin: origin, code: code, path: path, query: query) else { return nil }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = method ?? ((json != nil || raw != nil) ? "POST" : "GET")
        request.timeoutInterval = timeout
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = json
        } else if let raw {
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = raw
        }
        guard let (data, response) = try? await session.greenroomData(for: request) else { return nil }
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static var nowMs: Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }

    private func log(_ text: String) {
        // Rooms: both ways end in session.log, so one line, with its name.
        if RoomsSurface.isOn, let coordinator = feed?.coordinator { return coordinator.log("Co-host: \(text)") }
        feed?.coordinator.log(text)
        WifiCamLog.line("Co-host: \(text)")
    }
}

// MARK: - The console model as plain values

extension StageConsoleModel {
    /// The values the snapshot is made from: the same ones this model draws (one source of truth, C1.3).
    func coHostInput(questionsLink: String?, macSound: Bool) -> CoHostRules.Input {
        var i = CoHostRules.Input()
        i.sessionName = sessionName
        i.recording = recording; i.paused = paused; i.countingDown = countingDown; i.saving = saving; i.takeBusy = takeBusy
        i.recordHelp = recordHelp; i.pauseHelp = pauseHelp; i.endHelp = endHelp
        i.endAsk = endAsk.map {
            CoHostRules.EndAskInput(stopsRecording: $0.kind == .stopRecording, title: $0.title, keep: $0.keep, confirm: $0.confirm,
                                    detail: $0.detail, startedAt: $0.startedAt)
        }
        i.phase = phase; i.code = code; i.knock = knock; i.presentation = presentation
        i.layoutCards = layoutCards; i.cameraShape = cameraShape.rawValue; i.slideCards = slideCards
        i.showJoinCard = showJoinCard; i.everyoneSees = everyoneSees; i.shownQuestion = shownQuestion
        i.questions = questions; i.moments = moments; i.questionsNote = questionsNote; i.questionsProblem = questionsProblem; i.questionsLink = questionsLink
        i.cameras = cameras; i.cameraNote = cameraNote; i.presenterConnected = presenterConnected
        i.presenterStats = presenterStats
        i.microphones = microphones; i.micSelection = micSelection; i.micName = micName
        i.macSound = macSound; i.recordsMacSound = sounds.contains { $0.kind == .macSound }
        i.phoneMic = sounds.first { $0.kind == .phoneMic }?.name
        i.projector = projector
        i.notesSaved = notesSaved; i.noteStamp = noteStamp
        i.clip = clip
        return i
    }
}

// MARK: - JPEG that fits

/// A picture as JPEG under a byte limit: the quality steps down, then the width halves.
enum JPEGFit {
    static func data(_ image: CGImage, maxWidth: CGFloat, maxBytes: Int) -> Data? {
        var width = min(CGFloat(image.width), maxWidth)
        for _ in 0..<3 {
            guard let scaled = scaled(image, width: width) else { return nil }
            for quality in CoHostRules.jpegQualities {
                if let data = encode(scaled, quality: quality), data.count <= maxBytes { return data }
            }
            width = (width / 2).rounded()
            if width < 64 { return nil }
        }
        return nil
    }

    private static func scaled(_ image: CGImage, width: CGFloat) -> CGImage? {
        if CGFloat(image.width) <= width { return image }
        let height = Int((CGFloat(image.height) * width / CGFloat(image.width)).rounded())
        guard let ctx = CGContext(data: nil, width: Int(width), height: max(1, height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: Int(width), height: max(1, height)))
        return ctx.makeImage()
    }

    private static func encode(_ image: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
