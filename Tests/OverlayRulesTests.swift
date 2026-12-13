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

    // Spec: studio-recording R44.6
    func testReactionsAreTheirOwnSwitchAndNeverChosenIsOff() {
        var s = OverlaySettings()
        XCTAssertTrue(s.isOff, "a host who never opens the panel gets today's recording")
        s.chatOn = true
        XCTAssertFalse(s.reactionsOn, "the chat no longer turns reactions on")
        s.reactionsChosen = true
        XCTAssertTrue(s.reactionsOn)
        s.reactionsChosen = false
        XCTAssertFalse(s.reactionsOn)
        s.chatOn = false
        s.reactionsChosen = true
        XCTAssertTrue(s.reactionsOn)
        XCTAssertFalse(s.isOff)
    }

    // Spec: studio-recording R44.6
    func testTheOldCombinedValueMigratesSoNobodyLosesTheirState() {
        typealias S = OverlaySettings
        XCTAssertEqual(S.migratedReactions(saved: nil, chatOn: true), true, "reactions used to follow the chat")
        XCTAssertEqual(S.migratedReactions(saved: nil, chatOn: true), true)
        XCTAssertNil(S.migratedReactions(saved: nil, chatOn: false), "never chosen, no chat: still off")
        XCTAssertEqual(S.migratedReactions(saved: false, chatOn: true), false, "an explicit choice wins")
        XCTAssertEqual(S.migratedReactions(saved: true, chatOn: false), true)
        let migrated = S(chatOn: true, reactionsChosen: S.migratedReactions(saved: nil, chatOn: true))
        XCTAssertTrue(migrated.reactionsOn)
    }

    // Spec: studio-recording R44.6
    func testReactionsShowAsRowsWithTheChatOffAndTheChatShowsWithoutReactions() {
        let m = [msg("a", at: 9)], r = [OverlayReaction(id: "r", sender: "B", glyph: "x", arrival: 9)]
        let reactionsOnly = OverlayFrame(settings: OverlaySettings(chatOn: false, reactionsChosen: true), messages: m, reactions: r, now: 10)
        XCTAssertTrue(R.hasContent(reactionsOnly))
        let chatOnly = OverlayFrame(settings: OverlaySettings(chatOn: true, reactionsChosen: false), messages: [], reactions: r, now: 10)
        XCTAssertFalse(R.hasContent(chatOnly), "a reaction with reactions off is nothing, whatever the chat")
    }

    // Spec: studio-recording R21.6
    func testTimelineFieldsNameTheStyle() {
        let s = OverlaySettings(chatOn: true, reactionsChosen: nil)
        XCTAssertEqual(s.timelineFields, ["chat": "on", "reactions": "off"])
    }

    // Spec: studio-recording R44.6
    func testTheOldChatStyleMigratesToOnOrOffAndWindowBecomesTheColumn() {
        XCTAssertFalse(OverlaySettings.migratedChatOn(savedStyle: nil))
        XCTAssertFalse(OverlaySettings.migratedChatOn(savedStyle: "off"))
        XCTAssertTrue(OverlaySettings.migratedChatOn(savedStyle: "liveComments"))
        XCTAssertTrue(OverlaySettings.migratedChatOn(savedStyle: "window"), "a Window user gets the comment column")
        XCTAssertEqual(OverlaySettings(chatOn: true).savedChatStyle, "liveComments")
        XCTAssertEqual(OverlaySettings().savedChatStyle, "off")
        XCTAssertFalse(OverlaySettings.migratedChatOn(savedStyle: OverlaySettings().savedChatStyle))
    }

    private func rx(_ id: String, _ who: String = "Ben", _ glyph: String = "\u{2764}\u{FE0F}", at t: TimeInterval) -> OverlayReaction {
        OverlayReaction(id: id, sender: who, glyph: glyph, arrival: t)
    }
    private func feed(_ m: [OverlayMessage], _ r: [OverlayReaction] = [], now: TimeInterval, rows: Int = 5) -> [R.Row] {
        R.feed(messages: m, reactions: r, now: now, maxRows: rows)
    }

    // Spec: studio-recording R44.2
    func testANewRowSlidesInAtTheBottomAndHolds() {
        let m = [msg("a", at: 10)]
        XCTAssertTrue(feed(m, now: 9.9).isEmpty)
        XCTAssertTrue(feed(m, now: 10).isEmpty, "invisible at the very start")
        let mid = feed(m, now: 10 + R.rowSlide / 2).first!
        XCTAssertTrue(mid.opacity > 0 && mid.opacity < 1)
        XCTAssertTrue(mid.slot < 0 && mid.slot > -1, "still below its place")
        let done = feed(m, now: 10 + R.rowSlide).first!
        XCTAssertEqual(done.opacity, 1, accuracy: 0.001)
        XCTAssertEqual(done.slot, 0, accuracy: 0.001)
        let held = feed(m, now: 10 + R.commentHold - 0.01).first!
        XCTAssertEqual(held.opacity, 1, accuracy: 0.001)
    }

    // Spec: studio-recording R44.2
    func testACommentFadesAfterItsHoldAndGoes() {
        let m = [msg("a", at: 0)]
        let fading = feed(m, now: R.commentHold + R.rowFade / 2).first!
        XCTAssertEqual(fading.opacity, 0.5, accuracy: 0.001)
        XCTAssertTrue(feed(m, now: R.commentHold + R.rowFade).isEmpty)
    }

    // Spec: studio-recording R44.2
    func testANewRowPushesTheOthersUpAndTheHigherTheFainter() {
        let m = [msg("a", at: 0), msg("b", at: 1), msg("c", at: 2), msg("d", at: 3)]
        let rows = feed(m, now: 4)
        XCTAssertEqual(rows.map(\.id), ["a", "b", "c", "d"], "oldest (top) first, newest last")
        XCTAssertEqual(rows.map(\.slot), [3, 2, 1, 0])
        XCTAssertEqual(rows.last!.opacity, 1, accuracy: 0.001, "the bottom row is fully opaque")
        let o = rows.map(\.opacity)
        XCTAssertEqual(o, o.sorted(), "fainter towards the top")
        XCTAssertTrue(o[0] < 0.6 && o[0] > 0.1)
        // Mid-slide the older rows are between their old and new places.
        let slide = feed(m, now: 3 + R.rowSlide / 2)
        XCTAssertTrue(slide[2].slot > 0 && slide[2].slot < 1, "c is on its way up")
        XCTAssertTrue(slide[0].slot > 2 && slide[0].slot < 3)
    }

    // Spec: studio-recording R44.2
    func testARowPushedPastTheLastRowIsGoneAndNeverMoreThanMaxRowsShow() {
        let m = (0..<9).map { msg("m\($0)", at: Double($0) * 0.5) }
        var t = 0.0
        while t < 12 {
            let shown = feed(m, now: t, rows: 4)
            XCTAssertLessThanOrEqual(shown.count, 5, "four, and the one rising past the top while it fades, at \(t)")
            XCTAssertLessThan(shown.map(\.slot).max() ?? 0, 4, "at \(t)")
            if shown.allSatisfy({ $0.slot == $0.slot.rounded() }) { XCTAssertLessThanOrEqual(shown.count, 4, "at rest, at \(t)") }
            t += 0.05
        }
        XCTAssertEqual(feed(m, now: 5, rows: 4).map(\.id), ["m5", "m6", "m7", "m8"])
        XCTAssertEqual(R.ageOpacity(slot: 5, rows: 5), 0)
        XCTAssertEqual(R.ageOpacity(slot: -0.5, rows: 5), 1)
    }

    // Spec: studio-recording R44.2
    func testHowManyRowsFitTheBox() {
        XCTAssertEqual(R.maxRows(boxHeight: 1080), 5)
        XCTAssertEqual(R.maxRows(boxHeight: 330), 3)
        XCTAssertEqual(R.maxRows(boxHeight: 40), R.minRows)
    }

    // Spec: studio-recording R44.3
    func testAReactionIsARowInTheSameColumnAndFadesLikeAComment() {
        let rows = feed([msg("a", at: 0)], [rx("r1", "Priya", "\u{1F44F}", at: 1)], now: 2)
        XCTAssertEqual(rows.map(\.id), ["a", "r1"], "arrival order, one column")
        let r = rows.last!
        XCTAssertTrue(r.isReaction); XCTAssertEqual(r.glyph, "\u{1F44F}"); XCTAssertEqual(r.sender, "Priya"); XCTAssertNil(r.text)
        XCTAssertLessThan(rows[0].opacity, 1, "the older comment above it is fainter")
        XCTAssertTrue(feed([], [rx("r1", at: 1)], now: 1 + R.reactionHold + R.rowFade).isEmpty)
    }

    // Spec: studio-recording R44.3
    func testTheSameReactionFromSeveralPeopleCollapsesToOneRow() {
        let rs = [rx("r1", "Ana", at: 1), rx("r2", "Ben", at: 1.4), rx("r3", "Cy", at: 1.9)]
        let rows = feed([], rs, now: 2.5)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].count, 3)
        XCTAssertEqual(rows[0].sender, "Ana and 2 others")
        XCTAssertEqual(feed([], Array(rs.prefix(2)), now: 2.5)[0].sender, "Ana and 1 other")
        XCTAssertEqual(feed([], rs, now: 1.2)[0].count, 1, "only those that have arrived")
        // Different glyphs, or a later one, stay apart.
        XCTAssertEqual(feed([], [rx("a", at: 1), rx("b", "Ben", "\u{1F44F}", at: 1.1)], now: 2.5).count, 2)
        XCTAssertEqual(feed([], [rx("a", at: 1), rx("b", at: 1 + R.collapseWindow + 0.1)], now: 3).count, 2)
        // A late joiner keeps the row up.
        XCTAssertFalse(feed([], rs, now: 1.9 + R.reactionHold - 0.1).isEmpty)
    }

    // Spec: studio-recording R44.3, R44.6
    func testReactionsJoinTheCommentsUnlessADesignHasAReactionsBox() {
        XCTAssertTrue(R.reactionsJoinComments(designHasReactionsBox: false))
        XCTAssertFalse(R.reactionsJoinComments(designHasReactionsBox: true))
    }

    // Spec: studio-recording R44.5
    func testAHiddenCommentFadesQuicklyAndOneHiddenBeforeItsTurnNeverShows() {
        var hidden = msg("a", at: 0); hidden.hiddenAt = 2
        XCTAssertEqual(feed([hidden], now: 2.15).first!.opacity, 0.5, accuracy: 0.001)
        XCTAssertTrue(feed([hidden], now: 2.3).isEmpty)
        var early = msg("b", at: 5); early.hiddenAt = 4
        XCTAssertTrue(feed([early], now: 5.5).isEmpty)
    }

    // Spec: studio-recording R44.1
    func testInitialsAndAStableAvatarColour() {
        XCTAssertEqual(R.initials("Ana Ruiz"), "AR")
        XCTAssertEqual(R.initials("sam"), "S")
        XCTAssertEqual(R.initials("Mary Jane Watson"), "MW")
        XCTAssertEqual(R.initials("  "), "?")
        XCTAssertEqual(R.avatarColourIndex("Ana Ruiz"), R.avatarColourIndex("ana ruiz"))
        XCTAssertEqual(R.avatarColourIndex("Ana"), R.avatarColourIndex("Ana"))
        for n in ["Ana", "Ben", "Cy", "Dara", "x", ""] { XCTAssertTrue(R.avatarPalette.indices.contains(R.avatarColourIndex(n))) }
        XCTAssertGreaterThan(Set(["Ana", "Ben", "Cy", "Dara", "Priya", "Sam"].map(R.avatarColourIndex)).count, 2, "names spread over the palette")
    }

    // Spec: studio-recording R21.4 (quiet overlays leave the Stage passing through)
    func testHasContentOnlyWhenSomethingShows() {
        var f = OverlayFrame(settings: OverlaySettings(chatOn: true, reactionsChosen: nil),
                             messages: [], reactions: [], now: 10)
        XCTAssertFalse(R.hasContent(f))
        f.messages = [msg("a", at: 9)]
        XCTAssertTrue(R.hasContent(f))
        f.settings.chatOn = false
        XCTAssertFalse(R.hasContent(f), "off draws nothing however many messages")
        f.reactions = [OverlayReaction(id: "r", sender: "B", glyph: "x", arrival: 9)]
        f.settings.reactionsChosen = false
        XCTAssertFalse(R.hasContent(f))
        f.settings.reactionsChosen = true
        XCTAssertTrue(R.hasContent(f))
        f.settings.chatOn = true
        f.settings.reactionsChosen = false
        f.reactions = []
        f.messages = [msg("a", at: 0)]
        f.now = 20
        XCTAssertFalse(R.hasContent(f), "a live comment that has faded is nothing")
    }

    // Spec: studio-recording R21.7
    func testTextIsAtLeast28PxTallInTheFrame() {
        for size in R.Metrics.fontSizes { XCTAssertGreaterThanOrEqual(size, 28) }
        XCTAssertLessThan(R.Metrics.rowBubbleMaxWidth + R.Metrics.avatarSize + R.Metrics.avatarGap + R.Metrics.margin, DirectorRules.programSize.width / 2)
    }
}
