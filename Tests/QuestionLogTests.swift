import XCTest

// Spec: stage-questions Q2 (the question log). Pure parts: the events a change makes, the seed of a take, the files, the
// reading (`QuestionTrack`) and the words. The recorder's stamping and the service's wiring need a live take.

private func q(_ id: String, _ status: QuestionStatus = .new, text: String = "", name: String = "", author: String = "",
               reply: String = "", created: String? = nil) -> AudienceQuestion {
    AudienceQuestion(id: id, text: text.isEmpty ? "Question \(id)" : text, name: name, votes: 0, status: status,
                     created: created ?? "2026-12-16T10:00:0\(id.count % 10)Z\(id)", author: author, reply: reply)
}

private func kinds(_ events: [QuestionLogEvent]) -> [String] {
    events.map { e in
        var s = "\(e.event.rawValue) \(e.id)"
        if let end = e.end { s += " \(end.rawValue)" }
        return s
    }
}

final class QuestionLogRulesTests: XCTestCase {
    private func diff(_ a: [AudienceQuestion], _ b: [AudienceQuestion], by: String? = "Host") -> [String] {
        kinds(QuestionLogRules.events(from: a, to: b, by: by))
    }

    // Q2.2
    func testAQuestionArrivingIsAsked() {
        let events = QuestionLogRules.events(from: [], to: [q("a", text: "How?", name: "Maya")], by: nil)
        XCTAssertEqual(kinds(events), ["asked a"])
        XCTAssertEqual(events[0].text, "How?")
        XCTAssertEqual(events[0].name, "Maya")
        XCTAssertNil(events[0].by)
        XCTAssertNil(events[0].before)
    }

    func testAHostTypedQuestionNamesWhoTypedIt() {
        let events = QuestionLogRules.events(from: [], to: [q("a", author: "Host")], by: "Host")
        XCTAssertEqual(events[0].by, "Host")
        let co = QuestionLogRules.events(from: [], to: [q("b", author: "Ravi")], by: nil)
        XCTAssertEqual(co[0].by, "Ravi")
    }

    func testAQuestionArrivingAlreadyShownIsAskedThenShown() {
        XCTAssertEqual(diff([], [q("a", .shown)]), ["asked a", "shown a"])
    }

    func testAQuestionArrivingDeletedIsNotLogged() {
        XCTAssertEqual(diff([], [q("a", .hidden)]), [])
    }

    func testShowOffTheList() {
        XCTAssertEqual(diff([q("a")], [q("a", .shown)]), ["shown a"])
    }

    // Q1.1: show A then B
    func testShowingBPutsAOffTheScreenAsReplaced() {
        let ev = diff([q("a", .shown), q("b")], [q("a"), q("b", .shown)])
        XCTAssertEqual(ev, ["offScreen a replaced", "shown b"])
    }

    func testHideIsOffScreenHidden() {
        XCTAssertEqual(diff([q("a", .shown)], [q("a")]), ["offScreen a hidden"])
    }

    func testAnsweredWhileOnScreenIsOffScreenThenAnswered() {
        XCTAssertEqual(diff([q("a", .shown)], [q("a", .answered)]), ["offScreen a answered", "answered a"])
    }

    func testAnsweredWithoutBeingShownIsJustAnswered() {
        XCTAssertEqual(diff([q("a")], [q("a", .answered)]), ["answered a"])
    }

    func testDeleteWhileOnScreen() {
        XCTAssertEqual(diff([q("a", .shown)], [q("a", .hidden)]), ["offScreen a deleted", "deleted a"])
        XCTAssertEqual(diff([q("a")], [q("a", .hidden)]), ["deleted a"])
        XCTAssertEqual(diff([q("a", .answered)], [q("a", .hidden)]), ["deleted a"])
    }

    func testRestoreAndReopen() {
        XCTAssertEqual(diff([q("a", .hidden)], [q("a")]), ["restored a"])
        XCTAssertEqual(diff([q("a", .answered)], [q("a")]), ["reopened a"])
    }

    // Q1: Show again from Answered = Open and on screen
    func testShowAgainFromAnsweredReopensAndShows() {
        XCTAssertEqual(diff([q("a", .answered)], [q("a", .shown)]), ["reopened a", "shown a"])
    }

    func testShowingAnAnsweredOneWhileAnotherIsUp() {
        let ev = diff([q("a", .shown), q("b", .answered)], [q("a"), q("b", .shown)])
        XCTAssertEqual(ev, ["offScreen a replaced", "reopened b", "shown b"])
    }

