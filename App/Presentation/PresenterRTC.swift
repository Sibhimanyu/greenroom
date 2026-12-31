//
//  PresenterRTC.swift
//  Greenroom
//
//  The Mac's side of the presenter path of docs/specs/stage-webrtc.md. While Stage is the mode and a questions session
//  exists, this asks the service for a presenter code (`POST /api/stage/session`; S12: it is the questions code, and a
//  new questions code starts the run again), publishes the presenters who knock (`knock` / `knock-gone`) and answers
//  them (`allow` / `decline`), listens for
//  the presenter page's signals (SSE `stream?role=host`, polling when the stream is down) and hands them to one
//  `PresenterPeer`s. Up to four are let in together in every room screen mode (stage-webrtc S28; the
//  presenter's laptop too since 2026-12-20): one is on air and feeds the recording and the Projector, the others stand by and only the
//  host switches between them, at once. The decisions
//  (what a signal is, the host's state machine, retry waits, who is on air) are in `StageRTCRules` and `HotSwitchRules`; this
//  file is the plumbing.
//  Main actor for state; the network is async; libwebrtc lives in `PresenterPeer` on its own queue.
//
import Combine
import CoreImage
import Foundation

@MainActor
final class PresenterRTC: ObservableObject {
    static let shared = PresenterRTC()

    /// The code the presenter types at the service address, QuestionsRules.shortAddress (nil until the service gave one).
    @Published private(set) var presenterCode: String?
    @Published private(set) var link: StageHostLink.State = .noCode
    /// One short line when something is wrong (service unreachable, direct connection not made); nil when all is well.
    @Published private(set) var problem: String?
    /// The presenter on air whose connection dropped and is not back.
    @Published private(set) var drop = HotSwitchRules.Drop()
    /// Presenters waiting to be let in, oldest first (S12.4). Emptied when the run ends or restarts.
    @Published private(set) var knocks: [Knock] = []
    /// The presenters let in, in slot order (several only while this Mac draws the room screen). The Screen row's tiles come from them.
    @Published private(set) var presenters: [HotSwitchRules.Presenter] = []
    /// The slot whose picture feeds the recording and the room screen; nil when nobody is on air (the host picks).
    @Published private(set) var onAirSlot: Int?
    /// Presenters whose page left: their place is still theirs until it is removed or given to somebody else.
    @Published private(set) var away: [HotSwitchRules.Presenter] = []
    /// The slots whose screen is arriving now.
    @Published private(set) var picturedSlots: Set<Int> = []
    /// Day 13: what each laptop's page says about the audience screen. An older page says nothing.
    @Published private(set) var bigReports: [Int: StageBigReport] = [:]
    /// Day 27: the slots whose page can chat with the room.
    @Published private(set) var chatSlots: Set<Int> = []
    /// Who is in each slot, for the chat (`StageSeats`).
    private var seats = StageSeats()
    private var passes = HotSwitchRules.Passes()
    var chatHeard: ((StageChatWord, String) -> Void)?
    var chatters: [StageChatter] {
        chatSlots.sorted().compactMap { slot in
            seats.key(slot).map { StageChatter(slot: slot, seat: $0, name: seats.name(slot)) }
        }
    }

    func sayOnChat(_ words: String, seat: String) -> Bool {
        guard let chatter = chatters.first(where: { $0.seat == seat }), let peer = peers[chatter.slot] else { return false }
        peer.sendChat(words)
        return true
    }

    /// Day 28: pictures and videos of the chat (`RoomPresenterFiles`).
    var filesHeard: ((Int, StageFileEvent) -> Void)?
    func takesFiles(slot: Int) -> Bool { peers[slot]?.takesFiles == true }
    func sendFile(_ data: Data, binary: Bool, slot: Int) -> Bool { peers[slot]?.sendFile(data, binary: binary) == true }
    func filesBuffered(slot: Int) -> Int { peers[slot]?.filesBuffered ?? 0 }

    private func chatEvent(_ word: StageChatWord, slot: Int, link: UUID, generation mine: Int) {
        guard mine == generation, peers[slot] != nil, seats.isLink(slot, link) else { return }
        // Night 4: the page says how its logo card is doing. Rooms only, to the session log, nothing else reads it.
        if case .ack(let id) = word, let status = StageChatRules.pageStatus(ack: id) {
            if CoordinatorController.shared?.roomIsOpen == true,
               let line = statusBudget.take(status, slot: slot, now: ProcessInfo.processInfo.systemUptime) {
                CoordinatorController.sessionLog("Presenter page: \(line)")
            }
            return
        }
        if case .can(true, let page) = word { seats.chats(slot, page: page) }
        guard let seat = seats.key(slot) else { return }
        if case .can(let on, _) = word { if on { chatSlots.insert(slot) } else { chatSlots.remove(slot) } }
        chatHeard?(word, seat)
    }

    /// Which laptop a room chose for the audience screen (nil: this Mac's), and what goes beside its slides.
    struct LaptopScreen: Equatable { var chosen: Int?; var ask = 0; var chat: [StageSideLine] = []; var cards = RoomOverlayRules.Show() }
    /// nil outside a room: no page is told anything about it.
    private var laptopScreen: LaptopScreen?

    /// Day 31: whether a presenter joining now would be given the audience screen; nil until a room says.
    private var laptopWanted: Bool?

