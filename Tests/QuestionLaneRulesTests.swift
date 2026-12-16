import XCTest

// Spec: stage-questions Q3.1 (the Questions lane). Placement on the joined timeline, ticks, and the words VoiceOver says.

final class QuestionLaneRulesTests: XCTestCase {
    private func e(_ kind: QuestionLogEvent.Kind, _ id: String, _ t: Double, end: QuestionLogEvent.End? = nil,
                   text: String? = nil, name: String? = nil) -> QuestionLogEvent {
        QuestionLogEvent(t: t, at: "", event: kind, id: id, text: text, name: name, by: nil, end: end, before: nil)
    }

    private func piece(_ offset: Double, _ duration: Double, _ events: [QuestionLogEvent]) -> QuestionLane.Piece {
        .init(offset: offset, duration: duration, track: QuestionTrack.read(events, takeEnd: duration))
    }

    func testABarPerStretchWithTheTickAtItsEnd() {
        let p = QuestionLane.placed([piece(0, 100, [
            e(.asked, "a", 0, text: "How?", name: "Maya"), e(.shown, "a", 10), e(.offScreen, "a", 40, end: .answered), e(.answered, "a", 40),
        ])])
        XCTAssertEqual(p.bars.count, 1)
        XCTAssertEqual(p.bars[0].start, 10); XCTAssertEqual(p.bars[0].end, 40)
        XCTAssertTrue(p.bars[0].answeredAtEnd)
        XCTAssertEqual(p.bars[0].asker, "Maya")
        XCTAssertTrue(p.ticks.isEmpty)
    }

    func testAnsweredWithoutBeingShownIsALoneTick() {
        let p = QuestionLane.placed([piece(0, 100, [e(.asked, "a", 0, text: "Q"), e(.answered, "a", 33)])])
        XCTAssertTrue(p.bars.isEmpty)
        XCTAssertEqual(p.ticks.map(\.at), [33])
    }

    func testAnAnswerLongAfterTheBarIsALoneTickAndTheBarHasNone() {
        let p = QuestionLane.placed([piece(0, 100, [
            e(.asked, "a", 0), e(.shown, "a", 10), e(.offScreen, "a", 20, end: .hidden), e(.answered, "a", 70),
        ])])
        XCTAssertFalse(p.bars[0].answeredAtEnd)
        XCTAssertEqual(p.ticks.map(\.at), [70])
    }

    func testShownTwiceIsTwoBarsAndOnlyTheNearerOneTakesTheTick() {
        let p = QuestionLane.placed([piece(0, 100, [
            e(.asked, "a", 0), e(.shown, "a", 5), e(.offScreen, "a", 15, end: .hidden),
            e(.shown, "a", 50), e(.offScreen, "a", 60, end: .answered), e(.answered, "a", 60),
        ])])
        XCTAssertEqual(p.bars.map(\.answeredAtEnd), [false, true])
    }

    func testABarStillUpAtTheEndRunsToTheTakesEndAndSaysSo() {
        let p = QuestionLane.placed([piece(0, 100, [e(.asked, "a", 0), e(.shown, "a", 90)])])
        XCTAssertEqual(p.bars[0].end, 100)
        XCTAssertTrue(p.bars[0].upAtEnd)
        XCTAssertTrue(QuestionLane.value(p.bars[0]).hasSuffix("still up when the recording ended"))
    }

    // Joined takes: each take's log moves by the take's offset and is cut to the take
    func testJoinedTakesSitAtTheirOffsets() {
        let first = piece(0, 100, [e(.asked, "a", 0), e(.shown, "a", 20), e(.offScreen, "a", 30, end: .hidden)])
        let second = piece(100, 60, [e(.asked, "b", 0), e(.shown, "b", 5), e(.offScreen, "b", 25, end: .answered), e(.answered, "b", 25)])
        let p = QuestionLane.placed([first, second])
        XCTAssertEqual(p.bars.map(\.start), [20, 105])
        XCTAssertEqual(p.bars.map(\.piece), [0, 1])
        XCTAssertEqual(p.bars[1].end, 125)
    }

    func testABarPastTheTakeIsCutAndOneWhollyOutsideIsLeftOut() {
        let p = QuestionLane.placed([QuestionLane.Piece(offset: 50, duration: 30, track: QuestionTrack.read([
            e(.shown, "a", 20), e(.offScreen, "a", 45, end: .hidden), e(.shown, "b", 40), e(.offScreen, "b", 50, end: .hidden),
        ], takeEnd: 200))])
        XCTAssertEqual(p.bars.count, 1)
        XCTAssertEqual(p.bars[0].start, 70); XCTAssertEqual(p.bars[0].end, 80)
    }

    func testDeletedQuestionsHaveNoBarsAndNoTicks() {
        let p = QuestionLane.placed([piece(0, 100, [e(.asked, "a", 0), e(.shown, "a", 10), e(.offScreen, "a", 20, end: .deleted),
                                                     e(.deleted, "a", 20), e(.answered, "a", 5)])])
        XCTAssertTrue(p.isEmpty)
    }

    func testNoQuestionsNoLane() {
        XCTAssertTrue(QuestionLane.placed([piece(0, 100, [])]).isEmpty)
        XCTAssertTrue(QuestionLane.placed([]).isEmpty)
    }