    func testClearIsHideForTheShownOne() {
        XCTAssertEqual(diff([q("a", .shown), q("b")], [q("a"), q("b")]), ["offScreen a hidden"])
    }

    func testNoChangeIsNoEvents() {
        let list = [q("a", .shown), q("b", .answered), q("c")]
        XCTAssertEqual(diff(list, list), [])
    }

    // Q2.7
    func testAReplyIsLoggedWithoutItsWords() {
        let events = QuestionLogRules.events(from: [q("a")], to: [q("a", reply: "Thanks, see slide 4")], by: "Host")
        XCTAssertEqual(kinds(events), ["replied a"])
        let line = String(data: QuestionLogStore.jsonLine(events[0])!, encoding: .utf8)!
        XCTAssertFalse(line.contains("slide 4"))
        XCTAssertNil(events[0].text)
    }

    func testAnEditedReplyLogsAgainAndAnEmptiedOneDoesNot() {
        XCTAssertEqual(diff([q("a", reply: "one")], [q("a", reply: "two")]), ["replied a"])
        XCTAssertEqual(diff([q("a", reply: "one")], [q("a", reply: "")]), [])
    }

    // Q2.9: an edit is logged with the old and the new words, whoever made it.
    func testAnEditIsLoggedWithOldAndNewWords() {
        let events = QuestionLogRules.events(from: [q("a", text: "Teh plan?")], to: [q("a", text: "The plan?")], by: "Co-host Ravi")
        XCTAssertEqual(kinds(events), ["edited a"])
        XCTAssertEqual(events[0].text, "The plan?")
        XCTAssertEqual(events[0].was, "Teh plan?")
        XCTAssertEqual(events[0].by, "Co-host Ravi")
        XCTAssertEqual(diff([q("a", text: "Same")], [q("a", text: "Same")]), [])
        let line = QuestionLogStore.jsonLine(events[0]).flatMap { QuestionLogStore.parseLines($0) }
        XCTAssertEqual(line?.first?.was, "Teh plan?")
    }

    // Start fresh: nobody deleted anything; only the screen clears
    func testStartFreshClearsTheScreenAndDeletesNothing() {
        XCTAssertEqual(diff([q("a", .shown), q("b"), q("c", .answered)], []), ["offScreen a hidden"])
        XCTAssertEqual(kinds(QuestionLogRules.sessionEnded([q("a", .shown), q("b")])), ["offScreen a hidden"])
    }

    // A co-host's change arriving in a refresh has no known actor
    func testChangesFromTheServiceCarryNoActor() {
        let ev = QuestionLogRules.events(from: [q("a")], to: [q("a", .shown)], by: nil)
        XCTAssertNil(ev[0].by)
        XCTAssertEqual(QuestionLogRules.events(from: [q("a")], to: [q("a", .shown)], by: "Ravi")[0].by, "Ravi")
    }

    // The failed server call: the optimistic press is logged, then the read-back rolls it back and that is logged too.
    func testARolledBackPressLogsTheRollBack() {
        let before = [q("a"), q("b", .shown)]
        let optimistic = [q("a", .shown), q("b")]
        let first = kinds(QuestionLogRules.events(from: before, to: optimistic, by: "Host"))
        XCTAssertEqual(first, ["offScreen b replaced", "shown a"])
        let back = kinds(QuestionLogRules.events(from: optimistic, to: before, by: nil))
        XCTAssertEqual(back, ["offScreen a replaced", "shown b"])
        // the track of both: b up, a up, b up again: never two at once
        let all = QuestionLogRules.events(from: before, to: optimistic, by: "Host") + QuestionLogRules.events(from: optimistic, to: before, by: nil)
        var stamped: [QuestionLogEvent] = []
        for (i, e) in all.enumerated() { stamped.append(QuestionLogRules.stamped(e, t: Double(i), now: Date())) }
        let track = QuestionTrack.read(stamped, takeEnd: 10)
        let onScreen = track.items.flatMap { item in item.spans.map { (item.id, $0.start, $0.end) } }
        XCTAssertEqual(onScreen.count, 2, "a up then b up again; the first stretch of b began before the log")
    }

    // Q2.3
    func testTheSeedWritesWhatIsOpenAsAlreadyThere() {
        let seed = QuestionLogRules.seed([q("a", .answered), q("b", text: "Why?"), q("c", .shown), q("d", .hidden)])
        XCTAssertEqual(kinds(seed), ["asked b", "asked c", "shown c"])
        XCTAssertTrue(seed.allSatisfy { $0.before == true && $0.t == 0 })
        XCTAssertEqual(seed[0].text, "Why?")
    }

