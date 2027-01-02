//
//  LabLaptopTests.swift
//
//  Sessions on the lab's laptops without a pairing code (docs/specs/lab-crew.md CR39): the rules, and the model against a
//  service in memory. The connection itself is LabLaptopLoopbackTests'.
//
import Network
import XCTest

final class LabLaptopRulesTests: XCTestCase {
    private func laptop(_ bonjour: String, name: String = "Bench 1", why: String = "", ready: Bool = true) -> LabServerLaptop {
        LabServerLaptop(place: "lb_1", lab: "Lab", laptop: "lp_" + bonjour, name: name, kind: "mac", online: why != "offline", ready: ready, why: why, until: 0, bonjour: bonjour)
    }

    func testAPairedLaptopOfTheLabAppearsOnce() {
        let rows = LabLaptopRules.rows(lab: [laptop("aa"), laptop("bb", why: "busy", ready: false)],
                                       paired: [LabPairedDevice(id: "bb", name: "My Bench", pairedAt: 0), LabPairedDevice(id: "cc", name: "Home", pairedAt: 0)],
                                       nearby: ["aa"], phases: [:], left: [:])
        XCTAssertEqual(rows.map(\.id), ["aa", "bb", "cc"])
        XCTAssertEqual(rows.map(\.paired), [false, true, true])
        // The paired one connects as it always did: nothing the server says is in its way.
        XCTAssertEqual(rows[1].name, "My Bench")
        XCTAssertNil(rows[1].problem)
        XCTAssertFalse(rows[1].canStart)
        XCTAssertNil(rows[2].lab)
    }

    func testWhatStandsInTheWay() {
        for (why, nearby, problem) in [("offline", true, LabLaptopProblem.offline), ("busy", true, .busy), ("old_agent", true, .oldAgent),
                                       ("", false, .notOnThisNetwork)] {
            let row = LabLaptopRules.rows(lab: [laptop("aa", why: why, ready: why.isEmpty)], paired: [], nearby: nearby ? ["aa"] : [], phases: [:], left: [:])[0]
            XCTAssertEqual(row.problem, problem)
            XCTAssertFalse(row.canStart)
        }
        let ended = LabLaptopRules.rows(lab: [laptop("aa")], paired: [], nearby: ["aa"], phases: [:], left: ["aa": .accessTaken])[0]
        XCTAssertEqual(ended.problem, .accessTaken)
        XCTAssertTrue(ended.canStart, "a laptop freed can be started again")
    }

    func testTheOpenMessageCarriesAPermitOnlyWhenThereIsOne() {
        XCTAssertFalse(LabWire.open(stream: "control", hostID: "h", hostName: "n").contains("permit"))
        XCTAssertTrue(LabWire.open(stream: "video", hostID: "h", hostName: "n", sessionID: "s", permit: "a.b").contains("\"permit\":\"a.b\""))
        XCTAssertEqual(LabWire.permit("a.b"), "{\"permit\":\"a.b\",\"type\":\"permit\"}")
        XCTAssertFalse(LabReconnectRules.shouldRetry(afterErrorCode: "access_ended"))
    }
}

