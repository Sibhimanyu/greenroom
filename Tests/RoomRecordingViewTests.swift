import XCTest

final class RoomRecordingViewTests: XCTestCase {
    private func model() -> RoomModel { RoomModel(room: SavedRoom(name: "A")) }

    func testThePanelTakesTheCardsPlaceOnlyWhenNothingElseIsAskedFor() {
        var m = model()
        XCTAssertNil(m.card)
        m.separate = RoomRecordingView()
        XCTAssertEqual(m.card, .recordingView)
        m.cardOpen = true
        XCTAssertEqual(m.card, .people)
        m.cardOpen = false
        m.separate?.isOut = true
        XCTAssertNil(m.card)
    }

    /// Day 22: only a take that will not look like the room takes the count down's picture.
    func testTheCountDownShowsTheTakeOnlyWhenItDiffers() {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        let table: [(Int?, Bool?, Bool)] = [(3, true, true), (3, false, false), (3, nil, false), (nil, true, false)]
        for (seconds, differs, shows) in table {
            m.countdown = seconds
            m.separate = differs.map { RoomRecordingView(differs: $0) }
            XCTAssertEqual(m.countsDownToAnotherPicture, shows, "\(String(describing: seconds)) \(String(describing: differs))")
        }
    }

    func testScreenAndSpeakerIsOfferedOnlyWithAScreen() {
        let without = RoomRecordingViewRules.cards(screen: false).map(\.mode)
        XCTAssertEqual(without, [.auto, .activeSpeaker, .sideBySide, .everyone])
        let with = RoomRecordingViewRules.cards(screen: true).map(\.mode)
        XCTAssertEqual(with, [.auto, .activeSpeaker, .screenAndSpeaker, .sideBySide, .everyone])
    }

    func testEveryDrawingKeepsItsTilesInsideAndApart() {
        for screen in [false, true] {
            for card in RoomRecordingViewRules.cards(screen: screen) {
                for (i, tile) in card.tiles.enumerated() {
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(tile.rect), card.title)
                    for other in card.tiles.dropFirst(i + 1) { XCTAssertFalse(tile.rect.intersects(other.rect), card.title) }
                }
            }
        }
    }

    func testAPickIsNamed() {
        let people = [RoomRecordingView.Person(id: 7, name: "Maya")]
        XCTAssertEqual(RoomRecordingViewRules.title(.person(7), people: people), "Maya")
        XCTAssertEqual(RoomRecordingViewRules.title(.auto, people: people), "Auto")
    }

    /// Auto changes, so no arrangement stands for it: one mark, the same whatever is shared, and only Auto has it.
    func testAutoIsDrawnAsItsOwnMark() {
        for screen in [true, false] {
            for card in RoomRecordingViewRules.cards(screen: screen) + RoomRecordingViewRules.soloCards() {
                XCTAssertEqual(card.tiles.contains(where: \.isAuto), card.mode == .auto, card.title)
            }
            XCTAssertEqual(RoomRecordingViewRules.cards(screen: screen)[0].tiles.count, 1)
        }
    }

    func testTypedWordsUnderstandTheStandardParts() {
        func who(_ said: String) -> [RoomLayoutWish.Who] { RoomWordRules.heard(said).layout.map(\.who) }
        XCTAssertEqual(who("Record the second speaker on the right"), [.person2])
        XCTAssertEqual(who("Record participants at the bottom"), [.everyone])
        XCTAssertEqual(who("Record the chat on the right"), [.chat])
        XCTAssertEqual(who("Record the question at the bottom"), [.question])
    }

    func testAChatBubbleIsRoundedAndDrawn() throws {
        let wish = RoomLayoutWish(parts: [.init(who: .chat, at: .bottomRight, shape: .circle),
                                          .init(who: .question, at: .topLeft)])
        let layout = try wish.layout(name: "n", id: "i").get()
        XCTAssertEqual(layout.parts.map(\.drawnShape), [.rounded, .rounded])
        XCTAssertEqual(RoomRecordingViewRules.card(layout).tiles.count, 2)
    }
}
