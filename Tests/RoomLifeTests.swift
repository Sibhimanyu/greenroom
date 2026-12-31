import XCTest

/// The one truth for whether a room is there: every way out from every state, what it does in that turn, and what
/// is left to go on behind.
@MainActor final class RoomLifeTests: XCTestCase {
    private final class Engine: RoomEngine {
        var roomFacts = RoomEngineFacts()
        var isSavingRecording = false
        var appCountdown = 0
        var appBackground = RoomBackground()
        /// What was done, in order.
        var did: [String] = []
        /// The call takes its time: asked to close, it goes only when `lets()` is called.
        var answers = true

        func openRoom(_ opening: RoomOpening) -> Bool {
            did.append("open")
            roomFacts.isOpen = true
            return true
        }
        func closeRoom() {
            did.append("close")
            guard answers, !roomFacts.takeBusy else { return }
            // A take that is rolling is finished first.
            if roomFacts.isRecording { roomFacts.isRecording = false; isSavingRecording = true; roomFacts.isStopping = true }
            else { lets() }
        }
        func hushRoom() { did.append("hush") }
        func lets() { isSavingRecording = false; roomFacts = RoomEngineFacts() }
        func recordTake() {}
        func forgetTakeFailure() {}
        func takeStartFailure() -> String? { nil }
        func retireLink(_ room: UUID) { did.append("retire") }
    }

    private final class Owner: RoomOwned {
        var gone = 0
        var seen: () -> Void = {}
        func roomGone() { gone += 1; seen() }
    }

    private var engine: Engine!
    private var life: RoomLife!
    private var owner: Owner!
    private var turns: [@MainActor () -> Void] = []
    private var ticks: [@MainActor () -> Void] = []
    private var date = Date(timeIntervalSince1970: 1000)
    private var sweeps = 0
    private var opened: [UUID] = []
    private let hall = UUID(), studio = UUID()

    override func setUp() async throws {
        engine = Engine()
        life = RoomLife(engine: engine)
        owner = Owner()
        (turns, ticks, sweeps, opened) = ([], [], 0, [])
        life.own(owner)
        life.own(owner)
        life.first = { [unowned self] in turns.append($0) }
        life.later = { [unowned self] in ticks.append($1) }
        life.now = { [unowned self] in date }
        life.windowsGo = { [unowned self] in sweeps += 1 }
        life.openNext = { [unowned self] in opened.append($0) }
    }

    private func open(_ facts: (inout RoomEngineFacts) -> Void = { _ in }, up: Bool = true) {
        XCTAssertTrue(life.open(hall))
        engine.roomFacts.isOpen = true
        facts(&engine.roomFacts)
        if up { life.cameUp() }
    }

    private func turn() { let due = turns; turns = []; due.forEach { $0() } }
    private func tick(_ seconds: TimeInterval = RoomLife.step) {
        date += seconds
        let due = ticks
        ticks = []
        due.forEach { $0() }
    }

    func testItsStates() {
        XCTAssertEqual(life.state, .closed)
        XCTAssertTrue(life.open(hall))
        XCTAssertEqual(life.state, .opening(hall))
        XCTAssertFalse(life.open(studio), "one room at a time")
        life.cameUp()
        XCTAssertEqual(life.state, .open(hall))
        engine.roomFacts.isOpen = true
        life.close(.asked)
        XCTAssertEqual(life.state, .closing(hall, .asked))
        XCTAssertNil(life.room)
        turn()
        XCTAssertEqual(life.state, .closed)
    }

    /// Whatever the room was doing, and however it was closed, it has gone when `close` returns.
    func testEveryWayOutFromEveryState() {
        let doing: [(String, (inout RoomEngineFacts) -> Void, Bool)] = [
            ("opening", { _ in }, false), ("open", { _ in }, true), ("recording", { $0.isRecording = true }, true),
            ("paused", { $0.isRecording = true }, true), ("counting down", { $0.takeBusy = true }, true),
            ("a call", { $0.isCall = true }, true), ("ending already", { $0.isStopping = true }, true)]
        for why in [RoomClosingWhy.asked, .elsewhere, .quit] {
            for (name, facts, up) in doing {
                engine.roomFacts = RoomEngineFacts()
                engine.did = []
                owner.gone = 0
                sweeps = 0
                turns = []
                life = RoomLife(engine: engine)
                life.own(owner)
                life.windowsGo = { [unowned self] in sweeps += 1 }
                life.first = { [unowned self] in turns.append($0) }
                life.later = { _, _ in }
                open(facts, up: up)
                owner.seen = { [unowned self] in XCTAssertNil(life.room, "an owner is told of a room that has gone") }
                XCTAssertTrue(life.close(why), name)
                XCTAssertNil(life.room, name)
                XCTAssertEqual(engine.did, ["hush"], "\(name), \(why): quiet at once, and nothing waited for")
                XCTAssertEqual(sweeps, 1, name)
                XCTAssertEqual(owner.gone, why == .quit ? 0 : 1, "\(name): quit brings nothing back")
                XCTAssertFalse(life.close(why), "\(name): pressed twice")
                XCTAssertEqual(sweeps, 1)
                turn()
                XCTAssertEqual(engine.did.contains("close"), why != .quit && name != "ending already", "\(name) \(why)")
            }
        }
    }