    func laptopNext(_ wanted: Bool) {
        guard wanted != laptopWanted else { return }
        laptopWanted = wanted
        postMode()
    }

    func setLaptopScreen(_ next: LaptopScreen?) {
        if next == nil && laptopWanted == true { laptopNext(false) }
        guard next != laptopScreen else { return }
        laptopScreen = next
        for (slot, peer) in peers { peer.setBig(wish(slot: slot)) }
    }

    /// Day 29: the reactions for that laptop\u{2019}s page to draw.
    func sendLaptop(slot: Int, _ words: String) { peers[slot]?.sendLaptop(words) }

    /// Day 18: what the room is recording and which laptop's screen it shows. Said only where `laptopScreen` is (a room).
    struct RoomTake: Equatable { var recording = false; var keeps = false; var shownSlot: Int?; var separate = false; var mode = RoomRecordingMode.auto }
    private var roomTake = RoomTake()

    func setRoomTake(_ next: RoomTake) {
        guard next != roomTake else { return }
        roomTake = next
        for (slot, peer) in peers { peer.setBig(wish(slot: slot)) }
    }

    private func wish(slot: Int) -> StageBigWish? {
        laptopScreen.map {
            StageBigWish(want: $0.chosen == slot, ask: $0.ask, chat: $0.chosen == slot ? $0.chat : [],
                         cards: $0.chosen == slot ? $0.cards : .init(),
                         room: .make(recording: roomTake.recording, keeps: roomTake.keeps, shown: roomTake.shownSlot == slot,
                                     separate: roomTake.separate, mode: roomTake.mode))
        }
    }

    private let origin: String
    private let session: URLSession
    private let streamSession: URLSession
    private var running = false
    private var generation = 0
    private var loop: Task<Void, Never>?
    private var questionsWatch: AnyCancellable?
    private var deckWatch: AnyCancellable?
    private var peers: [Int: PresenterPeer] = [:]
    /// Slots whose connection is up (ICE), for the link line when the host switches to one.
    private var connectedSlots: Set<Int> = []
    private var statusBudget = StageStatusBudget()
    /// The name a knock gave, kept from the Allow until the presenter has joined: knock id -> slot and name.
    private var allowing: [String: (slot: Int, name: String, at: TimeInterval)] = [:]
    private var placeWatch: AnyCancellable?
    private var place = HopProjector.shared.place
    private var connectTimer: Task<Void, Never>?
    /// Runs while ICE has been `disconnected` and the card is not up yet (S18.5: only a drop that lasts shows it).
    private var cardTimer: Task<Void, Never>?
    private var sendChain: Task<Void, Never>?
    private var lastSeq = 0
    /// Rides through a Wi-Fi change (stage-mode S18): cuts the waiting stream and the backoff when the network returns.
    private lazy var kick = NetworkKick(onLost: { [weak self] in self?.networkLost() }, onBack: { [weak self] in self?.networkBack() })
    /// Since when the service has been unreachable (uptime seconds), nil while it answers.
    private var failingSince: TimeInterval?
    static let unreachableLine = "Can\u{2019}t reach the presenter service. Trying again."
    private var audienceCode: String?
    private var runKey: String?
    /// The service forgot the room (a restart) but the code is still ours: the code stays on screen while the room is made
    /// again under it (S22). `recreateFailures` counts the tries that failed since, for the wait before the next.
    private var roomMissing = false
    private var recreateFailures = 0
    /// When the presenter's `joined` arrived (uptime seconds): the Mac's join-to-first-picture line counts from it.
    private var joinedAt = ProcessInfo.processInfo.systemUptime

    init(origin: String = QuestionsRules.serviceOrigin) {
        self.origin = origin
        let normal = URLSessionConfiguration.ephemeral
        normal.timeoutIntervalForRequest = 15
        session = URLSession(configuration: normal)
        let live = URLSessionConfiguration.ephemeral
        // The service sends a keep-alive every 5 s, so 45 s of silence means the stream is dead even if it was never closed
        // (a stage room re-made on the service can leave the old stream open and silent; knocks then never arrive).
        live.timeoutIntervalForRequest = StageSignalRules.streamIdleTimeout
        live.timeoutIntervalForResource = 24 * 3600
        streamSession = URLSession(configuration: live)
    }

    // MARK: Lifecycle

