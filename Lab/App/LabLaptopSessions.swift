//
//  LabLaptopSessions.swift
//
//  The lab's laptops without a pairing code, and this Mac as one member of a server session, the same one the website
//  shows (docs/specs/lab-crew.md CR39 step 2; server/lab/API-live.md): what may be started on, starting and joining,
//  the session's state by polling, a `mac` permit per laptop (renewed, and taken back), and everything that is said to
//  the server during it. Only pictures, sound, input, drawing and laptop controls go straight to a laptop, in
//  `LabDeviceHub`. Permits are in memory only. Never log a permit, a fingerprint, a name, an email or a message.
//
import Combine
import Foundation

/// The permit of one laptop, read by the agent's queue each time it opens a connection.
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

    /// The session this Mac is in, as the server last said it.
    @Published private(set) var snapshot: LabLiveSnapshot?
    /// Notes and chat, in order.
    @Published private(set) var messages: [LabLiveMessage] = []
    /// What the ended session left, until the next one.
    @Published private(set) var ended: LabLiveEnded?
    /// Open sessions this account is crew of ("Live now").
    @Published private(set) var others: [LabLiveSummary] = []
    /// The server's words for the last thing it refused.
    @Published var refused: String?
    /// The server has not been heard for a while.
    @Published private(set) var serverLost = false
    /// The code of that refusal: "host_workdrive" and "host_upload" are put right on the website.
    @Published private(set) var refusedCode: String?
    /// By place: what is missing before a session of mine there can record.
    @Published private(set) var recordingNeeds: [String: String] = [:]
    /// The session `ended` is of, while its recordings are still going up.
    private var endedFrom: String?
    /// Server time minus this Mac's, ms.
    private var skew: Double = 0

    private struct Link {
        var row: String
        var role: LabLiveRole
        var permit: LabPermitBox
        var renewedAt: TimeInterval
        var granted = false
    }
    /// By the server's laptop id.
    private var links: [String: Link] = [:]
    /// Laptops this Mac left, or could not reach, while the session goes on.
    private var away: Set<String> = []
    private var joined: (id: String, n: Int, h: String)?
    private var pollTask: Task<Void, Never>?
    /// Held talk is said again before the server lets it lapse.
    private var talkTasks: [String: Task<Void, Never>] = [:]

    /// Called before a laptop is taken out of `hub.machines`, with why: a recording of it is ended first (M8).
    var onLeaving: ((String, LabDeparture) -> Void)?

    private let account: LabAccountStore
    private let hub: LabDeviceHub
    private let available: Bool
    private let renewEvery: TimeInterval
    private let clock: () -> TimeInterval
    private let sleep: (TimeInterval) async -> Void
    private var bag = Set<AnyCancellable>()

    static let liveRoute = "/api/labs/live"

    init(account: LabAccountStore, hub: LabDeviceHub, available: Bool = LabService.hasLabServer(LabService.labOrigin),
         renewEvery: TimeInterval = 50, clock: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.account = account; self.hub = hub; self.available = available
        self.renewEvery = renewEvery; self.clock = clock; self.sleep = sleep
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

    private var client: LabLabsClient { LabLabsClient(service: account.client, available: available) }

    var sessionID: String? { joined?.id }

    // MARK: Recording (CR46): the laptop records, by the server's order

    /// The laptop in this row records itself: nothing of it is written on this Mac.
    func records(_ row: String) -> Bool { links.values.contains { $0.row == row } }

    /// The time by the server's clock, ms.
    var serverNow: Double { clock() * 1000 + skew }

    var mayRecord: Bool { snapshot?.you.role.mayDrive == true }

    /// Something of this session records, or is about to.
    var isRecording: Bool { snapshot?.laptops.contains { ($0.rec?.state ?? "off") != "off" } == true }

    /// The rows that could start recording now.
    var startableRows: [String] {
        guard mayRecord, let snapshot else { return [] }
        return snapshot.laptops.filter { ($0.rec?.state ?? "off") == "off" && !LabLiveRecordRules.button($0, now: serverNow).disabled }
            .compactMap { links[$0.laptop]?.row }
    }

    /// Record or stop, all together or none (`/record`).
    @discardableResult
    func record(_ laptops: [String], on: Bool, camera: Bool = true, microphone: Bool = true) async -> Bool {
        var body: [String: LabJSON] = ["laptops": .list(laptops), "on": .flag(on)]
        if on && !camera { body["camera"] = .flag(false) }
        // Only a laptop that says it can record without the microphone is asked to.
        if on && !microphone && laptops.allSatisfy(offersMicrophone) { body["microphone"] = .flag(false) }
        return await say("record", body)
    }

    func offersMicrophone(_ laptop: String) -> Bool {
        links[laptop].map { hub.capabilities(for: $0.row).names.contains("microphone") } ?? false
    }

    struct SectionMade: Decodable, Equatable { var laptop: String; var take: Int; var id: Int; var n: Int }

    /// A section begins now on this laptop; it is named afterwards. Nil with `refused` saying why not.
    func addSection(_ laptop: String) async -> SectionMade? {
        guard let session = joined?.id else { return nil }
        struct Body: Encodable { var `do` = "add"; var laptop: String }
        struct Added: Decodable { var sections: [SectionMade] }
        do {
            let added: Added = try await client.send(Self.liveRoute + "/" + session + "/section", method: "POST", body: Body(laptop: laptop))
            await look()
            return added.sections.first
        } catch {
            refused = (error as? LabLabsError)?.errorDescription
            return nil
        }
    }

    /// Renames a section, or removes it (`name` nil).
    func changeSection(_ laptop: String, take: Int, id: Int, name: String?) async {
        let section: [String: LabJSON] = ["laptop": .text(laptop), "take": .number(Double(take)), "id": .number(Double(id))]
        var body: [String: LabJSON] = ["do": .text(name == nil ? "remove" : "rename"), "sections": .rows([section])]
        if let name { body["name"] = .text(name) }
        await say("section", body)
    }

    /// What is missing before a session on these rows can record.
    func needs(rows ids: [String]) -> String? {
        rows.filter { ids.contains($0.id) }.compactMap { $0.lab.flatMap { recordingNeeds[$0.place] } }.first
    }

    /// "4:12" or "Starting…" under a laptop that records itself, in the narrow column.
    func columnWord(_ row: String) -> String? {
        guard records(row), let l = laptop(row: row), let chip = LabLiveRecordRules.chip(l, now: serverNow) else { return nil }
        let clock = LabLiveRecordRules.clock(l.rec, now: serverNow)
        return clock.isEmpty ? chip : clock
    }

    func forgetRefusal() { refused = nil; refusedCode = nil }

    /// The website's live pages, where WorkDrive is connected and uploads allowed.
    static var websiteLive: URL? { URL(string: LabService.labOrigin + "/live/") }

    /// The ended session's uploads, asked again.
    func refreshEnded() async {
        guard let id = endedFrom, joined == nil else { return }
        guard let answer = try? await client.get(Self.liveRoute + "/" + id, as: LabLiveAnswer.self), endedFrom == id, let now = answer.ended,
              now.takes != nil else { return }
        ended = now
    }

    func dismissEnded() { ended = nil; endedFrom = nil }

    var myEmail: String { account.profile?.email ?? "" }

    // MARK: The list

    /// The lab's laptops and the paired ones, each once.
    var rows: [LabLaptopRow] {
        var all = laptops
        var phases = self.phases, left = self.left
        // A joined session's laptops that this person has no booking on.
        for l in snapshot?.laptops ?? [] {
            guard let link = links[l.laptop], !all.contains(where: { $0.laptop == l.laptop }) else { continue }
            all.append(LabServerLaptop(place: snapshot?.place ?? "", lab: snapshot?.lab ?? "", laptop: l.laptop, name: l.name, kind: l.kind ?? "",
                                       online: l.connected, ready: false, why: "", until: 0, bonjour: link.row))
        }
        for (id, phase) in phases where phase == .connecting {
            if hub.statuses[id]?.linked == true { phases[id] = .connected }
            else if hub.holder(for: id) != nil { left[id] = .busy }
        }
        return LabLaptopRules.rows(lab: all, paired: hub.paired, nearby: Set(hub.found.map(\.id)), phases: phases, left: left, looking: hub.looking, refused: hub.networkRefused)
    }

    /// The server's id of the laptop in a row.
    func laptopID(_ row: String) -> String? {
        links.first { $0.value.row == row }?.key ?? laptops.first { LabLaptopRules.rowID($0) == row }?.laptop
    }

    /// The row of a laptop of the session, once connected to.
    func rowID(_ laptop: String) -> String? { links[laptop]?.row }

    func laptop(row: String) -> LabLiveLaptop? {
        guard let id = laptopID(row) else { return nil }
        return snapshot?.laptops.first { $0.laptop == id }
    }

    func refresh() async {
        guard account.signedIn else { return signedOut() }
        guard available else { list = .unavailable; return }
        if list != .loaded { list = .loading }
        do {
            let orgs = try await client.labs()
            var found: [LabServerLaptop] = []
            var needs: [String: String] = [:]
            var owned: [String: LabOwner] = [:], listed: [String: Set<String>] = [:]
            for org in orgs.labs {
                listed[org.place] = Set(org.laptops.map(\.laptop))
                for l in org.laptops where l.bonjour?.isEmpty == false { owned[l.bonjour ?? ""] = LabOwner(place: org.place, laptop: l.laptop) }
                let choices: LabLiveChoices = try await client.get(Self.liveRoute + "/laptops?place=" + org.place)
                found += LabLiveRules.laptops(choices.laptops, place: org.place, lab: org.name)
                needs[org.place] = LabLiveRecordRules.needs(workdrive: choices.workdrive, uploads: choices.uploads)
            }
            struct Open: Decodable { var sessions: [LabLiveSummary] }
            let open: Open = try await client.get(Self.liveRoute)
            others = open.sessions
            for l in found where !l.bonjour.isEmpty { owned[l.bonjour] = LabOwner(place: l.place, laptop: l.laptop) }
            hub.heldByLabs(owned, listed: listed)
            laptops = found
            recordingNeeds = needs
            // What a try failed on is the new list's to say.
            left = left.filter { $0.value == .bookingOver || $0.value == .accessTaken }
            list = .loaded
            hub.setLabLaptops(Set(found.map(\.bonjour).filter { !$0.isEmpty }))
            hub.expect(Set(found.filter(\.online).map(\.bonjour).filter { !$0.isEmpty }))
        } catch LabLabsError.signedOut {
            signedOut()
        } catch {
            list = .unreachable
        }
    }

    /// The person has read why a laptop's session ended.
    func dismiss(_ id: String) {
        guard left[id] != nil else { return }
        left[id] = nil
        if let laptop = laptopID(id) { away.remove(laptop) }
        Task { await refresh() }
    }

    // MARK: Starting, joining, leaving

    /// Start a session on these rows. False with `refused` or the rows' problems saying why not.
    @discardableResult
    func start(_ ids: [String], name: String, website: String, crew: [(email: String, role: LabLiveRole)] = []) async -> Bool {
        let chosen = rows.filter { ids.contains($0.id) && !$0.paired && $0.lab != nil }
        guard joined == nil, let place = chosen.first?.lab?.place, !chosen.isEmpty, chosen.allSatisfy({ phases[$0.id] == nil }) else { return false }
        refused = nil
        for row in chosen { left[row.id] = nil; phases[row.id] = .starting }
        struct Body: Encodable {
            struct Person: Encodable { var email: String; var role: String }
            var place: String, name: String, website: String, laptops: [String], crew: [Person], tz: String
        }
        struct Started: Decodable { var session: String }
        let body = Body(place: place, name: name.isEmpty ? "Session" : name, website: website,
                        laptops: chosen.compactMap { $0.lab?.laptop }, crew: crew.map { Body.Person(email: $0.email, role: $0.role.rawValue) },
                        tz: TimeZone.current.identifier)
        do {
            let names = Dictionary(chosen.compactMap { row in row.lab.map { ($0.laptop, row.name) } }, uniquingKeysWith: { a, _ in a })
            let started: Started = try await client.startSession(Self.liveRoute, body: body, names: names)
            guard LabLiveRules.isID(started.session) else { throw LabLabsError.badAnswer }
            begin(started.session)
            await look()
            return joined != nil
        } catch {
            for row in chosen { phases[row.id] = nil; left[row.id] = .failed }
            refused = (error as? LabLabsError)?.errorDescription
            return false
        }
    }

    func start(_ id: String) async {
        if joined != nil { return dismissAway(id) }
        await start([id], name: "", website: "")
    }

    private func dismissAway(_ id: String) {
        left[id] = nil
        if let laptop = laptopID(id) { away.remove(laptop) }
        Task { await look() }
    }

    /// Join a session from "Live now", or open one that is already mine.
    func join(_ session: String) async {
        guard joined?.id != session, LabLiveRules.isID(session) else { return }
        if joined != nil { close(.byPerson) }
        begin(session)
        await look()
    }

    private func begin(_ session: String) {
        joined = (session, 0, "")
        messages = []
        ended = nil
        endedFrom = nil
        away = []
        serverLost = false
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var every: TimeInterval = 1
            while !Task.isCancelled {
                await self?.sleepFor(every)
                guard let self, !Task.isCancelled, self.joined?.id == session else { return }
                every = await self.look()
            }
        }
    }

    private func sleepFor(_ seconds: TimeInterval) async { await sleep(seconds) }

    /// One look at the session; what the server says is done to the connections. Returns when to look again.
    @discardableResult
    func look() async -> TimeInterval {
        guard let session = joined else { return 1 }
        let path = Self.liveRoute + "/" + session.id + (session.h.isEmpty ? "" : "/changes?since=\(session.n)&h=\(session.h)")
        do {
            let answer: LabLiveAnswer = try await client.get(path)
            guard joined?.id == session.id else { return 1 }
            serverLost = false
            if let now = answer.now { skew = now - clock() * 1000 }
            if let over = answer.ended { finish(over); return 1 }
            // Not crew (any more): nothing of it is ours.
            if answer.you != nil { close(.accessTaken); return 1 }
            if let items = answer.items { messages = LabLiveRules.merge(messages, items) }
            joined = (session.id, answer.n ?? session.n, answer.state == nil ? session.h : answer.h ?? "")
            if let state = answer.state { snapshot = state }
            await reconcile()
            return max(0.2, (answer.every ?? 1000) / 1000)
        } catch LabLabsError.signedOut {
            signedOut()
        } catch LabLabsError.refused(let status, let code, _, _) where status == 404 || code == "ended" {
            guard joined?.id == session.id else { return 1 }
            close(status == 404 ? .accessTaken : .sessionEnded)
        } catch {
            serverLost = true
        }
        return 2
    }

    private func reconcile() async {
        let change = LabLiveRules.change(snapshot, linked: links.mapValues(\.role), away: away)
        for id in change.drop {
            let why = snapshot?.left?.first { $0.laptop == id }?.reason ?? ""
            let problem = LabLiveRules.problem(left: why)
            unlink(id, departure(problem), problem: problem)
        }
        for id in change.rejoin { unlink(id, .sessionEnded, problem: nil) }
        for id in change.join + change.rejoin { await link(id) }
        let now = clock()
        for (id, l) in links where now - l.renewedAt >= renewEvery { await renew(id) }
        grant()
    }

    /// Who the server says has control of each laptop.
    private func grant() {
        guard let snapshot else { return }
        for l in snapshot.laptops {
            guard var link = links[l.laptop] else { continue }
            let mine = l.control?.email == snapshot.you.email
            guard mine != link.granted else { continue }
            link.granted = mine
            links[l.laptop] = link
            hub.grantLab(link.row, mine, because: mine ? nil : l.control.map { "\($0.name) has control." })
        }
    }

    private func permit(_ laptop: String) async -> LabMacPermit? {
        guard let session = joined?.id, let fingerprint = await hub.fingerprint() else { return nil }
        do {
            let p: LabMacPermit = try await client.send(Self.liveRoute + "/" + session + "/mac-permit", method: "POST",
                                                        body: ["laptop": laptop, "fingerprint": fingerprint])
            return joined?.id == session && !p.laptop.bonjour.isEmpty && p.laptop.fingerprint.count == 64 ? p : nil
        } catch {
            guard joined?.id == session, let refusal = error as? LabLabsError else { return nil }
            if case .refused(let status, let code, _, _) = refusal {
                let row = links[laptop]?.row ?? laptops.first { $0.laptop == laptop }.map(LabLaptopRules.rowID)
                if code == "old_agent", let row { left[row] = .oldAgent; phases[row] = nil; away.insert(laptop) }
                else if status == 404 || code == "ended" || code == "gone" || code == "finishing" { unlink(laptop, .sessionEnded, problem: nil) }
            }
            return nil
        }
    }

    private func link(_ laptop: String) async {
        guard links[laptop] == nil, let p = await permit(laptop), links[laptop] == nil, let session = joined?.id else { return }
        let id = p.laptop.bonjour
        let box = LabPermitBox(p.permit)
        let member = LabMemberLink(session: session, permit: { box.permit },
                                   control: { [weak self] on in Task { @MainActor in await self?.control(laptop, on ? "take" : "release") } },
                                   talk: { [weak self] on in Task { @MainActor in self?.talk(laptop, on) } })
        // A pairing with it does not count (CR53), also for a laptop the list did not name.
        hub.heldByLabs([id: LabOwner(place: snapshot?.place ?? "", laptop: laptop)])
        guard hub.addLab(id: id, name: p.laptop.name, fingerprint: p.laptop.fingerprint, member: member) else { return }
        links[laptop] = Link(row: id, role: p.role, permit: box, renewedAt: clock())
        phases[id] = .connecting
        left[id] = hub.isNearby(id) ? nil : .notOnThisNetwork
    }

    private func renew(_ laptop: String) async {
        guard let p = await permit(laptop), var link = links[laptop] else { return }
        if p.role != link.role {
            unlink(laptop, .sessionEnded, problem: nil)
            return await self.link(laptop)
        }
        link.permit.permit = p.permit
        link.renewedAt = clock()
        links[laptop] = link
        left[link.row] = nil
        hub.renewLab(link.row)
    }

    private func unlink(_ laptop: String, _ why: LabDeparture, problem: LabLaptopProblem?) {
        talkTasks.removeValue(forKey: laptop)?.cancel()
        guard let link = links.removeValue(forKey: laptop) else { return }
        phases[link.row] = nil
        left[link.row] = problem
        onLeaving?(link.row, why)
        hub.removeLab(link.row)
    }

    private func departure(_ problem: LabLaptopProblem?) -> LabDeparture {
        problem == .bookingOver ? .bookingOver : problem == .accessTaken ? .accessTaken : .sessionEnded
    }

    /// Leaves one laptop of the session on this Mac; the session goes on, and ends when the last is left.
    func end(_ id: String) async {
        guard let laptop = laptopID(id), joined != nil else { phases[id] = nil; return }
        away.insert(laptop)
        unlink(laptop, .byPerson, problem: nil)
        if links.isEmpty { await endSession() }
    }

    /// End session: the host ends it for everybody; anybody else leaves it.
    func endSession() async {
        guard let session = joined?.id else { return }
        let host = snapshot?.you.role.isHost ?? true
        close(.byPerson)
        struct Done: Decodable {}
        _ = try? await client.send(Self.liveRoute + "/" + session + (host ? "/end" : "/leave"), method: "POST", as: Done.self)
        if host, let answer = try? await client.get(Self.liveRoute + "/" + session, as: LabLiveAnswer.self), joined == nil {
            ended = answer.ended
            endedFrom = session
        }
        await refresh()
    }

    private func finish(_ over: LabLiveEnded) {
        let id = joined?.id
        close(.sessionEnded)
        ended = over
        endedFrom = id
        Task { await refresh() }
    }

    /// Lets every laptop of the session go.
    private func close(_ why: LabDeparture) {
        pollTask?.cancel(); pollTask = nil
        for id in Array(links.keys) { unlink(id, why, problem: why == .accessTaken ? .accessTaken : nil) }
        for (id, phase) in phases where phase == .starting { phases[id] = nil }
        joined = nil
        snapshot = nil
        away = []
    }

    // MARK: Said during the session

    private struct Done: Decodable {}

    /// One write to the session (`server/lab/API-live.md`, "Writes"). False with `refused` saying why.
    @discardableResult
    func say(_ what: String, _ body: [String: LabJSON] = [:]) async -> Bool {
        guard let session = joined?.id else { return false }
        do {
            _ = try await client.send(Self.liveRoute + "/" + session + "/" + what, method: "POST", body: body, as: Done.self)
            refused = nil
            refusedCode = nil
            await look()
            return true
        } catch {
            if case .refused(_, let code, _, _) = error as? LabLabsError { refusedCode = code }
            refused = (error as? LabLabsError)?.errorDescription
            return false
        }
    }

    private func control(_ laptop: String, _ what: String) async {
        let held = snapshot?.laptops.first { $0.laptop == laptop }?.control
        // Somebody else has it: ask them. The host takes it.
        let ask = what == "take" && held != nil && held?.email != snapshot?.you.email && snapshot?.you.role.isHost != true
        if !(await say("control", ["laptop": .text(laptop), "do": .text(ask ? "ask" : what)])), let link = links[laptop], what == "take" {
            hub.grantLab(link.row, false, because: refused)
        }
    }

    private func talk(_ laptop: String, _ on: Bool) {
        talkTasks.removeValue(forKey: laptop)?.cancel()
        let body: [String: LabJSON] = ["laptop": .text(laptop), "on": .flag(on)]
        talkTasks[laptop] = Task { [weak self] in
            repeat {
                guard let self, await self.say("talk", body), on else { return }
                await self.sleepFor(4)
            } while !Task.isCancelled
        }
    }

    private func signedOut() {
        hub.expect([])
        close(.signedOut)
        for (id, phase) in phases where phase != .idle { phases[id] = nil }
        list = .signedOut
        laptops = []
        others = []
        recordingNeeds = [:]
        messages = []
        ended = nil
        left = [:]
        hub.setLabLaptops([])
    }
}

/// A value of a write's body.
enum LabJSON: Encodable, Equatable {
    case text(String), flag(Bool), number(Double), list([String]), rows([[String: LabJSON]])

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .text(let v): try c.encode(v)
        case .flag(let v): try c.encode(v)
        case .number(let v): if v == v.rounded() { try c.encode(Int(v)) } else { try c.encode(v) }
        case .list(let v): try c.encode(v)
        case .rows(let v): try c.encode(v)
        }
    }
}
