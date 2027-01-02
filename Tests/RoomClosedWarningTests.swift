import XCTest

/// The toolbar's small mark while a warning that was closed, or passed, is still true (2 Jan).
final class RoomClosedWarningTests: XCTestCase {
    private let office = SavedRoom(name: "Office")

    private func model(_ change: (inout RoomModel) -> Void = { _ in }) -> RoomModel {
        var m = RoomModel(room: office)
        change(&m)
        return m
    }

    private let still = RoomProblem(kind: .stillHeard, text: "Participants may still hear you.", button: "Try again")
    private let silent = RoomProblem(kind: .micSilent, text: "Your microphone is silent", button: "It\u{2019}s fine")
    private let offline = RoomProblem(kind: .offline, text: "No internet.", button: "OK")
    private let camera = RoomProblem(kind: .cameraGone, text: "FaceCam is unplugged.", button: "OK")

    private func taken(_ m: RoomModel) -> RoomIslandDesk {
        var desk = RoomIslandDesk()
        desk.take(m, at: 0)
        _ = desk.tick(at: 1, showing: false, held: false)
        return desk
    }

    private func close(_ desk: inout RoomIslandDesk, at now: TimeInterval = 2) -> IslandCardPress? {
        desk.close(desk.card?.key ?? "", at: now)
    }

    /// Shown until it goes by itself.
    private func pass(_ desk: inout RoomIslandDesk, from: Double = 2) -> IslandCardPress? {
        _ = desk.tick(at: from, showing: true, held: false)
        return desk.tick(at: from + 20, showing: true, held: false)
    }

    private func press(_ desk: inout RoomIslandDesk, _ m: RoomModel, at now: TimeInterval) -> Set<RoomProblem.Kind> {
        let kinds = desk.showAgain()
        desk.take(m, at: now)
        _ = desk.tick(at: now + 10, showing: false, held: false)
        return kinds
    }

    // MARK: Closed and still so

    func testAClosedWarningIsMarkedUntilItIsOver() {
        let m = model { $0.problem = self.still }
        var desk = taken(m)
        XCTAssertNil(desk.closedWarning, "its card is up")
        _ = close(&desk)
        XCTAssertEqual(desk.closedWarning, RoomClosedWarning(words: still.text, count: 1))
        desk.take(m, at: 3)
        XCTAssertNotNil(desk.closedWarning)
        desk.take(model(), at: 4)
        XCTAssertNil(desk.closedWarning)
        desk.take(m, at: 5)
        XCTAssertNil(desk.closedWarning, "it happened again: the card says it")
    }

    func testThePressBringsTheCardBackAndClosingItBringsTheMarkBack() {
        let m = model { $0.problem = self.silent }
        var desk = taken(m)
        _ = close(&desk)
        _ = press(&desk, m, at: 10)
        XCTAssertEqual(desk.card?.title, silent.text)
        XCTAssertNil(desk.closedWarning)
        _ = close(&desk, at: 30)
        XCTAssertEqual(desk.closedWarning?.words, silent.text)
    }

    func testAnAnswerOnTheCardIsNotAClose() {
        let m = model { $0.problem = self.silent }
        var desk = taken(m)
        desk.answered(desk.card?.key ?? "")
        desk.take(m, at: 2)
        XCTAssertNil(desk.closedWarning)
    }

    func testSeveralSayTheMostImportantAndAreAskedOneAtATime() {
        let sound = RoomRecordingInfo(picture: "", sounds: [RoomSoundLine(text: "Maya\u{2019}s phone is not heard", missing: true)])
        var m = model { $0.recordingInfo = sound }
        var desk = taken(m)
        _ = close(&desk)
        XCTAssertEqual(desk.closedWarning?.words, "Maya\u{2019}s phone is not heard")
        m.problem = still
        desk.take(m, at: 3)
        _ = desk.tick(at: 10, showing: false, held: false)
        _ = close(&desk, at: 11)
        XCTAssertEqual(desk.closedWarning, RoomClosedWarning(words: still.text, count: 2))
        _ = press(&desk, m, at: 20)
        XCTAssertEqual(desk.card?.title, still.text)
        XCTAssertNil(desk.closedWarning)
        _ = close(&desk, at: 40)
        _ = desk.tick(at: 50, showing: false, held: false)
        XCTAssertEqual(desk.card?.title, "Maya\u{2019}s phone is not heard")
        XCTAssertEqual(desk.closedWarning?.words, still.text)
    }

