//
//  PresenterRTC.swift
//  Greenroom
//
//  The Mac's side of the presenter path of docs/specs/stage-webrtc.md. While Stage is the mode and a questions session
//  exists, this asks the service for a presenter code (`POST /api/stage/session`; S12: it is the questions code, and a
//  new questions code starts the run again), publishes the presenters who knock (`knock` / `knock-gone`) and answers
//  them (`allow` / `decline`), listens for
//  the presenter page's signals (SSE `stream?role=host`, polling when the stream is down) and hands them to one
//  `PresenterPeer`. One presenter at a time: a new `joined` or `bye` drops the old connection. The decisions (what a
//  signal is, the host's state machine, retry waits) are in `StageRTCRules`; this file is the plumbing.
//  Main actor for state; the network is async; libwebrtc lives in `PresenterPeer` on its own queue.
//
import Combine
import Foundation

@MainActor
final class PresenterRTC: ObservableObject {
    static let shared = PresenterRTC()

    /// The code the presenter types at the service address, QuestionsRules.shortAddress (nil until the service gave one).
    @Published private(set) var presenterCode: String?
    @Published private(set) var link: StageHostLink.State = .noCode
    /// One short line when something is wrong (service unreachable, direct connection not made); nil when all is well.
    @Published private(set) var problem: String?
    /// Presenters waiting to be let in, oldest first (S12.4). Emptied when the run ends or restarts.
    @Published private(set) var knocks: [Knock] = []

