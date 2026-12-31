import XCTest

/// A whole visit over the stand-ins: a laptop, a take, a call that drops, and nothing of it left in the next room.
@MainActor final class RoomWholeVisitTests: XCTestCase {
    private var home: URL!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("visit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    /// What the store reads, from the stand-ins.
    private func facts(_ engine: FakeRoom, _ line: FakeLaptopLine) -> RoomScreenFacts {
        var f = RoomScreenFacts()
        f.isUp = engine.roomFacts.isUp
        f.isCall = engine.roomFacts.isCall
        f.isRecording = engine.roomFacts.isRecording
        f.laptopAsked = engine.roomLaptopAsked
        f.laptops = line.presenters
        f.picturedSlots = line.picturedSlots
        f.stoppedWords = engine.roomStoppedWords
        return f
    }

    private func model(_ room: SavedRoom, _ visit: RoomVisit, _ engine: FakeRoom, _ line: FakeLaptopLine) -> RoomModel {
        var memory = RoomModelMemory(cameraName: visit.state.cameraName, trouble: visit.state.trouble,
                                     battery: visit.state.battery)
        return RoomModel.make(room, facts: facts(engine, line), visit: visit.state, page: .room, hides: [],
                              memory: &memory)
    }

    func testTheNextRoomStartsAsIfNothingHadHappened() throws {
        let engine = FakeRoom(), line = FakeLaptopLine()
        engine.line = line
        let library = RoomLibrary(folder: home, firstName: "Hall")
        let visit = RoomVisit(engine: engine, library: library)
        let first = library.rooms[0]
        let second = visit.library.add(name: "Studio")

        let laptops = RoomLaptops(engine: engine, line: line, visit: visit)
        let entrance = RoomEntrance(engine: engine, visit: visit)
        let taking = RoomTaking(engine: engine, visit: visit)
        entrance.accountReady = { true }
        var actions = RoomActions()
        laptops.wire(&actions)
        entrance.wire(&actions)
        taking.wire(&actions)

        XCTAssertTrue(visit.open(first.id))
        XCTAssertTrue(visit.start(first))
        engine.up()
        engine.roomLaptopAsked = true
        line.join(1, "Maya", sharing: true)
        laptops.follow()
        XCTAssertEqual(line.onAirSlot, 1)
        entrance.addGuest()
        engine.adding?(nil)
        actions.record()
        visit.state.door.notNow("laptop:x")
        visit.state.guests = .dropped   // the call ended under the room
        XCTAssertNotNil(model(first, visit, engine, line).problem)
        actions.stop()
        actions.confirmStop()
        taking.took(home.appendingPathComponent("take-1/room.mp4"), seconds: 8)
        XCTAssertNotNil(model(first, visit, engine, line).justSaved)

        visit.leave()
        line.leave(1)
        engine.roomLaptopAsked = false
        XCTAssertEqual(visit.library.room(first.id)?.sessionIDs, ["take-1"])

        XCTAssertTrue(visit.open(second.id))
        XCTAssertTrue(visit.start(second))
        engine.up()
        laptops.follow()
        var after = model(second, visit, engine, line)

        let cleanEngine = FakeRoom(), cleanLine = FakeLaptopLine()
        let clean = RoomVisit(engine: cleanEngine, library: visit.library)
        XCTAssertTrue(clean.open(second.id))
        XCTAssertTrue(clean.start(second))
        cleanEngine.up()
        let fresh = model(second, clean, cleanEngine, cleanLine)
        // Equal only to itself: each making has its own, until the store puts the chat's in.
        after.chatPanel.draft = fresh.chatPanel.draft
        after.askDraft = fresh.askDraft
        XCTAssertEqual(after, fresh)
        XCTAssertNil(visit.state.sharedLaptop)
    }
}

/// The people screen and the recording panel keep their room here.
@MainActor final class RoomWindowStateTests: XCTestCase {
    func testAWindowDrawsAgainOnlyForAChangedRoom() {
        let state = RoomWindowState()
        var drawn = 0
        let watching = state.objectWillChange.sink { drawn += 1 }
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        state.show(model)
        state.show(model)
        XCTAssertEqual(drawn, 1)
        model.micOn = false
        state.show(model)
        XCTAssertEqual(drawn, 2)
        watching.cancel()
    }
}