    func testARecordingIsSavedBehindAndSaidAfterAMoment() {
        open { $0.isRecording = true }
        var changes = 0
        life.changed = { changes += 1 }
        life.close(.asked)
        turn()
        XCTAssertNil(life.words, "nothing is said for a moment")
        tick(RoomLife.moment)
        XCTAssertEqual(life.words, "Saving the recording\u{2026}")
        tick(60)
        XCTAssertFalse(life.stuck, "a long save is not a room that would not close")
        engine.lets()
        tick()
        XCTAssertEqual(life.state, .closed)
        XCTAssertNil(life.words)
        XCTAssertGreaterThan(changes, 0)
    }

    func testACallThatNeverAnswersIsSaidWithAWayToTryAgain() {
        engine.answers = false
        open { $0.isCall = true }
        life.close(.asked)
        turn()
        tick(RoomLife.moment)
        XCTAssertEqual(life.words, "Ending the meeting\u{2026}")
        tick(RoomLife.longest)
        XCTAssertTrue(life.stuck)
        XCTAssertEqual(life.words, "The meeting didn\u{2019}t end.")
        engine.answers = true
        life.tryAgain()
        XCTAssertEqual(life.state, .closed)
        XCTAssertFalse(life.stuck)
    }

    func testATakeStillStartingIsMadeQuietAgainAndClosedOnceItHas() {
        open { $0.takeBusy = true }
        life.close(.asked)
        turn()
        XCTAssertTrue(engine.roomFacts.isOpen, "refused while the take starts")
        engine.roomFacts.takeBusy = false
        engine.roomFacts.isRecording = true
        engine.did = []
        tick()
        XCTAssertEqual(engine.did, ["hush", "close"], "the take that began after the press is stopped from growing")
    }

    func testTheNextRoomWaitsForTheEngineAndSaysSo() {
        engine.answers = false
        open()
        life.close(.asked)
        turn()
        XCTAssertTrue(life.holdsEngine)
        XCTAssertFalse(life.open(studio))
        life.openWhenFree(studio)
        XCTAssertNotNil(life.words, "said at once, not after a moment")
        XCTAssertEqual(opened, [])
        engine.lets()
        tick()
        XCTAssertEqual(opened, [studio])
        XCTAssertTrue(life.open(studio))
    }

    func testWhatMustWaitForTheMeetingRunsOnceItIsOver() {
        engine.answers = false
        open()
        life.close(.asked)
        var ran = 0
        life.whenFinished { ran += 1 }
        XCTAssertEqual(ran, 0)
        engine.lets()
        tick()
        turn()
        XCTAssertEqual(ran, 1)
    }

    func testWorkStartedForARoomDiesWithIt() {
        open()
        let mark = life.mark
        XCTAssertTrue(life.isStill(mark))
        life.close(.asked)
        XCTAssertFalse(life.isStill(mark))
        turn()
        XCTAssertTrue(life.open(hall))
        XCTAssertFalse(life.isStill(mark), "the same room again is another visit")
    }

    // MARK: House rules

    private func sources(_ folder: String) throws -> [(name: String, text: String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(folder)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        return try files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// Who is told a room has gone registers where it is made: no list of them ends them by hand, and no other flag
    /// says a room is closing.
    func testNoOwnerIsEndedByAListAndNothingElseSaysARoomIsClosing() throws {
        let live = try sources("App/UI/Rooms/Live")
        for file in live where file.name.hasPrefix("LiveRoomStore") {
            for name in ["sharingBar", "chat", "peopleWindow", "panelWindows", "recordingView", "shareKept", "reacting"] {
                XCTAssertFalse(file.text.contains("\(name).end()"), "\(file.name) ends \(name) by hand")
            }
            for call in ["controls.reset()", "audience.roomClosed()", "cameraAccess.forget()", "saying.forget()\n        //"] {
                XCTAssertFalse(file.text.contains(call), "\(file.name): \(call)")
            }
        }
        for file in live {
            XCTAssertFalse(file.text.contains("state.closing"), file.name)
        }
        let owners = try XCTUnwrap(live.first { $0.name == "RoomLife+Owners.swift" }).text
        let count = owners.components(separatedBy: ": RoomOwned").count - 1
        let owned = live.reduce(0) { $0 + $1.text.components(separatedBy: "life.own(").count - 1 }
        XCTAssertEqual(owned, count, "each owner is owned once, where it is made")
    }
}