    func testBarsNeverOverlapWhenOnlyOneIsEverUp() {
        let p = QuestionLane.placed([piece(0, 100, [
            e(.asked, "a", 0), e(.asked, "b", 0), e(.shown, "a", 5), e(.offScreen, "a", 20, end: .replaced), e(.shown, "b", 20), e(.offScreen, "b", 35, end: .hidden),
        ])])
        for pair in zip(p.bars, p.bars.dropFirst()) { XCTAssertLessThanOrEqual(pair.0.end, pair.1.start) }
    }

    // R29
    func testTheWordsForVoiceOver() {
        let p = QuestionLane.placed([piece(0, 400, [
            e(.asked, "a", 0, text: "How do I start?", name: "Maya"), e(.shown, "a", 190), e(.offScreen, "a", 235, end: .answered), e(.answered, "a", 235),
            e(.asked, "b", 0, text: "Why?"), e(.shown, "b", 240), e(.offScreen, "b", 260, end: .replaced), e(.answered, "b", 300),
        ])])
        XCTAssertEqual(QuestionLane.label(p.bars[0]), "Question: How do I start?, asked by Maya")
        XCTAssertEqual(QuestionLane.value(p.bars[0]), "On screen 3:10 to 3:55, answered 3:55")
        XCTAssertEqual(QuestionLane.value(p.bars[1]), "On screen 4:00 to 4:20, then replaced by the next question")
        XCTAssertEqual(QuestionLane.label(p.ticks[0]), "Question answered: Why?")
        XCTAssertEqual(QuestionLane.value(p.ticks[0]), "Answered at 5:00, not on screen")
        XCTAssertEqual(QuestionLane.laneLabel(p), "Questions lane, 2 questions")
    }

    func testTheLanePlanPutsQuestionsBetweenClipsAndVideo() {
        let plan = LanePlan.make(hasClips: true, hasQuestions: true, noteRows: 0, voiceCount: 0, voicesOpen: false)
        XCTAssertEqual(plan.rows.map(\.kind), [.clips, .questions, .video, .music])
        XCTAssertEqual(plan.row(.questions)?.height, LanePlan.questionsHeight)
        let none = LanePlan.make(hasClips: false, hasQuestions: false, noteRows: 0, voiceCount: 0, voicesOpen: false)
        XCTAssertNil(none.row(.questions), "no questions: no lane")
        XCTAssertEqual(none.rows.map(\.kind), [.video, .music])
    }
}

// Spec: stage-questions Q3.2, Q3.3
final class QuestionSessionViewsTests: XCTestCase {
    private func e(_ kind: QuestionLogEvent.Kind, _ id: String, _ t: Double, end: QuestionLogEvent.End? = nil,
                   text: String? = nil, name: String? = nil) -> QuestionLogEvent {
        QuestionLogEvent(t: t, at: "", event: kind, id: id, text: text, name: name, by: nil, end: end, before: nil)
    }

    private var track: QuestionTrack {
        QuestionTrack.read([
            e(.asked, "a", 0, text: "How do I start?", name: "Maya"), e(.shown, "a", 100), e(.offScreen, "a", 160, end: .answered), e(.answered, "a", 160),
            e(.asked, "b", 0, text: "Gone one"), e(.deleted, "b", 5),
            e(.asked, "c", 0, text: "Later?"), e(.replied, "c", 300), e(.answered, "c", 400),
        ], takeEnd: 500)
    }

    func testOneEntryPerQuestionAndDeletedLeftOut() {
        let list = SessionTimelineRules.merge(questions: track)
        XCTAssertEqual(list.map(\.kind), [.question, .question])
        XCTAssertEqual(list[0].time, 100)
        XCTAssertEqual(list[0].title, "Maya")
        XCTAssertEqual(list[0].detail, "How do I start?  \u{00B7}  Answered 2:40")
        XCTAssertEqual(list[1].time, 400, "answered without being shown: found where it was answered")
        XCTAssertFalse(list.contains { $0.detail.contains("Gone one") })
    }

    func testFilterChipAppearsBesideNotes() {
        let list = SessionTimelineRules.merge(notes: [TimelineNoteInput(id: "n", atMs: 1000, text: "x")], questions: track)
        XCTAssertEqual(SessionTimelineRules.chips(for: list), [.questions, .notes])
        XCTAssertEqual(SessionTimelineRules.filtered(list, by: .questions).count, 2)
    }

    func testANoteDuringAQuestionSaysSoFromTheTimesAlone() {
        let list = SessionTimelineRules.merge(notes: [TimelineNoteInput(id: "n1", atMs: 120_000, text: "good point"),
                                                      TimelineNoteInput(id: "n2", atMs: 200_000, text: "later")], questions: track)
        let notes = list.filter { $0.kind == .note }
        XCTAssertEqual(notes[0].context, "During a question: How do I start?")
        XCTAssertEqual(notes[1].context, "")
        // without the log the note is unchanged: neither points at the other
        XCTAssertEqual(SessionTimelineRules.merge(notes: [TimelineNoteInput(id: "n1", atMs: 120_000, text: "g")]).first?.context, "")
    }

    func testReportLinesListQuestionsWithTimesAndNeverAReply() {
        let lines = QuestionWords.reportLines(track)
        XCTAssertEqual(lines.first, "## Questions from the audience")
        XCTAssertTrue(lines.contains("- `1:40` How do I start? \u{00B7} Maya \u{00B7} Answered 2:40"))
        XCTAssertTrue(lines.contains("- `6:40` Later? \u{00B7} Answered 6:40"))
        XCTAssertFalse(lines.joined().contains("Gone one"))
        XCTAssertTrue(QuestionWords.reportLines(QuestionTrack()).isEmpty)
    }
}
