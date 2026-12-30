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

    // Spec: studio-recording R44.6 R149.1
    func testReactionsAreTheirOwnSwitchAndNeverChosenIsOff() {
        var s = OverlaySettings()
        XCTAssertTrue(s.isOff, "a host who never opens the panel gets today's recording")
        s.savedChatOn = true
        XCTAssertTrue(s.isOff, "R149.1: the old chat switch shows nothing by itself")
        XCTAssertFalse(s.reactionsOn, "and never turns reactions on")
        s.reactionsChosen = true
        XCTAssertTrue(s.reactionsOn)
        XCTAssertFalse(s.isOff)
        s.reactionsChosen = false
        XCTAssertFalse(s.reactionsOn)
    }

    // Spec: studio-recording R44.6
    func testTheOldCombinedValueMigratesSoNobodyLosesTheirState() {
        typealias S = OverlaySettings
        XCTAssertEqual(S.migratedReactions(saved: nil, chatOn: true), true, "reactions used to follow the chat")
        XCTAssertEqual(S.migratedReactions(saved: nil, chatOn: true), true)
        XCTAssertNil(S.migratedReactions(saved: nil, chatOn: false), "never chosen, no chat: still off")
        XCTAssertEqual(S.migratedReactions(saved: false, chatOn: true), false, "an explicit choice wins")
        XCTAssertEqual(S.migratedReactions(saved: true, chatOn: false), true)
        let migrated = S(savedChatOn: true, reactionsChosen: S.migratedReactions(saved: nil, chatOn: true))
        XCTAssertTrue(migrated.reactionsOn)
    }

    // Spec: studio-recording R44.6
    func testReactionsShowAsRowsWithTheChatOffAndTheChatShowsWithoutReactions() {
        let m = [msg("a", at: 9)], r = [OverlayReaction(id: "r", sender: "B", glyph: "x", arrival: 9)]
        let reactionsOnly = OverlayFrame(settings: OverlaySettings(reactionsChosen: true), messages: m, reactions: r, now: 10)
        XCTAssertTrue(R.hasContent(reactionsOnly))
        let chatOnly = OverlayFrame(settings: OverlaySettings(reactionsChosen: false, comments: true), messages: [], reactions: r, now: 10)
        XCTAssertFalse(R.hasContent(chatOnly), "a reaction with reactions off is nothing, whatever the chat")
    }

    // Spec: studio-recording R21.6
    func testTimelineFieldsNameTheStyle() {
        let s = OverlaySettings(savedChatOn: true, reactionsChosen: nil)
        XCTAssertEqual(s.timelineFields, ["reactions": "off"], "chat follows the scene (R149.1)")
    }

    // Spec: studio-recording R44.6
    func testTheOldChatStyleMigratesToOnOrOffAndWindowBecomesTheColumn() {
        XCTAssertFalse(OverlaySettings.migratedChatOn(savedStyle: nil))
        XCTAssertFalse(OverlaySettings.migratedChatOn(savedStyle: "off"))
        XCTAssertTrue(OverlaySettings.migratedChatOn(savedStyle: "liveComments"))
        XCTAssertTrue(OverlaySettings.migratedChatOn(savedStyle: "window"), "a Window user gets the comment column")
        XCTAssertEqual(OverlaySettings(savedChatOn: true).savedChatStyle, "liveComments")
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
        var f = OverlayFrame(settings: OverlaySettings(reactionsChosen: nil, comments: true),
                             messages: [], reactions: [], now: 10)
        XCTAssertFalse(R.hasContent(f))
        f.messages = [msg("a", at: 9)]
        XCTAssertTrue(R.hasContent(f))
        f.settings.comments = false
        XCTAssertFalse(R.hasContent(f), "off draws nothing however many messages")
        f.reactions = [OverlayReaction(id: "r", sender: "B", glyph: "x", arrival: 9)]
        f.settings.reactionsChosen = false
        XCTAssertFalse(R.hasContent(f))
        f.settings.reactionsChosen = true
        XCTAssertTrue(R.hasContent(f))
        f.settings.comments = true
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

    // MARK: R149 the Chat box is the chat

    private let boxRect = CGRect(x: 0, y: 0, width: 400, height: 600)

    // Spec: studio-recording R149.1 R149.2
    func testChatIsOnExactlyWhenTheSceneHasAChatBox() {
        for saved in [false, true] {
            let s = OverlaySettings(savedChatOn: saved).effective(regions: OverlayRegions(chat: boxRect))
            XCTAssertEqual(s.chatLook, .solid)
            XCTAssertFalse(s.comments)
            XCTAssertFalse(s.reactionsOn, "a Chat box says nothing about reactions")
            XCTAssertTrue(OverlaySettings(savedChatOn: saved).effective(regions: OverlayRegions()).isOff)
        }
        let over = OverlaySettings().effective(regions: OverlayRegions(chat: boxRect, chatSeeThrough: true))
        XCTAssertEqual(over.chatLook, .seeThrough)
        XCTAssertFalse(over.chatPanel)
        XCTAssertFalse(over.chatTicker)
    }

    // Spec: studio-recording R149.9
    func testTheReactionsSwitchAloneDecidesReactions() {
        XCTAssertTrue(OverlaySettings(reactionsChosen: true).effective(regions: OverlayRegions()).reactionsOn)
        XCTAssertFalse(OverlaySettings().effective(regions: OverlayRegions(reactions: boxRect)).reactionsOn)
        XCTAssertTrue(OverlaySettings(reactionsChosen: true).effective(regions: OverlayRegions()).reactionsRise)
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
        f.settings.chatLook = .solid
        XCTAssertTrue(R.hasContent(f), "the panel shows before the first message")
    }

    // Spec: studio-recording R133 R36.3
    func testWithoutAMeetingChatABoxShowsNothing() {
        let saved = OverlaySettings(savedChatOn: true, reactionsChosen: true)
        for mode in [SessionMode.record, .stage] {
            XCTAssertTrue(RecordModeRules.overlays(saved, mode: mode).effective(regions: OverlayRegions(chat: boxRect)).isOff)
        }
    }

    // Spec: studio-recording R149.3 R21.4
    func testHasContentForASeeThroughBoxAndAPanel() {
        let f = OverlayFrame(settings: OverlaySettings(), messages: [msg("a", at: 0)], reactions: [], now: 600)
        XCTAssertFalse(R.hasContent(f.effective(regions: OverlayRegions())), "no box")
        XCTAssertTrue(R.hasContent(f.effective(regions: OverlayRegions(chat: boxRect))))
        XCTAssertTrue(R.hasContent(f.effective(regions: OverlayRegions(chat: boxRect, chatSeeThrough: true))), "see-through keeps its messages")
        var empty = f; empty.messages = []
        XCTAssertFalse(R.hasContent(empty.effective(regions: OverlayRegions(chat: boxRect, chatSeeThrough: true))), "nothing before the first")
    }
}

