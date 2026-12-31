import XCTest

// MARK: - The helpers\u{2019} side

/// `CoHostService`\u{2019}s way with the service, for a room: open, publish, listen, check who pressed, do it, answer.
/// `CoHostService` itself only compiles with the whole app, so this is its shape written again over the same rules.
@MainActor final class RehearsalCoHost {
    private unowned let mac: RehearsalMac
    let session = URLSession(configuration: .ephemeral)
    private var apiBase: URL { URL(string: mac.origin + "/api/questions")! }
    private(set) var code = ""
    private(set) var key = ""
    private(set) var teamCode = ""
    private(set) var row: String?
    private(set) var ready = false
    private(set) var hasPublished = false
    private(set) var people: [CoHostRules.Person] = []
    private var ownerAllowed = true
    private var lastSeq = 0
    private var rev = 0
    private var last: CoHostRules.Snapshot?
    private var publishing = false
    private var listening: Task<Void, Never>?
    private var pinging: Task<Void, Never>?
    private var queue: Task<Void, Never>?
    /// The room’s records as `CrewStore` keeps them for a room: the notes, never a private message. Feedback is read from these.
    private(set) var records = CrewRules.File()
    private var pullRun: Task<Void, Never>?
    private var pulled: Date = .distantPast
    private var recState: LedgerRules.RecState = .off
    private var events: Task<Void, Never>?
    private var handled = CoHostRules.ActionMemory()
    /// The last `state` body that went up, for what must not be in it.
    private(set) var sent = ""
    /// Each action run here, and what it was answered.
    private(set) var ran: [String] = []
    /// Times the room had to be opened again.
    private(set) var reopened = 0

    init(mac: RehearsalMac) { self.mac = mac }

    /// As an invite opens it: the questions session, its row, the helpers\u{2019} room, the first snapshot.
    func start(title: String) async -> Bool {
        guard let url = QuestionsRules.url(base: apiBase, path: ["session"]),
              let made = await send(url, json: try? JSONSerialization.data(withJSONObject: QuestionsRules.createBody(title: title))),
              let visit = QuestionsRules.decodeSession(made.data) else { return false }
        (code, key, teamCode) = (visit.code, visit.hostKey, visit.teamCode)
        guard let open = QuestionsRules.sessionURL(code, "open", base: apiBase),
              await send(open, json: try? JSONSerialization.data(withJSONObject: QuestionsRules.openBody(room: true, asking: true)))?.ok == true
        else { return false }
        let token = mac.token
        let library = LibraryClient(service: ServiceClient(origin: mac.origin, token: { token }, onSignedOut: {}),
                                    isSignedIn: { true })
        guard case .made(let id) = await library.makeRoomRow(code: code, hostKey: key, title: title, started: Date())
        else { return false }
        row = id
        guard await openRoom() else { return false }
        resume()
        return true
    }

    private func openRoom() async -> Bool {
        guard let answer = await call(["open"], json: Data("{}".utf8)),
              CoHostRules.openOutcome(status: answer.status) == .ready else { return false }
        ready = true
        last = nil
        if !ownerAllowed { _ = await call(["owner-control"], json: CoHostRules.ownerControlBody(allow: false)) }
        await refreshListing()
        await publish()
        return true
    }

