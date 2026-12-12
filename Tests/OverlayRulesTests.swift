import XCTest

// Spec: studio-recording R21, the chat and reactions overlays (settings, admission, window list, live
// comment life, reaction float, sizes).
final class OverlayRulesTests: XCTestCase {
    private typealias R = OverlayRules

    private func msg(_ id: String, at t: TimeInterval) -> OverlayMessage {
        OverlayMessage(id: id, sender: "Ana", text: "hello \(id)", arrival: t)
    }

    // Spec: studio-recording R21.2
    func testPrivateMessagesNeverAppear() {
        XCTAssertNil(R.admit(content: "psst", isPrivate: true))
        XCTAssertEqual(R.admit(content: "to all", isPrivate: false), "to all")
    }

    // Spec: studio-recording R21.2
    func testEmptyAndLineBreaksAndTheCut() {
        XCTAssertNil(R.admit(content: "  \n ", isPrivate: false))
        XCTAssertEqual(R.admit(content: "a\nb   c", isPrivate: false), "a b c")
        let exact = String(repeating: "x", count: 140)
        XCTAssertEqual(R.admit(content: exact, isPrivate: false), exact)
        let cut = R.admit(content: exact + "y", isPrivate: false)!
        XCTAssertEqual(cut.count, 140)
        XCTAssertTrue(cut.hasSuffix("\u{2026}"))
        XCTAssertTrue(cut.hasPrefix(String(repeating: "x", count: 139)))
    }

    // Spec: studio-recording R21.1, R21.3
    func testReactionsDefaultFollowsTheChatAndAChoiceWins() {
        var s = OverlaySettings()
        XCTAssertTrue(s.isOff, "a host who never opens the panel gets today's recording")
        s.chatStyle = .window
        XCTAssertTrue(s.reactionsOn)
        s.reactionsChosen = false
        XCTAssertFalse(s.reactionsOn)
        s.chatStyle = .off
        s.reactionsChosen = true
        XCTAssertTrue(s.reactionsOn)
        XCTAssertFalse(s.isOff)
    }

    // Spec: studio-recording R21.6
    func testTimelineFieldsNameTheStyle() {
        let s = OverlaySettings(chatStyle: .liveComments, chatCorner: .topRight, reactionsChosen: nil)
        XCTAssertEqual(s.timelineFields, ["chat": "liveComments", "corner": "topRight", "reactions": "on"])
    }

    // Spec: studio-recording R21.1
    func testWindowKeepsTheLatestSixNewestLast() {
        let all = (0..<9).map { msg("m\($0)", at: Double($0)) }
        let list = R.windowList(all, now: 10)
        XCTAssertEqual(list.map(\.id), ["m3", "m4", "m5", "m6", "m7", "m8"])
    }

    // Spec: studio-recording R21.1
    func testWindowLinesGoIdleAndFutureOnesWait() {
        let all = [msg("old", at: 0), msg("new", at: 100), msg("later", at: 200)]
        XCTAssertEqual(R.windowList(all, now: 110).map(\.id), ["new"])
        XCTAssertEqual(R.windowList(all, now: 50).map(\.id), ["old"], "a line is listed once it has arrived")
    }

    // Spec: studio-recording R21.1
    func testABubbleRisesHoldsFadesAndGoes() {
        let m = [msg("a", at: 10)]
        XCTAssertTrue(R.bubbles(m, now: 9.9).isEmpty)
        let start = R.bubbles(m, now: 10).first!
        XCTAssertEqual(start.opacity, 0, accuracy: 0.001)
        XCTAssertEqual(start.offsetY, R.bubbleRiseDistance, accuracy: 0.01, "starts below its place")
        let mid = R.bubbles(m, now: 10.2).first!
        XCTAssertTrue(mid.opacity > 0 && mid.opacity < 1)
        XCTAssertTrue(mid.offsetY > 0 && mid.offsetY < R.bubbleRiseDistance)
        let hold = R.bubbles(m, now: 10 + 0.4 + 3).first!
        XCTAssertEqual(hold.opacity, 1); XCTAssertEqual(hold.offsetY, 0)
        let fading = R.bubbles(m, now: 10 + 0.4 + 6 + 0.4).first!
        XCTAssertEqual(fading.opacity, 0.5, accuracy: 0.001)
        XCTAssertEqual(fading.offsetY, -R.bubbleDriftDistance / 2, accuracy: 0.01, "drifts up")
        XCTAssertTrue(R.bubbles(m, now: 10 + 0.4 + 6 + 0.8).isEmpty)
    }

    // Spec: studio-recording R21.1
    func testHeldForSixSeconds() {
        let m = [msg("a", at: 0)]
        XCTAssertEqual(R.bubbles(m, now: 0.4).first?.opacity, 1)
        XCTAssertEqual(R.bubbles(m, now: 6.39).first?.opacity, 1)
        XCTAssertTrue(R.bubbles(m, now: 6.5).first!.opacity < 1)
    }