private extension Double {
    func rounded(toPlaces n: Int) -> Double { let m = pow(10.0, Double(n)); return (self * m).rounded() / m }
}

/// Day 28: a room\u{2019}s reactions on the audience screen and the recording.
final class RoomFloatRulesTests: XCTestCase {
    func testATapFromOutsideATakeIsNeverInIt() {
        XCTAssertFalse(RoomFloatRules.inTake(came: 9, began: nil, paused: false), "nothing records")
        XCTAssertFalse(RoomFloatRules.inTake(came: 9.9, began: 10, paused: false), "just before Record")
        XCTAssertFalse(RoomFloatRules.inTake(came: 12, began: 10, paused: true), "in a pause")
        XCTAssertTrue(RoomFloatRules.inTake(came: 12, began: 10, paused: false))
        var floats = RoomFloats()
        floats.add(id: "a", emoji: "👏", at: 9.9)
        floats.add(id: "b", emoji: "👏", at: 10.4)
        XCTAssertEqual(floats.since(10).map(\.id), ["b"], "one still rising from before is not drawn")
        XCTAssertEqual(floats.risen.count, 2, "the screen keeps both")
    }

    func testThePreviewShowsAllWithNoTakeAndOnlyTheTakesInOne() {
        var floats = RoomFloats()
        floats.add(id: "a", emoji: "👏", at: 9.9)
        floats.add(id: "b", emoji: "👏", at: 10.4)
        XCTAssertEqual(floats.preview(began: nil, on: true).map(\.id), ["a", "b"], "no take, or stopped")
        XCTAssertEqual(floats.preview(began: nil, on: false), [], "the switch off")
        XCTAssertEqual(floats.preview(began: 10, on: true).map(\.id), ["b"], "Record clears what was up")
        XCTAssertEqual(floats.preview(began: 11, on: true), [])
    }

    private let canvas = CGSize(width: 1920, height: 1080)
    private var whole: CGRect { CGRect(origin: .zero, size: canvas) }

    private func made(_ count: Int, at: Double = 0) -> RoomFloats {
        var floats = RoomFloats()
        for i in 0..<count { floats.add(id: "r\(i)", emoji: "👏", at: at) }
        return floats
    }

    func testOneStartsEveryFifthOfASecondAndTheRestAreDropped() {
        let floats = made(40)
        XCTAssertEqual(floats.risen.count, 11)   // now, and ten that wait up to two seconds
        for (a, b) in zip(floats.risen, floats.risen.dropFirst()) { XCTAssertEqual(b.t - a.t, 0.2, accuracy: 0.0001) }
    }

