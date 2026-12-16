//
//  FinishedVideoRulesTests.swift
//  GreenroomTests
//
//  `FinishedVideoRules`: when a stretch of a take needs its chat and reactions drawn back in, and which take time a finished frame
//  comes from (a replay tail, a cut, a speed change, a joined take).
//

import XCTest

final class FinishedVideoRulesTests: XCTestCase {
    private func snap(chat: Bool = true, reactions: Bool = true) -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot(shot: "My stage", cameraShape: "rounded", chatOn: chat, reactionsOn: reactions,
                              chatRegion: nil, reactionsRegion: nil)
    }
    private func shown(_ t: Double, _ id: String = "m") -> ProgramLayoutEntry {
        ProgramLayoutEntry(t: t, chatShown: id, sender: "Priya", text: "hello")
    }
    private func timeline(_ entries: [ProgramLayoutEntry], burnedIn: Bool = false) -> ProgramLayoutTimeline {
        ProgramLayoutTimeline(overlaysBurnedIn: burnedIn, entries: [ProgramLayoutEntry(t: 0, layout: snap())] + entries)
    }

    // Review: an old take's chatHidden still ends that message's window, so a hidden message stays hidden.
    func testAnOldTakesHiddenChatStaysHidden() throws {
        let json = #"{"t":8,"chatHidden":"m"}"#
        let hide = try JSONDecoder().decode(ProgramLayoutEntry.self, from: Data(json.utf8))
        XCTAssertEqual(hide.chatHidden, "m")
        let tl = timeline([shown(5), hide])
        func texts(_ t: Double) -> [String] {
            OverlayPlaybackRules.frame(at: t, timeline: tl, edits: TimelineEdits())?.frame.messages.map(\.id) ?? []
        }
        XCTAssertEqual(texts(6), ["m"])
        XCTAssertEqual(texts(8), [])
        XCTAssertEqual(texts(20), [])
    }

    // Spec: studio-recording R63.6
    func testATakeFromBeforeR636PassesThroughUnchanged() {
        XCTAssertEqual(FinishedVideoRules.plan(timeline: nil, edits: TimelineEdits(), range: nil), .asRecorded)
        XCTAssertEqual(FinishedVideoRules.plan(timeline: timeline([shown(5)], burnedIn: true), edits: TimelineEdits(), range: nil),
                       .asRecorded)
    }

    // Spec: studio-recording R63.6
    func testATakeWithNoChatOrReactionsPassesThrough() {
        XCTAssertEqual(FinishedVideoRules.plan(timeline: timeline([]), edits: TimelineEdits(), range: nil), .asRecorded)
    }

    // Spec: studio-recording R63.6
    func testAWholeTakeWithChatDrawsThem() {
        XCTAssertEqual(FinishedVideoRules.plan(timeline: timeline([shown(5)]), edits: TimelineEdits(), range: nil), .drawOverlays)
    }

    // Spec: studio-recording R63.6
    func testAStretchBeforeTheFirstMessageIsCopiedAsRecorded() {
        let t = timeline([shown(60)])
        XCTAssertEqual(FinishedVideoRules.plan(timeline: t, edits: TimelineEdits(), range: 0...30), .asRecorded)
        XCTAssertEqual(FinishedVideoRules.plan(timeline: t, edits: TimelineEdits(), range: 50...70), .drawOverlays)
        // It slides in over a third of a second: a stretch that ends the instant it arrives has nothing visible in it.
        XCTAssertEqual(FinishedVideoRules.plan(timeline: t, edits: TimelineEdits(), range: 55...60), .asRecorded)
        XCTAssertEqual(FinishedVideoRules.plan(timeline: t, edits: TimelineEdits(), range: 55...61), .drawOverlays)
    }

    // Spec: studio-recording R63.6
    func testAMessageStillOnAtTheStartOfAStretchCounts() {
        let t = timeline([shown(10)])
        XCTAssertEqual(FinishedVideoRules.plan(timeline: t, edits: TimelineEdits(), range: 11...12), .drawOverlays)
    }

    // Spec: studio-recording R63.6
    func testAStretchAfterTheMessageHasFadedIsCopiedAsRecorded() {
        let t = timeline([shown(10)])
        XCTAssertEqual(FinishedVideoRules.plan(timeline: t, edits: TimelineEdits(), range: 600...700), .asRecorded)
    }

    // Spec: studio-recording R63.4 R63.6
    func testWhatWasRemovedDoesNotCountAsSomethingToDraw() {
        var edits = TimelineEdits()
        edits.hide(entryID: "chat-m")
        XCTAssertEqual(FinishedVideoRules.plan(timeline: timeline([shown(5)]), edits: edits, range: nil), .asRecorded)
        XCTAssertEqual(FinishedVideoRules.plan(timeline: timeline([shown(5), shown(6, "n")]), edits: edits, range: nil), .drawOverlays)
    }

    // Spec: studio-recording R63.6
    func testAReplayFileStartsWhereItsTakeWasWhenItEndedMinusItsLength() {
        XCTAssertEqual(FinishedVideoRules.fileStart(endsAt: 300, fileDuration: 120), 180)
        XCTAssertEqual(FinishedVideoRules.fileStart(endsAt: 50, fileDuration: 120), 0, "never before the take began")
        XCTAssertEqual(FinishedVideoRules.takeTime(compositionTime: 4, rangeStart: 10, fileStart: 180), 194)
    }

    private func piece(_ segment: Int, _ start: Double, _ end: Double, _ srcStart: Double) -> EditSequence.Piece {
        .init(segmentIndex: segment, timelineStart: start, timelineEnd: end, srcStart: srcStart, srcEnd: srcStart + (end - start))
    }

    // Spec: studio-recording R63.6
    func testACutMovesEachFrameBackToItsTakeTime() {
        // Take 0 keeps 0...10 and 30...40: the kept pieces play end to end, so final time 12 is take time 32.
        let maps = FinishedVideoRules.segmentTimeMaps(pieces: [piece(0, 0, 10, 0), piece(0, 10, 20, 30)], speed: [])
        XCTAssertEqual(maps[0]?.recordingTime(atFinal: 4), 4)
        XCTAssertEqual(try XCTUnwrap(maps[0]?.recordingTime(atFinal: 12)), 32, accuracy: 1e-9)
    }

    // Spec: studio-recording R63.6
    func testAJoinedTakeDrawsItsOwnChatAtItsOwnTimesAndNotTheFirstTakes() {
        // Take 0 contributes 0...10, then a joined take 1 contributes its 5...15 after it.
        let maps = FinishedVideoRules.segmentTimeMaps(pieces: [piece(0, 0, 10, 0), piece(1, 10, 20, 5)], speed: [])
        XCTAssertNil(maps[0]?.recordingTime(atFinal: 14), "the first take has no picture there")
        XCTAssertEqual(try XCTUnwrap(maps[1]?.recordingTime(atFinal: 14)), 9, accuracy: 1e-9)
        XCTAssertNil(maps[1]?.recordingTime(atFinal: 3))
    }

    // Spec: studio-recording R63.6
    func testASpeedChangeIsUndoneToFindTheTakeTime() {
        // 0...10 played twice as fast takes 5 s: final time 5 is the end of the take's 10th second.
        let maps = FinishedVideoRules.segmentTimeMaps(pieces: [piece(0, 0, 20, 0)], speed: [EditSpeedRange(start: 0, end: 10, factor: 2)])
        XCTAssertEqual(try XCTUnwrap(maps[0]?.recordingTime(atFinal: 2)), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(maps[0]?.recordingTime(atFinal: 7)), 12, accuracy: 1e-9)
    }
}
