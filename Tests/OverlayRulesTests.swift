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
    private func feed(_ m: [OverlayMessage], now: TimeInterval, rows: Int = 5) -> [R.Row] {
        R.feed(messages: m, now: now, maxRows: rows)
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

    // Spec: studio-recording R52.1
    func testTheColumnHoldsChatsOnly() {
        let rows = feed([msg("a", at: 0), msg("b", at: 1)], now: 2)
        XCTAssertEqual(rows.map(\.id), ["a", "b"])
        // The feed takes no reactions at all: a Row has no glyph and nothing collapses to "x3".
        XCTAssertTrue(rows.allSatisfy { $0.text.hasPrefix("hello") })
    }

    // Spec: studio-recording R52.2
    func testAReactionRisesSwaysGrowsAndFadesOverItsLife() {
        let r = [rx("r1", at: 10)]
        XCTAssertTrue(R.floaters(r, now: 9.9).isEmpty, "not yet")
        XCTAssertEqual(R.floaters(r, now: 10).first!.opacity, 0, accuracy: 0.001, "fades in from nothing")
        let early = R.floaters(r, now: 10.5).first!, mid = R.floaters(r, now: 11.8).first!, late = R.floaters(r, now: 13.2).first!
        XCTAssertLessThan(early.rise, mid.rise); XCTAssertLessThan(mid.rise, late.rise)
        XCTAssertGreaterThan(late.rise, 0.8, "near the top at the end")
        XCTAssertEqual(early.opacity, 1, accuracy: 0.001); XCTAssertEqual(mid.opacity, 1, accuracy: 0.001)
        XCTAssertLessThan(late.opacity, 0.5, "fading near the top")
        XCTAssertLessThan(early.scale, late.scale, "grows slightly")
        XCTAssertNotEqual(early.x, mid.x, "sways")
        XCTAssertTrue(R.floaters(r, now: 10 + R.reactionLife + 0.01).isEmpty, "gone after its life")
        XCTAssertTrue((2.5...4.5).contains(R.reactionLife))
        for t in stride(from: 10.0, to: 13.6, by: 0.1) {
            let f = R.floaters(r, now: t).first!
            XCTAssertTrue((0...1).contains(f.x) && (0...1).contains(f.rise) && (0...1).contains(f.opacity), "at \(t)")
        }
    }

    // Spec: studio-recording R52.2
    func testTheRandomnessIsTheSameEveryTimeAndSpreadsAcrossTheBand() {
        let rs = (0..<8).map { rx("id-\($0)", at: Double($0) * 1.0) }
        XCTAssertEqual(R.floaters(rs, now: 8), R.floaters(rs, now: 8), "stable for renders and tests")
        XCTAssertEqual(R.stableHash("abc"), R.stableHash("abc"))
        XCTAssertNotEqual(R.stableHash("abc"), R.stableHash("abd"))
        // A reaction's place does not depend on what arrives after it.
        let alone = R.floaters([rs[0]], now: 1.5).first!
        XCTAssertEqual(R.floaters(rs, now: 1.5).first { $0.id == "id-0" }!, alone)
        let xs = Set((0..<20).map { i in R.floaters([rx("k\(i)", at: 0)], now: 1.0).first!.x.rounded(toPlaces: 2) })
        XCTAssertGreaterThan(xs.count, 6, "many different positions")
    }

    // Spec: studio-recording R52.3
    func testAtMostTwelveAtOnceAndABurstStaysIndividualAndSpread() {
        let burst = (0..<20).map { rx("b\($0)", "Ben", at: 5 + Double($0) * 0.05) }
        let up = R.floaters(burst, now: 6.2)
        XCTAssertEqual(up.count, R.maxReactions)
        XCTAssertEqual(up.map(\.id), (8..<20).map { "b\($0)" }, "the newest twelve")
        XCTAssertEqual(Set(up.map(\.id)).count, up.count, "each its own, nothing collapses")
        // Four in the same instant take four different lanes (so four different places), not one pile.
        let four = (0..<4).map { rx("z\($0)", at: 1) }
        let at = R.floaters(four, now: 1.0 + 0.5)
        XCTAssertEqual(Set(at.map { ($0.x * 10).rounded() }).count, 4, "spread")
        // A lane is not reused within laneGap: three in a row 0.3 s apart are three places.
        let row3 = (0..<3).map { rx("q\($0)", at: Double($0) * 0.3) }
        XCTAssertEqual(Set(R.floaters(row3, now: 1.0).map { ($0.x * 10).rounded() }).count, 3)
    }

    // Spec: studio-recording R52.4
    func testReactionsFloatOnTheRightBandOfTheRightSize() {
        let m = R.Metrics.self
        XCTAssertLessThanOrEqual(m.reactionBandWidth + 2 * m.margin, 1920 / 2, "only the right side; the chat column sits bottom-left")
        XCTAssertGreaterThan(m.reactionBandWidth, 4 * m.reactionSize, "a lane is wider than a bubble (no overlap)")
        XCTAssertGreaterThan(R.Metrics.reactionRiseFraction, 0.5)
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

    // MARK: R133 a Chat or Reactions box always shows

    private let boxRect = CGRect(x: 0, y: 0, width: 400, height: 600)

    // Spec: studio-recording R143 (owner, 2026-12-22: "if I have a chat box then the chat window should show... the toggle
    // should only be if I want the livestream")
    func testAChatBoxHoldsThePanelAndTheSwitchIsOnlyLiveComments() {
        let boxed = OverlayRegions(chat: boxRect, reactions: nil)
        for switchOn in [false, true] {
            let s = OverlaySettings(chatOn: switchOn).effective(regions: boxed)
            XCTAssertTrue(s.chatPanel)
            XCTAssertFalse(s.chatOn, "live comments start off in a scene with a Chat box")
            XCTAssertFalse(s.reactionsOn, "a Chat box says nothing about reactions")
            XCTAssertFalse(s.isOff)
        }
        let on = OverlaySettings().settingLiveComments(true, sceneHasChatBox: true)
        XCTAssertTrue(on.effective(regions: boxed).chatOn, "and can be turned on there")
        XCTAssertTrue(on.effective(regions: boxed).chatPanel)
        XCTAssertFalse(on.effective(regions: OverlayRegions()).chatOn, "the other scenes keep their own answer")
        XCTAssertTrue(OverlaySettings().settingLiveComments(true, sceneHasChatBox: false).effective(regions: OverlayRegions()).chatOn)
    }

    // Spec: studio-recording R133
    func testWithoutABoxTheSwitchesDecide() {
        XCTAssertTrue(OverlaySettings().effective(regions: OverlayRegions()).isOff)
        let on = OverlaySettings(chatOn: true, reactionsChosen: true).effective(regions: OverlayRegions())
        XCTAssertTrue(on.chatOn)
        XCTAssertTrue(on.reactionsOn)
        XCTAssertFalse(on.chatPanel)
        XCTAssertTrue(OverlaySettings().effective(regions: OverlayRegions(chat: nil, reactions: boxRect)).reactionsOn)
    }

    // Spec: studio-recording R143
    func testThePanelFillsFromTheTopThenScrolls() {
        typealias P = ChatPanelRules
        let some = P.tops(heights: [50, 50], gaps: [20, 20], entered: [1, 1], list: 300)
        XCTAssertEqual(some, [0, 70], "from the top down while it fits")
        let many = P.tops(heights: [100, 100, 100, 100], gaps: [20, 20, 20, 20], entered: [1, 1, 1, 1], list: 300)
        XCTAssertEqual(many.last! + 100, 300, "the newest sits at the bottom")
        XCTAssertLessThan(many[0], 0, "the oldest moved out of the top")
        let arriving = P.tops(heights: [100, 100, 100], gaps: [0, 0, 0], entered: [1, 1, 0], list: 200)
        XCTAssertEqual(arriving, [0, 100, 200], "a message about to come in has pushed nothing yet")
        XCTAssertTrue(P.continues(1, in: [msg("a", at: 0), msg("b", at: 1)]) == (msg("a", at: 0).sender == msg("b", at: 1).sender))
        XCTAssertFalse(P.continues(0, in: [msg("a", at: 0)]))
        var f = OverlayFrame(settings: OverlaySettings(), messages: [], now: 10)
        f.settings.chatPanel = true
        XCTAssertTrue(R.hasContent(f), "the panel shows before the first message")
    }

    // Spec: studio-recording R133 R36.3
    func testWithoutAMeetingChatABoxShowsNothing() {
        let record = RecordModeRules.overlays(OverlaySettings(chatOn: true, reactionsChosen: true), mode: .record)
        let stage = RecordModeRules.overlays(OverlaySettings(chatOn: true, reactionsChosen: true), mode: .stage)
        for s in [record, stage] {
            XCTAssertTrue(s.effective(regions: OverlayRegions(chat: boxRect, reactions: boxRect)).isOff)
        }
    }

    // Spec: studio-recording R133 R21.4
    func testHasContentHonoursAStayingChat() {
        var f = OverlayFrame(settings: OverlaySettings(), messages: [msg("a", at: 0)], reactions: [], now: 600)
        XCTAssertFalse(R.hasContent(f.effective(regions: OverlayRegions())), "switch off, no box")
        XCTAssertTrue(R.hasContent(f.effective(regions: OverlayRegions(chat: boxRect, reactions: nil))))
    }

    // Spec: studio-recording R133 (reactions in a box still float away)
    func testReactionsInABoxStillFloatAway() {
        let f = OverlayFrame(settings: OverlaySettings(), messages: [],
                             reactions: [OverlayReaction(id: "r", sender: "B", glyph: "x", arrival: 0)], now: 600)
        XCTAssertFalse(R.hasContent(f.effective(regions: OverlayRegions(chat: nil, reactions: boxRect))))
    }
}

private extension Double {
    func rounded(toPlaces n: Int) -> Double { let m = pow(10.0, Double(n)); return (self * m).rounded() / m }
}