@MainActor
final class LabLaptopSessionsTests: XCTestCase {
    private var dir: URL!
    private var service: LabFakeService!
    private var hub: LabDeviceHub!
    private var account: LabAccountStore!
    private var sessions: LabLaptopSessions!
    private var now: TimeInterval = 1000
    private var suite = ""
    private let id = "aabbccdd00112233"
    private let route = "/api/labs/live"
    private var seq = 0

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-laptops-" + UUID().uuidString)
        suite = "lab-laptop-tests"
        UserDefaults().removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        service = LabFakeService()
        account = LabAccountStore(origin: LabService.developmentOrigin, labOrigin: labTestOrigin, transport: service,
                                  tokens: LabMemoryTokens(String(repeating: "c", count: 64)), defaults: defaults,
                                  openURL: { _ in }, copy: { _ in }, deviceName: "Test", sleep: { _ in await Task.yield() })
        let identity = try LabHostIdentity.load(directory: dir.appendingPathComponent("id"), secrets: .memory(), defaults: defaults)
        hub = LabDeviceHub(store: LabDeviceStore(directory: dir.appendingPathComponent("devices")),
                           trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false, identity: { identity })
        sessions = LabLaptopSessions(account: account, hub: hub, available: true, renewEvery: 50, clock: { [unowned self] in self.now },
                                     sleep: { _ in try? await Task.sleep(nanoseconds: 3_000_000) })
        answer("/api/labs", ["me": ["email": "me@example.com", "name": "Asha"], "offers": [],
                             "labs": [["place": "lb_1", "name": "Lab", "role": "admin", "offered": "", "until": 0, "laptops": []]]])
        list()
        answer(route, ["session": "s1", "sessions": []])
        answer(route + "/s1/mac-permit", permit("host"))
        say(state())
        answer(route + "/s1/end", ["ok": true])
        answer(route + "/s1/leave", ["ok": true])
    }

    override func tearDown() async throws {
        await sessions.endSession()
        UserDefaults().removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    private func answer(_ path: String, _ body: [String: Any], status: Int = 200) {
        service.refuse[path] = (status, String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self))
    }

    private func permit(_ role: String, _ text: String = "one.sig") -> [String: Any] {
        ["permit": text, "expires": 0, "person": "1", "role": role,
         "laptop": ["laptop": "lp_1", "name": "Bench 1", "fingerprint": String(repeating: "f", count: 64), "bonjour": id]]
    }

    private func state(role: String = "host", control: String? = nil, laptops: Bool = true, left: String? = nil) -> [String: Any] {
        var laptop: [String: Any] = ["laptop": "lp_1", "name": "Bench 1", "connected": true, "rec": ["state": "off"], "finishing": ""]
        if let control { laptop["control"] = ["email": control, "name": "Priya"] }
        var s: [String: Any] = ["session": "s1", "place": "lb_1", "lab": "Lab", "name": "Checkout", "started": 0,
                                "you": ["email": "me@example.com", "role": role], "host": ["email": "me@example.com", "name": "Asha"],
                                "crew": [], "laptops": laptops ? [laptop] : []]
        if let left { s["left"] = [["laptop": "lp_1", "name": "Bench 1", "reason": left]] }
        return s
    }

    /// What the next look at the session hears, on both its routes.
    private func say(_ snapshot: [String: Any], items: [[String: Any]] = []) {
        seq += 1
        let body: [String: Any] = ["n": seq, "h": "h\(seq)", "every": 200, "state": snapshot, "items": items]
        answer(route + "/s1", body)
        answer(route + "/s1/changes", body)
    }

    private func list(why: String = "", mac: Bool = true, empty: Bool = false) {
        let laptop: [String: Any] = ["laptop": "lp_1", "name": "Bench 1", "kind": "mac", "online": why != "offline",
                                     "ready": why.isEmpty, "why": why, "until": 0, "bonjour": id, "mac": mac]
        answer(route + "/laptops", ["laptops": empty ? [] : [laptop]])
    }

    private func see() { hub.saw([LabFoundDevice(id: id, name: "Bench 1", endpoint: .hostPort(host: "127.0.0.1", port: 9))]) }
    private var row: LabLaptopRow? { sessions.rows.first { $0.id == id } }

    private func until(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ done: @MainActor () -> Bool) async throws {
        for _ in 0..<2000 {
            if done() { return }
            try await Task.sleep(nanoseconds: 3_000_000)
        }
        XCTFail("Timed out " + what, file: file, line: line)
        throw CancellationError()
    }

    private func started() async throws {
        see()
        await sessions.refresh()
        await sessions.start(id)
        XCTAssertEqual(hub.lab.map(\.id), [id])
    }

    func testALabLaptopIsListedAndNotOfferedForPairing() async {
        see()
        XCTAssertEqual(hub.pairable.map(\.id), [id])
        await sessions.refresh()
        XCTAssertEqual(sessions.list, .loaded)
        XCTAssertEqual(row?.canStart, true)
        XCTAssertTrue(hub.pairable.isEmpty)
    }

    func testAnAgentTooOldForAMacIsSaid() async {
        list(mac: false)
        see()
        await sessions.refresh()
        XCTAssertEqual(row?.problem, .oldAgent)
        XCTAssertEqual(row?.canStart, false)
    }

    func testStartingIsAWebSessionWithThisMacInIt() async throws {
        try await started()
        let start = service.calls(route).first { !$0.body.isEmpty }
        XCTAssertEqual(start?.body["laptops"] as? [String], ["lp_1"])
        XCTAssertEqual(start?.body["place"] as? String, "lb_1")
        let asked = service.calls(route + "/s1/mac-permit").first
        XCTAssertEqual(asked?.body["laptop"] as? String, "lp_1")
        XCTAssertEqual((asked?.body["fingerprint"] as? String)?.count, 64)
        XCTAssertEqual(row?.phase, .connecting)
        XCTAssertTrue(hub.paired.isEmpty, "a lab session pairs nothing")
        XCTAssertEqual(sessions.snapshot?.name, "Checkout")
    }

    func testThePermitIsRenewedAboutEveryMinute() async throws {
        try await started()
        let before = service.calls(route + "/s1/mac-permit").count
        now += 60
        try await until("for a renewal") { self.service.calls(self.route + "/s1/mac-permit").count > before }
    }

    func testAChangedRoleConnectsAgain() async throws {
        var said: [LabDeparture] = []
        sessions.onLeaving = { _, why in said.append(why) }
        try await started()
        answer(route + "/s1/mac-permit", permit("moderator"))
        say(state(role: "moderator"))
        try await until("for a second permit") { self.service.calls(self.route + "/s1/mac-permit").count == 2 }
        XCTAssertEqual(said.count, 1)
        XCTAssertEqual(hub.lab.map(\.id), [id])
    }

    func testALaptopTakenAwaySaysWhyFirst() async throws {
        var said: [String] = []
        sessions.onLeaving = { [hub] id, why in said.append("\(why) \(hub!.lab.map(\.id) == [id])") }
        try await started()
        say(state(laptops: false, left: "freed"))
        try await until("for it to go") { self.hub.lab.isEmpty }
        XCTAssertEqual(said, ["accessTaken true"])
        XCTAssertEqual(row?.problem, .accessTaken)
    }

    func testRemovedFromTheCrewLetsEverythingGo() async throws {
        try await started()
        answer(route + "/s1/changes", ["code": "not_found"], status: 404)
        try await until("for it to go") { self.hub.lab.isEmpty }
        XCTAssertNil(sessions.snapshot)
        XCTAssertNil(sessions.sessionID)
    }

    func testTheHostEndsAndAnotherLeaves() async throws {
        try await started()
        await sessions.endSession()
        XCTAssertFalse(service.calls(route + "/s1/end").isEmpty)
        XCTAssertTrue(hub.lab.isEmpty)
        answer(route + "/s1/mac-permit", permit("operator"))
        say(state(role: "operator"))
        await sessions.join("s1")
        await sessions.endSession()
        XCTAssertFalse(service.calls(route + "/s1/leave").isEmpty)
    }

    func testAServerOutOfReachKeepsTheSessionAndSaysSo() async throws {
        try await started()
        service.offline = true
        try await until("for the problem") { self.sessions.serverLost }
        XCTAssertFalse(hub.lab.isEmpty)
        service.offline = false
        try await until("for it to clear") { !self.sessions.serverLost }
    }

    func testARefusedStartSaysTheServersWords() async {
        see()
        await sessions.refresh()
        answer(route, ["code": "busy", "error": "Bench 1 is in another session."], status: 409)
        await sessions.start(id)
        XCTAssertEqual(sessions.refused, "Bench 1 is in another session.")
        XCTAssertTrue(hub.lab.isEmpty)
    }

    func testNotesAndChatComeOnce() async throws {
        try await started()
        let note: [String: Any] = ["n": 3, "kind": "note", "text": "x", "email": "a@example.com", "name": "A", "at": 0]
        say(state(), items: [note])
        try await until("for it") { !self.sessions.messages.isEmpty }
        say(state(), items: [note])
        await sessions.look()
        XCTAssertEqual(sessions.messages.map(\.n), [3])
    }

    /// A Mac paired with the laptop by code, before or after it joined a lab.
    private func pairedBefore() -> (LabDeviceStore, LabTrustStore) {
        let store = LabDeviceStore(directory: dir.appendingPathComponent("paired"))
        store.save([LabPairedDevice(id: id, name: "Mine", pairedAt: 0)])
        let trust = LabTrustStore(keychain: LabMemoryKeychain())
        XCTAssertTrue(trust.save(LabTrustedAgent(deviceID: id, name: "Mine", fingerprint: String(repeating: "a", count: 64), pairedAt: 0)))
        return (store, trust)
    }

    private func hub(_ saved: (LabDeviceStore, LabTrustStore)) -> LabDeviceHub {
        LabDeviceHub(store: saved.0, trust: saved.1, network: false)
    }

    private func labs(_ laptops: [[String: Any]]) {
        answer("/api/labs", ["me": ["email": "me@example.com", "name": "Asha"], "offers": [],
                             "labs": [["place": "lb_1", "name": "Lab", "role": "host", "offered": "", "until": 0, "laptops": laptops]]])
    }

    private func inTheLab(bonjour: Bool = true) -> [String: Any] {
        var l: [String: Any] = ["laptop": "lp_1", "name": "Bench 1", "kind": "mac", "state": "free", "freeAt": 0, "allowed": false]
        if bonjour { l["bonjour"] = id }
        return l
    }

    /// CR53: the pairing does not count while the laptop is a lab's, also with no booking, and the lab's answer is kept.
    func testAPairedLaptopOfALabIsTheLabs() async {
        let saved = pairedBefore()
        let other = hub(saved)
        XCTAssertEqual(other.machines.map(\.id), [id])
        list(empty: true)
        labs([inTheLab()])
        let model = LabLaptopSessions(account: account, hub: other, available: true)
        await model.refresh()
        XCTAssertTrue(other.paired.isEmpty)
        XCTAssertTrue(other.machines.isEmpty)
        XCTAssertNil(other.connection(for: id))
        XCTAssertFalse(model.rows.contains { $0.paired })
        // Nothing of the pairing is deleted.
        XCTAssertEqual(saved.0.load().map(\.id), [id])
        XCTAssertNotNil(saved.1.agent(id))
        // Started again with no server to ask: still the lab's.
        XCTAssertTrue(hub(saved).paired.isEmpty)
        // A lab that is no longer listed says nothing of where the laptop is.
        answer("/api/labs", ["me": ["email": "me@example.com", "name": "Asha"], "offers": [], "labs": []])
        await model.refresh()
        XCTAssertTrue(other.paired.isEmpty)
    }

    /// Known from what I may start on, when the list of labs says no network id.
    func testAPairedLaptopIsKnownByWhatMayBeStarted() async {
        let other = hub(pairedBefore())
        labs([inTheLab(bonjour: false)])
        let model = LabLaptopSessions(account: account, hub: other, available: true)
        await model.refresh()
        XCTAssertTrue(other.paired.isEmpty)
        XCTAssertEqual(model.rows.map(\.paired), [false])
    }

    func testAPairingCountsAgainOnceTheLaptopHasLeftTheLab() async {
        let saved = pairedBefore()
        let other = hub(saved)
        list(empty: true)
        labs([inTheLab()])
        let model = LabLaptopSessions(account: account, hub: other, available: true)
        await model.refresh()
        labs([])
        await model.refresh()
        XCTAssertEqual(other.paired.map(\.name), ["Mine"])
        XCTAssertNil(other.paired.first?.labOwner)
        XCTAssertNotNil(other.connection(for: id))
        XCTAssertEqual(model.rows.map(\.paired), [true])
        XCTAssertEqual(hub(saved).paired.map(\.id), [id])
    }

    func testAPairedLaptopOfNoLabStaysPairedAndIsNotStarted() async {
        let other = hub(pairedBefore())
        list(empty: true)
        let model = LabLaptopSessions(account: account, hub: other, available: true)
        await model.refresh()
        await model.start(id)
        XCTAssertEqual(model.rows.map(\.paired), [true])
        XCTAssertFalse(model.records(id))
        XCTAssertNil(model.sessionID)
    }

    func testARecordingOnThisMacIsNotTakenAway() async {
        let other = hub(pairedBefore())
        other.inUse = { _ in true }
        labs([inTheLab()])
        let model = LabLaptopSessions(account: account, hub: other, available: true)
        await model.refresh()
        XCTAssertEqual(other.paired.map(\.id), [id])
        other.inUse = { _ in false }
        await model.refresh()
        XCTAssertTrue(other.paired.isEmpty)
    }

    func testRecordingIsTheServersOrderAndNeverThisMacs() async throws {
        try await started()
        XCTAssertTrue(sessions.records(id))
        XCTAssertEqual(sessions.startableRows, [id])
        answer(route + "/s1/record", ["ok": true])
        let sent = await sessions.record(["lp_1"], on: true, camera: false)
        XCTAssertTrue(sent)
        let json = try XCTUnwrap(service.calls(route + "/s1/record").last?.body)
        XCTAssertEqual(json["laptops"] as? [String], ["lp_1"])
        XCTAssertEqual(json["on"] as? Bool, true)
        XCTAssertEqual(json["camera"] as? Bool, false)
        await sessions.endSession()
        XCTAssertFalse(sessions.records(id))
    }

    func testARefusedRecordingSaysWhereItIsPutRight() async throws {
        try await started()
        answer(route + "/s1/record", ["code": "host_upload", "error": "Allow uploads before you record."], status: 409)
        await sessions.record(["lp_1"], on: true)
        XCTAssertEqual(sessions.refusedCode, "host_upload")
        XCTAssertEqual(sessions.refused, "Allow uploads before you record.")
        XCTAssertFalse(sessions.isRecording)
        sessions.forgetRefusal()
        XCTAssertNil(sessions.refused)
    }

    func testSigningOutEndsEverything() async throws {
        try await started()
        account.signOut()
        try await until("for sign-out") { self.sessions.list == .signedOut }
        XCTAssertTrue(hub.lab.isEmpty)
        XCTAssertTrue(sessions.rows.isEmpty)
    }
}