    func testTheSeedOfNothingIsNothing() {
        XCTAssertTrue(QuestionLogRules.seed([]).isEmpty)
    }

    // A question the take's log has not introduced gets its asked first (an answered one reopened in a later take)
    func testCompletingIntroducesAQuestionTheLogHasNotSeen() {
        let list = [q("a", .answered, text: "Old one")]
        let reopened = QuestionLogRules.events(from: list, to: [q("a", .shown, text: "Old one")], by: "Host")
        let done = QuestionLogRules.completing(reopened, known: [], lookup: list)
        XCTAssertEqual(kinds(done.events), ["asked a", "reopened a", "shown a"])
        XCTAssertEqual(done.events[0].before, true)
        XCTAssertEqual(done.events[0].text, "Old one")
        XCTAssertEqual(done.known, ["a"])
        let again = QuestionLogRules.completing(reopened, known: ["a"], lookup: list)
        XCTAssertEqual(kinds(again.events), ["reopened a", "shown a"])
    }

    func testCompletingLeavesAnAskedEventAlone() {
        let e = QuestionLogRules.events(from: [], to: [q("a")], by: nil)
        XCTAssertEqual(kinds(QuestionLogRules.completing(e, known: [], lookup: [q("a")]).events), ["asked a"])
    }

    // The actions Q4 calls
    func testReopenAndRestoreChanges() {
        let all = [q("a", .answered), q("b", .hidden), q("c")]
        XCTAssertEqual(QuestionLogRules.reopenChanges(id: "a", in: all), [QuestionStatusChange(id: "a", status: .new)])
        XCTAssertEqual(QuestionLogRules.reopenChanges(id: "c", in: all), [])
        XCTAssertEqual(QuestionLogRules.reopenChanges(id: "zz", in: all), [])
        XCTAssertEqual(QuestionLogRules.restoreChanges(id: "b", in: all), [QuestionStatusChange(id: "b", status: .new)])
        XCTAssertEqual(QuestionLogRules.restoreChanges(id: "a", in: all), [])
    }

    func testStampingRoundsToTheMillisecondAndWritesTheTimeOfDay() {
        let e = QuestionLogRules.stamped(QuestionLogEvent(t: 0, at: "", event: .shown, id: "a"), t: 42.12349,
                                         now: Date(timeIntervalSince1970: 0), in: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(e.t, 42.123)
        XCTAssertEqual(e.at, "1970-01-01T00:00:00Z")
        XCTAssertEqual(QuestionLogRules.stamped(e, t: -3, now: Date()).t, 0)
    }
}

final class QuestionLogStoreTests: XCTestCase {
    private func tempTake() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qlog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("Take.mp4")
    }

    private func ev(_ kind: QuestionLogEvent.Kind, _ id: String, t: Double, end: QuestionLogEvent.End? = nil) -> QuestionLogEvent {
        QuestionLogEvent(t: t, at: "2026-12-16T10:30:12+05:30", event: kind, id: id, end: end)
    }

    // Q2.1: the files sit beside the take
    func testTheFilesAreTheTakesSidecars() throws {
        let t = try tempTake()
        XCTAssertEqual(QuestionLogStore.jsonURL(for: t).lastPathComponent, "Take.questions.json")
        XCTAssertEqual(QuestionLogStore.linesURL(for: t).lastPathComponent, "Take.questions.jsonl")
        XCTAssertTrue(TakeFiles.writtenWhileRecording.contains(.questionsJSON))
        XCTAssertTrue(TakeFiles.writtenWhileRecording.contains(.questionsLines))
        XCTAssertTrue(TakeFiles.recordingLeftovers(of: t).contains(QuestionLogStore.linesURL(for: t)))
        XCTAssertTrue(TakeFiles.owned(by: t).contains(QuestionLogStore.jsonURL(for: t)))
    }

