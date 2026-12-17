import XCTest

final class QuestionPlacementRulesTests: XCTestCase {
    typealias P = QuestionPlacement

    func testTheBandIsMarginCardAndGap() {
        XCTAssertEqual(P.band(cardHeight: 216, pictureHeight: 1080), 0.05 + 0.2, accuracy: 1e-9)
        XCTAssertEqual(P.band(cardHeight: 0, pictureHeight: 0), 0.05, accuracy: 1e-9, "no picture, no division by zero")
    }

    func testTheSlideFillsWhatIsLeftBelowTheCard() {
        let size = CGSize(width: 1920, height: 1080)
        let pose = P.slide(cardHeight: 216, pictureHeight: 1080)
        XCTAssertEqual(pose.scale, 0.75, accuracy: 1e-9)
        let r = P.slideRect(pose, size: size)
        XCTAssertEqual(r.midX, 960, accuracy: 1e-6, "centred")
        XCTAssertEqual(r.width / r.height, 1920.0 / 1080.0, accuracy: 1e-9, "aspect kept")
        XCTAssertEqual(r.minY, 0, accuracy: 1e-6, "it ends at the bottom edge")
        let card = P.cardRect(x: 18, w: 64, size: size, height: 216)
        XCTAssertGreaterThan(card.minY, r.maxY, "the slide's top (its title) is below the card")
        XCTAssertEqual(card.maxY, 1080 * 0.97, accuracy: 1e-6)
    }

    func testPresenceEasesBetweenFullAndMadeRoom() {
        XCTAssertEqual(P.slide(cardHeight: 200, pictureHeight: 1080, presence: 0), .full)
        let half = P.slide(cardHeight: 200, pictureHeight: 1080, presence: 0.5), full = P.slide(cardHeight: 200, pictureHeight: 1080)
        XCTAssertLessThan(half.scale, 1); XCTAssertGreaterThan(half.scale, full.scale)
        XCTAssertEqual(half.y, full.y / 2, accuracy: 1e-9)
        XCTAssertEqual(half.y + half.scale, 1, accuracy: 1e-9, "the bottom edge never moves")
    }

    func testATallerCardTakesMoreRoomButNeverAllOfIt() {
        XCTAssertLessThan(P.slide(cardHeight: 400, pictureHeight: 1080).scale, P.slide(cardHeight: 200, pictureHeight: 1080).scale)
        XCTAssertEqual(P.slide(cardHeight: 5000, pictureHeight: 1080).scale, P.minScale)
    }

    func testSlideTimelineMakesRoomWithTheCardAndGivesItBack() throws {
        var tl = CardsTimeline()
        let q = StageCards.Question(text: "Why?", name: "A")
        XCTAssertEqual(tl.frame(at: 10).room, 0)
        tl.setQuestion(q, at: 10, reduced: false, lineCount: { _ in 1 })
        XCTAssertEqual(tl.frame(at: 10).room, 0, accuracy: 1e-9)
        let mid = tl.frame(at: 10.28).room
        XCTAssertGreaterThan(mid, 0); XCTAssertLessThan(mid, 1)
        XCTAssertEqual(tl.frame(at: 11).room, 1, accuracy: 1e-9); XCTAssertEqual(tl.frame(at: 11).roomCard, q)
        tl.setQuestion(nil, at: 12, reduced: false, lineCount: { _ in 1 })
        XCTAssertLessThan(tl.frame(at: 12.13).room, 1); XCTAssertGreaterThan(tl.frame(at: 12.13).room, 0)
        XCTAssertEqual(tl.frame(at: 13).room, 0, accuracy: 1e-9)
        // Reduce Motion: no movement of the slide
        var r = CardsTimeline()
        r.setQuestion(q, at: 20, reduced: true, lineCount: { _ in 1 })
        XCTAssertEqual(r.frame(at: 20.01).room, 1)
        // a card the room already has: the slide is already made room for
        var s = CardsTimeline(); s.snap(question: q, join: nil)
        XCTAssertEqual(s.frame(at: 0).room, 1)
    }
}
