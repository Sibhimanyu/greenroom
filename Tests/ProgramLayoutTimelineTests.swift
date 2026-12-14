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
    func testAMessageShowsFromWhenItWasShownAndLeavesWhenHidden() {
        let t = timeline([ProgramLayoutEntry(t: 0, layout: snap(reactions: false)), shown(12, "m1"),
                          ProgramLayoutEntry(t: 14, chatHidden: "m1")])
        XCTAssertNil(OverlayPlaybackRules.frame(at: 11, timeline: t, edits: TimelineEdits()))
        let on = OverlayPlaybackRules.frame(at: 13, timeline: t, edits: TimelineEdits())
        XCTAssertEqual(on?.frame.messages.map(\.id), ["m1"])
        XCTAssertEqual(on?.frame.messages.first?.arrival, 12)
        XCTAssertEqual(on?.frame.messages.first?.text, "hello")
        XCTAssertNil(on?.frame.messages.first?.hiddenAt)
        let off = OverlayPlaybackRules.frame(at: 14.1, timeline: t, edits: TimelineEdits())
        XCTAssertEqual(off?.frame.messages.first?.hiddenAt, 14)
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
        func m(_ id: String, hidden: Bool = false) -> OverlayMessage {
            OverlayMessage(id: id, sender: "x", text: "t", arrival: 1, hiddenAt: hidden ? 2 : nil)
        }
        var shown = Set<String>(), hidden = Set<String>()
        var e = OverlayPlaybackRules.chatEvents(messages: [m("a"), m("b")], shown: &shown, hidden: &hidden)
        XCTAssertEqual(e.shown.map(\.id), ["a", "b"]); XCTAssertEqual(e.hidden, [])
        e = OverlayPlaybackRules.chatEvents(messages: [m("a", hidden: true), m("b")], shown: &shown, hidden: &hidden)
        XCTAssertEqual(e.shown.map(\.id), []); XCTAssertEqual(e.hidden, ["a"])
        e = OverlayPlaybackRules.chatEvents(messages: [m("a", hidden: true)], shown: &shown, hidden: &hidden)
        XCTAssertEqual(e.hidden, [])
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
}