    func testALineIsOneJSONObjectWithOnlyWhatTheEventNeeds() {
        let line = String(data: QuestionLogStore.jsonLine(ev(.offScreen, "q1", t: 42.5, end: .answered))!, encoding: .utf8)!
        XCTAssertEqual(line, #"{"at":"2026-12-16T10:30:12+05:30","end":"answered","event":"offScreen","id":"q1","t":42.5}"#)
        XCTAssertFalse(line.contains("\n"))
    }

    // Crash safe: every append is on disk at once, in order
    func testAppendedLinesReadBackAndTheFinalFileReplacesThem() throws {
        let t = try tempTake()
        XCTAssertTrue(QuestionLogStore.append(ev(.asked, "a", t: 0), for: t))
        XCTAssertTrue(QuestionLogStore.append(ev(.shown, "a", t: 3), for: t))
        XCTAssertEqual(QuestionLogStore.load(for: t).map(\.event), [.asked, .shown], "a take that never finished reads from the lines")
        QuestionLogStore.finish([], for: t)   // what the crash recovery does
        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: QuestionLogStore.jsonURL(for: t).path))
        XCTAssertFalse(fm.fileExists(atPath: QuestionLogStore.linesURL(for: t).path))
        XCTAssertEqual(QuestionLogStore.load(for: t).count, 2)
        let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: QuestionLogStore.jsonURL(for: t))) as? [String: Any]
        XCTAssertEqual(doc?["version"] as? Int, 1)
        XCTAssertEqual((doc?["events"] as? [Any])?.count, 2)
    }

    func testATornLastLineIsSkipped() throws {
        let t = try tempTake()
        QuestionLogStore.append(ev(.asked, "a", t: 0), for: t)
        let handle = try FileHandle(forWritingTo: QuestionLogStore.linesURL(for: t))
        try handle.seekToEnd(); try handle.write(contentsOf: Data(#"{"at":"x","event":"sho"#.utf8)); try handle.close()
        XCTAssertEqual(QuestionLogStore.load(for: t).count, 1)
    }

    func testNothingIsWrittenWithoutEvents() throws {
        let t = try tempTake()
        QuestionLogStore.finish([], for: t)
        XCTAssertFalse(FileManager.default.fileExists(atPath: QuestionLogStore.jsonURL(for: t).path))
        XCTAssertTrue(QuestionLogStore.load(for: t).isEmpty, "a take without the file has no questions (Q2.8)")
    }

    func testLoadIsInTimeOrderWithTiesKeepingTheirOrder() throws {
        let t = try tempTake()
        QuestionLogStore.finish([ev(.shown, "b", t: 5), ev(.asked, "a", t: 1), ev(.offScreen, "a", t: 5), ev(.answered, "a", t: 5)], for: t)
        XCTAssertEqual(QuestionLogStore.load(for: t).map { "\($0.event.rawValue) \($0.id)" },
                       ["asked a", "shown b", "offScreen a", "answered a"])
    }

    // Two takes in one session: each take is complete on its own
    func testTwoTakesKeepSeparateLogs() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qlog2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let one = dir.appendingPathComponent("One.mp4"), two = dir.appendingPathComponent("Two.mp4")
        QuestionLogStore.finish(QuestionLogRules.seed([]) + [ev(.asked, "a", t: 1)], for: one)
        var seed = QuestionLogRules.seed([AudienceQuestion(id: "a", text: "Q", name: "", votes: 0, status: .shown, created: "1")])
        seed = seed.map { QuestionLogRules.stamped($0, t: 0, now: Date()) }
        QuestionLogStore.finish(seed, for: two)
        XCTAssertEqual(QuestionLogStore.load(for: one).count, 1)
        XCTAssertEqual(QuestionLogStore.load(for: two).map(\.event), [.asked, .shown])
        let track = QuestionTrack.read(QuestionLogStore.load(for: two), takeEnd: 60)
        XCTAssertEqual(track.items[0].spans, [QuestionTrack.Span(start: 0, end: 60, endedBy: nil)])
    }

    func testTheTakeFolderReadsTheLog() throws {
        let t = try tempTake()
        QuestionLogStore.finish([ev(.asked, "a", t: 1)], for: t)
        XCTAssertEqual(TakeFolder.read(t).questions.count, 1)
    }
}

final class QuestionTrackTests: XCTestCase {
    private func e(_ kind: QuestionLogEvent.Kind, _ id: String, _ t: Double, end: QuestionLogEvent.End? = nil,
                   text: String? = nil, name: String? = nil, before: Bool? = nil, was: String? = nil) -> QuestionLogEvent {
        QuestionLogEvent(t: t, at: "", event: kind, id: id, text: text, name: name, by: nil, end: end, before: before, was: was)
    }