    func testAFloodHasAboutFourteenUp() {
        var floats = RoomFloats()
        for i in 0..<2000 { floats.add(id: "r\(i)", emoji: "👏", at: Double(i) / 200) }
        XCTAssertEqual(RoomFloatRules.shown(floats.risen, at: 8, canvas: canvas, parts: .init()).count, 14)
    }

    func testPlacesComeFromTheIdAndStandApart() {
        let a = made(11), b = made(11)
        XCTAssertEqual(a, b)
        for (x, y) in zip(a.risen, a.risen.dropFirst()) {
            XCTAssertGreaterThanOrEqual(abs(x.u - y.u), RoomFloatRules.distance - 0.0001)
        }
        XCTAssertTrue(a.risen.allSatisfy { RoomFloatRules.places.contains($0.u) })
        XCTAssertGreaterThan(Set(a.risen.map { Int($0.u * 10) }).count, 4)
    }

    func testItRisesFromTheBottomFadesAndGoes() throws {
        let floats = made(1)
        func at(_ t: Double) -> RoomFloatRules.Drawn? {
            RoomFloatRules.shown(floats.risen, at: t, canvas: canvas, parts: .init()).first
        }
        let start = try XCTUnwrap(at(0.001)), middle = try XCTUnwrap(at(1)), late = try XCTUnwrap(at(2.7))
        XCTAssertGreaterThan(start.centre.y + start.size / 2, 1040)
        XCTAssertLessThan(start.opacity, 0.05)
        XCTAssertEqual(try XCTUnwrap(at(0.5)).opacity, 0.9, accuracy: 0.001)
        XCTAssertLessThan(late.opacity, 0.1)
        XCTAssertLessThan(late.centre.y, middle.centre.y)
        XCTAssertEqual(start.centre.y - late.centre.y, 0.45 * 1080, accuracy: 10)
        XCTAssertNil(at(2.81))
        XCTAssertTrue((0.058 * 0.85 * 1080...0.058 * 1.15 * 1080).contains(Double(start.size)))
    }

    private func assertClear(_ parts: RoomFloatParts, of taken: [CGRect], file: StaticString = #filePath, line: UInt = #line) {
        var floats = RoomFloats()
        for i in 0..<300 { floats.add(id: "x\(i)", emoji: "👏", at: Double(i) / 5) }
        var seen = 0
        for step in 0..<600 {
            for one in RoomFloatRules.shown(floats.risen, at: Double(step) / 10, canvas: canvas, parts: parts) {
                seen += 1
                let box = CGRect(x: one.centre.x - one.size / 2, y: one.centre.y - one.size / 2, width: one.size, height: one.size)
                XCTAssertFalse(taken.contains { $0.intersects(box) }, "over \(box)", file: file, line: line)
            }
        }
        XCTAssertGreaterThan(seen, 100, file: file, line: line)
    }

    func testNeverOverYourCameraOrTheChat() {
        let camera = CGRect(x: 1400, y: 700, width: 480, height: 320)
        assertClear(.init(content: [whole], cameras: [camera]), of: [camera])
        let share = CGRect(x: 24, y: 24, width: 1400, height: 1032), chat = CGRect(x: 1444, y: 24, width: 452, height: 1032)
        assertClear(.init(content: [share], words: [chat]), of: [chat])
        XCTAssertLessThanOrEqual(RoomFloatRules.lanes(canvas: canvas, parts: .init(content: [share], words: [chat])).free
            .map(\.upperBound).max() ?? 9999, share.maxX)
    }

    func testOnlyCamerasUsesGapsElseTheSides() {
        let two = [CGRect(x: 0, y: 270, width: 800, height: 540), CGRect(x: 1120, y: 270, width: 800, height: 540)]
        assertClear(.init(cameras: two), of: two)
        for parts in [RoomFloatParts(cameras: [whole]), RoomFloatParts(cameras: grid())] {
            let lanes = RoomFloatRules.lanes(canvas: canvas, parts: parts)
            XCTAssertEqual(lanes.free.count, 2)
            XCTAssertTrue(lanes.free.allSatisfy { $0.upperBound <= 0.12 * 1920 + 20 || $0.lowerBound >= 0.88 * 1920 - 20 })
        }
    }

    private func grid() -> [CGRect] {
        (0..<9).map { CGRect(x: 12 + CGFloat($0 % 3) * 636, y: 12 + CGFloat($0 / 3) * 356, width: 624, height: 344) }
    }

    func testReduceMotionOnlyFades() {
        let floats = made(1)
        let a = RoomFloatRules.shown(floats.risen, at: 0.3, canvas: canvas, parts: .init(), still: true)
        let b = RoomFloatRules.shown(floats.risen, at: 2, canvas: canvas, parts: .init(), still: true)
        XCTAssertEqual(a.first?.centre, b.first?.centre)
        XCTAssertNotEqual(a.first?.opacity, b.first?.opacity)
    }
}
