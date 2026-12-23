import XCTest

/// Spec: studio-recording R63.6, R64.1. The layout/overlay timeline's lookup, what shows at time t, and its files.
final class ProgramLayoutTimelineTests: XCTestCase {
    private func snap(chat: Bool = true, reactions: Bool = true, chatRegion: LayerRect? = nil) -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot(shot: "My stage", cameraShape: "rounded", chatOn: chat, reactionsOn: reactions,
                              chatRegion: chatRegion, reactionsRegion: nil)
    }
    private func timeline(_ entries: [ProgramLayoutEntry]) -> ProgramLayoutTimeline {
        ProgramLayoutTimeline(entries: entries)
    }
    private func tmp() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("plt-\(UUID().uuidString)/take.mp4")
    }

    // Spec: studio-recording R63.6
    func testLayoutAtTIsTheLastChangeBeforeIt() {
        let a = snap(chat: true), b = snap(chat: false)
        let t = timeline([ProgramLayoutEntry(t: 0, layout: a), ProgramLayoutEntry(t: 10, layout: b)])
        XCTAssertEqual(t.layout(at: 5), a)
        XCTAssertEqual(t.layout(at: 10), b)
        XCTAssertEqual(t.layout(at: 99), b)
        XCTAssertEqual(t.layout(at: -1), a)
        XCTAssertNil(timeline([]).layout(at: 3))
    }

    // Spec: studio-recording R63.6
    func testNoteLayoutIgnoresAChangeOfNothing() {
        var t = timeline([])
        XCTAssertNotNil(t.noteLayout(snap(), at: 0))
        XCTAssertNil(t.noteLayout(snap(), at: 4))
        XCTAssertNotNil(t.noteLayout(snap(chat: false), at: 5))
        XCTAssertEqual(t.entries.count, 2)
    }

    private func shown(_ t: Double, _ id: String, _ text: String = "hello") -> ProgramLayoutEntry {
        ProgramLayoutEntry(t: t, chatShown: id, sender: "Priya", text: text)
    }
    private func react(_ t: Double, _ id: String) -> ProgramLayoutEntry {
        ProgramLayoutEntry(t: t, sender: "Sam", reaction: id, glyph: "\u{1F44D}")
    }

    // Spec: studio-recording R63.6
    func testAMessageShowsFromWhenItWentOnTheOverlay() {
        let t = timeline([ProgramLayoutEntry(t: 0, layout: snap(reactions: false)), shown(12, "m1")])
        XCTAssertNil(OverlayPlaybackRules.frame(at: 11, timeline: t, edits: TimelineEdits()))
        let on = OverlayPlaybackRules.frame(at: 13, timeline: t, edits: TimelineEdits())
        XCTAssertEqual(on?.frame.messages.map(\.id), ["m1"])
        XCTAssertEqual(on?.frame.messages.first?.arrival, 12)
        XCTAssertEqual(on?.frame.messages.first?.text, "hello")
    }

    // Spec: studio-recording R63.4 R63.6
    func testRemovedMessagesAndReactionsAreLeftOut() {
        let t = timeline([ProgramLayoutEntry(t: 0, layout: snap()), shown(5, "m1"), shown(5, "m2", "two"),
                          react(5.5, "r1"), react(5.6, "r2")])
        var edits = TimelineEdits()
        edits.hide(entryID: "chat-m1")
        edits.hide(entryID: "reaction-r1")
        let f = OverlayPlaybackRules.frame(at: 6, timeline: t, edits: edits)
        XCTAssertEqual(f?.frame.messages.map(\.id), ["m2"])
        XCTAssertEqual(f?.frame.reactions.map(\.id), ["r2"])
    }

    // Spec: studio-recording R63.6
    func testAReactionIsNotThereBeforeItsTime() {
        let t = timeline([ProgramLayoutEntry(t: 0, layout: snap(chat: false)), react(5, "r")])
        XCTAssertNil(OverlayPlaybackRules.frame(at: 4, timeline: t, edits: TimelineEdits()))
        XCTAssertNotNil(OverlayPlaybackRules.frame(at: 5.2, timeline: t, edits: TimelineEdits()))
    }

    // Spec: studio-recording R63.6
    func testStyleOffAtThatTimeDrawsNothingAndRegionsFollowTheLayout() {
        let region = LayerRect(x: 10, y: 20, width: 300, height: 400)
        let t = timeline([ProgramLayoutEntry(t: 0, layout: snap(chat: false, reactions: false)),
                          ProgramLayoutEntry(t: 8, layout: snap(chatRegion: region)), shown(9, "m")])
        XCTAssertNil(OverlayPlaybackRules.frame(at: 3, timeline: t, edits: TimelineEdits()))
        let f = OverlayPlaybackRules.frame(at: 10, timeline: t, edits: TimelineEdits())
        XCTAssertEqual(f?.regions.chat, CGRect(x: 10, y: 20, width: 300, height: 400))
        XCTAssertNil(f?.regions.reactions)
    }

    // Spec: studio-recording R63.6
    func testSeekingBackHidesWhatCameLater() {
        let t = timeline([ProgramLayoutEntry(t: 0, layout: snap(reactions: false)), shown(5, "p")])
        XCTAssertNil(OverlayPlaybackRules.frame(at: 2, timeline: t, edits: TimelineEdits()))
        XCTAssertNotNil(OverlayPlaybackRules.frame(at: 6, timeline: t, edits: TimelineEdits()))
    }

    // Spec: studio-recording R63.6
    func testChatEventsAreLoggedOnceEach() {
        func m(_ id: String) -> OverlayMessage { OverlayMessage(id: id, sender: "x", text: "t", arrival: 1) }
        var shown = Set<String>()
        var e = OverlayPlaybackRules.chatEvents(messages: [m("a"), m("b")], shown: &shown)
        XCTAssertEqual(e.map(\.id), ["a", "b"])
        e = OverlayPlaybackRules.chatEvents(messages: [m("a"), m("b"), m("c")], shown: &shown)
        XCTAssertEqual(e.map(\.id), ["c"])
    }

    // Spec: studio-recording R63.6
    func testOldTakesAreBurnedInAndNewOnesAreNot() {
        let url = tmp()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertTrue(ProgramLayoutStore.overlaysBurnedIn(for: url))
        ProgramLayoutStore.begin(for: url)
        XCTAssertFalse(ProgramLayoutStore.overlaysBurnedIn(for: url))
    }

    // Spec: studio-recording R64.1
    func testTheJsonlSurvivesACrashAndFinishWritesTheFinalFile() {
        let url = tmp()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        ProgramLayoutStore.begin(for: url)
        let e1 = ProgramLayoutEntry(t: 0, layout: snap()), e2 = shown(3, "m")
        ProgramLayoutStore.append(ProgramLayoutStore.jsonLine(e1)!, for: url)
        ProgramLayoutStore.append(ProgramLayoutStore.jsonLine(e2)!, for: url)
        // garbage tail from a torn write
        ProgramLayoutStore.append(Data("{\"t\":".utf8), for: url)
        let crashed = ProgramLayoutStore.load(for: url)
        XCTAssertEqual(crashed?.entries, [e1, e2])
        XCTAssertEqual(crashed?.version, 1)
        ProgramLayoutStore.finish(nil, for: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProgramLayoutStore.linesURL(for: url).path))
        let final = ProgramLayoutStore.load(for: url)
        XCTAssertEqual(final?.entries, [e1, e2])
        XCTAssertEqual(final?.overlaysBurnedIn, false)
    }

    // Spec: studio-recording R64.1
    func testAnEmptyTakeStillCarriesTheMarker() {
        let url = tmp()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        ProgramLayoutStore.begin(for: url)
        ProgramLayoutStore.finish(ProgramLayoutTimeline(), for: url)
        XCTAssertFalse(ProgramLayoutStore.overlaysBurnedIn(for: url))
    }

    // Spec: studio-recording R63.6
    func testRowNotesForOldTakes() {
        XCTAssertEqual(OverlayPlaybackRules.rowNote(burnedIn: true), "Already in this video")
        XCTAssertNil(OverlayPlaybackRules.rowNote(burnedIn: false))
        XCTAssertFalse(OverlayPlaybackRules.canRemove(burnedIn: true))
        XCTAssertTrue(OverlayPlaybackRules.canRemove(burnedIn: false))
    }

    // Spec: studio-recording R64.3 (the look and backdrop are additive: an earlier file has none)
    func testSnapshotLookFieldsAreAdditive() throws {
        var s = snap()
        s.look = "Blur"; s.lookImage = "forest"; s.backgroundKind = "colour"; s.backgroundColour = "ink"
        let back = try JSONDecoder().decode(ProgramLayoutSnapshot.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snap())) as! [String: Any]
        for key in ["look", "lookImage", "backgroundKind", "backgroundColour"] { old[key] = nil }
        let decoded = try JSONDecoder().decode(ProgramLayoutSnapshot.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(decoded.look)
        XCTAssertNil(decoded.backgroundKind)
    }

    // MARK: R133 a Chat box, recorded and replayed

    private func program(_ roles: [ShotRole], settings: OverlaySettings = OverlaySettings()) -> ProgramLayoutSnapshot {
        let design = ShotDesign(id: "custom-r133", name: "R", boxes: roles.enumerated().map { i, r in
            ShotBox(id: "b\(i)", role: r, rect: UnitRect(x: Double(i) * 0.5, y: 0, w: 0.5, h: 1)) })
        let sources = DirectorSources(ownerCameraOn: true, chatOn: settings.available, reactionsOn: settings.available)
        return ProgramLayoutSnapshot.make(shot: .design(design), sources: sources, settings: settings, cameraShape: .rounded)
    }
    private func said(_ t: Double, _ id: String) -> ProgramLayoutEntry {
        var e = ProgramLayoutEntry(t: t); e.chatShown = id; e.sender = "S"; e.text = "hi"; return e
    }

    // Spec: studio-recording R133
    func testASceneWithAChatBoxIsRecordedShowingChatThatStays() {
        let box = program([.myCamera, .chat])
        XCTAssertEqual(box.chatLook, "solid", "nothing under the box")
        XCTAssertFalse(box.chatOn)
        XCTAssertEqual(box.chatPanel, true)
        XCTAssertNotNil(box.chatRegion)
        let plain = program([.myCamera])
        XCTAssertNil(plain.chatLook, "no box, no chat")
        XCTAssertNil(plain.chatPanel)
        var record = OverlaySettings(savedChatOn: true)
        record = RecordModeRules.overlays(record, mode: .record)
        XCTAssertTrue(program([.myCamera, .chat], settings: record).settings.isOff)
    }

    // Spec: studio-recording R133
    func testReplayKeepsAChatBoxsMessagesAndFadesTheOthers() {
        let line = timeline([ProgramLayoutEntry(t: 0, layout: program([.myCamera, .chat])), said(5, "a"),
                             ProgramLayoutEntry(t: 100, layout: program([.myCamera]))])
        let edits = TimelineEdits()
        XCTAssertEqual(OverlayPlaybackRules.frame(at: 90, timeline: line, edits: edits)?.frame.messages.map(\.id), ["a"])
        XCTAssertEqual(OverlayPlaybackRules.Prepared(line).frame(at: 90, edits: edits)?.frame.messages.map(\.id), ["a"])
        XCTAssertNil(OverlayPlaybackRules.frame(at: 101, timeline: line, edits: edits), "the next scene has no box")
        XCTAssertNil(OverlayPlaybackRules.Prepared(line).frame(at: 101, edits: edits))
    }

    // Spec: studio-recording R133 R63.6
    func testAnOldFileWithoutChatStaysReplaysWithTheFade() throws {
        let old = #"{"shot":"R","cameraShape":"rounded","chatOn":true,"reactionsOn":false,"boxes":[]}"#
        let snapshot = try JSONDecoder().decode(ProgramLayoutSnapshot.self, from: Data(old.utf8))
        XCTAssertFalse(snapshot.settings.chatPanel)
        let line = timeline([ProgramLayoutEntry(t: 0, layout: snapshot), said(5, "a")])
        XCTAssertNotNil(OverlayPlaybackRules.frame(at: 6, timeline: line, edits: TimelineEdits()))
        XCTAssertNil(OverlayPlaybackRules.frame(at: 60, timeline: line, edits: TimelineEdits()))
        XCTAssertNil(OverlayPlaybackRules.Prepared(line).frame(at: 60, edits: TimelineEdits()))
        let encoded = try XCTUnwrap(String(data: JSONEncoder().encode(snapshot), encoding: .utf8))
        XCTAssertFalse(encoded.contains("chatStays"))
        XCTAssertFalse(encoded.contains("chatPanel"))
        // A take made on 2026-12-22, before the panel: its Chat box gets the panel, and no live comments.
        var early = snapshot; early.chatStays = true
        XCTAssertTrue(early.settings.chatPanel)
        XCTAssertFalse(early.settings.comments)
    }

    // Spec: studio-recording R133
    func testATakeStartingLogsTheMessagesStillUpWithTheirAge() {
        func m(_ id: String, at t: Double) -> OverlayMessage { OverlayMessage(id: id, sender: "x", text: "t", arrival: t) }
        let all = (0..<8).map { m("m\($0)", at: Double($0)) }
        var shown: Set<String> = ["from an earlier take"]
        let events = OverlayPlaybackRules.takeStartChatEvents(messages: all, now: 100, shown: &shown)
        XCTAssertEqual(events.map(\.message.id), all.map(\.id), "all that is held: a Chat box shows as many as fit")
        XCTAssertEqual(events.map(\.age), all.map { 100 - $0.arrival })
        XCTAssertEqual(OverlayPlaybackRules.chatEvents(messages: all + [m("new", at: 101)], shown: &shown).map(\.id), ["new"],
                       "none of the older ones is logged again as new")
    }

    // Spec: studio-recording R133
    func testAMessageFromBeforeTheTakeIsInTheBoxAndNotInAFadingScene() {
        let boxed = timeline([ProgramLayoutEntry(t: 0, layout: program([.myCamera, .chat])), said(-600, "a")])
        XCTAssertEqual(OverlayPlaybackRules.frame(at: 0, timeline: boxed, edits: TimelineEdits())?.frame.messages.map(\.id), ["a"])
        XCTAssertEqual(OverlayPlaybackRules.Prepared(boxed).frame(at: 0, edits: TimelineEdits())?.frame.messages.map(\.id), ["a"])
        XCTAssertTrue(FinishedVideoRules.overlaysShow(timeline: boxed, edits: TimelineEdits(), range: nil))
        let fading = timeline([ProgramLayoutEntry(t: 0, layout: program([.myCamera], settings: OverlaySettings(savedChatOn: true))),
                               said(-600, "a")])
        XCTAssertNil(OverlayPlaybackRules.frame(at: 0, timeline: fading, edits: TimelineEdits()))
        XCTAssertFalse(FinishedVideoRules.overlaysShow(timeline: fading, edits: TimelineEdits(), range: nil))
    }

    // Spec: studio-recording R133
    func testATakeWithNoChatBoxAndTheSwitchOffReplaysWithoutChat() {
        var reaction = ProgramLayoutEntry(t: 2); reaction.reaction = "r"; reaction.glyph = "x"
        let line = timeline([ProgramLayoutEntry(t: 0, layout: program([.myCamera])), said(1, "a"), reaction])
        XCTAssertNil(OverlayPlaybackRules.frame(at: 2.5, timeline: line, edits: TimelineEdits()))
        XCTAssertFalse(FinishedVideoRules.overlaysShow(timeline: line, edits: TimelineEdits(), range: nil))
    }
}
