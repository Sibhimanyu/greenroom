import XCTest

/// Spec: studio-recording R63. The Timeline's merge, filter chips, current row, the reactions log and the removal marks.
final class SessionTimelineRulesTests: XCTestCase {
    typealias R = SessionTimelineRules

    private func chat(_ id: String, ms: Int, text: String = "hi", priv: Bool = false) -> ChatLogEntry {
        ChatLogEntry(id: id, sender: "Priya", fromMe: false, isPrivate: priv, recipient: nil, text: text,
                     files: [], time: Date(timeIntervalSince1970: 0), positionMs: ms)
    }
    private func reaction(_ id: String, ms: Int) -> ReactionLogEntry {
        ReactionLogEntry(id: id, sender: "Sam", glyph: "\u{1F44D}", time: Date(timeIntervalSince1970: 0), positionMs: ms)
    }
    private func event(_ t: Double, _ type: String, _ fields: [String: LayerValue]) -> LayerEvent {
        LayerEvent(t: t, type: type, fields: fields)
    }

    // MARK: R63.1 the list

    // Spec: studio-recording R63.1
    func testEverythingIsOneListInTimeOrder() {
        let list = R.merge(
            clips: [TimelineClipInput(id: "c-1", at: 30, label: "Clip \u{00B7} 2 min")],
            notes: [TimelineNoteInput(id: "n-1", atMs: 10_000, text: "good start")],
            chat: [chat("a", ms: 20_000)], reactions: [reaction("r", ms: 25_000)],
            layerEvents: [event(5, "pausedHere", ["paused": .bool(true)])])
        XCTAssertEqual(list.map(\.kind), [.pause, .note, .chat, .reaction, .clip])
        XCTAssertEqual(list.map(\.time), [5, 10, 20, 25, 30])
    }

    // Spec: studio-recording R63.1
    func testEqualTimesKeepClipsBeforeNotesBeforeChat() {
        let list = R.merge(clips: [TimelineClipInput(id: "c", at: 4, label: "Clip")],
                           notes: [TimelineNoteInput(id: "n", atMs: 4_000, text: "x")],
                           chat: [chat("a", ms: 4_000)])
        XCTAssertEqual(list.map(\.kind), [.clip, .note, .chat])
    }

    // Spec: studio-recording R63.1
    func testChatRowsSaySenderAndPrivacyAndFiles() {
        var c = chat("a", ms: 1000, text: "see this", priv: true)
        c.files = ["a.pdf"]
        let row = R.merge(chat: [c]).first
        XCTAssertEqual(row?.title, "Priya (to you, privately)")
        XCTAssertEqual(row?.detail, "see this \u{1F4CE} a.pdf")
        XCTAssertEqual(row?.id, "chat-a")
    }

    // Spec: studio-recording R63.1
    /// A `shot` event is also written when the speaker changes: one row per scene picked, not one per speaker.
    func testASpeakerChangeIsNotANewScene() {
        func shot(_ t: Double, _ id: String, _ speaker: Double?) -> LayerEvent {
            var fields: [String: LayerValue] = ["shot": .string(id), "label": .string(id)]
            if let speaker { fields["speaker"] = .number(speaker) }
            return LayerEvent(t: t, type: "shot", fields: fields)
        }
        let rows = R.moments(from: [
            shot(0, "Everyone", nil), shot(5, "Everyone", 1), shot(28, "Discussion", nil), shot(42, "Discussion", 1),
            shot(55, "Discussion", 2), shot(116, "Active speaker", 1), shot(119, "Active speaker", 2), shot(130, "Discussion", 2)])
        XCTAssertEqual(rows.map(\.time), [28, 116, 130])
    }

