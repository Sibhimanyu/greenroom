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

    func testWhatARefusalMeans() {
        func problem(_ status: Int, _ code: String) -> LabLaptopProblem { LabLaptopRules.problem(status: status, data: Data("{\"code\":\"\(code)\"}".utf8)) }
        XCTAssertEqual(problem(409, "busy"), .busy)
        XCTAssertEqual(problem(409, "offline"), .offline)
        XCTAssertEqual(problem(409, "old_agent"), .oldAgent)
        XCTAssertEqual(problem(409, "no_access"), .bookingOver)
        XCTAssertEqual(problem(404, "not_found"), .accessTaken)
        XCTAssertEqual(problem(503, "not_ready"), .serverUnreachable)
        XCTAssertEqual(problem(400, "bad_request"), .failed)
        XCTAssertEqual(LabLaptopRules.problem(ended: "time"), .bookingOver)
        for reason in ["freed", "removed", "lab"] { XCTAssertEqual(LabLaptopRules.problem(ended: reason), .accessTaken) }
        XCTAssertNil(LabLaptopRules.problem(ended: "host"))
    }

    func testAStartWithoutAPinIsNoStart() {
        let fp = String(repeating: "a", count: 64)
        func answer(_ session: String, _ bonjour: String, _ fingerprint: String) -> Data {
            Data("{\"session\":\"\(session)\",\"permit\":\"p.s\",\"laptop\":{\"bonjour\":\"\(bonjour)\",\"fingerprint\":\"\(fingerprint)\",\"name\":\"B\"}}".utf8)
        }
        XCTAssertNotNil(LabLaptopRules.decodeStart(answer("s1", "aa", fp)))
        XCTAssertNil(LabLaptopRules.decodeStart(answer("s1", "", fp)))
        XCTAssertNil(LabLaptopRules.decodeStart(answer("s1", "aa", "")))
        XCTAssertNil(LabLaptopRules.decodeStart(answer("../x", "aa", fp)), "a session id goes into a route")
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
    private var suite = ""
    private let id = "aabbccdd00112233"
    private let route = "/api/labs/live/mac"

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
        sessions = LabLaptopSessions(account: account, hub: hub, available: true, pollEvery: 1, renewEvery: 2,
                                     sleep: { _ in try? await Task.sleep(nanoseconds: 3_000_000) })
        list(why: "")
        answer(route, ["session": "s1", "permit": "one.sig", "laptop": ["bonjour": id, "fingerprint": String(repeating: "f", count: 64), "name": "Bench 1"]])
        answer(route + "/s1", ["state": "on", "ready": true, "connected": false])
        answer(route + "/s1/renew", ["permit": "two.sig", "expires": 1])
        answer(route + "/s1/end", [:])
    }

    override func tearDown() async throws {
        await sessions.end(id)
        UserDefaults().removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    private func answer(_ path: String, _ body: [String: Any], status: Int = 200) {
        service.refuse[path] = (status, String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self))
    }

    private func list(why: String, empty: Bool = false) {
        let laptop: [String: Any] = ["place": "lb_1", "lab": "Lab", "laptop": "lp_1", "name": "Bench 1", "kind": "mac",
                                     "online": why != "offline", "ready": why.isEmpty, "why": why, "until": 0, "bonjour": id]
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

    /// M8: a recording of the laptop is ended while it is still a machine here.
    func testWhoeverTakesTheLaptopAwaySaysSoFirst() async throws {
        var said: [String] = []
        sessions.onLeaving = { [hub] id, why in said.append("\(why) \(hub!.lab.map(\.id) == [id])") }
        try await started()
        account.signOut()
        try await until("signed out") { self.hub.lab.isEmpty }
        XCTAssertEqual(said, ["signedOut true"])
    }

    func testAnOverBookingSaysWhy() async throws {
        var said: [LabDeparture] = []
        sessions.onLeaving = { _, why in said.append(why) }
        answer(route + "/s1/renew", ["code": "ended", "reason": "time"], status: 409)
        try await started()
        answer(route + "/s1", ["state": "ended", "reason": "time"])
        try await until("over") { self.hub.lab.isEmpty }
        XCTAssertEqual(said, [.bookingOver])
    }

    func testALabLaptopIsListedAndNotOfferedForPairing() async {
        see()
        XCTAssertEqual(hub.pairable.map(\.id), [id])
        await sessions.refresh()
        XCTAssertEqual(sessions.list, .loaded)
        XCTAssertEqual(row?.canStart, true)
        XCTAssertTrue(hub.pairable.isEmpty)
        XCTAssertTrue(service.calls(route + "/laptops").allSatisfy { $0.host == "lab.example.test" })
    }

    func testNotOnThisNetworkAsksNothingOfTheServer() async {
        await sessions.refresh()
        await sessions.start(id)
        XCTAssertEqual(row?.problem, .notOnThisNetwork)
        XCTAssertTrue(service.calls(route).isEmpty)
        XCTAssertTrue(hub.lab.isEmpty)
    }

    func testASessionAddsTheLaptopAndEndingTakesItOut() async throws {
        try await started()
        XCTAssertEqual(service.calls(route).first?.body["laptop"] as? String, "lp_1")
        XCTAssertEqual((service.calls(route).first?.body["fingerprint"] as? String)?.count, 64)
        XCTAssertEqual(row?.phase, .connecting)
        XCTAssertTrue(hub.machines.contains { $0.id == id })
        XCTAssertTrue(hub.paired.isEmpty, "a lab session pairs nothing")
        try await until("for a renewal") { !self.service.calls(self.route + "/s1/renew").isEmpty }
        await sessions.end(id)
        XCTAssertFalse(service.calls(route + "/s1/end").isEmpty)
        XCTAssertTrue(hub.lab.isEmpty)
        XCTAssertEqual(row?.phase, .idle)
        XCTAssertNil(row?.problem)
    }

    func testRemoveOnALabLaptopEndsItsSession() async throws {
        try await started()
        hub.remove(id: id)
        try await until("for the end") { self.hub.lab.isEmpty && !self.service.calls(self.route + "/s1/end").isEmpty }
    }

    func testABookingOverIsSaidEvenWhenTheLaptopLeavesTheList() async throws {
        try await started()
        list(why: "", empty: true)
        answer(route + "/s1/renew", ["code": "ended", "reason": "time"], status: 409)
        answer(route + "/s1", ["state": "ended", "reason": "time"])
        try await until("for the end") { self.hub.lab.isEmpty }
        await sessions.refresh()
        XCTAssertEqual(row?.problem, .bookingOver)
        XCTAssertEqual(row?.canStart, false)
        sessions.dismiss(id)
        try await until("for the row to go") { self.row == nil }
    }

    func testAccessTakenAway() async throws {
        try await started()
        answer(route + "/s1", ["state": "ended", "reason": "freed"])
        answer(route + "/s1/renew", ["code": "ended", "reason": "freed"], status: 409)
        try await until("for the end") { self.hub.lab.isEmpty }
        XCTAssertEqual(row?.problem, .accessTaken)
    }

    func testAServerOutOfReachKeepsTheSessionAndSaysSo() async throws {
        try await started()
        service.offline = true
        try await until("for the problem") { self.row?.problem == .serverUnreachable }
        XCTAssertFalse(hub.lab.isEmpty)
        service.offline = false
        try await until("for it to clear") { self.row?.problem == nil }
    }

    func testBusyAndAnOldAgentRefuseTheStart() async {
        see()
        await sessions.refresh()
        for (code, problem) in [("busy", LabLaptopProblem.busy), ("old_agent", .oldAgent), ("offline", .offline)] {
            answer(route, ["code": code], status: 409)
            await sessions.start(id)
            XCTAssertEqual(row?.problem, problem)
            XCTAssertTrue(hub.lab.isEmpty)
        }
    }

    func testAPairedLaptopIsNotStarted() async {
        let device = LabDeviceStore(directory: dir.appendingPathComponent("paired"))
        device.save([LabPairedDevice(id: id, name: "Mine", pairedAt: 0)])
        let other = LabDeviceHub(store: device, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let model = LabLaptopSessions(account: account, hub: other, available: true)
        await model.refresh()
        await model.start(id)
        XCTAssertEqual(model.rows.map(\.paired), [true])
        XCTAssertTrue(service.calls(route).isEmpty)
    }

    func testSigningOutEndsEverything() async throws {
        try await started()
        account.signOut()
        try await until("for sign-out") { self.sessions.list == .signedOut }
        XCTAssertTrue(hub.lab.isEmpty)
        XCTAssertTrue(sessions.rows.isEmpty)
    }
}
