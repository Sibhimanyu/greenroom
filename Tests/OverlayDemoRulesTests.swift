import XCTest

// Spec: studio-recording R25.6, the sample chat and reactions in Home's Recording preview.
final class OverlayDemoRulesTests: XCTestCase {
    private typealias R = OverlayDemoRules
    private func settings(_ style: ChatOverlayStyle, reactions: Bool? = nil, corner: Corner = .bottomLeft) -> OverlaySettings {
        OverlaySettings(chatStyle: style, chatCorner: corner, reactionsChosen: reactions)
    }

    // Spec: studio-recording R25.6
    func testOffDrawsNothing() {
        XCTAssertNil(R.frame(settings: settings(.off, reactions: false), secondsSinceStart: 8))
    }

    // Spec: studio-recording R25.6
    func testMessagesArriveAtTheirTimesAndNotBefore() {
        let early = R.frame(settings: settings(.window), secondsSinceStart: 0.5)!
        XCTAssertTrue(early.messages.isEmpty)
        let later = R.frame(settings: settings(.window), secondsSinceStart: 8)!
        XCTAssertEqual(later.messages.map(\.sender), ["Ana Ruiz", "Sam Okoye", "Priya Nair"])
        XCTAssertEqual(later.now, 8, accuracy: 0.001)
    }

    // Spec: studio-recording R25.6
    func testTheScriptLoopsFromTheStart() {
        let second = R.frame(settings: settings(.window), secondsSinceStart: R.period + 2)!
        XCTAssertEqual(second.messages.count, 1, "back at the start of the script")
        XCTAssertEqual(second.now, 2, accuracy: 0.001)
        XCTAssertEqual(R.loopTime(-5), 0)
    }

    // Spec: studio-recording R25.6
    func testSampleNamesAreNeutralAndMessagesShort() {
        XCTAssertEqual(Set(R.lines.map(\.sender)), ["Ana Ruiz", "Sam Okoye", "Priya Nair"])
        XCTAssertTrue(R.lines.allSatisfy { $0.text.count <= 50 })
        XCTAssertEqual(R.lines.map(\.at), R.lines.map(\.at).sorted())
    }

    // Spec: studio-recording R25.6
    func testChatStyleAndReactionsAreChosenSeparately() {
        let reactionsOnly = R.frame(settings: settings(.off, reactions: true), secondsSinceStart: 10)!
        XCTAssertTrue(reactionsOnly.messages.isEmpty)
        XCTAssertFalse(reactionsOnly.reactions.isEmpty)
        let chatOnly = R.frame(settings: settings(.liveComments, reactions: false), secondsSinceStart: 10)!
        XCTAssertTrue(chatOnly.reactions.isEmpty)
        XCTAssertFalse(chatOnly.messages.isEmpty)
    }

    // Spec: studio-recording R25.6
    func testAReactionJoinsTheColumnEveryFewSecondsAndEachFinishesInsideTheLoop() {
        XCTAssertEqual(R.reactions.map(\.at), R.reactions.map(\.at).sorted())
        let hearts = R.reactions.filter { $0.glyph == "\u{2764}\u{FE0F}" }.map(\.at)
        XCTAssertTrue((hearts.last! - hearts.first!) <= OverlayRules.collapseWindow, "a burst of hearts shows as one row")
        XCTAssertTrue(R.reactions.allSatisfy { $0.at + (OverlayRules.reactionHold + OverlayRules.rowFade) <= R.period })
        XCTAssertEqual(Set(R.reactions.map(\.glyph)), ["\u{1F44F}", "\u{2764}\u{FE0F}", "\u{1F602}"])
    }

    // Spec: studio-recording R25.6
    func testTheDemoUsesTheRecordingsOwnRules() {
        let f = R.frame(settings: settings(.liveComments), secondsSinceStart: 9.5)!
        let ids = OverlayRules.feed(messages: f.messages, reactions: f.reactions, now: f.now).map(\.id)
        XCTAssertEqual(ids, ["demo-m1", "demo-m2", "demo-r0-1", "demo-m3"], "comments and the reaction share one column, oldest first")
        XCTAssertEqual(OverlayRules.windowList(f.messages, now: f.now).count, 4)
    }

    // Spec: studio-recording R25.6
    func testTheSourceIsTheSampleOutsideAMeetingAndRealInOne() {
        XCTAssertEqual(OverlayPreviewSource.forMeeting(false), .sample)
        XCTAssertEqual(OverlayPreviewSource.forMeeting(true), .live)
    }

}