    func testLayerMomentsBecomeSceneShareAndPauseRows() {
        let list = R.moments(from: [
            event(0, "share", ["kind": .string("display"), "text": .string("Whole screen")]),
            event(0, "layoutSwitched", ["name": .string("Start")]),
            event(12, "share", ["kind": .string("window"), "label": .string("Keynote")]),
            event(20, "layoutSwitched", ["name": .string("Side by side")]),
            event(30, "share", ["kind": .string("nothing")]),
            event(40, "pausedHere", ["paused": .bool(true)]),
            event(55, "pausedHere", ["paused": .bool(false)]),
            event(60, "cameraState", ["name": .string("On")]),
        ])
        XCTAssertEqual(list.map(\.kind), [.share, .scene, .share, .pause, .pause])
        XCTAssertEqual(list.map(\.title), ["Sharing Keynote", "Layout", "Stopped sharing", "Paused", "Resumed"])
        XCTAssertEqual(list[1].detail, "Side by side")
    }

    // Spec: studio-recording R63.1
    func testARepeatedShareIsNotListedTwice() {
        let list = R.moments(from: [
            event(5, "share", ["kind": .string("window"), "label": .string("Keynote")]),
            event(6, "share", ["kind": .string("window"), "label": .string("Keynote")]),
        ])
        XCTAssertEqual(list.count, 1)
    }

    // Spec: studio-recording R63.1
    func testTheRowAtThePlayheadIsTheLastOneNotAfterIt() {
        let list = R.merge(chat: [chat("a", ms: 10_000), chat("b", ms: 20_000)])
        XCTAssertNil(R.currentIndex(list, at: 5))
        XCTAssertEqual(R.currentIndex(list, at: 10), 0)
        XCTAssertEqual(R.currentIndex(list, at: 19.97), 1)   // the same 50 ms grace as the chat panel
        XCTAssertEqual(R.currentIndex(list, at: 99), 1)
        XCTAssertNil(R.currentIndex([], at: 1))
    }

    // MARK: R63.2 filter

    // Spec: studio-recording R63.2
    func testChipsShowOnlyWhatHasEntries() {
        let list = R.merge(notes: [TimelineNoteInput(id: "n", atMs: 1, text: "x")], chat: [chat("a", ms: 2)],
                           layerEvents: [event(3, "pausedHere", ["paused": .bool(true)])])
        XCTAssertEqual(R.chips(for: list), [.notes, .chat, .moments])
    }

    // Spec: studio-recording R63.2
    func testNoChipsForAnEmptyTakeOrOneSortOfThing() {
        XCTAssertEqual(R.chips(for: []), [])
        XCTAssertEqual(R.chips(for: R.merge(chat: [chat("a", ms: 2), chat("b", ms: 3)])), [])
    }

    // Spec: studio-recording R63.2
    func testFilteringKeepsOrderAndAGoneChipFallsBackToAll() {
        let list = R.merge(notes: [TimelineNoteInput(id: "n", atMs: 1000, text: "x")],
                           chat: [chat("a", ms: 2000)], reactions: [reaction("r", ms: 3000)])
        XCTAssertEqual(R.filtered(list, by: .chat).map(\.kind), [.chat])
        XCTAssertEqual(R.filtered(list, by: .all).count, 3)
        XCTAssertEqual(R.resolved(.moments, in: R.chips(for: list)), .all)
        XCTAssertEqual(R.resolved(.chat, in: R.chips(for: list)), .chat)
    }

    // Spec: studio-recording R63.2
    func testTappingTheChosenChipAgainShowsEverything() {
        XCTAssertEqual(R.tapped(.chat, current: .all), .chat)
        XCTAssertEqual(R.tapped(.notes, current: .chat), .notes)
        XCTAssertEqual(R.tapped(.chat, current: .chat), .all)
    }

    // Spec: studio-recording R63.2
    func testExportAllClipsOnlyWhereClipsAreListed() {
        let withClips = R.merge(clips: [TimelineClipInput(id: "c", at: 1, label: "Clip")],
                                notes: [TimelineNoteInput(id: "n", atMs: 1000, text: "x")], chat: [chat("a", ms: 2000)])
        XCTAssertTrue(R.showsExportAll(filter: .all, entries: withClips))
        XCTAssertTrue(R.showsExportAll(filter: .clips, entries: withClips))
        for f in [R.Filter.chat, .notes, .reactions, .moments] { XCTAssertFalse(R.showsExportAll(filter: f, entries: withClips)) }
        let none = R.merge(notes: [TimelineNoteInput(id: "n", atMs: 1000, text: "x")], chat: [chat("a", ms: 2000)])
        XCTAssertFalse(R.showsExportAll(filter: .all, entries: none))
    }