    func testALostConnectionThatPassedIsMarkedUntilItIsBack() {
        let m = model { $0.problem = self.offline }
        var desk = taken(m)
        XCTAssertNil(pass(&desk), "left in place")
        XCTAssertNil(desk.card)
        XCTAssertEqual(desk.closedWarning?.words, offline.text)
        _ = press(&desk, m, at: 40)
        XCTAssertEqual(desk.card?.title, offline.text)
        XCTAssertNil(desk.closedWarning)
        _ = pass(&desk, from: 60)
        XCTAssertNotNil(desk.closedWarning)
        desk.take(model(), at: 90)
        XCTAssertNil(desk.closedWarning)
    }

    func testOneTheRoomPutAwayIsMarkedAndItsKindIsAskedBack() {
        let shown = model { $0.problem = self.camera }
        var desk = taken(shown)
        XCTAssertEqual(pass(&desk), .dismissProblem)
        let away = model { $0.otherWarnings = [self.camera] }
        desk.take(away, at: 30)
        XCTAssertEqual(desk.closedWarning?.words, camera.text)
        XCTAssertEqual(press(&desk, away, at: 31), [.cameraGone])
        desk.take(shown, at: 45)
        _ = desk.tick(at: 46, showing: false, held: false)
        XCTAssertEqual(desk.card?.title, camera.text)
        XCTAssertNil(desk.closedWarning)
    }

    func testANumberThatMovesIsTheSameWarning() {
        let line = { (m: Int) in RoomProblem(kind: .diskNearlyFull, text: "Disk space for \(m) more minutes", button: "Free up space",
                                             second: "Later") }
        var desk = taken(model { $0.problem = line(12) })
        XCTAssertEqual(close(&desk), .dismissProblem)
        desk.take(model { $0.otherWarnings = [line(11)] }, at: 20)
        XCTAssertEqual(desk.closedWarning?.words, "Disk space for 11 more minutes")
    }

    // MARK: What is not marked

    func testNothingButAWarningIsMarked() {
        let failed = RoomSavedTake(seconds: 0, problem: .damaged, title: "Not saved", line: "It was not saved", failed: true)
        let cases: [(String, RoomModel)] = [
            ("slide show", model { $0.slideShowOffer = true }),
            ("call on again", model { $0.callOnAgain = true }),
            ("message", model { $0.toast = RoomToast(text: "Link copied", button: "OK") }),
            ("message with a button", model { $0.toast = RoomToast(text: "No screen", button: "Open Settings") }),
            ("door", model { $0.knocks = (1...3).map { RoomKnock(id: "\($0)", name: "P\($0)", detail: "") } }),
            ("call ending", model { $0.callEnding = RoomCallEnding(text: "5 minutes left", press: nil) }),
            ("failed take", model { $0.justSaved = failed }),
            ("saved take", model { $0.justSaved = RoomSavedTake(seconds: 3, title: "Saved", line: "0:03") }),
            ("someone left", model { $0.problem = RoomProblem(kind: .guestLost, text: "Maya left", button: "OK") }),
        ]
        for (name, m) in cases {
            var desk = taken(m)
            if desk.card?.close != nil { _ = close(&desk) } else { _ = pass(&desk) }
            XCTAssertNil(desk.closedWarning, name)
        }
    }

    func testANewRoomStartsWithout() {
        var desk = taken(model { $0.problem = self.still })
        _ = close(&desk)
        desk.clear()
        XCTAssertNil(desk.closedWarning)
        desk.take(model { $0.problem = self.still }, at: 10)
        XCTAssertNil(desk.closedWarning)
    }

    // MARK: What the room itself put away

