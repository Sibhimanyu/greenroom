import XCTest

// Spec: studio-recording R25.6, the sample chat and reactions in Home's Recording preview.
final class OverlayDemoRulesTests: XCTestCase {
    private typealias R = OverlayDemoRules
    private func settings(_ chat: Bool, reactions: Bool? = nil) -> OverlaySettings {
        OverlaySettings(savedChatOn: chat, reactionsChosen: reactions)
    }

    // Spec: studio-recording R25.6 R133
    func testOffDrawsNothingWithoutABox() {
        let f = R.frame(settings: settings(false, reactions: false), secondsSinceStart: 8)!
        XCTAssertFalse(OverlayRules.hasContent(f.effective(regions: OverlayRegions())))
    }

    // Spec: studio-recording R25.6
    func testMessagesArriveAtTheirTimesAndNotBefore() {
        let early = R.frame(settings: settings(true), secondsSinceStart: 0.5)!
        XCTAssertTrue(early.messages.isEmpty)
        let later = R.frame(settings: settings(true), secondsSinceStart: 8)!
        XCTAssertEqual(later.messages.map(\.sender), ["Ana Ruiz", "Sam Okoye", "Priya Nair"])
        XCTAssertEqual(later.now, 8, accuracy: 0.001)
    }

    // Spec: studio-recording R25.6
    func testTheScriptLoopsFromTheStart() {
        let second = R.frame(settings: settings(true), secondsSinceStart: R.period + 2)!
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

    // Spec: studio-recording R25.6 R149.1
    func testChatStyleAndReactionsAreChosenSeparately() {
        let reactionsOnly = R.frame(settings: settings(false, reactions: true), secondsSinceStart: 10)!
        XCTAssertNil(reactionsOnly.settings.effective(regions: OverlayRegions()).chatLook)
        XCTAssertTrue(reactionsOnly.settings.effective(regions: OverlayRegions()).reactionsOn)
        let chatOnly = R.frame(settings: settings(true, reactions: false), secondsSinceStart: 10)!
        XCTAssertNil(chatOnly.settings.effective(regions: OverlayRegions()).chatLook, "R149.1: the old chat switch shows nothing")
        XCTAssertFalse(chatOnly.settings.effective(regions: OverlayRegions()).reactionsOn)
    }

    // Spec: studio-recording R25.6
    func testAReactionFloatsEveryFewSecondsAndEachFinishesInsideTheLoop() {
        XCTAssertEqual(R.reactions.map(\.at), R.reactions.map(\.at).sorted())
        XCTAssertTrue(R.reactions.allSatisfy { $0.at + OverlayRules.reactionLife <= R.period })
        XCTAssertEqual(Set(R.reactions.map(\.glyph)), ["\u{1F44F}", "\u{2764}\u{FE0F}", "\u{1F602}"])
    }

    // Spec: studio-recording R25.6
    func testTheDemoUsesTheRecordingsOwnRules() {
        let f = R.frame(settings: settings(true, reactions: true), secondsSinceStart: 9.5)!
        let ids = OverlayRules.feed(messages: f.messages, now: f.now).map(\.id)
        XCTAssertEqual(ids, ["demo-m1", "demo-m2", "demo-m3"], "the column is chats only (R52.1)")
        XCTAssertEqual(OverlayRules.floaters(f.reactions, now: f.now).map(\.id), ["demo-r0-1", "demo-r0-2", "demo-r0-3"], "the three hearts float, each its own (R52.5)")
    }

    // Spec: studio-recording R44.6 R149.1 (the sample carries both; each scene shows what its switch and box say)
    func testTheSampleIsHonestForEachCombination() {
        let box = CGRect(x: 0, y: 0, width: 400, height: 400)
        for chat in [false, true] {
            for reactions in [false, true] {
                let f = R.frame(settings: settings(chat, reactions: reactions), secondsSinceStart: 10)!
                let plain = f.settings.effective(regions: OverlayRegions())
                XCTAssertNil(plain.chatLook, "no Chat box, no chat, whatever the old switch says")
                XCTAssertEqual(plain.reactionsOn, reactions, "reactions without a box only with reactions on")
                XCTAssertTrue(OverlayRules.hasContent(f.effective(regions: OverlayRegions(chat: box, reactions: nil))),
                              "a Chat box always shows the sample chat")
            }
        }
    }

    // Spec: studio-recording R133
    func testNoSampleWithoutAMeetingChat() {
        var s = settings(true, reactions: true)
        s.available = false
        XCTAssertNil(R.frame(settings: s, secondsSinceStart: 10))
    }
}
