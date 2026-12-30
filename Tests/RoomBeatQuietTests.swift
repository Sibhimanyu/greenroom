import XCTest

/// Day 29 D: the beat comes up to ten times a second for hours. It asks macOS nothing it asked a moment ago, writes
/// nothing, and with nothing changed makes the same room again, so no window is told anything
/// (numbers in plans/rooms/reports/d29-D.md).
@MainActor final class RoomBeatQuietTests: XCTestCase {
    private func world(people: Int, recording: Bool) throws -> RoomWorld {
        let world = try RoomWorld()
        // As the store's chat does: one message box for as long as the room is up.
        let draft = RoomChatDraft()
        world.finish = { $0.chatPanel.draft = draft }
        let hall = world.visit.library.rooms[0].id
        XCTAssertTrue(world.visit.open(hall))
        _ = world.visit.start(world.visit.library.room(hall)!)
        world.engine.roomFacts = RoomEngineFacts(isOpen: true, isLive: true, isCall: true, isSettled: true,
                                                isRecording: recording)
        world.engine.guests = (1..<people).map { .init(id: UInt32($0), name: "Guest \($0)") }
        for _ in 0..<3 { world.beat.run() }
        world.clock += 60
        world.beat.run()
        return world
    }

    func testAHundredBeatsWithNothingChangedShowTheSameRoomAndWriteNothing() throws {
        for recording in [false, true] {
            let world = try world(people: 5, recording: recording)
            defer { world.remove() }
            let file = world.home.appendingPathComponent(RoomLibrary.fileName)
            func stamp() throws -> Date? { try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date }
            let (first, written) = (try XCTUnwrap(world.current), try stamp())
            for beat in 0..<100 {
                world.clock += 0.5
                world.beat.run()
                XCTAssertEqual(world.current, first, "beat \(beat), recording \(recording)")
            }
            XCTAssertEqual(try stamp(), written)
        }
    }

    // MARK: A kept answer still arrives

    func testAnAnswerChangedOutsideArrivesByItselfAndAtOnceWhenAskedAgain() {
        var clock: TimeInterval = 100
        var allowed = false, asks = 0
        let kept = RoomAnswerKept<RoomNoKey, Bool>(for: 5, now: { clock }) { _ in asks += 1; return allowed }
        XCTAssertFalse(kept.answer)
        allowed = true
        for _ in 0..<49 { clock += 0.1; XCTAssertFalse(kept.answer) }
        XCTAssertEqual(asks, 1)
        clock += 0.2   // Nothing said anything: the time alone brings it.
        XCTAssertTrue(kept.answer)
        allowed = false
        kept.readAgain()   // A press, the app coming forward.
        XCTAssertFalse(kept.answer)
        XCTAssertEqual(asks, 3)
    }

    func testTheChatIsInTheOrderItWasSaid() {
        func line(_ id: String, _ at: Double?) -> RoomChatLine {
            var line = RoomChatLine(id: id, name: "Ana", text: id)
            line.at = at.map { Date(timeIntervalSince1970: $0) }
            return line
        }
        let said = [line("c", 3), line("b1", 2), line("none", nil), line("b2", 2), line("a", 1)]
        XCTAssertEqual(RoomChatRules.inOrder(said).map(\.id), ["none", "a", "b1", "b2", "c"])
    }

    // MARK: House rule

    /// What runs on every beat. A permission is asked through a `RoomAnswerKept`, and files are written where a
    /// change is made (`RoomLibrary`).
    private static let beatFiles = ["RoomBeat", "LiveRoomStore+Model", "LiveRoomShareKept", "RoomShareKeptPresses",
                                    "RoomFactsReading", "RoomModelMaking", "RoomModelMaking+People",
                                    "RoomModelMaking+Recording", "RoomModelMaking+Screens"]
    private static let slow = #"Data\(contentsOf|JSONDecoder|JSONEncoder|String\(contentsOf|contentsOfDirectory|createDirectory|\.write\(to|[dD]efaults(\.standard)?\.(set|removeObject)\(|FileManager(?!\.default\.fileExists)|screenRecordingGranted|CGPreflight|authorizationStatus"#

    func testNothingOnTheBeatsPathAsksMacOSOrTouchesAFilesContents() throws {
        let live = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/Live")
        let slow = try NSRegularExpression(pattern: Self.slow)
        for name in Self.beatFiles {
            let text = try String(contentsOf: live.appendingPathComponent("\(name).swift"), encoding: .utf8)
            for (number, line) in text.components(separatedBy: "\n").enumerated()
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                let found = slow.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
                XCTAssertNil(found, "\(name).swift:\(number + 1) runs on every beat: \(line)")
            }
        }
    }

    // MARK: What it costs

    func testWhatOneBeatCosts() throws {
        func microseconds(_ body: () -> Void) -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<200 { body() }
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 200 / 1000
        }
        for people in [1, 5, 25] {
            for recording in [false, true] {
                let world = try world(people: people, recording: recording)
                defer { world.remove() }
                let beat = microseconds { world.beat.run() }
                let room = try XCTUnwrap(world.visit.openID.flatMap { world.visit.library.room($0) })
                var facts = RoomScreenFacts()
                facts.isOpen = true; facts.isUp = true; facts.isCall = true; facts.isRecording = recording
                facts.callGuests = world.engine.guests
                var made: RoomModel?
                let make = microseconds {
                    var memory = RoomModelMemory()
                    made = RoomModel.make(room, facts: facts, visit: world.visit.state, page: .room, hides: [], memory: &memory)
                }
                let other = made
                var same = true
                let compare = microseconds { same = same && made == other }
                XCTAssertTrue(same)
                print(String(format: "BEATCOST people %2d recording %d: beat %.0f us, make %.0f us, compare %.1f us",
                             people, recording ? 1 : 0, beat, make, compare))
            }
        }
        // The store's chat puts every line in order again each beat: two hours of a busy room.
        let lines = (0..<1000).map { n -> RoomChatLine in
            var line = RoomChatLine(id: "l\(n)", name: "Guest \(n % 20)", text: "A line of ordinary length \(n)")
            line.at = Date(timeIntervalSince1970: Double((n * 7919) % 1000))
            return line
        }
        let order = microseconds { _ = RoomChatRules.inOrder(lines) }
        print(String(format: "BEATCOST 1000 chat lines put in order: %.0f us", order))
    }
}
