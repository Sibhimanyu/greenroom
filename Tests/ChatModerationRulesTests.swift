import XCTest

// Spec: studio-recording R22, moderating what the chat overlay shows (queue, approve, skip, hide, word
// filter, expiry, what the overlay may draw).
final class ChatModerationRulesTests: XCTestCase {
    private func msg(_ id: String, _ text: String = "hello", at t: TimeInterval = 0) -> OverlayMessage {
        OverlayMessage(id: id, sender: "Ana", text: text, arrival: t)
    }

    private func settings(approve: Bool = true, filter: Bool = true, words: [String] = []) -> OverlaySettings {
        var s = OverlaySettings()
        s.chatStyle = .window
        s.approveFirst = approve
        s.filterOn = filter
        s.ownerWords = words
        return s
    }

    // Spec: studio-recording R22.1
    func testDefaultsAreApproveAndFilterOn() {
        let s = OverlaySettings()
        XCTAssertTrue(s.approveFirst)
        XCTAssertTrue(s.filterOn)
        XCTAssertEqual(s.ownerWords, [])
    }

    // Spec: studio-recording R22.1
    func testApproveOnQueuesAndNothingReachesTheOverlay() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(), now: 10)
        XCTAssertEqual(m.state(of: "a"), .pending)
        XCTAssertEqual(m.waiting(now: 10).map(\.id), ["a"])
        XCTAssertTrue(m.overlayMessages().isEmpty)
    }

    // Spec: studio-recording R22.1
    func testApproveOffShowsAtOnceWithTheArrivalTime() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(approve: false), now: 10)
        XCTAssertEqual(m.state(of: "a"), .shown)
        XCTAssertEqual(m.overlayMessages().map(\.arrival), [10])
    }

    // Spec: studio-recording R22.1, R22.2
    func testShowMovesToTheOverlayStampedWithTheShowTime() {
        var m = ChatModeration()
        m.receive(msg("a", at: 10), settings: settings(), now: 10)
        XCTAssertTrue(m.show("a", now: 25))
        XCTAssertEqual(m.state(of: "a"), .shown)
        XCTAssertEqual(m.overlayMessages().map(\.arrival), [25], "it rises when it is shown, not when it arrived")
        XCTAssertTrue(m.waiting(now: 25).isEmpty)
        XCTAssertFalse(m.show("a", now: 26), "already shown")
    }

    // Spec: studio-recording R22.2
    func testSkipDropsItAndItNeverShowsAfterwards() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(), now: 0)
        XCTAssertTrue(m.skip("a", now: 1))
        XCTAssertEqual(m.state(of: "a"), .skipped)
        XCTAssertFalse(m.show("a", now: 2))
        XCTAssertTrue(m.overlayMessages().isEmpty)
    }

    // Spec: studio-recording R22.2
    func testWaitingIsNewestFirstAndShowAllKeepsTheChatOrder() {
        var m = ChatModeration()
        for (i, id) in ["a", "b", "c"].enumerated() { m.receive(msg(id, at: Double(i)), settings: settings(), now: Double(i)) }
        XCTAssertEqual(m.waiting(now: 3).map(\.id), ["c", "b", "a"])
        XCTAssertEqual(m.counts(now: 3).waiting, 3)
        let shown = m.showAll(now: 5)
        XCTAssertEqual(shown, ["a", "b", "c"], "oldest first")
        let order = m.overlayMessages().sorted { $0.arrival < $1.arrival }.map(\.id)
        XCTAssertEqual(order, ["a", "b", "c"], "the stamps keep their order")
        XCTAssertEqual(m.counts(now: 5).waiting, 0)
    }

    // Spec: studio-recording R22.2
    func testShowAllIsOfferedFromTwoWaiting() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(), now: 0)
        XCTAssertFalse(m.counts(now: 0).offersShowAll)
        m.receive(msg("b"), settings: settings(), now: 0)
        XCTAssertTrue(m.counts(now: 0).offersShowAll)
    }

    // Spec: studio-recording R22.2
    func testTopWaitingIsTheNewest() {
        var m = ChatModeration()
        m.receive(msg("a", at: 0), settings: settings(), now: 0)
        m.receive(msg("b", at: 1), settings: settings(), now: 1)
        XCTAssertEqual(m.topWaiting(now: 1)?.id, "b")
    }

    // Spec: studio-recording R22.3
    func testHideRemovesFromTheListAndNeverReturns() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(approve: false), now: 0)
        XCTAssertEqual(m.onRecording().map(\.id), ["a"])
        XCTAssertTrue(m.hide("a", now: 5))
        XCTAssertEqual(m.state(of: "a"), .hidden)
        XCTAssertTrue(m.onRecording().isEmpty)
        XCTAssertFalse(m.show("a", now: 6))
        XCTAssertFalse(m.showHeld("a", now: 6))
        XCTAssertEqual(m.state(of: "a"), .hidden)
    }

    // Spec: studio-recording R22.3
    func testAHiddenMessageStaysInTheOverlayListOnlyToFadeOut() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(approve: false), now: 0)
        m.hide("a", now: 5)
        let o = m.overlayMessages()
        XCTAssertEqual(o.first?.hiddenAt, 5)
        XCTAssertEqual(OverlayRules.windowList(o, now: 5), [], "the window drops it at once")
        let list = OverlayRules.bubbles(o, now: 5.15)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].opacity, 0.5, accuracy: 0.001, "a 0.3 s fade")
        XCTAssertTrue(OverlayRules.bubbles(o, now: 5.31).isEmpty)
    }

    // Spec: studio-recording R22.3
    func testAMessageHiddenBeforeItsBubbleStartsNeverFlashes() {
        // Five shown at once: the fifth waits for a slot; hiding it while it waits leaves nothing to draw.
        var m = ChatModeration()
        for i in 0..<5 { m.receive(msg("m\(i)"), settings: settings(approve: false), now: Double(i) * 0.01) }
        m.hide("m4", now: 0.1)   // before its slot opens (about 0.29)
        let ids = (0..<400).flatMap { OverlayRules.bubbles(m.overlayMessages(), now: Double($0) * 0.05).map(\.id) }
        XCTAssertFalse(ids.contains("m4"))
    }

    // Spec: studio-recording R22.4
    func testBuiltInWordsHoldAMessageEvenWithApproveOff() {
        var m = ChatModeration()
        m.receive(msg("a", "what the SHIT is this"), settings: settings(approve: false), now: 0)
        XCTAssertEqual(m.state(of: "a"), .heldByFilter)
        XCTAssertTrue(m.overlayMessages().isEmpty)
        XCTAssertTrue(m.waiting(now: 0).isEmpty, "never offered in the queue")
        XCTAssertEqual(m.counts(now: 0).held, 1)
    }

    // Spec: studio-recording R22.4
    func testOwnerWordsMatchWholeWordsAndIgnoreCase() {
        let w = ["spoiler", "Big Reveal"]
        XCTAssertTrue(ChatModerationRules.matches("No SPOILER please", ownerWords: w))
        XCTAssertTrue(ChatModerationRules.matches("spoiler!", ownerWords: w), "punctuation is not part of a word")
        XCTAssertFalse(ChatModerationRules.matches("spoilers", ownerWords: w), "whole word only")
        XCTAssertFalse(ChatModerationRules.matches("unspoiler", ownerWords: w))
        XCTAssertTrue(ChatModerationRules.matches("the big   reveal is soon", ownerWords: w), "a two-word entry")
        XCTAssertFalse(ChatModerationRules.matches("the big and then reveal", ownerWords: w))
    }

    // Spec: studio-recording R22.4
    func testBuiltInListIsWholeWordToo() {
        XCTAssertFalse(ChatModerationRules.matches("Scunthorpe, assessment, classic", ownerWords: []))
        XCTAssertFalse(ChatModerationRules.builtInWords.isEmpty)
        XCTAssertTrue(ChatModerationRules.builtInWords.count < 40, "a small list")
    }

    // Spec: studio-recording R22.4
    func testFilterOffLetsEverythingThrough() {
        var m = ChatModeration()
        m.receive(msg("a", "spoiler"), settings: settings(filter: false, words: ["spoiler"]), now: 0)
        XCTAssertEqual(m.state(of: "a"), .pending)
    }

    // Spec: studio-recording R22.4
    func testShowAnywayReleasesAHeldMessage() {
        var m = ChatModeration()
        m.receive(msg("a", "a spoiler"), settings: settings(words: ["spoiler"]), now: 0)
        XCTAssertEqual(m.state(of: "a"), .heldByFilter)
        XCTAssertEqual(m.held().map(\.id), ["a"])
        XCTAssertFalse(m.show("a", now: 1), "Show does not reach a held message")
        XCTAssertTrue(m.showHeld("a", now: 2))
        XCTAssertEqual(m.state(of: "a"), .shown)
        XCTAssertEqual(m.counts(now: 2).held, 0)
        XCTAssertEqual(m.overlayMessages().map(\.arrival), [2])
    }

    // Spec: studio-recording R22.6
    func testAWaitingMessageDropsOutAfterTwoMinutes() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(), now: 0)
        XCTAssertEqual(m.waiting(now: 119.9).count, 1)
        XCTAssertTrue(m.waiting(now: 120).isEmpty)
        XCTAssertFalse(m.show("a", now: 121), "too late to show")
        m.settle(now: 121)
        XCTAssertEqual(m.state(of: "a"), .expired)
        XCTAssertEqual(m.counts(now: 121).waiting, 0)
    }

    // Spec: studio-recording R22.6
    func testHeldMessagesDoNotExpire() {
        var m = ChatModeration()
        m.receive(msg("a", "spoiler"), settings: settings(words: ["spoiler"]), now: 0)
        m.settle(now: 1000)
        XCTAssertEqual(m.state(of: "a"), .heldByFilter)
    }

    // Spec: studio-recording R22.2, R22.3
    func testTheStripListsWaitingShownAndHeldNewestFirst() {
        var m = ChatModeration()
        let s = settings(words: ["spoiler"])
        m.receive(msg("a", at: 0), settings: s, now: 0)
        m.receive(msg("b", at: 1), settings: s, now: 1)
        m.receive(msg("c", "a spoiler", at: 2), settings: s, now: 2)
        m.receive(msg("d", at: 3), settings: s, now: 3)
        m.show("a", now: 4); m.show("b", now: 5)
        let strip = m.strip(now: 6)
        XCTAssertEqual(strip.waiting.map(\.id), ["d"])
        XCTAssertEqual(strip.shown.map(\.id), ["b", "a"], "latest shown first")
        XCTAssertEqual(strip.held.map(\.id), ["c"])
        XCTAssertEqual(strip.heldLine, "1 held by the filter")
    }

    // Spec: studio-recording R22.4
    func testHeldLineWording() {
        XCTAssertNil(ChatModerationRules.heldLine(0))
        XCTAssertEqual(ChatModerationRules.heldLine(2), "2 held by the filter")
    }

    // Spec: studio-recording R22.2
    func testHeaderWording() {
        XCTAssertEqual(ChatModerationRules.waitingTitle(0), "Chat")
        XCTAssertEqual(ChatModerationRules.waitingTitle(3), "Chat \u{00B7} 3 waiting")
    }

    // Spec: studio-recording R22.2
    func testReturnShowsAndDeleteSkips() {
        typealias R = ChatModerationRules
        XCTAssertEqual(R.key(keyCode: 36, holdsChordModifier: false), .show)
        XCTAssertEqual(R.key(keyCode: 76, holdsChordModifier: false), .show)
        XCTAssertEqual(R.key(keyCode: 51, holdsChordModifier: false), .skip)
        XCTAssertEqual(R.key(keyCode: 117, holdsChordModifier: false), .skip)
        XCTAssertNil(R.key(keyCode: 36, holdsChordModifier: true))
        XCTAssertNil(R.key(keyCode: 0, holdsChordModifier: false))
    }

    // Spec: studio-recording R22.5
    func testShowAndHideReportTheirMessageIds() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(), now: 0)
        m.receive(msg("b"), settings: settings(), now: 0)
        XCTAssertEqual(m.showAll(now: 1), ["a", "b"])
        XCTAssertTrue(m.hide("b", now: 2))
        XCTAssertFalse(m.hide("zzz", now: 2))
    }

    // Spec: studio-recording R22.1
    func testAMessageReceivedTwiceIsKeptOnce() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(), now: 0)
        m.receive(msg("a"), settings: settings(), now: 1)
        XCTAssertEqual(m.counts(now: 1).waiting, 1)
    }

    // Spec: studio-recording R22.4
    func testOwnerWordsAreTidied() {
        XCTAssertEqual(ChatModerationRules.tidy(["  Spoiler ", "spoiler", "", "Plot"]), ["spoiler", "plot"])
        XCTAssertEqual(ChatModerationRules.tidy(["a", "b"] + (0..<100).map { "w\($0)" }).count, ChatModerationRules.maxOwnerWords)
    }

    // Spec: studio-recording R22.7
    func testClearForgetsEveryMessageOfTheMeetingThatEnded() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(approve: false), now: 10)      // shown
        m.receive(msg("b"), settings: settings(), now: 11)                    // waiting
        m.receive(msg("c", "this is shit"), settings: settings(), now: 12)    // held by the filter
        XCTAssertTrue(m.show("b", now: 13))
        XCTAssertTrue(m.hide("a", now: 14))
        m.clear()
        XCTAssertEqual(m, ChatModeration())
        XCTAssertTrue(m.overlayMessages().isEmpty)
        XCTAssertTrue(m.strip(now: 20).isEmpty)
        XCTAssertNil(m.state(of: "a"))
    }

    // Spec: studio-recording R22.7
    func testAfterClearTheNextMeetingStartsFresh() {
        var m = ChatModeration()
        m.receive(msg("a"), settings: settings(), now: 10)
        m.clear()
        m.receive(msg("a"), settings: settings(), now: 50)   // the same id in a new meeting
        XCTAssertEqual(m.waiting(now: 50).map(\.id), ["a"])
        XCTAssertEqual(m.entries.count, 1)
    }
}
