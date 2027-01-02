import XCTest

/// The layout pages (plans/rooms/briefs/jan-2-layout-pages-tidy.md): every ready-made layout is always listed, the two
/// new ones, what is said while one has nothing of its own to show, and the reactions row's words.
final class RoomLayoutPagesTests: XCTestCase {
    private typealias R = RoomRecordingViewRules
    private let all = ["Auto", "Just me", "Active speaker", "Side by side", "Gallery", "Screen only", "Screen + speaker",
                       "Screen + me", "Me in the corner"]

    private func titles(chosen: RoomRecordingMode? = nil, audience: [R.Tile]? = nil) -> [String] {
        let offer = R.offer(chosen: chosen, audience: audience)
        return R.inOrder(offer.cards, own: offer.own).map(\.title)
    }

    // MARK: Listed

    /// Alone, with someone or with a screen: who is here is not asked.
    func testEveryReadyMadeOneIsAlwaysListed() {
        XCTAssertEqual(titles(), all)
        XCTAssertEqual(titles(chosen: .everyone), all)
        XCTAssertEqual(titles(audience: []), ["Same as audience screen"] + all)
        XCTAssertEqual(titles(chosen: .audience), ["Same as audience screen"] + all)
    }

    func testBothAudienceListsAreTheSame() {
        func cards(separate: Bool, questions: Bool, picture: String?) -> [String] {
            RoomAudienceLayouts.cards(chosen: .room, own: [],
                                      never: RoomAudienceLayouts.never(separate: separate, questions: questions),
                                      picture: picture).map(\.title)
        }
        XCTAssertEqual(cards(separate: false, questions: false, picture: nil),
                       ["Same as the room", "Auto", "Screen", "Screen + chat", "Screen + people", "People", "Chat"])
        XCTAssertEqual(cards(separate: true, questions: true, picture: "a1"),
                       ["Same as the room", "Auto", "Same as recording", "Screen", "Screen + chat", "Screen + people",
                        "People", "Chat", "Questions", "Picture", "Picture + chat"])
    }

    // MARK: The two new ones

    func testTheNewWordsAreKeptAndAnUnknownOneIsAuto() {
        XCTAssertEqual(RoomRecordingMode.screenAndMe.kept, "screenAndMe")
        XCTAssertEqual(RoomRecordingMode.meCorner.kept, "meCorner")
        XCTAssertEqual(RoomRecordingMode(kept: "screenAndMe"), .screenAndMe)
        XCTAssertEqual(RoomRecordingMode(kept: "meCorner"), .meCorner)
        XCTAssertEqual(RoomRecordingMode(kept: "someLaterLayout"), .auto)
        XCTAssertTrue(RoomRecordingMode.screenAndMe.needsScreen)
        XCTAssertTrue(RoomRecordingMode.meCorner.needsScreen)
    }

    func testScreenAndMeStandsYouInTheColumn() {
        let places = RoomReadyLayouts.places(.screenAndMe, screen: true, others: 2)
        XCTAssertEqual(places.map(\.role), [.screen, .me])
        XCTAssertEqual(places[0].rect, RoomStageLook.screenArea)
        XCTAssertEqual(places[1].rect, RoomStageLook.column(1)[0])
    }

    func testMeInTheCornerIsSmallOverTheWholeScreen() {
        let places = RoomReadyLayouts.places(.meCorner, screen: true, others: 2)
        XCTAssertEqual(places.map(\.role), [.screen, .me])
        XCTAssertEqual(places[0].rect, RoomStageLook.inside)
        let me = places[1].rect, inside = RoomStageLook.inside
        XCTAssertEqual(me.width / me.height, 16.0 / 9, accuracy: 0.001)
        XCTAssertLessThan(me.width, inside.width / 4)
        XCTAssertEqual(me.maxX, inside.maxX - RoomStageLook.gap, accuracy: 0.001)
        XCTAssertEqual(me.maxY, inside.maxY - RoomStageLook.gap, accuracy: 0.001)
        XCTAssertEqual(places[1].shape, .rounded)
    }