    func testTheRoomKeepsWhatItPutAwayWhileItIsStillSo() {
        var trouble = RoomTrouble()
        var facts = RoomTrouble.Facts()
        facts.cameraGone = "FaceCam"
        XCTAssertEqual(trouble.problems(facts).map(\.kind), [.cameraGone])
        trouble.dismiss(.cameraGone)
        XCTAssertEqual(trouble.problems(facts), [])
        XCTAssertEqual(trouble.putAway.map(\.kind), [.cameraGone])
        trouble.bringBack(.cameraGone)
        XCTAssertEqual(trouble.problems(facts).map(\.kind), [.cameraGone])
        XCTAssertEqual(trouble.putAway, [])
        trouble.dismiss(.cameraGone)
        facts.cameraGone = nil
        _ = trouble.problems(facts)
        XCTAssertEqual(trouble.putAway, [])

        var battery = RoomBattery()
        XCTAssertNotNil(battery.line(recording: true, onBattery: true, percent: 9))
        battery.putAway()
        XCTAssertNil(battery.line(recording: true, onBattery: true, percent: 8))
        XCTAssertEqual(battery.held, "Battery at 8%. Plug in to keep recording.")
        XCTAssertNil(battery.line(recording: true, onBattery: false, percent: 8))
        XCTAssertNil(battery.held)
        battery.bringBack()
        XCTAssertNotNil(battery.line(recording: true, onBattery: true, percent: 8))
    }

    func testDiskFolderAndMicrophonePutAwayAreStillOnTheModel() {
        var facts = RoomScreenFacts()
        facts.isRecording = true
        facts.spaceMinutes = 9
        facts.folderWords = "This recording is in Documents."
        facts.micLost = "Lapel"
        facts.micNow = "Built-in"
        func lines() -> (line: RoomProblem?, others: [RoomProblem]) {
            var battery = RoomBattery()
            return RoomModel.problemLines(office, facts, guests: .none, guestsWhy: nil, trouble: [], battery: &battery)
        }
        XCTAssertEqual(lines().line?.kind, .diskNearlyFull)
        XCTAssertEqual(lines().others.count, 2, "behind the one that is said")
        (facts.spacePutAway, facts.folderPutAway, facts.micLostPutAway) = (true, true, true)
        XCTAssertNil(lines().line)
        XCTAssertEqual(lines().others.count, 3)
        facts.isRecording = false
        facts.folderWords = nil
        XCTAssertEqual(lines().others, [])
    }

    // MARK: The toolbar

    func testItIsThereOnlyWithSomethingClosedAndDoesNotAppearUnderThePointer() {
        var m = model()
        XCTAssertFalse(m.offersWarningMark(held: nil))
        m.closedWarning = RoomClosedWarning(words: still.text, count: 1)
        XCTAssertTrue(m.offersWarningMark(held: nil))
        XCTAssertTrue(m.offersWarningMark(held: true))
        XCTAssertFalse(m.offersWarningMark(held: false))
        XCTAssertEqual(m.closedWarning?.spoken, "Participants may still hear you. Show it again")
        XCTAssertFalse(model().offersWarningMark(held: true), "it goes at once")
    }

