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
        XCTAssertEqual(later.messages.map(\.sender), ["Ana", "Sam", "Priya"])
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
        XCTAssertEqual(Set(R.lines.map(\.sender)), ["Ana", "Sam", "Priya"])
        XCTAssertTrue(R.lines.allSatisfy { $0.text.count <= 40 })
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
    func testAReactionFloatsUpEveryFewSecondsAndEachFinishesInsideTheLoop() {
        let gaps = zip(R.reactions, R.reactions.dropFirst()).map { $1.at - $0.at }
        XCTAssertTrue(gaps.allSatisfy { $0 >= 4 && $0 <= 7 })
        XCTAssertTrue(R.reactions.allSatisfy { $0.at + OverlayRules.reactionLifetime <= R.period })
        XCTAssertEqual(Set(R.reactions.map(\.glyph)), ["\u{1F44F}", "\u{2764}\u{FE0F}", "\u{1F602}"])
    }

    // Spec: studio-recording R25.6
    func testTheDemoUsesTheRecordingsOwnRules() {
        let f = R.frame(settings: settings(.liveComments), secondsSinceStart: 9)!
        let ids = OverlayRules.bubbles(f.messages, now: f.now).map(\.id)
        XCTAssertEqual(ids, ["demo-m1", "demo-m2"], "the 1 s comment has faded (7.4 s + 0.8 s); the 3.5 s and 7 s ones are on screen")
        XCTAssertEqual(OverlayRules.windowList(f.messages, now: f.now).count, 3)
    }

    // Spec: studio-recording R25.6
    func testTheSourceIsTheSampleOutsideAMeetingAndRealInOne() {
        XCTAssertEqual(OverlayPreviewSource.forMeeting(false), .sample)
        XCTAssertEqual(OverlayPreviewSource.forMeeting(true), .live)
    }

    // Spec: studio-recording R25.6
    func testTheSampleChipOnlyShowsForTheSampleOnTheRecordingPreview() {
        let on = settings(.window)
        XCTAssertTrue(OverlayPreviewSource.showsSampleChip(mode: .recording, inMeeting: false, overlays: on))
        XCTAssertFalse(OverlayPreviewSource.showsSampleChip(mode: .meeting, inMeeting: false, overlays: on))
        XCTAssertFalse(OverlayPreviewSource.showsSampleChip(mode: .recording, inMeeting: true, overlays: on))
        XCTAssertFalse(OverlayPreviewSource.showsSampleChip(mode: .recording, inMeeting: false, overlays: settings(.off, reactions: false)))
    }
}
