//
//  LabLaptopSessions.swift
//
//  Sessions on the lab's laptops without a pairing code (docs/specs/lab-crew.md CR39; server/lab/API-live.md). The list,
//  Start session, and while one runs: the permit renewed, the laptop in `LabDeviceHub.machines` with the certificate the
//  server named pinned, and taken out when the session is over. The model the screens are built on; permits are in memory
//  only. Never log a permit, a fingerprint or a name.
//
import Combine
import Foundation

/// The permit of one session, read by the agent's queue each time it opens a connection.
final class LabPermitBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String
    init(_ value: String) { self.value = value }
    var permit: String {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

@MainActor
final class LabLaptopSessions: ObservableObject {
    enum List: Equatable {
        case signedOut
        /// This build has no Lab server.
        case unavailable
        case loading, loaded
        case unreachable
    }

    @Published private(set) var list: List = .signedOut
    @Published private var laptops: [LabServerLaptop] = []
    @Published private var phases: [String: LabLaptopPhase] = [:]
    /// What a row's last try or session ended on.
    @Published private var left: [String: LabLaptopProblem] = [:]

    private struct Running {
        var session: String
        var permit: LabPermitBox
        var task: Task<Void, Never>?
    }
    private var running: [String: Running] = [:]
    /// Called before a laptop is taken out of `hub.machines`, with why: a recording of it is ended first (M8).
    var onLeaving: ((String, LabDeparture) -> Void)?

    private let account: LabAccountStore
    private let hub: LabDeviceHub
    private let available: Bool
    /// Seconds between two looks at a session, and between two renewals.
    private let pollEvery: TimeInterval, renewEvery: TimeInterval
    private let sleep: (TimeInterval) async -> Void
    private var bag = Set<AnyCancellable>()

    static let route = "/api/labs/live/mac"
    /// How many looks, a second apart, before giving up on a laptop that has not heard of its session.
    static let readyTries = 20

    init(account: LabAccountStore, hub: LabDeviceHub, available: Bool = LabService.hasLabServer(LabService.labOrigin),
         pollEvery: TimeInterval = 5, renewEvery: TimeInterval = 50,
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.account = account; self.hub = hub; self.available = available
        self.pollEvery = pollEvery; self.renewEvery = renewEvery; self.sleep = sleep
        hub.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        hub.onRemoveLab = { [weak self] id in Task { await self?.end(id) } }
        account.$signedIn.removeDuplicates().dropFirst().sink { [weak self] signedIn in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                if signedIn { Task { await self.refresh() } } else { self.signedOut() }
            } }
        }.store(in: &bag)
        if account.signedIn { list = available ? .loading : .unavailable }
    }

    /// The lab's laptops and the paired ones, each once.
    var rows: [LabLaptopRow] {
        var phases = self.phases, left = self.left
        for (id, phase) in phases where phase == .connecting {
            if hub.statuses[id]?.linked == true { phases[id] = .connected }
            else if hub.holder(for: id) != nil { left[id] = .busy }
        }
        return LabLaptopRules.rows(lab: laptops, paired: hub.paired, nearby: Set(hub.found.map(\.id)), phases: phases, left: left, looking: hub.looking, refused: hub.networkRefused)
    }

    func refresh() async {
        guard account.signedIn else { return signedOut() }
        guard available else { list = .unavailable; return }
        if list != .loaded { list = .loading }
        switch await account.client.call(Self.route + "/laptops") {
        case .ok(let data):
            guard let found = LabLaptopRules.decodeList(data) else { list = .unreachable; return }
            // A laptop the person just lost stays, with why, until they have seen it (`dismiss`).
            let listed = Set(found.map(LabLaptopRules.rowID))
            let lost = laptops.filter { !listed.contains(LabLaptopRules.rowID($0)) && isEnding(left[LabLaptopRules.rowID($0)]) }
                .map { old -> LabServerLaptop in var o = old; o.ready = false; return o }
            laptops = found + lost
            // What a try failed on is the new list's to say.
            left = left.filter { isEnding($0.value) }
            list = .loaded
            hub.setLabLaptops(Set(found.map(\.bonjour).filter { !$0.isEmpty }))
            hub.expect(Set(found.filter(\.online).map(\.bonjour).filter { !$0.isEmpty }))
        case .signedOut: signedOut()
        case .refused, .unreachable: list = .unreachable
        }
    }

    /// What ended a session, and is worth saying until read.
    private func isEnding(_ problem: LabLaptopProblem?) -> Bool { problem == .bookingOver || problem == .accessTaken }

    /// The person has read why a laptop's session ended.
    func dismiss(_ id: String) {
        guard left[id] != nil else { return }
        left[id] = nil
        Task { await refresh() }
    }

    /// Start session on a lab laptop that is not paired. Returns once the laptop is in `hub.machines`, or it cannot be.
    func start(_ id: String) async {
        guard let row = rows.first(where: { $0.id == id }), let laptop = row.lab, !row.paired, running[id] == nil, phases[id] == nil else { return }
        left[id] = nil
        // Not here: never another laptop, and nothing is asked of the server. The row says so by itself.
        guard hub.isNearby(id) else { return }
        phases[id] = .starting
        guard let fingerprint = await hub.fingerprint() else { return fail(id, .failed) }
        let body: [String: String] = ["place": laptop.place, "laptop": laptop.laptop, "fingerprint": fingerprint, "tz": TimeZone.current.identifier]
        let started: LabLaptopRules.Started
        switch await account.client.call(Self.route, method: "POST", json: try? JSONSerialization.data(withJSONObject: body)) {
        case .ok(let data):
            guard let s = LabLaptopRules.decodeStart(data) else { return fail(id, .failed) }
            started = s
        case .refused(let status, let data): return fail(id, LabLaptopRules.problem(status: status, data: data))
        case .unreachable: return fail(id, .serverUnreachable)
        case .signedOut: return signedOut()
        }
        guard started.bonjour == id else {
            await tell(started.session, "end")
            return fail(id, .notOnThisNetwork)
        }
        // The laptop lets nobody in before it has heard of the session.
        var ready = false
        for _ in 0..<Self.readyTries where !ready && phases[id] == .starting {
            guard case .ok(let data) = await account.client.call(Self.route + "/" + started.session) else { await sleep(1); continue }
            let state = LabLaptopRules.json(data)
            if state["state"] as? String == "ended" { return fail(id, LabLaptopRules.problem(ended: state["reason"] as? String ?? "")) }
            ready = state["ready"] as? Bool == true
            if !ready { await sleep(1) }
        }
        // Ended by the person while it was starting.
        guard phases[id] == .starting else { return await tell(started.session, "end") }
        guard ready else {
            await tell(started.session, "end")
            return fail(id, .offline)
        }
        let box = LabPermitBox(started.permit)
        guard hub.addLab(id: id, name: started.name, fingerprint: started.fingerprint, permit: { box.permit }) else {
            await tell(started.session, "end")
            return fail(id, .failed)
        }
        phases[id] = .connecting
        running[id] = Running(session: started.session, permit: box)
        running[id]?.task = Task { [weak self] in await self?.keep(id, session: started.session) }
    }

    /// End session.
    func end(_ id: String) async {
        let session = running[id]?.session
        stop(id, .byPerson)
        left[id] = nil
        guard let session else { return }
        await tell(session, "end")
        await refresh()
    }

    private func tell(_ session: String, _ what: String) async {
        _ = await account.client.call(Self.route + "/" + session + "/" + what, method: "POST", json: Data("{}".utf8))
    }

    /// While a session runs: look often (a laptop taken away is soon known), renew in time.
    private func keep(_ id: String, session: String) async {
        var waited: TimeInterval = 0
        while !Task.isCancelled, running[id]?.session == session {
            await sleep(pollEvery)
            waited += pollEvery
            if Task.isCancelled || running[id]?.session != session { return }
            let answer: ServiceAnswer
            let renewing = waited >= renewEvery || left[id] == .serverUnreachable
            if renewing {
                guard let fingerprint = await hub.fingerprint() else { continue }
                let body = try? JSONSerialization.data(withJSONObject: ["fingerprint": fingerprint])
                answer = await account.client.call(Self.route + "/" + session + "/renew", method: "POST", json: body)
            } else {
                answer = await account.client.call(Self.route + "/" + session)
            }
            if Task.isCancelled || running[id]?.session != session { return }
            switch answer {
            case .ok(let data):
                let o = LabLaptopRules.json(data)
                if o["state"] as? String == "ended" { return over(id, o["reason"] as? String ?? "") }
                if renewing, let permit = o["permit"] as? String {
                    waited = 0
                    left[id] = nil
                    running[id]?.permit.permit = permit
                    hub.renewLab(id)
                }
            case .refused(let status, let data):
                let o = LabLaptopRules.json(data)
                if o["code"] as? String == "ended" { return over(id, o["reason"] as? String ?? "") }
                if status == 404 { return over(id, "removed") }
                left[id] = .serverUnreachable
            case .unreachable: left[id] = .serverUnreachable
            case .signedOut: return signedOut()
            }
        }
    }

    private func over(_ id: String, _ reason: String) {
        let problem = LabLaptopRules.problem(ended: reason)
        stop(id, departure(problem))
        left[id] = problem
        Task { await refresh() }
    }

    private func fail(_ id: String, _ problem: LabLaptopProblem?) {
        stop(id, departure(problem))
        left[id] = problem
    }

    private func departure(_ problem: LabLaptopProblem?) -> LabDeparture {
        problem == .bookingOver ? .bookingOver : problem == .accessTaken ? .accessTaken : .sessionEnded
    }

    private func stop(_ id: String, _ why: LabDeparture) {
        running[id]?.task?.cancel()
        running[id] = nil
        phases[id] = nil
        onLeaving?(id, why)
        hub.removeLab(id)
    }

    private func signedOut() {
        hub.expect([])
        for id in Array(phases.keys) { stop(id, .signedOut) }
        list = .signedOut
        laptops = []
        left = [:]
        hub.setLabLaptops([])
    }
}
