import XCTest

final class CardOwnerRulesTests: XCTestCase {
    typealias R = CardOwnerRules

    func testProjectorOpenTheMacDrawsOverEveryPictureButStatusCards() {
        XCTAssertTrue(R.macDraws(projectorOpen: true, picture: .presenterVideo))
        XCTAssertTrue(R.macDraws(projectorOpen: true, picture: .macSlide))
        XCTAssertTrue(R.macDraws(projectorOpen: true, picture: .ownSlide))
        XCTAssertFalse(R.macDraws(projectorOpen: true, picture: .statusCard))
        XCTAssertFalse(R.pageDraws(projectorOpen: true))
    }

    func testProjectorClosedThePageDrawsAndTheMacOnlyOverItsOwnPictures() {
        XCTAssertFalse(R.macDraws(projectorOpen: false, picture: .presenterVideo))
        XCTAssertTrue(R.macDraws(projectorOpen: false, picture: .macSlide))
        XCTAssertTrue(R.macDraws(projectorOpen: false, picture: .ownSlide))
        XCTAssertFalse(R.macDraws(projectorOpen: false, picture: .statusCard))
        XCTAssertTrue(R.pageDraws(projectorOpen: false))
    }
}
