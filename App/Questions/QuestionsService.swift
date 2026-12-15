//
//  QuestionsService.swift
//  Greenroom
//
//  Audience questions in Stage mode (docs/specs/stage-mode.md S9; stage-webrtc.md S12). The code and its host key are
//  this Mac's room, kept in the Keychain (`SecretStore`) across Stage visits: entering Stage opens it
//  (`POST /session/:code/open`, which also empties the list for the visit), leaving or quitting closes it, "Start fresh"
//  opens it again, "New code" makes a new room and closes the old one. A room the service forgot (403/404) is replaced.
//  The live list comes over Server-Sent Events (the stream only says "changed", so each signal re-reads the list); if
//  the stream fails the list is polled every 4 s, with growing waits while the service is unreachable. Nothing here
//  blocks the main thread: every call is async and the published values are updated on the main actor. What the room
//  sees (the shown question, the join card) is derived from the list and handed to `PresentationFeed.setCards`.
//  The decisions are in `QuestionsRules`.
//
import Foundation

@MainActor
final class QuestionsService: ObservableObject {
    static let shared = QuestionsService()

    @Published private(set) var code: String?
    @Published private(set) var questions: [AudienceQuestion] = []
    /// One short line for the panel when the service cannot be reached or the session ended; nil when all is well.
    @Published private(set) var problem: String?
    @Published private(set) var isOpen = true
    @Published var showJoinCard = false { didSet { if oldValue != showJoinCard { publishCards() } } }