    private let origin: String
    private let session: URLSession
    private let streamSession: URLSession
    private var running = false
    private var generation = 0
    private var loop: Task<Void, Never>?
    private var questionsWatch: AnyCancellable?
    private var deckWatch: AnyCancellable?
    private var peer: PresenterPeer?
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
        // The service sends a keep-alive every 20 s, so 45 s of silence means the stream is dead even if it was never closed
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
        kick.detach()
        endRun()
        HopProjector.shared.reset()
        try? FileManager.default.removeItem(at: PresenterPeer.folder)
    }

    /// Allow or decline the presenter who knocked (S12.13). The knock leaves the list once the service took the answer;
    /// an allow is then followed by the usual `joined` and offer.
    func allow(_ id: String) { answer(id, allow: true) }
    func decline(_ id: String) { answer(id, allow: false) }

    private func answer(_ id: String, allow: Bool) {
        guard running, let code = presenterCode, let c = QuestionsService.shared.credentials,
              let url = StageSignalRules.url(origin: origin, path: [code, "admit"]) else { return }
        let mine = generation, key = c.hostKey, session = self.session
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = StageSignalRules.admitBody(id: id, allow: allow)
        Task { [weak self] in
            let status = (try? await session.data(for: request)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode } ?? 0
            guard let self, mine == self.generation else { return }
            if StageSignalRules.admitRemovesKnock(status: status) {
                self.knocks = StageKnockRules.removing(id, from: self.knocks)
                self.log("knock \(allow ? "allowed" : "declined") (\(status))")
            } else {
                self.problem = "That didn\u{2019}t go through. Check the connection."
            }
        }
    }

    /// The host removes the presenter (S10.17): the peer closes, the service kills that presenter's token (`kick`: the page hears
    /// `bye` `removed`, and a reload has to knock again and be allowed), and the screen slot shows the calm card.
    func removePresenter() {
        guard running, let code = presenterCode, let c = QuestionsService.shared.credentials,
              let url = StageSignalRules.url(origin: origin, path: [code, "kick"]) else { return }
        dropPeer(); move(.bye)
        PresentationFeed.shared.presenterDisconnected()
        log("presenter removed")
        let mine = generation, key = c.hostKey, session = self.session
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        Task { [weak self] in
            let status = (try? await session.data(for: request)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode } ?? 0
            guard let self, mine == self.generation, status != 200 else { return }
            self.problem = "The presenter could not be removed for good. Check the connection."
        }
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
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = StageSignalRules.kickHopBody(reason: reason)
        Task { _ = try? await session.data(for: request) }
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
        dropPeer()
        PresentationFeed.shared.presenterCleared()   // this session's presenter is gone for good: no old picture, no "disconnected"
        audienceCode = nil; runKey = nil; presenterCode = nil; problem = nil; failingSince = nil; lastSeq = 0; knocks = []
        roomMissing = false; recreateFailures = 0
        HopProjector.shared.reset()   // the session is over: the Projector is back on this Mac for the next one
        move(.codeLost)
    }

    /// `sameSession`: the service lost our code (a restart) and the same presenter will be back; otherwise it is a new session, which
    /// starts with nobody connected and nothing on screen.
    private func beginRun(audience: String, key: String, sameSession: Bool = false) {
        let hadPresenter = peer != nil
        generation += 1
        let mine = generation
        loop?.cancel()
        dropPeer()
        if !sameSession { PresentationFeed.shared.presenterCleared(); HopProjector.shared.reset() } else { HopProjector.shared.roomLost(); if hadPresenter { PresentationFeed.shared.presenterDisconnected() } }
        // The same session with a code in hand keeps showing it: only the room behind it is made again (S22).
        let keptCode = sameSession ? presenterCode : nil
        audienceCode = audience; runKey = key; presenterCode = keptCode; problem = nil; failingSince = nil; lastSeq = 0; knocks = []
        roomMissing = keptCode != nil; recreateFailures = 0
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
                let hadPresenter = peer != nil
                knocks = []; dropPeer(); move(.codeLost)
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
        log("the network changed; reconnecting at once")
    }

    private enum Outcome { case gone, dropped, ended }

    /// `POST /api/stage/session`: the answer (nil when it failed) and the status (0 = no answer at all), for the log.
    private func createSession(audience: String, key: String, resume: Bool) async -> (StageRecoveryRules.Made?, Int) {
        guard let url = StageSignalRules.url(origin: origin, path: ["session"]) else { return (nil, 0) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = StageRecoveryRules.presenterBody(code: audience, resume: resume)
        guard let (data, response) = try? await session.data(for: request) else { return (nil, 0) }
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
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = StageSignalRules.streamIdleTimeout
        do {
            let (bytes, response) = try await streamSession.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if StageSignalRules.isGone(status: status) { return .gone }
            guard status == 200 else { return .dropped }
            problem = nil; failingSince = nil
            let openedAt = Date()
            log("listening for the presenter (code \(code))")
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
                    if line.count > 400_000 { return .dropped }
                }
            }
            let openFor = Date().timeIntervalSince(openedAt)
            if StageSignalRules.isHealthyClose(openFor: openFor) {
                log("the presenter stream was closed after \(Int(openFor)) s; listening again at once")
                return .ended   // the other end closes it about once a minute: open it again, no polling spell
            }
            log("the presenter stream closed after \(Int(openFor)) s; polling, then reconnecting")
            return .dropped
        } catch {
            if !Task.isCancelled { log("the presenter stream went quiet or failed; polling, then reconnecting") }
            return Task.isCancelled ? .ended : .dropped
        }
    }

    private func poll(code: String, key: String, generation mine: Int) async -> Outcome {
        guard let url = StageSignalRules.url(origin: origin, path: [code, "signals"], query: [("role", "host"), ("after", String(lastSeq))]) else { return .dropped }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        guard let (data, response) = try? await session.data(for: request) else { return .dropped }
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
        switch signal.payload {
        case .joined:
            problem = nil
            joinedAt = ProcessInfo.processInfo.systemUptime
            dropPeer()
            PresentationFeed.shared.presenterRejoined()
            move(.presenterJoined)
            armConnectTimer()
            log("presenter joined")
        case .offer(let sdp):
            if peer == nil { makePeer() ; move(.presenterJoined); armConnectTimer() } else { move(.offerReceived) }
            peer?.handleOffer(sdp: sdp)
        case .ice(let candidate, let mid, let index, _):
            peer?.addRemoteCandidate(candidate: candidate, sdpMid: mid, sdpMLineIndex: index)
        case .bye:
            guard peer != nil || link != .waiting else { return }
            dropPeer(); move(.bye)
            PresentationFeed.shared.presenterDisconnected()
            log("presenter left")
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

    private func makePeer() {
        let mine = generation
        let p = PresenterPeer(
            joinedAt: joinedAt,
            onSignal: { [weak self] payload in Task { @MainActor in self?.send(payload, generation: mine) } },
            onEvent: { [weak self] event in Task { @MainActor in self?.peerEvent(event, generation: mine) } },
            log: { [weak self] text in Task { @MainActor in self?.log(text) } })
        peer = p
        deckWatch = PresentationFeed.shared.$status
            .compactMap { status -> Int? in if case .slides(_, let count) = status { return count }; return nil }
            .removeDuplicates()
            .sink { [weak p] count in p?.sendDeck(count: count) }
    }

    private func peerEvent(_ event: PresenterPeer.Event, generation mine: Int) {
        guard mine == generation, peer != nil else { return }
        switch event {
        case .connected:
            connectTimer?.cancel(); cardTimer?.cancel(); cardTimer = nil; problem = nil
            move(.iceConnected)
            PresentationFeed.shared.presenterReconnected()
        case .disconnected:
            // S18.5: the picture was coming and the link dropped for a moment: a card, not the last frame held still.
            // A normal 1-3 s blip holds the frame as before; the card waits for the drop to last.
            let wasUp = link == .connected
            move(.iceDisconnected)
            if wasUp {
                cardTimer?.cancel()
                cardTimer = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(StageRTCRules.reconnectCardGrace * 1e9))
                    guard !Task.isCancelled, let self, mine == self.generation, self.link == .connecting else { return }
                    PresentationFeed.shared.presenterReconnecting()
                }
            }
        case .failed:
            dropPeer(); move(.iceFailed)
            problem = "Couldn\u{2019}t connect to the presenter\u{2019}s browser. Is it on the same Wi-Fi?"
            PresentationFeed.shared.presenterDisconnected()
        case .deckCountWanted:
            if PresentationFeed.shared.slideCount > 0 { peer?.sendDeck(count: PresentationFeed.shared.slideCount) }
        }
    }

    private func dropPeer() {
        connectTimer?.cancel(); connectTimer = nil
        cardTimer?.cancel(); cardTimer = nil
        deckWatch = nil
        let old = peer
        peer = nil
        if let old { DispatchQueue.global(qos: .utility).async { old.close() } }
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

    private func send(_ payload: StageSignal.Payload, generation mine: Int, toHop: Bool = false) {
        guard mine == generation, let code = presenterCode, let c = QuestionsService.shared.credentials,
              let url = StageSignalRules.url(origin: origin, path: [code, "signal"]) else { return }
        let body = StageSignalRules.encode(payload, hop: toHop), key = c.hostKey, session = self.session
        let previous = sendChain
        sendChain = Task { [weak self] in
            await previous?.value
            // One retry: an answer or a candidate that is lost leaves the presenter waiting for ever.
            for attempt in 0..<2 {
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue(key, forHTTPHeaderField: "X-Host-Key")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body
                if let (_, response) = try? await session.data(for: request),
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