    // Spec: studio-recording R21.1
    func testNeverMoreThanFourOnScreenAndTheOldestLeavesFirst() {
        let m = (0..<8).map { msg("m\($0)", at: Double($0) * 0.1) }
        var t = 0.0
        while t < 12 {
            let shown = R.bubbles(m, now: t)
            XCTAssertLessThanOrEqual(shown.count, 4, "at \(t)")
            t += 0.05
        }
        // After the fifth arrives (t = 0.4) the first is leaving, the newest are still there.
        let at = R.bubbles(m, now: 0.5).map(\.id)
        XCTAssertFalse(at.contains("m0") && at.contains("m4"))
        XCTAssertEqual(at, at.sorted { Int($0.dropFirst())! < Int($1.dropFirst())! }, "oldest first")
    }

    // Spec: studio-recording R21.1
    func testAFifthWaitsForTheOldestToGoAndStillAppears() {
        let m = (0..<5).map { msg("m\($0)", at: 0) }
        XCTAssertEqual(R.bubbles(m, now: 0.1).count, 4)
        let later = R.bubbles(m, now: 0.4).map(\.id)
        XCTAssertTrue(later.contains("m4"), "the fifth rises in once the oldest is out")
    }

    // Spec: studio-recording R21.3
    func testReactionsLastThreeSecondsAtMostSixFloatingUp() {
        let rs = (0..<8).map { OverlayReaction(id: "r\($0)", sender: "Ben", glyph: "\u{1F44D}", arrival: 10) }
        let now = R.floaters(rs, now: 11)
        XCTAssertEqual(now.count, 6)
        XCTAssertEqual(now.map(\.id), ["r2", "r3", "r4", "r5", "r6", "r7"], "the newest six")
        XCTAssertTrue(R.floaters(rs, now: 13).isEmpty, "gone at 3 s")
        let early = R.floaters([rs[0]], now: 10.5).first!, late = R.floaters([rs[0]], now: 12.5).first!
        XCTAssertTrue(late.rise > early.rise, "floats up")
        XCTAssertEqual(R.floaters([rs[0]], now: 10).first!.opacity, 0, accuracy: 0.001)
        XCTAssertEqual(R.floaters([rs[0]], now: 11).first!.opacity, 1, accuracy: 0.001)
        XCTAssertTrue(R.floaters([rs[0]], now: 12.9).first!.opacity < 0.2, "fades out")
    }

    // Spec: studio-recording R21.3
    func testALaneIsStableAndWithinRange() {
        XCTAssertEqual(R.stableLane("abc"), R.stableLane("abc"))
        for id in ["a", "bb", "ccc", "zoom-1", "x9"] { XCTAssertTrue((0..<R.reactionLanes).contains(R.stableLane(id))) }
    }

    // Spec: studio-recording R21.3
    func testReactionsMoveAsideForAChatInTheBottomRight() {
        XCTAssertEqual(R.reactionCorner(chat: .window, chatCorner: .bottomRight), .bottomLeft)
        XCTAssertEqual(R.reactionCorner(chat: .window, chatCorner: .bottomLeft), .bottomRight)
        XCTAssertEqual(R.reactionCorner(chat: .off, chatCorner: .bottomRight), .bottomRight)
    }

    // Spec: studio-recording R21.4 (quiet overlays leave the Stage passing through)
    func testHasContentOnlyWhenSomethingShows() {
        var f = OverlayFrame(settings: OverlaySettings(chatStyle: .window, chatCorner: .bottomLeft, reactionsChosen: nil),
                             messages: [], reactions: [], now: 10)
        XCTAssertFalse(R.hasContent(f))
        f.messages = [msg("a", at: 9)]
        XCTAssertTrue(R.hasContent(f))
        f.settings.chatStyle = .off
        XCTAssertFalse(R.hasContent(f), "off draws nothing however many messages")
        f.reactions = [OverlayReaction(id: "r", sender: "B", glyph: "x", arrival: 9)]
        f.settings.reactionsChosen = false
        XCTAssertFalse(R.hasContent(f))
        f.settings.reactionsChosen = true
        XCTAssertTrue(R.hasContent(f))
        f.settings.chatStyle = .liveComments
        f.settings.reactionsChosen = false
        f.reactions = []
        f.messages = [msg("a", at: 0)]
        f.now = 20
        XCTAssertFalse(R.hasContent(f), "a live comment that has faded is nothing")
    }

    // Spec: studio-recording R21.7
    func testTextIsAtLeast28PxTallInTheFrame() {
        for size in R.Metrics.fontSizes { XCTAssertGreaterThanOrEqual(size, 28) }
        XCTAssertLessThan(R.Metrics.windowWidth + R.Metrics.margin, DirectorRules.programSize.width / 2)
    }
}