    func resume() {
        listening?.cancel()
        pinging?.cancel()
        listening = Task { [weak self] in await self?.run() }
        pinging = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(LiveTruthRules.pingInterval * 1e9))
                guard !Task.isCancelled else { return }
                guard let self else { return }
                _ = await self.call(LiveTruthRules.pingPath, json: LiveTruthRules.pingBody(state: self.recState, takeNo: self.takeNo))
            }
        }
    }

    func pause() {
        listening?.cancel()
        pinging?.cancel()
    }

    func setOwnerAllowed(_ allowed: Bool?) {
        let next = allowed ?? true
        guard next != ownerAllowed else { return }
        ownerAllowed = next
        if !next { people = CoHostRules.withoutDoor(CoHostRules.withoutOwner(people)) }
        Task { _ = await call(["owner-control"], json: CoHostRules.ownerControlBody(allow: next)) }
    }

    /// The switch went off and nobody was invited: the service is told, and this side ends.
    func leaveForTheSwitch() async {
        pause()
        _ = await call(["owner-control"], json: CoHostRules.ownerControlBody(allow: false))
        await end(reason: RoomWebOff.closeReason)
    }

    /// The questions session closes for good, and the helpers\u{2019} room with it.
    func end(reason: String? = nil) async {
        pause()
        if let url = QuestionsRules.sessionURL(code, "close", base: apiBase) {
            _ = await send(url, json: Data((reason.map { "{\"end\":true,\"reason\":\"\($0)\"}" } ?? "{\"end\":true}").utf8))
        }
    }

    func remove(_ id: String) async -> Bool {
        let body = try? JSONSerialization.data(withJSONObject: ["id": id])
        let ok = await call(["remove"], json: body).map { (200..<300).contains($0.status) } == true
        await refreshListing()
        return ok
    }

    func refreshListing() async {
        guard let answer = await call(["cohosts"], method: "GET"), (200..<300).contains(answer.status),
              let listing = CoHostRules.decodeListing(answer.data) else { return }
        people = ownerAllowed ? listing.people : CoHostRules.withoutDoor(CoHostRules.withoutOwner(listing.people))
    }

    // MARK: Out

    private func snapshot() -> CoHostRules.Snapshot? {
        guard let m = mac.world.current else { return nil }
        var input = CoHostRules.Input()
        input.sessionName = m.room.name
        input.hostName = "Ada"
        input.recording = m.isRecording
        input.paused = mac.world.engine.paused
        input.countingDown = m.countdown != nil
        input = CoHostRules.inRoom(input, shown: false, inTake: m.isRecording)
        var web = RoomWebControls.make(m, hostName: "Ada",
                                       share: RoomWebControls.share(m, facts: mac.shareFacts(windows: false)))
        mac.presenters.tell(&web)
        input.web = web
        if !m.room.questionsOn { input.questionsOff = true }
        return CoHostRules.snapshot(input, clock: nil, nowMs: Int64(Date().timeIntervalSince1970 * 1000), thumbs: [:])
    }

    /// The beat: a changed snapshot goes up.
    func follow() {
        if ready { followRecording() }
        if ready, Date().timeIntervalSince(pulled) >= CrewRules.safetyPullInterval { pull() }
        guard ready, !publishing else { return }
        Task { await publish() }
    }

    private func publish() async {
        guard !publishing, let next = snapshot(), last.map({ !next.sameAs($0) }) ?? true,
              let body = CoHostRules.encode(next, rev: rev + 1) else { return }
        publishing = true
        defer { publishing = false }
        guard let answer = await call(["state"], json: body) else { return }
        switch answer.status {
        case 200..<300:
            rev += 1
            last = next
            hasPublished = true
            sent = String(decoding: body, as: UTF8.self)
        case 409:
            rev = ((try? JSONSerialization.jsonObject(with: answer.data)) as? [String: Any])?["rev"] as? Int ?? rev + 1
        case 403, 404:
            ready = false   // the room is gone: the run opens it again
            resume()
        default: break
        }
    }

    // MARK: In

    // MARK: Recording and records (as `CoHostService`)

    private var takeNo: Int { max(1, mac.world.engine.takes) }

    /// One event for each change of the recording: the service takes feedback only while a take runs.
    private func followRecording() {
        let facts = mac.world.engine.roomFacts
        let next: LedgerRules.RecState = !facts.isRecording ? .off : mac.world.engine.paused ? .paused : .running
        let kinds = LedgerRules.transitions(from: recState, to: next)
        guard !kinds.isEmpty else { return }
        recState = next
        for kind in kinds {
            let item = LedgerRules.OutboxItem(cid: UUID().uuidString, kind: kind, takeMs: nil, takeNo: takeNo,
                                              macAt: Int64(Date().timeIntervalSince1970 * 1000))
            guard let body = LedgerRules.eventBody(item) else { continue }
            let before = events
            events = Task { [weak self] in
                await before?.value
                _ = await self?.call(["event"], json: body)
            }
        }
    }

    private func pull() {
        pulled = Date()
        let before = pullRun
        pullRun = Task { [weak self] in
            await before?.value
            guard let self, let url = CoHostRules.url(origin: self.mac.origin, code: self.teamCode, path: ["records"],
                                                      query: CrewRules.recordsQuery(after: self.records.lastSeq)),
                  let answer = await self.send(url, method: "GET", json: nil), answer.ok,
                  let read = CrewRules.decodeRecords(answer.data) else { return }
            let notes = read.records.filter { if case .message = $0 { return false } else { return true } }
            self.records = CrewRules.merge(self.records, records: notes,
                                           last: max(read.last, read.records.map(\.seq).max() ?? 0))
        }
    }

    /// The Mac changing somebody’s role (`CoHostService.setRole`).
    func setRole(_ id: String, operator isOperator: Bool) async {
        let role = isOperator ? CoHostRules.roleOperator : CoHostRules.roleModerator
        guard let body = CoHostRules.roleBody(id: id, role: role) else { return }
        _ = await call(["role"], json: body)
        await refreshListing()
    }

    private enum End { case gone, dropped }

    private func run() async {
        while !Task.isCancelled {
            if !ready {
                guard await openRoom() else {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                reopened += 1
                lastSeq = 0
            }
            if await listen() == .gone { ready = false }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    private func listen() async -> End {
        guard let url = CoHostRules.url(origin: mac.origin, code: teamCode, path: ["host", "stream"],
                                        query: [("after", String(lastSeq))]) else { return .dropped }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.setValue(key, forHTTPHeaderField: "X-Host-Key")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.greenroomBytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if CoHostRules.isGone(status: status) { return .gone }
            guard status == 200 else { return .dropped }
            var parser = SSEParser()
            var line: [UInt8] = []
            for try await byte in bytes {
                if byte != 10 { line.append(byte); continue }
                if line.last == 13 { line.removeLast() }
                let text = String(decoding: line, as: UTF8.self)
                line.removeAll(keepingCapacity: true)
                if let event = parser.feed(text), event.name == "host",
                   let decoded = CoHostRules.decodeHostEvent(Data(event.data.utf8), fallbackSeq: event.id.flatMap(Int.init)) {
                    handle(decoded)
                }
            }
        } catch {}
        return .dropped
    }

    private func handle(_ event: CoHostRules.HostEvent) {
        if event.seq > 0 { lastSeq = max(lastSeq, event.seq) }
        switch event.payload {
        case .joined, .watching:
            Task { await refreshListing() }
        case .record:
            pull()
            mac.talk.nudge()
        case .action(let incoming):
            guard case .run = handled.arrive(incoming.id) else { return }
            let before = queue
            queue = Task { await before?.value; await act(incoming) }
        default: break
        }
    }

    private func act(_ action: CoHostRules.Incoming) async {
        func verdict() -> CoHostRules.RoomSenderVerdict {
            CoHostRules.roomSender(id: action.fromID, fromOwner: action.fromOwner, people: people, removing: [],
                                   ownerAllowed: ownerAllowed)
        }
        var who = verdict()
        if who == .unlisted { await refreshListing(); who = verdict() }
        guard case .allowed(let sender) = who else {
            if case .refused(let why) = who { return await answer(action, why) }
            return await answer(action, CoHostRules.senderGone)
        }
        if let room = action.room {
            guard let model = mac.world.current else { return await answer(action, RoomWebControls.cannot) }
            // Answered when the presenter\u{2019}s page does.
            if case .presenterChat(let to, let text) = room {
                return mac.presenters.helperSays(text, crew: action.fromID, to: to, cid: action.id) { [weak self] why in
                    Task { await self?.answer(action, why) }
                }
            }
            let share = RoomWebControls.share(model, facts: mac.shareFacts(windows: false))
            switch RoomWebControls.perform(room, from: sender, model: model, hostName: "Ada", share: share,
                                           actions: mac.world.actions) {
            case .done: await answer(action, nil)
            case .refused(let why): await answer(action, why)
            case .close:
                await answer(action, nil)
                mac.world.actions.confirmClose()
            }
            return
        }
        guard case .command(let command) = action.decoded, let now = snapshot() else {
            if case .refused(let why) = action.decoded { return await answer(action, why) }
            return await answer(action, RoomWebControls.cannot)
        }
        if let why = CoHostRules.check(command, against: now) { return await answer(action, why) }
        switch command {
        case .record: mac.world.engine.recordTake()
        case .stopRecording:
            mac.world.engine.requestStopRecording()
            mac.world.engine.confirmExitAsk()
        default:
            return await answer(action, "Not rehearsed.")
        }
        await answer(action, nil)
    }

    private func answer(_ action: CoHostRules.Incoming, _ error: String?) async {
        ran.append("\(action.type) \(error ?? "ok")")
        guard let body = CoHostRules.ackBody(id: action.id, error: error) else { return }
        handled.finish(action.id, answer: body)
        _ = await call(["ack"], json: body)
    }

    // MARK: Network

    func send(_ url: URL, method: String = "POST", json: Data?) async -> (status: Int, data: Data, ok: Bool)? {
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = method
        request.timeoutInterval = 10
        if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "X-Host-Key") }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = json
        }
        guard let (data, response) = try? await session.greenroomData(for: request) else { return nil }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (status, data, (200..<300).contains(status))
    }

    func call(_ path: [String], method: String = "POST", json: Data? = nil) async -> (status: Int, data: Data)? {
        guard let url = CoHostRules.url(origin: mac.origin, code: teamCode, path: path),
              let answer = await send(url, method: method, json: json) else { return nil }
        return (answer.status, answer.data)
    }
}