    /// The widest toolbar: you share and may draw, feedback, React, and Displays or not.
    func testTheMarkNeverMakesTheNarrowestToolbarWider() throws {
        let narrowest = try XCTUnwrap(RoomPillRules.levels.last)
        // The least the room gives its toolbar (`RoomsLayout`): the smallest window, 900, less the edges; and the card
        // beside the picture at 1040, less the edges, the card and the gap.
        let spaces: [Double] = [900 - 40, 1040 - 40 - 368 - 16]
        for displays in [false, true] {
            // Record\u{2019}s widest words, "Starting in 3. Cancel".
            for words in [55.0, 140] {
                func width(_ level: RoomPillRules.Level, _ mark: Bool) -> Double {
                    RoomPillRules.width(level, words: words, draw: true, feedback: true, react: true, warning: mark, displays: displays)
                }
                XCTAssertLessThanOrEqual(width(narrowest, true), width(narrowest, false))
                for space in spaces {
                    // Wherever a level fits without the mark, one fits with it (the countdown\u{2019}s long words do not always).
                    XCTAssertEqual(RoomPillRules.levels.contains { width($0, true) <= space },
                                   RoomPillRules.levels.contains { width($0, false) <= space }, "\(space), \(displays), \(words)")
                    if words == 55 { XCTAssertTrue(RoomPillRules.levels.contains { width($0, true) <= space }, "\(space)") }
                }
            }
        }
        XCTAssertLessThanOrEqual(RoomPillRules.width(narrowest, words: 55, draw: true, warning: true), 524)
        XCTAssertEqual(RoomPillRules.level(narrowest, mark: true, displays: true).folded, narrowest.folded, "Displays goes first")
        XCTAssertTrue(RoomPillRules.level(narrowest, mark: true, displays: false).folded.contains(.chat))
        XCTAssertEqual(RoomPillRules.level(narrowest, mark: false, displays: false), narrowest)
        var m = model()
        m.people = [RoomPerson(id: "you", name: "You", tint: .wheat, place: "This Mac", isYou: true),
                    RoomPerson(id: "maya", name: "Maya", tint: .wheat, place: "Participant", isRemote: true)]
        XCTAssertTrue(m.moreRows(folded: [.chat]).contains(.chat), "folded, it is in More")
        XCTAssertFalse(m.moreRows().contains(.chat))
    }

    func testTheBarFoldsOtherThingsAndMoreListsThem() {
        let levels = RoomPillRules.barLevels
        XCTAssertEqual(levels.first, RoomPillRules.Level(compact: true), "nothing folds while it fits")
        XCTAssertTrue(levels[1].foldsDisplays && levels[1].foldsFaces && levels[1].folded.isEmpty, "rows of More anyway, first")
        XCTAssertEqual(levels.map(\.folded.last), [nil, nil, .questions, .questions, .feedback, .people, .chat])
        XCTAssertFalse(levels.contains { $0.endsAsIcon })
        var m = model { $0.room.questionsOn = true }
        m.people = [RoomPerson(id: "you", name: "You", tint: .wheat, place: "This Mac", isYou: true),
                    RoomPerson(id: "maya", name: "Maya", tint: .wheat, place: "Participant", isRemote: true)]
        let rows = m.moreRows(folded: levels[6].folded, foldsReact: true, onBar: true)
        for row in [RoomMoreRow.react, .people, .chat, .questionsPanel, .displays] { XCTAssertTrue(rows.contains(row), "\(row)") }
    }

    func testItStandsBeforeMoreAndNoLevelFoldsIt() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/Bar/RoomControls.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        let mark = try XCTUnwrap(text.range(of: "action: actions.showClosedWarning"))
        let react = try XCTUnwrap(text.range(of: "ForEach(buttons.filter { !early.contains($0) }"))
        let more = try XCTUnwrap(text.range(of: "round(RoomsSymbol.more"))
        XCTAssertTrue(react.upperBound < mark.lowerBound && mark.upperBound < more.lowerBound)
        XCTAssertFalse(text[react.upperBound..<mark.lowerBound].contains("level."), "no level folds it")
    }
}

/// The press, through the room\u{2019}s own side.
@MainActor final class RoomShowAgainPressTests: XCTestCase {
    func testThePressBringsBackWhatTheRoomPutAway() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("again-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = FakeRoom()
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        let taking = RoomTaking(engine: engine, visit: visit)
        var actions = RoomActions()
        taking.wire(&actions)
        (engine.roomSpaceDismissed, engine.roomFolderPutAway, engine.roomMicLostPutAway) = (true, true, true)
        taking.showWarningAgain = { [.cameraGone] }
        actions.showClosedWarning()
        XCTAssertTrue(engine.roomSpaceDismissed && engine.roomFolderPutAway, "only what was closed")
        taking.showWarningAgain = { [.diskNearlyFull, .recordFailed] }
        actions.showClosedWarning()
        XCTAssertFalse(engine.roomSpaceDismissed || engine.roomFolderPutAway || engine.roomMicLostPutAway)
    }
}
