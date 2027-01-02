import XCTest

/// The one owner of a session in the Mac app (`LabLiveSession`), over stand-in connections.
@MainActor
final class LabLiveSessionTests: XCTestCase {
    final class Fake: LabSessionConnections {
        var rows: [LabLaptopRow] = []
        var said: [String] = []
        func start(_ ids: [String], name: String, website: String, crew: [(email: String, role: LabLiveRole)]) async -> Bool {
            said.append("start \(ids.joined(separator: " ")) \(website)")
            return true
        }
        func endSession() async { said.append("end") }
        func start(_ id: String) async { said.append("start \(id)") }
        func end(_ id: String) async { said.append("end \(id)") }
        func dismiss(_ id: String) { said.append("dismiss \(id)") }
        func refresh() async { said.append("refresh") }
    }

    private func row(_ id: String, lab: Bool = true, paired: Bool = false, phase: LabLaptopPhase = .idle) -> LabLaptopRow {
        let laptop = lab ? LabServerLaptop(place: "p", lab: "l", laptop: id, name: id, kind: "mac", online: true, ready: true, why: "", until: 0, bonjour: id) : nil
        return LabLaptopRow(id: id, name: id, paired: paired, lab: laptop, phase: phase, nearby: true)
    }

    private func settle() async { for _ in 0..<20 { await Task.yield() } }

    func testStartAsksOnlyForLabLaptopsWithoutACode() async {
        let fake = Fake()
        fake.rows = [row("a"), row("b", paired: true), row("c", lab: false)]
        let session = LabLiveSession(connections: fake)
        session.start(name: "  Checkout test ", website: " ", ids: ["a", "b", "c"])
        await settle()
        XCTAssertEqual(fake.said, ["start a "])
        XCTAssertEqual(session.title(recorded: nil, lab: "Design lab"), "Checkout test \u{00B7} Design lab")
        XCTAssertFalse(session.wantsWebsite(on: "a"))
    }

    func testTheNameGoesOnOneRecordingOnly() {
        let session = LabLiveSession(connections: Fake())
        session.start(name: "Checkout test", website: "", ids: [])
        XCTAssertEqual(session.claimName(), "Checkout test")
        XCTAssertNil(session.claimName())
        XCTAssertEqual(session.title(recorded: "Checkout test", lab: nil), "Checkout test")
        XCTAssertEqual(session.name(recorded: nil), "Session")
    }

    func testTheWebsiteOpensOnceOnEachLaptopItWasAskedFor() {
        let session = LabLiveSession(connections: Fake())
        session.start(name: "", website: " https://example.com ", ids: ["a", "b"])
        XCTAssertTrue(session.wantsWebsite(on: "a"))
        var opened: [String] = []
        XCTAssertNil(session.openWebsite(on: "a", canOpen: false) { opened.append($0); return nil })
        XCTAssertNil(session.openWebsite(on: "a", canOpen: true) { opened.append($0); return nil })
        XCTAssertNil(session.openWebsite(on: "a", canOpen: true) { opened.append($0); return nil })
        XCTAssertEqual(session.openWebsite(on: "b", canOpen: true) { _ in "No." }, "No.")
        XCTAssertEqual(opened, ["https://example.com"])
        XCTAssertFalse(session.wantsWebsite(on: "b"))
    }

    func testItsLaptopsAreTheRunningOnesAndTheShownOne() {
        let fake = Fake()
        fake.rows = [row("a", phase: .connected), row("b"), row("c", lab: false)]
        let session = LabLiveSession(connections: fake)
        XCTAssertEqual(session.laptopIDs, ["a"])
        session.shown = "c"
        XCTAssertEqual(session.laptopIDs, ["a", "c"])
    }

    func testEndGivesBackTheLabLaptopsAndForgetsTheSession() async {
        let fake = Fake()
        fake.rows = [row("a", phase: .connected), row("b", phase: .connected), row("c", lab: false)]
        let session = LabLiveSession(connections: fake)
        session.start(name: "Checkout test", website: "https://example.com", ids: ["c"])
        session.shown = "c"
        session.end()
        await settle()
        XCTAssertEqual(fake.said, ["end"])
        XCTAssertNil(session.claimName())
        XCTAssertFalse(session.wantsWebsite(on: "c"))
    }

    func testAFailedLaptopIsTriedAgain() async {
        let fake = Fake()
        let session = LabLiveSession(connections: fake)
        session.retry("a")
        await settle()
        XCTAssertEqual(fake.said, ["dismiss a", "refresh", "start a"])
    }
}