    func testSpansAnsweredAndAsked() {
        let track = QuestionTrack.read([
            e(.asked, "a", 5, text: "How?", name: "Maya"), e(.shown, "a", 10), e(.offScreen, "a", 40, end: .answered), e(.answered, "a", 40),
        ], takeEnd: 100)
        let a = track.items[0]
        XCTAssertEqual(a.text, "How?"); XCTAssertEqual(a.name, "Maya")
        XCTAssertEqual(a.askedAt, 5)
        XCTAssertEqual(a.spans, [QuestionTrack.Span(start: 10, end: 40, endedBy: .answered)])
        XCTAssertEqual(a.answeredAt, 40)
        XCTAssertFalse(a.deleted)
    }

    // Q2.5: an open span ends at the take's end
    func testAQuestionUpWhenTheTakeEndsRunsToTheEnd() {
        let track = QuestionTrack.read([e(.asked, "a", 0), e(.shown, "a", 90)], takeEnd: 120)
        XCTAssertEqual(track.items[0].spans, [QuestionTrack.Span(start: 90, end: 120, endedBy: nil)])
    }

    // Shown twice: two spans, nothing lost
    func testShownTwiceIsTwoSpans() {
        let track = QuestionTrack.read([e(.asked, "a", 0), e(.shown, "a", 5), e(.offScreen, "a", 15, end: .hidden),
                                        e(.shown, "a", 60), e(.offScreen, "a", 70, end: .hidden)], takeEnd: 100)
        XCTAssertEqual(track.items[0].spans.map(\.start), [5, 60])
        XCTAssertEqual(track.items[0].firstTime, 5)
    }

    func testShowABThenTwoBarsNeverOverlap() {
        let track = QuestionTrack.read([e(.asked, "a", 0), e(.asked, "b", 0), e(.shown, "a", 5), e(.offScreen, "a", 20, end: .replaced),
                                        e(.shown, "b", 20)], takeEnd: 50)
        XCTAssertEqual(track.items[0].spans, [QuestionTrack.Span(start: 5, end: 20, endedBy: .replaced)])
        XCTAssertEqual(track.items[1].spans, [QuestionTrack.Span(start: 20, end: 50, endedBy: nil)])
    }

    // A second `shown` with no offScreen (a log with a missing line) still never overlaps
    func testShownWhileAnotherIsUpClosesTheOther() {
        let track = QuestionTrack.read([e(.shown, "a", 5), e(.shown, "b", 12)], takeEnd: 30)
        XCTAssertEqual(track.items[0].spans, [QuestionTrack.Span(start: 5, end: 12, endedBy: .replaced)])
        XCTAssertEqual(track.items[1].spans, [QuestionTrack.Span(start: 12, end: 30, endedBy: nil)])
    }

    // The last answered not followed by reopened
    func testReopenedClearsAnsweredAndAnsweredAgainSets() {
        var ev = [e(.asked, "a", 0), e(.answered, "a", 10), e(.reopened, "a", 20)]
        XCTAssertNil(QuestionTrack.read(ev, takeEnd: 30).items[0].answeredAt)
        ev += [e(.answered, "a", 25)]
        XCTAssertEqual(QuestionTrack.read(ev, takeEnd: 30).items[0].answeredAt, 25)
    }

    func testAnsweredWithoutBeingShownHasNoSpan() {
        let a = QuestionTrack.read([e(.asked, "a", 0), e(.answered, "a", 33)], takeEnd: 50).items[0]
        XCTAssertTrue(a.spans.isEmpty); XCTAssertEqual(a.answeredAt, 33); XCTAssertEqual(a.firstTime, 33)
    }

    func testDeletedQuestionsAreLeftOutAndRestoredOnesComeBack() {
        var ev = [e(.asked, "a", 0), e(.shown, "a", 5), e(.offScreen, "a", 8, end: .deleted), e(.deleted, "a", 8), e(.asked, "b", 0)]
        let track = QuestionTrack.read(ev, takeEnd: 20)
        XCTAssertEqual(track.visible.map(\.id), ["b"])
        XCTAssertTrue(track.items[0].deleted)
        ev.append(e(.restored, "a", 12))
        XCTAssertEqual(QuestionTrack.read(ev, takeEnd: 20).visible.map(\.id), ["a", "b"])
    }

    // Deleting while up closes the stretch even if the offScreen line is lost in a crash
    func testDeletedWhileUpClosesTheSpan() {
        let a = QuestionTrack.read([e(.shown, "a", 5), e(.deleted, "a", 9)], takeEnd: 30).items[0]
        XCTAssertEqual(a.spans, [QuestionTrack.Span(start: 5, end: 9, endedBy: .deleted)])
    }