    private var hostKey: String?
    private var title = QuestionsRules.defaultTitle
    private var running = false
    private var generation = 0
    private var loop: Task<Void, Never>?
    private var pendingChanges = 0
    /// Status changes run one after another in press order (the last link of the chain).
    private var changeChain: Task<Void, Never>?
    /// The question this Mac pressed Show on last; wins if the service reports several shown.
    private var pressedShownID: String?
    private var qrCache: (code: String, png: Data?)?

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
        live.timeoutIntervalForRequest = 3600      // a quiet stream is not a dead one; a drop falls back to polling
        live.timeoutIntervalForResource = 24 * 3600
        streamSession = URLSession(configuration: live)
    }

    /// The audience code and the host key of the running session, for the presenter's signalling (S11: the same key
    /// proves the Mac owns the session). Nil until a session exists.
    var credentials: (code: String, hostKey: String)? {
        guard let code, let hostKey else { return nil }
        return (code, hostKey)
    }

    var joinLink: String? { code.map { QuestionsRules.joinLink(code: $0, base: base) } }
    var joinAddress: String? { code.map { QuestionsRules.joinAddress(code: $0, base: base) } }
    var shown: AudienceQuestion? { QuestionsRules.shown(in: questions, preferring: pressedShownID) }

    // MARK: Lifecycle

    /// Stage mode entered: opens this Mac's room (a second call while one runs does nothing).
    func start(title name: String? = nil) {
        guard !running else { return }
        running = true
        title = QuestionsRules.sessionTitle(name)
        begin(forceNew: false, replacing: nil)
    }

    /// Stage mode left: closes the room at the service (the room itself is kept) and empties the room's cards.
    func stop() {
        guard running else { return }
        running = false
        let closing = (code, hostKey)
        reset()
        if let code = closing.0, let key = closing.1 { Task { [base, session] in await Self.close(code: code, key: key, base: base, session: session, timeout: 15) } }
    }

    /// App quit: closes the room now and waits for the answer, but never longer than `timeout` seconds.
    func closeForQuit(timeout: TimeInterval = 1.5) async {
        guard running else { return }
        running = false
        let closing = (code, hostKey)
        reset()
        guard let code = closing.0, let key = closing.1 else { return }
        await Self.close(code: code, key: key, base: base, session: session, timeout: timeout)
    }

    /// "New code": a new room is made and stored, the old one is closed, the new one is opened. (The presenter run
    /// follows the code, so its stage session and its knocks start over too.)
    func newCode() {
        guard running else { return }
        let old = StoredRoom.read() ?? credentials.map { ($0.code, $0.hostKey) }
        reset()
        begin(forceNew: true, replacing: old)
    }

    /// "Start fresh": the same code, an empty list (a second `open` begins a new visit).
    func startFresh() {
        guard running, let code, let key = hostKey else { return }
        let mine = generation
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.open(code: code, key: key)
            guard mine == self.generation else { return }
            switch outcome {
            case .opened:
                self.questions = []; self.pressedShownID = nil; self.problem = nil
                self.publishCards()
                _ = await self.refresh(code: code, key: key, generation: mine)
            case .newRoom: self.roomLost(generation: mine)
            case .retry: self.problem = QuestionsRules.startFreshFailed
            }
        }
    }

    private func reset() {
        generation += 1
        loop?.cancel(); loop = nil
        code = nil; hostKey = nil; questions = []; problem = nil; isOpen = true; pendingChanges = 0
        pressedShownID = nil; changeChain = nil
        publishCards()
    }

    private func begin(forceNew: Bool, replacing old: (String, String)?) {
        let mine = generation
        loop = Task { [weak self] in await self?.run(generation: mine, forceNew: forceNew, replacing: old) }
    }

    /// The room the service no longer knows: forget it and start the run again (a new room is made).
    private func roomLost(generation mine: Int) {
        guard mine == generation, running else { return }
        StoredRoom.clear()
        reset()
        begin(forceNew: false, replacing: nil)
    }

    // MARK: The loop

    private func run(generation mine: Int, forceNew: Bool, replacing old: (String, String)?) async {
        var failures = 0
        var forceNew = forceNew
        // 1. the room, open (retried with growing waits while the service is unreachable)
        while !Task.isCancelled, mine == generation, code == nil {
            if await openRoom(generation: mine, forceNew: forceNew, replacing: old) { break }
            if mine != generation { return }   // Stage was left meanwhile: no stale problem line
            forceNew = false   // a room made but not opened is stored: the next try opens it
            failures += 1
            problem = "Can\u{2019}t reach the questions service. Trying again."
            try? await Task.sleep(nanoseconds: UInt64(QuestionsRules.retryDelay(failures: failures) * 1e9))
        }
        // 2. the live list
        failures = 0
        while !Task.isCancelled, mine == generation, let code, let key = hostKey {
            switch await refresh(code: code, key: key, generation: mine) {
            case .ok: failures = 0; problem = nil
            case .failed: failures += 1; problem = "Can\u{2019}t reach the questions service. Trying again."
            case .gone:
                roomLost(generation: mine)   // the code stopped working: a new room, opened
                return
            }
            if Task.isCancelled || mine != generation { return }
            if failures == 0 { await listen(code: code, key: key, generation: mine) }   // returns when the stream drops
            if Task.isCancelled || mine != generation { return }
            try? await Task.sleep(nanoseconds: UInt64(QuestionsRules.retryDelay(failures: failures) * 1e9))
        }
    }

    /// The stored room opened; or a new one made, stored and opened. True once a visit is open.
    private func openRoom(generation mine: Int, forceNew: Bool, replacing old: (String, String)?) async -> Bool {
        var room = forceNew ? nil : StoredRoom.read()
        for _ in 0..<2 {
            if room == nil {
                guard let made = await createRoom() else { return false }
                guard mine == generation else {
                    // Stage was left (or another code asked for) while the create was in flight: close what was just made.
                    let (base, session) = (self.base, self.session)
                    Task { await Self.close(code: made.code, key: made.hostKey, base: base, session: session, timeout: 15) }
                    return false
                }
                StoredRoom.write(made.code, made.hostKey)
                if let old, old.0 != made.code {
                    let (base, session) = (self.base, self.session)
                    Task { await Self.close(code: old.0, key: old.1, base: base, session: session, timeout: 15) }
                }
                room = made
            }
            guard let current = room else { return false }
            let outcome = await open(code: current.code, key: current.hostKey)
            guard mine == generation else { return false }
            switch outcome {
            case .opened:
                code = current.code; hostKey = current.hostKey
                problem = nil
                publishCards()
                return true
            case .newRoom:
                StoredRoom.clear()
                room = nil
            case .retry:
                return false
            }
        }
        return false
    }

    private func createRoom() async -> (code: String, hostKey: String)? {
        guard let url = QuestionsRules.url(base: base, path: ["session"]),
              let (data, status) = try? await send(url, method: "POST", key: nil, json: ["title": title]),
              (200..<300).contains(status) else { return nil }
        return QuestionsRules.decodeSession(data)
    }

    private func open(code: String, key: String) async -> QuestionsRules.OpenOutcome {
        guard let url = QuestionsRules.sessionURL(code, "open", base: base),
              let (_, status) = try? await send(url, method: "POST", key: key, json: [:]) else { return .retry }
        return QuestionsRules.openOutcome(status: status)
    }

    private enum Refresh { case ok, failed, gone }

    private func refresh(code: String, key: String, generation mine: Int) async -> Refresh {
        guard let url = QuestionsRules.sessionURL(code, "questions", base: base) else { return .failed }
        guard let (data, status) = try? await send(url, method: "GET", key: key, json: nil) else { return .failed }
        if QuestionsRules.isFatal(status: status) { return .gone }
        guard (200..<300).contains(status), let listing = QuestionsRules.decodeListing(data) else { return .failed }
        guard mine == generation, pendingChanges == 0 else { return .ok }   // a button press in flight owns the list until it lands
        isOpen = listing.open
        if listing.questions != questions { questions = listing.questions; publishCards() }
        return .ok
    }

    /// The live stream: one connection; every "change" re-reads the list. Returns when it ends or fails.
    private func listen(code: String, key: String, generation mine: Int) async {
        guard let url = QuestionsRules.sessionURL(code, "stream", base: base) else { return }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 3600
        do {
            let (bytes, response) = try await streamSession.bytes(for: request)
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

    // MARK: Buttons

    func perform(_ action: QuestionAction, on id: String) {
        apply(QuestionsRules.changes(action, id: id, in: questions))
    }

    /// "Clear": nothing is shown.
    func clear() { apply(QuestionsRules.clearChanges(in: questions)) }

    private func apply(_ changes: [QuestionStatusChange]) {
        guard !changes.isEmpty, hostKey != nil else { return }
        let mine = generation
        questions = QuestionsRules.applying(changes, to: questions)   // at once; the service confirms below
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

    // MARK: What the room sees

    private func publishCards() {
        var cards = StageCards()
        if let q = shown, code != nil { cards.question = .init(text: q.text, name: q.name) }
        if showJoinCard, let code, let link = joinLink, let address = joinAddress {
            if qrCache?.code != code { qrCache = (code, QRCodeImage.pngData(link)) }
            cards.join = .init(address: address, code: code, qrPNG: qrCache?.png)
        }
        PresentationFeed.shared.setCards(cards)
    }

    // MARK: Network

    private func send(_ url: URL, method: String, key: String?, json: [String: String]?) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let key { request.setValue(key, forHTTPHeaderField: "X-Host-Key") }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private nonisolated static func close(code: String, key: String, base: URL, session: URLSession, timeout: TimeInterval) async {
        guard let url = QuestionsRules.sessionURL(code, "close", base: base) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        _ = try? await session.data(for: request)
    }
}

/// The Mac's room in the Keychain (stage-webrtc.md S12.6): one code and its host key, kept across Stage visits.
private enum StoredRoom {
    static func read() -> (code: String, hostKey: String)? {
        QuestionsRules.storedRoom(code: SecretStore.get(QuestionsRules.roomCodeKey), hostKey: SecretStore.get(QuestionsRules.roomHostKeyKey))
    }
    static func write(_ code: String, _ hostKey: String) {
        SecretStore.set(code, forKey: QuestionsRules.roomCodeKey)
        SecretStore.set(hostKey, forKey: QuestionsRules.roomHostKeyKey)
    }
    static func clear() {
        SecretStore.remove(QuestionsRules.roomCodeKey)
        SecretStore.remove(QuestionsRules.roomHostKeyKey)
    }
}
