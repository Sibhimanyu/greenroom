import XCTest

/// Takes and clips inside the editor (docs/specs/editor-redesign.md R77 to R90).
final class TakeJoinRulesTests: XCTestCase {
    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/s/\(name)") }
    private func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + Double(minute) * 60) }
    private func source(_ name: String, _ shown: String, kind: JoinSource.Kind = .take, minute: Int = 0,
                        stamp: String = "9:41 AM", length: Double? = 600, depth: Int = 0) -> JoinSource {
        JoinSource(url: url(name), name: shown, stamp: stamp, length: length, kind: kind, depth: depth, date: at(minute))
    }

    // MARK: R77 the toolbar's line

    // Spec: editor-redesign R77
    func testOneTakeShowsItsNameAndLength() {
        XCTAssertEqual(TakeSwitch.line(editingName: "Take 1", isDefaultName: true, index: 0, count: 1, joined: [], length: 2930),
                       "Take 1 \u{00B7} 48:50")
    }

    // Spec: editor-redesign R77
    func testSeveralTakesSayWhichOfHowMany() {
        XCTAssertEqual(TakeSwitch.line(editingName: "Take 1", isDefaultName: true, index: 0, count: 2, joined: [], length: 2930),
                       "Take 1 of 2 \u{00B7} 48:50")
        XCTAssertEqual(TakeSwitch.line(editingName: "Warm-up", isDefaultName: false, index: 1, count: 3, joined: [], length: 60),
                       "Warm-up, 2 of 3 \u{00B7} 1:00")
    }

    // Spec: editor-redesign R77
    func testJoinedTakesAreNamedOnTheLine() {
        XCTAssertEqual(TakeSwitch.line(editingName: "Take 1", isDefaultName: true, index: 0, count: 2, joined: ["Take 2"], length: 3302),
                       "Take 1 and Take 2 \u{00B7} 55:02")
        XCTAssertEqual(TakeSwitch.line(editingName: "Take 1", isDefaultName: true, index: 0, count: 3,
                                       joined: ["Take 2", "Homework"], length: 3729),
                       "Take 1 and 2 more \u{00B7} 1:02:09")
    }

    // MARK: R78 switching takes

    // Spec: editor-redesign R78
    func testSwitcherListsOnlyTakesAndMarksTheOneOpen() {
        let rows = TakeSwitch.rows([source("a.mp4", "Take 1", length: 2930),
                                    source("c.mp4", "Clip \u{00B7} 12:34", kind: .clip, depth: 1),
                                    source("b.mp4", "Reading", stamp: "10:34 AM", length: 372)],
                                   editing: url("b.mp4"))
        XCTAssertEqual(rows.map(\.name), ["Take 1", "Reading"])
        XCTAssertEqual(rows.map(\.current), [false, true])
        XCTAssertEqual(rows[1].detail, "10:34 AM \u{00B7} 6:12")
    }

    // Spec: editor-redesign R78
    func testTheSwitcherOpensOnlyWithMoreThanOneTake() {
        XCTAssertFalse(TakeSwitch.offersSwitch(takeCount: 1))
        XCTAssertTrue(TakeSwitch.offersSwitch(takeCount: 2))
    }

    // Spec: editor-redesign R78
    func testSwitchingAsksOnlyWhenEditsWouldBeLost() {
        XCTAssertEqual(TakeSwitch.decide(target: url("a.mp4"), editing: url("a.mp4"), hasUnsavedEdits: true), .stay)
        XCTAssertEqual(TakeSwitch.decide(target: url("b.mp4"), editing: url("a.mp4"), hasUnsavedEdits: false), .switchNow)
        XCTAssertEqual(TakeSwitch.decide(target: url("b.mp4"), editing: url("a.mp4"), hasUnsavedEdits: true), .ask)
    }

    // MARK: R79, R80 Add a take

    // Spec: editor-redesign R79
    func testThisSessionComesFirstThenOtherRecordingsNewestFirst() {
        let session = [source("a.mp4", "Take 1"), source("c.mp4", "Clip", kind: .clip, depth: 1), source("b.mp4", "Take 2", minute: 60)]
        let others = [source("x.mp4", "Old", kind: .other, minute: -500), source("y.mp4", "New", kind: .other, minute: -100),
                      source("b.mp4", "Take 2", minute: 60)]
        let plan = JoinList.plan(session: session, others: others, editing: url("a.mp4"), joined: [])
        XCTAssertEqual(plan.sections.map(\.title), ["This session", "Other recordings"])
        XCTAssertEqual(plan.sections[0].entries.map(\.source.name), ["Take 1", "Clip", "Take 2"])
        XCTAssertEqual(plan.sections[1].entries.map(\.source.name), ["New", "Old"], "a file of this session is listed once")
    }

    // Spec: editor-redesign R79
    func testTheTakeBeingEditedAndJoinedOnesAreMarked() {
        let session = [source("a.mp4", "Take 1"), source("b.mp4", "Take 2", minute: 60), source("d.mp4", "Take 3", minute: 90)]
        let plan = JoinList.plan(session: session, others: [], editing: url("a.mp4"), joined: [url("b.mp4")])
        XCTAssertEqual(plan.sections[0].entries.map(\.state), [.editing, .inEdit, .addable])
    }

    // Spec: editor-redesign R79
    func testWithNoOtherRecordingsThereIsOneSection() {
        let plan = JoinList.plan(session: [source("a.mp4", "Take 1")], others: [], editing: url("a.mp4"), joined: [])
        XCTAssertEqual(plan.sections.map(\.title), ["This session"])
    }

    // Spec: editor-redesign R80
    func testAddAllTakesInOrderAddsTheOtherTakesInTimeOrder() {
        let session = [source("d.mp4", "Take 3", minute: 90), source("a.mp4", "Take 1"),
                       source("c.mp4", "Clip", kind: .clip, minute: 10), source("b.mp4", "Take 2", minute: 60)]
        XCTAssertEqual(JoinList.addAll(session: session, editing: url("a.mp4"), joined: []), [url("b.mp4"), url("d.mp4")])
    }

    // Spec: editor-redesign R80
    func testAddAllIsHiddenWithFewerThanTwoTakesLeft() {
        let session = [source("a.mp4", "Take 1"), source("b.mp4", "Take 2", minute: 60), source("d.mp4", "Take 3", minute: 90)]
        XCTAssertEqual(JoinList.addAll(session: session, editing: url("a.mp4"), joined: [url("b.mp4")]), [])
        XCTAssertEqual(JoinList.addAll(session: Array(session.prefix(2)), editing: url("a.mp4"), joined: []), [])
    }

    // MARK: R81, R82 chips

    // Spec: editor-redesign R81
    func testOneChipPerJoinAtItsJoinPointNamedWithItsTime() {
        let chips = JoinChips.chips([.init(name: "Take 2", stamp: "10:34 AM", offset: 2930),
                                     .init(name: "Homework", stamp: "", offset: 3302)])
        XCTAssertEqual(chips.map(\.label), ["Take 2 \u{00B7} 10:34 AM", "Homework"])
        XCTAssertEqual(chips.map(\.offset), [2930, 3302])
    }

    // Spec: editor-redesign R81
    func testAJoinedTakesPageSaysWhenItWasRecordedAndWhatItFollows() {
        XCTAssertEqual(JoinChips.pageLine(stamp: "10:34 AM", length: 372, after: "Take 1"),
                       "10:34 AM \u{00B7} 6:12 \u{00B7} after Take 1")
        XCTAssertEqual(JoinChips.pageLine(stamp: "", length: 65, after: "Take 2"), "1:05 \u{00B7} after Take 2")
    }

    // Spec: editor-redesign R82
    func testChipsMoveWithinTheJoinsOnly() {
        let chips = JoinChips.chips([.init(name: "A", stamp: "", offset: 10), .init(name: "B", stamp: "", offset: 20),
                                     .init(name: "C", stamp: "", offset: 30)])
        XCTAssertEqual(chips.map(\.canMoveEarlier), [false, true, true])
        XCTAssertEqual(chips.map(\.canMoveLater), [true, true, false])
        XCTAssertEqual(JoinChips.moved(["A", "B", "C"], index: 1, earlier: true), ["B", "A", "C"])
        XCTAssertNil(JoinChips.moved(["A", "B", "C"], index: 0, earlier: true), "nothing moves above the edited take")
        XCTAssertNil(JoinChips.moved(["A", "B", "C"], index: 2, earlier: false))
    }

    // Spec: editor-redesign R82
    func testDraggingInTheInEditListNeverMovesTheEditedTake() {
        // Rows: 0 edited take, 1 A, 2 B, 3 C.
        XCTAssertEqual(JoinChips.dragged(["A", "B", "C"], fromRow: 3, toRow: 1), ["C", "A", "B"])
        XCTAssertEqual(JoinChips.dragged(["A", "B", "C"], fromRow: 3, toRow: 0), ["C", "A", "B"], "a drop above lands after it")
        XCTAssertEqual(JoinChips.dragged(["A", "B", "C"], fromRow: 1, toRow: 3), ["B", "C", "A"])
        XCTAssertNil(JoinChips.dragged(["A", "B", "C"], fromRow: 0, toRow: 2), "the edited take does not move")
        XCTAssertNil(JoinChips.dragged(["A", "B", "C"], fromRow: 2, toRow: 2))
    }

    // MARK: R83, R84 layers and voices across joins

    // Spec: editor-redesign R83
    func testEachJoinedTakeFillsItsOwnStretch() {
        let stretches = JoinStretches.stretches(mainDuration: 2930, joins: [
            .init(offset: 2930, duration: 372, hasLayers: false), .init(offset: 3302, duration: 65, hasLayers: true)])
        XCTAssertEqual(stretches.map(\.piece), [0, 1, 2])
        XCTAssertEqual(stretches.map(\.picture), [.layers, .noLayers, .asRecorded])
        XCTAssertEqual(stretches[1].start, 2930)
        XCTAssertEqual(stretches[1].end, 3302)
        XCTAssertEqual(JoinStretches.pictureLabel(.noLayers), "No layers")
        XCTAssertEqual(JoinStretches.pictureLabel(.asRecorded), "As recorded")
        XCTAssertNil(JoinStretches.pictureLabel(.layers))
    }

    // Spec: editor-redesign R83
    func testALayerEditStaysInsideTheEditedTake() {
        XCTAssertEqual(JoinStretches.boundToTake(2900, 3000, mainDuration: 2930).map { [$0.0, $0.1] }, [2900, 2930])
        XCTAssertNil(JoinStretches.boundToTake(2940, 3000, mainDuration: 2930), "nothing of it is in the take")
    }

    // Spec: editor-redesign R84
    func testJoinedTakesPlayTheirMeetingSound() {
        let stretches = JoinStretches.stretches(mainDuration: 100, joins: [.init(offset: 100, duration: 50, hasLayers: false)])
        XCTAssertEqual(stretches.map(\.sound), [.voices, .meetingSound])
        XCTAssertEqual(JoinStretches.meetingSound, "Meeting sound")
    }

    // Spec: editor-redesign R83, R84
    func testWhatAJoinedTakeHasIsSaidInPlainWords() {
        let lines = JoinStretches.hasLines(hasLayers: false, voices: 3, markedClips: ["Homework"])
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].hasPrefix("No layers."))
        XCTAssertTrue(lines[1].hasPrefix("Voices for 3 people."))
        XCTAssertEqual(lines[2], "1 marked clip, Homework, shows on the Clips row.")
        XCTAssertTrue(JoinStretches.hasLines(hasLayers: true, voices: nil, markedClips: [])[1].hasPrefix("No separate voices"))
        XCTAssertFalse(lines.joined().contains("\u{2014}"), "no em dashes in UI text")
    }

    // MARK: R85 to R87 the Clips row

    // Spec: editor-redesign R85
    func testEveryTakesMarksSitAtTheirPlace() {
        let a = UUID(), b = UUID(), c = UUID()
        let placed = ClipRow.placed([
            .init(id: b, piece: 1, start: 300, end: 365, label: "Homework"),
            .init(id: a, piece: 0, start: 750, end: 880, label: "Reading the poem"),
            .init(id: c, piece: 1, start: 360, end: 400, label: "Past the end")],
            pieces: [.init(offset: 0, duration: 2930), .init(offset: 2930, duration: 372)])
        XCTAssertEqual(placed.map(\.label), ["Reading the poem", "Homework", "Past the end"])
        XCTAssertEqual(placed[1].start, 3230)
        XCTAssertEqual(placed[1].end, 3295)
        XCTAssertEqual(placed[2].end, 3302, "cut to its take")
    }

    // Spec: editor-redesign R85
    func testAMarkOutsideItsFileOrPieceIsLeftOut() {
        let placed = ClipRow.placed([.init(id: UUID(), piece: 0, start: 500, end: 600, label: "x"),
                                     .init(id: UUID(), piece: 4, start: 0, end: 10, label: "y")],
                                    pieces: [.init(offset: 0, duration: 400)])
        XCTAssertTrue(placed.isEmpty)
    }

    // Spec: editor-redesign R85
    func testAMarkIsNamedByItsClipsTypedName() {
        XCTAssertEqual(ClipRow.label(customName: "Priya's answer", length: 48), "Priya's answer")
        XCTAssertEqual(ClipRow.label(customName: nil, length: 130), "Clip \u{00B7} 2:10")
    }

    // Spec: editor-redesign R86
    func testAMarkedClipOffersSaveThenRemove() {
        XCTAssertEqual(ClipRow.actions.map(ClipRow.title), ["Save as its own video", "Remove this stretch"])
        XCTAssertTrue(ClipRow.detail(.saveAsVideo, exported: false).contains("no quality lost"))
        XCTAssertEqual(ClipRow.detail(.saveAsVideo, exported: true), "Saved next to the take.")
    }

    // Spec: editor-redesign R87
    func testMarkAsAClipNeedsOneTakeAndASecond() {
        let pieces: [ClipRow.Piece] = [.init(offset: 0, duration: 100), .init(offset: 100, duration: 50), .init(offset: 150, duration: 20)]
        let isTake = [true, true, false]
        XCTAssertEqual(ClipRow.markCheck(pick: 110...130.5, pieces: pieces, isTake: isTake), .ok(piece: 1, startMs: 10_000, endMs: 30_500))
        XCTAssertEqual(ClipRow.markCheck(pick: 90...110, pieces: pieces, isTake: isTake), .crossesJoin)
        XCTAssertEqual(ClipRow.markCheck(pick: 10...10.5, pieces: pieces, isTake: isTake), .tooShort)
        XCTAssertEqual(ClipRow.markCheck(pick: 155...160, pieces: pieces, isTake: isTake), .notATake)
        XCTAssertEqual(ClipRow.markCheck(pick: 0...100, pieces: pieces, isTake: isTake), .ok(piece: 0, startMs: 0, endMs: 100_000),
                       "a stretch ending on the join is inside the first take")
        XCTAssertNil(ClipRow.markReason(.ok(piece: 0, startMs: 0, endMs: 1)))
        XCTAssertEqual(ClipRow.markReason(.crossesJoin), "It runs over a join: pick inside one take.")
    }

    // Spec: editor-redesign R87
    func testAMarkMadeInTheEditorIsDatedLikeTheHotkeysMarks() {
        let ended = at(60)
        let marked = ClipRow.markedAt(takeEnded: ended, takeLength: 3600, markEnd: 600)
        XCTAssertEqual(marked, at(10))
    }
}

/// The inspector's pages for P6 subjects (docs/specs/editor-redesign.md R81, R86).
final class TakeJoinInspectorTests: XCTestCase {
    // Spec: editor-redesign R86
    func testAClickedMarkedClipWinsOverItsPickedStretch() {
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(pick: 10...20, markedClip: true)), .markedClip)
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(pick: 10...20)), .pick)
        XCTAssertEqual(InspectorRules.title(.markedClip), "Marked clip")
    }

    // Spec: editor-redesign R81
    func testAJoinedTakeIsCalledATake() {
        XCTAssertEqual(InspectorRules.title(.clip), "Joined take")
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(pick: 10...20, clipSelected: true, markedClip: true)), .clip)
    }
}