    func testBeforeTheTake() {
        let a = QuestionTrack.read([e(.asked, "a", 0, text: "Early", before: true), e(.shown, "a", 0, before: true)], takeEnd: 9).items[0]
        XCTAssertTrue(a.askedBefore)
        XCTAssertEqual(a.spans.first?.start, 0)
    }

    func testRepliedKeepsOnlyWhen() {
        XCTAssertEqual(QuestionTrack.read([e(.asked, "a", 0), e(.replied, "a", 14)], takeEnd: 20).items[0].repliedAt, [14])
    }

    func testEditedKeepsTheFirstWordsAndUsesTheLatest() {
        let item = QuestionTrack.read([e(.asked, "a", 0, text: "Teh plan?"), e(.edited, "a", 30, text: "The plan?", was: "Teh plan?"),
                                       e(.edited, "a", 50, text: "The plan, please?", was: "The plan?")], takeEnd: 60).items[0]
        XCTAssertEqual(item.text, "The plan, please?")
        XCTAssertEqual(item.originalText, "Teh plan?")
        XCTAssertEqual(item.editedAt, [30, 50])
        XCTAssertTrue(item.wasEdited)
        XCTAssertFalse(QuestionTrack.read([e(.asked, "a", 0, text: "Hi")], takeEnd: 9).items[0].wasEdited)
    }

    // Q2.6: from the times only
    func testOnScreenAt() {
        let track = QuestionTrack.read([e(.asked, "a", 0, text: "A?"), e(.shown, "a", 10), e(.offScreen, "a", 20, end: .hidden),
                                        e(.asked, "b", 0, text: "B?"), e(.shown, "b", 30)], takeEnd: 60)
        XCTAssertNil(track.onScreen(at: 9.9))
        XCTAssertEqual(track.onScreen(at: 10)?.id, "a")
        XCTAssertEqual(track.onScreen(at: 19.9)?.id, "a")
        XCTAssertNil(track.onScreen(at: 20))
        XCTAssertEqual(track.onScreen(at: 59)?.id, "b")
    }

    func testADeletedQuestionIsNeverOnScreen() {
        let track = QuestionTrack.read([e(.shown, "a", 10), e(.deleted, "a", 30)], takeEnd: 60)
        XCTAssertNil(track.onScreen(at: 20))
    }

    func testEmptyLogIsEmpty() {
        XCTAssertTrue(QuestionTrack.read([], takeEnd: 10).isEmpty)
    }

    func testWords() {
        var item = QuestionTrack.Item(id: "a")
        item.text = "How do I start?"; item.name = "Maya"; item.answeredAt = 768
        XCTAssertEqual(QuestionWords.answeredLabel(item), "Answered 12:48")
        XCTAssertEqual(QuestionWords.line(item), "How do I start? \u{00B7} Maya \u{00B7} Answered 12:48")
        item.name = ""; item.by = "Host"; item.answeredAt = nil
        XCTAssertEqual(QuestionWords.line(item), "How do I start? \u{00B7} Host")
        XCTAssertEqual(QuestionWords.clock(3723), "1:02:03")
        XCTAssertEqual(QuestionWords.short("one two three four five six", limit: 12), "one two\u{2026}")
        XCTAssertEqual(QuestionWords.short("short"), "short")
    }
}

final class QuestionLogRecoveryTests: XCTestCase {
    // Crash mid-take: the lines are made final by the recovery pass
    func testACrashedTakesQuestionLinesAreFinalised() {
        var f = RecoveryFacts(); f.questionsLines = true
        XCTAssertTrue(CrashRecoveryRules.needsRecovery(f))
        XCTAssertEqual(TakeRecoveryPlan.steps(f), [.finishQuestions])
        f.questionsFinal = true
        XCTAssertFalse(CrashRecoveryRules.needsRecovery(f))
    }

    func testRecoveryTurnsTheLinesIntoTheFinalFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qrec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let take = dir.appendingPathComponent("Take.mp4")
        QuestionLogStore.append(QuestionLogEvent(t: 1, at: "x", event: .asked, id: "a", text: "Q"), for: take)
        QuestionLogStore.append(QuestionLogEvent(t: 2, at: "x", event: .shown, id: "a"), for: take)
        QuestionLogStore.finish([], for: take)
        let track = QuestionTrack.read(QuestionLogStore.load(for: take), takeEnd: 30)
        XCTAssertEqual(track.items[0].spans, [QuestionTrack.Span(start: 2, end: 30, endedBy: nil)], "up when the app stopped: runs to the end")
    }
}