    /// Stage mode entered (after the questions session was asked for): follows the session's code.
    func start() {
        guard !running else { return }
        running = true
        attachHop()
        place = HopProjector.shared.place
        placeWatch = HopProjector.shared.$place.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] p in self?.placeChanged(p) }
        kick.attach()
        questionsWatch = QuestionsService.shared.$teamCode
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.questionsChanged() }
        questionsChanged()
    }

    /// The session ended and the service closed the room (which ends the presenter's stage room too): start the run over
    /// on the same code, so the next session finds a presenter code ready.
    func restart() {
        guard running, let c = QuestionsService.shared.credentials else { return }
        beginRun(audience: c.teamCode, key: c.hostKey)
    }

    /// Stage mode left: the connection closes and the files the presenter brought are deleted. (The service forgets
    /// the presenter code with the questions session.)
    func stop() {
        guard running else { return }
        running = false
        questionsWatch = nil
        placeWatch = nil
        kick.detach()
        endRun()
        HopProjector.shared.reset()
        try? FileManager.default.removeItem(at: PresenterPeer.folder)
    }

    /// Allow or decline the presenter who knocked (S12.13). The knock leaves the list once the service took the answer;
    /// an allow is then followed by the usual `joined` and offer.
    /// `refused`, when given, hears why nobody was let in (true: all four places are taken) and `problem` is left alone.
    func allow(_ id: String, refused: ((_ full: Bool) -> Void)? = nil) { answer(id, allow: true, refused: refused) }
    func decline(_ id: String) { answer(id, allow: false) }

    /// The slot an Allow would give right now (nil: all four are taken), for the knock card's button words.
    var slotForNextAllow: Int? {
        var taken = Set(presenters.map(\.slot))
        // In a room, a place just given is taken too: two let in together must not get the same one.
        if CoordinatorController.shared?.roomIsOpen == true {
            let now = ProcessInfo.processInfo.systemUptime
            taken = HotSwitchRules.taken(joined: taken, allowed: allowing.values.map { ($0.slot, $0.at) }, now: now)
            // Somebody reloading keeps their place, unless there is no other.
            if let free = HotSwitchRules.slotForAllow(place: place, occupied: taken.union(passes.reserved(now: now))) {
                return free
            }
        }
        return HotSwitchRules.slotForAllow(place: place, occupied: taken)
    }

    private func answer(_ id: String, allow: Bool, refused: ((_ full: Bool) -> Void)? = nil) {
        guard running, let code = presenterCode, let c = QuestionsService.shared.credentials,
              let url = StageSignalRules.url(origin: origin, path: [code, "admit"]) else { return }
        let knock = knocks.first { $0.id == id }
        // A presenter takes a slot (the lowest free one while several may be in); a hop device does not.
        var slot: Int?
        if allow, knock?.isHop != true {
            guard let free = slotForNextAllow else {
                if let refused { refused(true) } else { problem = HotSwitchRules.fullTitle + "." }
                return
            }
            slot = free
            allowing[id] = (free, knock?.label ?? "", ProcessInfo.processInfo.systemUptime)
        }
        let mine = generation, key = c.hostKey, session = self.session
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = StageSignalRules.admitBody(id: id, allow: allow, slot: slot, mode: RoomScreenChoice.mode(place: place))
        Task { [weak self] in
            let status = (try? await session.greenroomData(for: request)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode } ?? 0
            guard let self, mine == self.generation else { return }
            if !StageSignalRules.admitRemovesKnock(status: status) || !allow { self.allowing[id] = nil }
            if StageSignalRules.admitRemovesKnock(status: status) {
                // Somebody new has the place: whoever was away from it is out.
                if let slot { self.away.removeAll { $0.slot == slot } }
                self.knocks = StageKnockRules.removing(id, from: self.knocks)
                self.log("knock \(allow ? "allowed" : "declined") (\(status))")
            } else if let refused {
                refused(false)
            } else {
                self.problem = "That didn\u{2019}t go through. Check the connection."
            }
        }
    }

    /// The host removes the presenter (S10.17): the peer closes, the service kills that presenter's token (`kick`: the page hears
    /// `bye` `removed`, and a reload has to knock again and be allowed), and the screen slot shows the calm card.
    /// `slot`: which presenter (the one on air when left out, or slot 1).
    func removePresenter(slot wanted: Int? = nil) {
        let slot = wanted ?? onAirSlot ?? 1
        guard running, let code = presenterCode, let c = QuestionsService.shared.credentials,
              let url = StageSignalRules.url(origin: origin, path: [code, "kick"]) else { return }
        seats.removed(slot)
        passes.forget(slot)
        letGo(slot: slot)
        away.removeAll { $0.slot == slot }
        log("presenter \(slot) removed")
        postKick(url: url, key: c.hostKey, body: StageSignalRules.kickPresenterBody(slot: slot, reason: "removed"), failure: "The presenter could not be removed for good. Check the connection.")
    }

    /// One presenter is no longer in: its connection closes, it leaves the row, and if it was on air the screen slot shows the
    /// calm card (nobody takes its place by themselves: the host picks).
    private func letGo(slot: Int) {
        let wasOnAir = slot == onAirSlot
        dropPeer(slot: slot)
        PresenterSoundCore.shared.forget(slot: slot)
        connectedSlots.remove(slot)
        drop.gone(slot)
        seats.left(slot)
        presenters.removeAll { $0.slot == slot }
        if wasOnAir {
            onAirSlot = HotSwitchRules.onAirAfterLeave(current: onAirSlot, left: slot)
            move(.bye)
            PresentationFeed.shared.presenterDisconnected()
        }
    }

    private func postKick(url: URL, key: String, body: Data, failure: String?) {
        let mine = generation, session = self.session
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        Task { [weak self] in
            let status = (try? await session.greenroomData(for: request)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode } ?? 0
            guard let self, mine == self.generation, status != 200, let failure else { return }
            self.problem = failure
        }
    }

    // MARK: Several presenters (stage-webrtc S28)

    /// The host picked a presenter in the Screen row (or pressed its number key): it goes on air at once, no reconnect. The one that was
    /// on air stands by. The recording and the Projector follow, because they only ever read the feed.
    func putOnAir(_ slot: Int) {
        guard running else { return }
        let next = HotSwitchRules.onAirAfterPick(current: onAirSlot, picked: slot, inRoom: Set(presenters.map(\.slot)))
        guard let next, next != onAirSlot else { return }
        let old = onAirSlot
        onAirSlot = next
        if let old { drop.back(old) }
        log("presenter \(next) is on air now\(old.map { " (presenter \($0) stands by)" } ?? "")")
        PresentationFeed.shared.presenterRejoined()   // the old picture goes; the new one replays its words and its last frame
        move(.presenterJoined)
        if connectedSlots.contains(next) { move(.iceConnected) }
        refreshRoles()
        let incoming = peers[next]
        watchDeck(incoming)
        if let old, let outgoing = peers[old] { outgoing.setOnAir(false) { incoming?.setOnAir(true) } } else { incoming?.setOnAir(true) }
    }

    /// A presenter's newest picture, for its tile in the Screen row.
    func latestFrame(slot: Int) -> CIImage? { peers[slot]?.latestFrame }

    /// Tells every page whether it stands by (nil: one presenter is the rule).
    private func refreshRoles() {
        for (slot, p) in peers { p.setStandby(HotSwitchRules.standbyFlag(slot: slot, onAir: onAirSlot, place: place)) }
    }

    private func placeChanged(_ next: HopRules.Place) {
        place = next
        guard running else { return }
        postMode()
        refreshRoles()
    }

    /// S29: tells the service the Room screen mode, so a page that knocks or reloads learns its flow before it shows any step
    /// (the connected pages hear it in `caps`). Best effort: the next admit and the next room both carry it too.
    private func postMode() {
        guard let code = presenterCode, let c = QuestionsService.shared.credentials,
              let url = StageSignalRules.url(origin: origin, path: [code, "mode"]) else { return }
        let mode = RoomScreenChoice.mode(place: place)
        log("room screen mode \(mode.rawValue)\(laptopWanted == true ? ", audience screen on a laptop" : ""), told to the service")
        postKick(url: url, key: c.hostKey, body: StageSignalRules.modeBody(mode, laptop: laptopWanted), failure: nil)
    }

    private func watchDeck(_ p: PresenterPeer?) {
        deckWatch = nil
        guard let p else { return }
        deckWatch = PresentationFeed.shared.$status
            .compactMap { status -> Int? in if case .slides(_, let count) = status { return count }; return nil }
            .removeDuplicates()
            .sink { [weak p] count in p?.sendDeck(count: count) }
    }

    /// The hop device's ends (docs/specs/stage-hop.md): its signals go out marked for it, and the host's Remove or a switch back
    /// to this Mac ends its visit at the service (`kick` with role hop), so its page shows why it ended.
    private func attachHop() {
        let hop = HopProjector.shared
        hop.sendSignal = { [weak self] payload in
            guard let self else { return }
            self.send(payload, generation: self.generation, toHop: true)
        }
        hop.endHop = { [weak self] reason in self?.endHop(reason) }
        hop.closeWindow = { RoomScreen.closeForHop() }
    }

    private func endHop(_ reason: HopRules.EndReason) {
        guard running, let code = presenterCode, let c = QuestionsService.shared.credentials,
              let url = StageSignalRules.url(origin: origin, path: [code, "kick"]) else { return }
        let key = c.hostKey, session = self.session
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = StageSignalRules.kickHopBody(reason: reason)
        Task { _ = try? await session.greenroomData(for: request) }
    }

    private func questionsChanged() {
        guard running else { return }
        if let c = QuestionsService.shared.credentials {
            switch QuestionsRules.teamCodeChange(heldKey: loop == nil ? nil : runKey, heldCode: audienceCode, nowKey: c.hostKey, nowCode: c.teamCode) {
            case .none: break
            case .followInPlace:
                // New code, same session: whoever is let in stays connected; only the way in changed.
                audienceCode = c.teamCode
                if presenterCode != nil { presenterCode = c.teamCode }
            case .restart: beginRun(audience: c.teamCode, key: c.hostKey)
            }
        } else {
            endRun()
        }
    }

    private func endRun() {
        generation += 1
        loop?.cancel(); loop = nil
        dropAllPeers()
        PresentationFeed.shared.presenterCleared()   // this session's presenter is gone for good: no old picture, no "disconnected"
        audienceCode = nil; runKey = nil; presenterCode = nil; problem = nil; failingSince = nil; lastSeq = 0; knocks = []
        roomMissing = false; recreateFailures = 0
        HopProjector.shared.reset()   // the session is over: the audience screen is back on this Mac for the next one
        move(.codeLost)
    }

    /// `sameSession`: the service lost our code (a restart) and the same presenter will be back; otherwise it is a new session, which
    /// starts with nobody connected and nothing on screen.
    private func beginRun(audience: String, key: String, sameSession: Bool = false) {
        let hadPresenter = !peers.isEmpty
        generation += 1
        let mine = generation
        loop?.cancel()
        dropAllPeers()
        if !sameSession { PresentationFeed.shared.presenterCleared(); HopProjector.shared.reset() } else { HopProjector.shared.roomLost(); if hadPresenter { PresentationFeed.shared.presenterDisconnected() } }
        // The same session with a code in hand keeps showing it: only the room behind it is made again (S22).
        let keptCode = sameSession ? presenterCode : nil
        // Codes carried over from a crash: the room behind them is kept, not reset, so those let in stay.
        let carried = runKey != key && QuestionsService.shared.carriedOn
        audienceCode = audience; runKey = key; presenterCode = keptCode; problem = nil; failingSince = nil; lastSeq = 0; knocks = []
        roomMissing = keptCode != nil || carried; recreateFailures = 0
        move(.codeLost)
        loop = Task { [weak self] in await self?.run(generation: mine, audience: audience, key: key) }
    }

    private func move(_ event: StageHostLink.Event) {
        let next = StageHostLink.reduce(link, event)
        if next != link { link = next }
    }

    // MARK: The loop

    private func run(generation mine: Int, audience: String, key: String) async {
        var failures = 0
        while !Task.isCancelled, mine == generation {
            // 1. a presenter code
            var code = presenterCode
            if code == nil || roomMissing {
                // The room is gone (a restart of the service): make it again under the SAME code, with {resume}, so a room that
                // turns out to exist is left alone. A Wi-Fi switch cuts the request instead of letting it wait out its timeout.
                let recovering = roomMissing
                let made = await kick.interruptible { [self] in await createSession(audience: audience, key: key, resume: recovering) }
                guard mine == generation else { return }
                if made.kicked { failures = StageSignalRules.failuresAfterNetworkChange(failures, reconnects: true); continue }
                let result = made.value ?? (nil, 0)
                if let got = result.0, let madeCode = got.code {
                    let resend = StageRecoveryRules.presenterResend(got)
                    if recovering { log("the room is back under code \(madeCode)\(got.existed == true ? " (the service still had it)" : "")") }
                    presenterCode = madeCode; problem = nil; failingSince = nil; failures = 0; roomMissing = false; recreateFailures = 0
                    if resend.resetSequence { lastSeq = 0 }
                    if resend.clearKnocks { knocks = [] }
                    move(.codeReady)
                    if laptopWanted != nil { postMode() }   // a room made again has not heard it
                    code = madeCode
                } else {
                    failures += 1
                    reachFailed()
                    if recovering {
                        recreateFailures += 1
                        let wait = StageRecoveryRules.delay(attempt: recreateFailures)
                        log(StageRecoveryRules.logLine(what: "Presenter", attempt: recreateFailures - 1, status: result.1, waiting: wait))
                        if await kick.nap(wait) { recreateFailures = 0 }
                    } else {
                        log("could not get a presenter code (\(result.1 == 0 ? "no answer" : "the service said \(result.1)"))")
                        if await kick.nap(StageSignalRules.retryDelay(failures: failures)) { failures = StageSignalRules.failuresAfterNetworkChange(failures, reconnects: true) }
                    }
                    continue
                }
            }
            guard let code else { continue }
            // 2. the signals: the live stream, then polling while it is down
            let heard = await kick.interruptible { [self] in await listen(code: code, key: key, generation: mine) }
            guard !Task.isCancelled, mine == generation else { return }
            // The network changed under a stream or a poll: open the stream again at once, with the waits from the start.
            if heard.kicked { failures = StageSignalRules.failuresAfterNetworkChange(failures, reconnects: true); continue }
            guard let outcome = heard.value else { continue }
            if outcome == .ended { failures = 0; try? await Task.sleep(nanoseconds: UInt64(StageSignalRules.reconnectAfterClose * 1e9)); continue }
            switch outcome {
            case .gone:
                // The service forgot the room (restart, expiry): make it again under the same code, at once (S22). The code
                // stays shown; the presenter's page knocks again by itself.
                let hadPresenter = !peers.isEmpty
                knocks = []; dropAllPeers(); move(.codeLost)
                HopProjector.shared.roomLost()
                if hadPresenter { PresentationFeed.shared.presenterDisconnected() }
                roomMissing = true; recreateFailures = 0
                log("the service no longer has the room; \(StageRecoveryRules.logLine(what: "Presenter", attempt: 0, status: nil, waiting: 0))")
                continue
            case .dropped: failures += 1; reachFailed()
            case .ended: failures = 0
            }
            if await kick.nap(StageSignalRules.retryDelay(failures: failures)) { failures = StageSignalRules.failuresAfterNetworkChange(failures, reconnects: true) }
        }
    }

    // MARK: A change of network (stage-mode S18)

    /// The service did not answer. Once that has lasted `outageWarnAfter` (or at once when the Mac has no network at all) the host
    /// gets a line; a blink shorter than that does not.
    private func reachFailed() {
        let now = ProcessInfo.processInfo.systemUptime
        if failingSince == nil { failingSince = now }
        if kick.isOffline || StageSignalRules.outageIsLong(since: failingSince, now: now) {
            problem = NetworkChangeRules.line(own: Self.unreachableLine, offline: kick.isOffline)
        }
    }

    private func reachOK() {
        failingSince = nil
        problem = NetworkChangeRules.clearing(problem, own: Self.unreachableLine)
    }

    private func networkLost() {
        guard running, presenterCode != nil || audienceCode != nil else { return }
        problem = NetworkChangeRules.noNetworkLine
    }

    private func networkBack() {
        guard running else { return }
        problem = NetworkChangeRules.clearing(problem, own: Self.unreachableLine)
        reopening.trouble()
        log("the network changed; reconnecting at once")
    }

    private var reopening = StreamReopenLog(quiet: RoomsSurface.isOn)

    private enum Outcome { case gone, dropped, ended }

    /// `POST /api/stage/session`: the answer (nil when it failed) and the status (0 = no answer at all), for the log.
    private func createSession(audience: String, key: String, resume: Bool) async -> (StageRecoveryRules.Made?, Int) {
        guard let url = StageSignalRules.url(origin: origin, path: ["session"]) else { return (nil, 0) }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = StageRecoveryRules.presenterBody(code: audience, resume: resume, mode: RoomScreenChoice.mode(place: place))
        guard let (data, response) = try? await session.greenroomData(for: request) else { return (nil, 0) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { return (nil, status) }
        return (StageRecoveryRules.decodePresenterMade(data), status)
    }

    /// Streams until it ends, then (if it failed rather than ended) polls for a while.
    private func listen(code: String, key: String, generation mine: Int) async -> Outcome {
        switch await stream(code: code, key: key, generation: mine) {
        case .gone: return .gone
        case .ended: return .ended
        case .dropped:
            var polls = 0
            while !Task.isCancelled, mine == generation, polls < StageSignalRules.pollsBeforeStreamRetry {
                switch await poll(code: code, key: key, generation: mine) {
                case .gone: return .gone
                case .ended: break
                case .dropped: return .dropped
                }
                polls += 1
                try? await Task.sleep(nanoseconds: UInt64(StageSignalRules.pollInterval * 1e9))
            }
            return .ended
        }
    }

    private func stream(code: String, key: String, generation mine: Int) async -> Outcome {
        guard let url = StageSignalRules.url(origin: origin, path: [code, "stream"], query: [("role", "host"), ("after", String(lastSeq))]) else { return .dropped }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = StageSignalRules.streamIdleTimeout
        do {
            let (bytes, response) = try await streamSession.greenroomBytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if StageSignalRules.isGone(status: status) { return .gone }
            guard status == 200 else {
                if reopening.trouble() { log("the presenter stream did not open again (HTTP \(status)); polling, then reconnecting") }
                return .dropped
            }
            problem = nil; failingSince = nil
            let openedAt = Date()
            if reopening.opened(code) { log("listening for the presenter (code \(code))") }
            var parser = SSEParser()
            var line = [UInt8]()
            for try await byte in bytes {
                if Task.isCancelled || mine != generation { return .ended }
                if byte == 10 {
                    if line.last == 13 { line.removeLast() }
                    let text = String(decoding: line, as: UTF8.self)
                    line.removeAll(keepingCapacity: true)
                    if let event = parser.feed(text), event.name == "signal",
                       let signal = StageSignalRules.decode(Data(event.data.utf8), fallbackSeq: event.id.flatMap(Int.init)) {
                        handle(signal, generation: mine)
                    }
                } else {
                    line.append(byte)
                    if line.count > 400_000 { reopening.trouble(); return .dropped }
                }
            }
            let openFor = Date().timeIntervalSince(openedAt)
            if StageSignalRules.isHealthyClose(openFor: openFor) {
                if reopening.closedHealthy() { log("the presenter stream was closed after \(Int(openFor)) s; listening again at once") }
                return .ended   // the other end closes it about every 45 s: open it again, no polling spell
            }
            reopening.trouble()
            log("the presenter stream closed after \(Int(openFor)) s; polling, then reconnecting")
            return .dropped
        } catch {
            if !Task.isCancelled { reopening.trouble(); log("the presenter stream went quiet or failed; polling, then reconnecting") }
            return Task.isCancelled ? .ended : .dropped
        }
    }

    private func poll(code: String, key: String, generation mine: Int) async -> Outcome {
        guard let url = StageSignalRules.url(origin: origin, path: [code, "signals"], query: [("role", "host"), ("after", String(lastSeq))]) else { return .dropped }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        guard let (data, response) = try? await session.greenroomData(for: request) else { return .dropped }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if StageSignalRules.isGone(status: status) { return .gone }
        guard (200..<300).contains(status) else { return .dropped }
        guard mine == generation else { return .ended }
        reachOK()
        let result = StageSignalRules.decodePoll(data)
        if let newest = result.newestSeq { lastSeq = max(lastSeq, newest) }
        for signal in result.signals { handle(signal, generation: mine) }
        return .ended
    }

    // MARK: Signals in

    private func handle(_ signal: StageSignal, generation mine: Int) {
        guard mine == generation else { return }
        if let seq = signal.seq {
            if seq <= lastSeq { return }   // the stream and a poll can both deliver one
            lastSeq = seq
        }
        if signal.from == .hop { handleHop(signal.payload); return }
        let slot = signal.slot
        switch signal.payload {
        case .joined:
            problem = nil
            let others = Set(presenters.map(\.slot))
            dropPeer(slot: slot)
            connectedSlots.remove(slot)
            drop.back(slot)
            let allowed = allowing.values.first { $0.slot == slot }?.name
            // A room knows them by their pass; outside one, as before.
            let held = CoordinatorController.shared?.roomIsOpen == true
                ? passes.joined(slot, allowed: allowed, pass: signal.pass, was: signal.was) : nil
            let name = held?.name ?? allowed ?? presenters.first { $0.slot == slot }?.name ?? ""
            seats.joined(slot, name: name)
            allowing = allowing.filter { $0.value.slot != slot }
            away.removeAll { $0.slot == slot }
            presenters = (presenters.filter { $0.slot != slot } + [held ?? .init(slot: slot, name: name)]).sorted { $0.slot < $1.slot }
            onAirSlot = HotSwitchRules.onAirAfterJoin(current: onAirSlot, joined: slot, others: others)
            if slot == onAirSlot {
                joinedAt = ProcessInfo.processInfo.systemUptime
                PresentationFeed.shared.presenterRejoined()
                move(.presenterJoined)
                armConnectTimer()
            }
            refreshRoles()
            log("presenter \(slot) joined\(slot == onAirSlot ? "" : ", standing by")")
        case .offer(let sdp):
            if peers[slot] == nil {
                makePeer(slot: slot)
                if slot == onAirSlot { move(.presenterJoined); armConnectTimer() }
            } else if slot == onAirSlot { move(.offerReceived) }
            peers[slot]?.handleOffer(sdp: sdp)
        case .ice(let candidate, let mid, let index, _):
            peers[slot]?.addRemoteCandidate(candidate: candidate, sdpMid: mid, sdpMLineIndex: index)
        case .bye:
            let isOnAir = slot == onAirSlot
            guard peers[slot] != nil || presenters.contains(where: { $0.slot == slot }) || (isOnAir && link != .waiting) else {
                allowing = allowing.filter { $0.value.slot != slot }   // let in, and gone before joining
                return
            }
            let gone = presenters.first { $0.slot == slot }
            letGo(slot: slot)
            // A room\u{2019}s page that says they left on purpose: gone at once, and not waited for.
            if signal.goodbye && CoordinatorController.shared?.roomIsOpen == true {
                passes.forget(slot)
                away.removeAll { $0.slot == slot }
            } else {
                passes.left(slot, at: ProcessInfo.processInfo.systemUptime)
                if let gone { away = HotSwitchRules.away(away, left: gone) }
            }
            log("presenter \(slot) left")
        case .knock, .knockGone:
            let next = StageKnockRules.applying(signal.payload, to: knocks)
            if next != knocks { knocks = next }
        case .answer: break
        }
    }

    /// A signal the hop device's page sent (or the service made about it). A knock waits in the same list as a presenter's, marked
    /// as a hop device's; one that arrives while the Projector is on this Mac is declined at once (a stale page).
    private func handleHop(_ payload: StageSignal.Payload) {
        switch payload {
        case .knock(let id, _, _, _):
            switch HopRules.answersHopKnock(place: HopProjector.shared.place) {
            case .decline: answer(id, allow: false)
            case .show:
                let next = StageKnockRules.applying(payload, to: knocks)
                if next != knocks { knocks = next }
            }
        case .knockGone:
            let next = StageKnockRules.applying(payload, to: knocks)
            if next != knocks { knocks = next }
        default:
            HopProjector.shared.handle(payload)
        }
    }

    // MARK: The peer

    private func makePeer(slot: Int) {
        let mine = generation
        let several = HotSwitchRules.allowsSeveral(place: place)
        let tag = several ? "[\(slot)] " : ""
        let link = seats.connected(slot)
        let p = PresenterPeer(
            slot: slot,
            onAir: slot == onAirSlot,
            takesSound: CoordinatorController.shared?.roomIsOpen == true,
            joinedAt: joinedAt,
            onSignal: { [weak self] payload in Task { @MainActor in self?.send(payload, generation: mine, slot: slot) } },
            onEvent: { [weak self] event in
                // The pieces of a file stay in the order they came: the main queue keeps it, tasks need not.
                if case .file(let what) = event {
                    DispatchQueue.main.async { MainActor.assumeIsolated {
                        guard let self, mine == self.generation, self.peers[slot] != nil, self.seats.isLink(slot, link) else { return }
                        self.filesHeard?(slot, what)
                    } }
                    return
                }
                Task { @MainActor in
                    if case .chat(let word) = event { self?.chatEvent(word, slot: slot, link: link, generation: mine) }
                    else { self?.peerEvent(event, slot: slot, generation: mine) }
                }
            },
            log: { [weak self] text in Task { @MainActor in self?.log(tag + text) } })
        peers[slot] = p
        p.setBig(wish(slot: slot))
        p.setStandby(HotSwitchRules.standbyFlag(slot: slot, onAir: onAirSlot, place: place))
        if slot == onAirSlot { watchDeck(p) }
    }

    private func peerEvent(_ event: PresenterPeer.Event, slot: Int, generation mine: Int) {
        // Before the guard: a laptop that has just gone says its sound ended, and the looking stops with it.
        if case .sound = event { CoordinatorController.shared?.followPresenterSound(); return }
        guard mine == generation, peers[slot] != nil else { return }
        if case .hidden(let on) = event {
            guard CoordinatorController.shared?.roomIsOpen == true else { return }
            passes.hide(slot, on)
            if let i = presenters.firstIndex(where: { $0.slot == slot }), presenters[i].hidden != on { presenters[i].hidden = on }
            return
        }
        if case .picture(let on) = event {
            if on { picturedSlots.insert(slot) } else { picturedSlots.remove(slot) }
            return
        }
        if case .big(let report) = event {
            if bigReports[slot] != report { bigReports[slot] = report }
            return
        }
        // A presenter that stands by only keeps its own state: nothing of it reaches the link line, the card or the feed.
        guard slot == onAirSlot else {
            switch event {
            case .connected: connectedSlots.insert(slot); drop.up(slot)
            case .disconnected: connectedSlots.remove(slot)
            case .failed: connectedSlots.remove(slot); dropPeer(slot: slot); log("presenter \(slot) (standing by) lost its connection; its page will try again")
            case .deckCountWanted, .picture, .big, .hidden, .chat, .sound, .file: break
            }
            return
        }
        switch event {
        case .connected:
            connectedSlots.insert(slot); drop.up(slot)
            connectTimer?.cancel(); cardTimer?.cancel(); cardTimer = nil; problem = nil
            move(.iceConnected)
            PresentationFeed.shared.presenterReconnected()
        case .disconnected:
            connectedSlots.remove(slot)
            // S18.5: the picture was coming and the link dropped for a moment: a card, not the last frame held still.
            // A normal 1-3 s blip holds the frame as before; the card waits for the drop to last.
            let wasUp = link == .connected
            move(.iceDisconnected)
            if wasUp {
                cardTimer?.cancel()
                cardTimer = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(StageRTCRules.reconnectCardGrace * 1e9))
                    guard !Task.isCancelled, let self, mine == self.generation, self.link == .connecting else { return }
                    self.drop.dropped(slot)
                    PresentationFeed.shared.presenterReconnecting()
                }
            }
        case .failed:
            connectedSlots.remove(slot)
            dropPeer(slot: slot); move(.iceFailed)
            drop.dropped(slot)
            problem = "Couldn\u{2019}t connect to the presenter\u{2019}s browser. Is it on the same Wi-Fi?"
            PresentationFeed.shared.presenterDisconnected()
        case .picture, .big, .hidden, .chat, .sound, .file: break   // taken above, on air or not
        case .deckCountWanted:
            if PresentationFeed.shared.slideCount > 0 { peers[slot]?.sendDeck(count: PresentationFeed.shared.slideCount) }
        }
    }

    /// One presenter's connection closes. The link timers belong to the one on air.
    private func dropPeer(slot: Int) {
        if slot == onAirSlot {
            connectTimer?.cancel(); connectTimer = nil
            cardTimer?.cancel(); cardTimer = nil
            deckWatch = nil
        }
        if picturedSlots.contains(slot) { picturedSlots.remove(slot) }
        if bigReports[slot] != nil { bigReports[slot] = nil }
        if chatSlots.contains(slot) {
            chatSlots.remove(slot)
            // Said a turn later, with the seat already empty: the room draws that they left.
            if let seat = seats.key(slot) { Task { @MainActor [weak self] in self?.chatHeard?(.can(false), seat) } }
        }
        guard let old = peers.removeValue(forKey: slot) else { return }
        filesHeard?(slot, .gone)
        // Said here, not as it closes: a late close must not end the sound of the connection that takes its place.
        PresenterSoundCore.shared.said(slot: slot, has: false, on: false)
        CoordinatorController.shared?.followPresenterSound()
        DispatchQueue.global(qos: .utility).async { old.close() }
    }

    /// Everybody's connection closes and the row empties (the run ended or began again).
    private func dropAllPeers() {
        for slot in Array(peers.keys) { dropPeer(slot: slot) }
        PresenterSoundCore.shared.reset()
        connectTimer?.cancel(); connectTimer = nil
        cardTimer?.cancel(); cardTimer = nil
        deckWatch = nil
        connectedSlots = []; allowing = [:]; seats = StageSeats(); passes = .init()
        presenters = []; onAirSlot = nil; away = []
        drop = .init()
        statusBudget = .init()
    }

    private func armConnectTimer() {
        connectTimer?.cancel()
        let mine = generation
        connectTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(StageSignalRules.connectGiveUpSeconds * 1e9))
            guard !Task.isCancelled, let self, mine == self.generation, self.link == .connecting else { return }
            self.problem = "Still connecting. The presenter\u{2019}s browser needs to be on the same Wi-Fi as this Mac."
        }
    }

    // MARK: Signals out

    private func send(_ payload: StageSignal.Payload, generation mine: Int, toHop: Bool = false, slot: Int = 1) {
        guard mine == generation, let code = presenterCode, let c = QuestionsService.shared.credentials,
              let url = StageSignalRules.url(origin: origin, path: [code, "signal"]) else { return }
        let body = StageSignalRules.encode(payload, hop: toHop, slot: slot), key = c.hostKey, session = self.session
        let previous = sendChain
        sendChain = Task { [weak self] in
            await previous?.value
            // One retry: an answer or a candidate that is lost leaves the presenter waiting for ever.
            for attempt in 0..<2 {
                var request = URLRequest(url: url)
                GreenroomServerVersion.add(to: &request)
                request.httpMethod = "POST"
                request.setValue(key, forHTTPHeaderField: "X-Host-Key")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body
                if let (_, response) = try? await session.greenroomData(for: request),
                   let status = (response as? HTTPURLResponse)?.statusCode {
                    if (200..<300).contains(status) { return }
                    // The service forgot the code (it keeps codes in memory, so a restart does): ask for a new one.
                    if StageSignalRules.isGone(status: status) { self?.codeForgotten(generation: mine); return }
                }
                if attempt == 0 { try? await Task.sleep(nanoseconds: 400_000_000) }
            }
        }
    }

    /// A signal was refused as unknown (404) or forbidden: the presenter code is dead. A fresh `POST /api/stage/session`
    /// gives a new one and the panel shows it; a presenter types the new code (or rejoins by its own retry).
    private func codeForgotten(generation mine: Int) {
        guard running, mine == generation, let c = QuestionsService.shared.credentials else { return }
        log("the service forgot the presenter code; asking for a new one")
        beginRun(audience: c.teamCode, key: c.hostKey, sameSession: true)
    }

    private func log(_ text: String) { WifiCamLog.line("Presenter (WebRTC): \(text)") }
}
