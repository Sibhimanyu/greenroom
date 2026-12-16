import XCTest

final class CardOwnerRulesTests: XCTestCase {
    typealias R = CardOwnerRules

    private func every() -> [(open: Bool, picture: R.Picture)] {
        var pictures: [R.Picture] = [.none, .statusCard, .macSlide, .ownSlide]
        pictures += R.ShareKind.allCases.map { R.Picture.presenterVideo($0) }
        return [true, false].flatMap { open in pictures.map { (open, $0) } }
    }

    func testCardsAreOnTopEvenWithNoPictureOrAStoppedPresentation() {
        for open in [true, false] {
            for p in [R.Picture.none, .statusCard] {
                let d = R.decide(projectorOpen: open, picture: p)
                XCTAssertTrue(d.macDraws); XCTAssertFalse(d.pageDraws); XCTAssertEqual(d.note, open ? nil : .roomWaitsForPresenter)
                XCTAssertNil(R.decide(projectorOpen: open, picture: p, cardsShown: false).note)
            }
        }
    }

    func testPDFSlideMacAlwaysDrawsAndThePageOnlyWithTheProjectorClosed() {
        XCTAssertEqual(R.decide(projectorOpen: true, picture: .macSlide), R.Decision(macDraws: true, pageDraws: false, note: nil))
        XCTAssertEqual(R.decide(projectorOpen: false, picture: .macSlide), R.Decision(macDraws: true, pageDraws: true, note: nil))
    }

    func testOwnSlideNeverGoesToThePageAndSaysWhyWhenTheRoomWatchesTheLaptop() {
        XCTAssertEqual(R.decide(projectorOpen: true, picture: .ownSlide), R.Decision(macDraws: true, pageDraws: false, note: nil))
        XCTAssertEqual(R.decide(projectorOpen: false, picture: .ownSlide),
                       R.Decision(macDraws: true, pageDraws: false, note: .ownSlideRoomShowsLaptop))
    }

    func testOwnSlideOnAPageThatShowsItIsOneCopyInTheRecordingAndOneOnThePageUnlessTheProjectorIsOpen() {
        // The Mac always draws its own copy (recording, Projector); the page draws the room's copy over the slide it shows.
        XCTAssertEqual(R.decide(projectorOpen: true, picture: .ownSlide, pageShowsSlide: true), R.Decision(macDraws: true, pageDraws: false, note: nil))
        XCTAssertEqual(R.decide(projectorOpen: false, picture: .ownSlide, pageShowsSlide: true), R.Decision(macDraws: true, pageDraws: true, note: nil))
        for open in [true, false] {   // a page that cannot show it: as before
            XCTAssertEqual(R.decide(projectorOpen: open, picture: .ownSlide, pageShowsSlide: false), R.decide(projectorOpen: open, picture: .ownSlide))
        }
    }

    func testGreenroomTabFollowsTheProjector() {
        XCTAssertEqual(R.decide(projectorOpen: true, picture: .presenterVideo(.greenroomTab)), R.Decision(macDraws: true, pageDraws: false, note: nil))
        XCTAssertEqual(R.decide(projectorOpen: false, picture: .presenterVideo(.greenroomTab)), R.Decision(macDraws: false, pageDraws: true, note: nil))
    }

    func testOtherTabScreenAndUnknownAlwaysTheMacNeverThePage() {
        let notes: [R.ShareKind: R.Note] = [.otherTab: .roomMissesOtherTab, .screen: .roomMissesScreen, .unknown: .roomMissesUnknown]
        for (kind, note) in notes {
            XCTAssertEqual(R.decide(projectorOpen: true, picture: .presenterVideo(kind)), R.Decision(macDraws: true, pageDraws: false, note: nil))
            XCTAssertEqual(R.decide(projectorOpen: false, picture: .presenterVideo(kind)), R.Decision(macDraws: true, pageDraws: false, note: note))
        }
    }

    func testRoomScreenBothDrawBecauseThePagesCardsAreOnTheOtherDisplay() {
        for open in [true, false] {
            let d = R.decide(projectorOpen: open, picture: .presenterVideo(.roomScreen))
            XCTAssertEqual(d, R.Decision(macDraws: true, pageDraws: true, note: nil))
            XCTAssertTrue(R.cardInVideoOnce(d, kind: .roomScreen))
        }
    }

    func testACameraOnlyShotSaysTheCardIsNotInTheRecording() {
        let d = R.decide(projectorOpen: true, picture: .macSlide, cardsShown: true, screenInShot: false)
        XCTAssertEqual(d.note, .notInThisShot)
        XCTAssertNil(R.decide(projectorOpen: true, picture: .macSlide, cardsShown: false, screenInShot: false).note)
        XCTAssertNil(R.decide(projectorOpen: true, picture: .macSlide, cardsShown: true, screenInShot: true).note)
    }

    func testInEveryCombinationTheCardIsInTheRecordingOnceNeverTwice() {
        for (open, picture) in every() {
            for cards in [true, false] {
                let d = R.decide(projectorOpen: open, picture: picture, cardsShown: cards)
                if case .presenterVideo(let kind) = picture {
                    XCTAssertFalse(d.macDraws && d.pageDraws && kind == .greenroomTab, "\(open) \(picture)")
                    XCTAssertTrue(R.cardInVideoOnce(d, kind: kind), "\(open) \(picture)")
                }
                // The page never draws while the Mac does, over a picture the page can end up in.
                if d.pageDraws, case .presenterVideo(let kind) = picture { XCTAssertTrue(kind == .greenroomTab || kind == .roomScreen) }
                if case .macSlide = picture { XCTAssertTrue(d.macDraws) }
                if case .none = picture { XCTAssertFalse(d.pageDraws) }
                // "Those are master" (owner, 2026-12-16): the recording has the card over every picture.
                if case .presenterVideo = picture {} else { XCTAssertTrue(d.macDraws, "\(open) \(picture)") }
            }
        }
    }

    func testShareKindWords() {
        XCTAssertEqual(R.ShareKind(wire: "greenroomTab"), .greenroomTab)
        XCTAssertEqual(R.ShareKind(wire: "otherTab"), .otherTab)
        XCTAssertEqual(R.ShareKind(wire: "screen"), .screen)
        XCTAssertEqual(R.ShareKind(wire: "roomScreen"), .roomScreen)
        for w in ["pdf", "none", "", "x"] { XCTAssertEqual(R.ShareKind(wire: w), .unknown) }
    }
}
