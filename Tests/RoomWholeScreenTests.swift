import CoreImage
import XCTest

/// Greenroom Rooms shows a presenter's screen whole: a page's `crop` (an old one left open in a tab) changes nothing.
final class RoomWholeScreenTests: XCTestCase {
    private func shown(crop text: String?) throws -> CGRect {
        let feed = PresentationFeed.shared
        feed.reset()
        addTeardownBlock { PresentationFeed.shared.reset() }
        feed.presenterHello()
        if let text {
            guard case .crop(let rect) = StageControlMessage.parse(text) else { XCTFail("not read as a crop"); return .zero }
            XCTAssertNotEqual(rect, StageCropRules.full)
            feed.setPresenterCrop(rect)
        }
        feed.offerFrame(CIImage(color: CIColor(red: 1, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 1512, height: 982)))
        return try XCTUnwrap(feed.latestPicture().image).extent
    }

    func testACropFromAPageLeavesTheWholeFrame() throws {
        XCTAssertFalse(AppIdentity.edgeRemovalEnabled)
        let whole = try shown(crop: nil)
        XCTAssertEqual(try shown(crop: #"{"type":"crop","x":0,"y":0.0673,"w":1,"h":0.8661}"#), whole)
    }
}