    /// The same picture tick after tick, or the boxes would start their move again every frame.
    func testANewOneIsDrawnTheSameEveryTick() {
        for mode in [RoomRecordingMode.screenAndMe, .meCorner] {
            var auto = RoomAuto()
            var inputs = RoomAuto.Inputs()
            inputs.others = [1]
            inputs.screen = true
            inputs.mode = mode
            let first = auto.step(inputs, now: 0).picture
            XCTAssertEqual(auto.step(inputs, now: 1).picture, first)
            XCTAssertEqual(first.shown, [SpeakerDwell.owner])
            inputs.screen = false
            XCTAssertEqual(auto.step(inputs, now: 2).sentence, RoomAuto.waitsForScreen)
        }
    }

    func testTheNewOnesAreSaid() {
        for (words, value) in [("record the screen and me", "screenAndMe"), ("record me in the corner of the screen", "meCorner"),
                               ("record the screen and the speaker", "screenAndSpeaker")] {
            XCTAssertEqual(RoomWordRules.heard(words)[.recordingShows], value, words)
        }
    }

    // MARK: Nothing of its own to show yet

    func testTheLineUnderThePicture() {
        let join = "Shows you until someone joins.", share = "Shows you until something is shared."
        let alone = R.Facts(), company = R.Facts(others: 2), screen = R.Facts(screen: true)
        func line(_ mode: RoomRecordingMode, _ facts: R.Facts) -> String? { R.waiting(mode, facts: facts) }
        for mode: RoomRecordingMode in [.activeSpeaker, .sideBySide, .everyone] {
            XCTAssertEqual(line(mode, alone), join, "\(mode)")
            XCTAssertNil(line(mode, company), "\(mode)")
        }
        for mode: RoomRecordingMode in [.screenOnly, .screenAndSpeaker, .screenAndMe, .meCorner] {
            XCTAssertEqual(line(mode, alone), share, "\(mode)")
            XCTAssertNil(line(mode, screen), "\(mode)")
            XCTAssertEqual(line(mode, company), RoomAuto.waitsForScreen, "\(mode)")
        }
        XCTAssertNil(line(.auto, alone))
        XCTAssertNil(line(.justMe, alone))
    }

    func testTheAudienceScreenSaysWhatItWaitsFor() {
        var facts = RoomAudienceFacts()
        facts.people = true
        func line(_ parts: Set<RoomAudiencePart>) -> String? {
            RoomAudienceLayouts.waiting(.parts(parts), facts: facts, own: [])
        }
        XCTAssertEqual(line([.sharedScreen, .chat]), "Waits until something is shared.")
        XCTAssertEqual(line([.chat]), "Waits until someone joins.")
        XCTAssertNil(line([.people]))
        XCTAssertNil(RoomAudienceLayouts.waiting(.auto, facts: facts, own: []))
        facts.sharing = true
        facts.chat = true
        XCTAssertNil(line([.sharedScreen, .chat]))
    }

    // MARK: Reactions

    func testTheReactionsRowsWords() {
        XCTAssertEqual(RoomShownReactions.chooseWords, "Choose the emoji")
        XCTAssertEqual(RoomShownReactions.standard.line, "👏 👍 ❤️ 😂 🎉")
        XCTAssertEqual(RoomShownReactions(list: []).line, "None")
        XCTAssertEqual(RoomShownReactions(list: ["👏"], everything: true).line, "Every emoji")
        XCTAssertEqual(RoomShownReactions(list: Array(repeating: "👏", count: 9)).line,
                       Array(repeating: "👏", count: 8).joined(separator: " ") + " \u{2026}")
    }

    /// One row, one way to make a layout, in every place.
    func testEveryPlaceUsesTheSameParts() throws {
        let rooms = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms")
        func source(_ file: String) throws -> String {
            try String(contentsOf: rooms.appendingPathComponent("\(file).swift"), encoding: .utf8)
        }
        for file in ["Recording/RoomRecordingPanel", "People/AudiencePanel", "After/RoomSettingsDisplays",
                     "After/RoomSettingsView"] {
            let text = try source(file)
            XCTAssertTrue(text.contains("RoomReactionsRow("), file)
            XCTAssertFalse(text.contains("Choose which"), file)
        }
        for file in ["Recording/RoomRecordingPanel", "People/AudiencePanel", "People/DisplaysPanel",
                     "After/RoomSettingsAudience", "After/RoomSettingsView", "After/RoomSettingsPeopleSee"] {
            let text = try source(file)
            XCTAssertTrue(text.contains("make: {"), file)
            XCTAssertFalse(text.contains("RoomLayoutFoot"), file)
        }
    }
}