    // MARK: R63.3 reactions log

    private func tempTake() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("tl-\(UUID().uuidString)/Take.mp4")
    }

    // Spec: studio-recording R63.3
    func testReactionsAreKeptCrashSafeThenFinal() throws {
        let take = tempTake()
        try FileManager.default.createDirectory(at: take.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: take.deletingLastPathComponent()) }
        XCTAssertTrue(ReactionLogStore.append(reaction("b", ms: 9000), for: take))
        XCTAssertTrue(ReactionLogStore.append(reaction("a", ms: 2000), for: take))
        // A take that never finished still lists them, in order.
        XCTAssertEqual(ReactionLogStore.load(for: take).map(\.id), ["a", "b"])
        ReactionLogStore.finish([], for: take)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ReactionLogStore.linesURL(for: take).path))
        XCTAssertEqual(ReactionLogStore.load(for: take).map(\.id), ["a", "b"])
        XCTAssertEqual(ReactionLogStore.jsonURL(for: take).lastPathComponent, "Take.reactions.json")
    }

    // Spec: studio-recording R63.3
    func testATakeWithoutReactionsWritesNothing() {
        let take = tempTake()
        ReactionLogStore.finish([], for: take)
        XCTAssertTrue(ReactionLogStore.load(for: take).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ReactionLogStore.jsonURL(for: take).path))
    }

    // Spec: studio-recording R63.3
    func testABadLineIsSkipped() {
        let good = ReactionLogStore.jsonLine(reaction("a", ms: 1))!
        let data = good + Data("\nnot json\n".utf8)
        XCTAssertEqual(ReactionLogStore.parseLines(data).map(\.id), ["a"])
    }

    // MARK: R63.4 removal

    // Spec: studio-recording R63.4
    func testHidingAndRestoringChatAndReactionRows() {
        var edits = TimelineEdits()
        XCTAssertTrue(edits.hide(entryID: "chat-a"))
        XCTAssertTrue(edits.hide(entryID: "reaction-r"))
        XCTAssertFalse(edits.hide(entryID: "n-123"))
        XCTAssertEqual(edits.hiddenChatIDs, ["a"])
        XCTAssertEqual(edits.hiddenReactionIDs, ["r"])
        let list = R.merge(chat: [chat("a", ms: 1000), chat("b", ms: 2000)], reactions: [reaction("r", ms: 3000)], edits: edits)
        XCTAssertEqual(list.map(\.isRemoved), [true, false, true])
        edits.restore(entryID: "chat-a")
        XCTAssertFalse(edits.hidesChat("a"))
    }

    // Spec: studio-recording R63.4
    func testOnlyChatAndReactionsCanBeRemovedFromTheVideo() {
        XCTAssertEqual(TimelineKind.allCases.filter(\.canRemoveFromVideo), [.chat, .reaction])
    }

    // Spec: studio-recording R63.4
    func testTheMarksRoundTripAndAnEmptySetLeavesNoFile() throws {
        let take = tempTake()
        try FileManager.default.createDirectory(at: take.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: take.deletingLastPathComponent()) }
        var edits = TimelineEdits()
        edits.hide(entryID: "chat-b"); edits.hide(entryID: "chat-a"); edits.hide(entryID: "reaction-r")
        TimelineEditsStore.save(edits, for: take)
        XCTAssertEqual(TimelineEditsStore.url(for: take).lastPathComponent, "Take.timeline-edits.json")
        XCTAssertEqual(TimelineEditsStore.load(for: take), edits)
        // Written the same way every time (sorted).
        XCTAssertEqual(TimelineEditsStore.encode(edits), TimelineEditsStore.encode(TimelineEditsStore.load(for: take)))
        TimelineEditsStore.save(TimelineEdits(), for: take)
        XCTAssertFalse(FileManager.default.fileExists(atPath: TimelineEditsStore.url(for: take).path))
        XCTAssertEqual(TimelineEditsStore.load(for: take), TimelineEdits())
    }
}
