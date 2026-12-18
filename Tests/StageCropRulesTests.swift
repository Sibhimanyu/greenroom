import XCTest

final class StageCropRulesTests: XCTestCase {
    func testPlausibleRectPasses() {
        let r = StageCropRules.validated(x: 0, y: 0.035, w: 1, h: 0.93)
        XCTAssertEqual(r.minY, 0.035, accuracy: 1e-9)
        XCTAssertEqual(r.height, 0.93, accuracy: 1e-9)
    }
    func testClampsIntoFrame() {
        let r = StageCropRules.validated(x: -0.1, y: 0.1, w: 1.5, h: 0.5)
        XCTAssertEqual(r.minX, 0); XCTAssertEqual(r.maxX, 1)
    }
    func testTinyOrBadIsFullFrame() {
        XCTAssertEqual(StageCropRules.validated(x: 0.4, y: 0.4, w: 0.1, h: 0.1), StageCropRules.full)
        XCTAssertEqual(StageCropRules.validated(x: .nan, y: 0, w: 1, h: 1), StageCropRules.full)
        XCTAssertEqual(StageCropRules.validated(x: 0, y: 0, w: 0.999, h: 1), StageCropRules.full)
    }
    func testFullFrameHasNoPixelRect() {
        XCTAssertNil(StageCropRules.pixelRect(for: StageCropRules.full, in: CGRect(x: 0, y: 0, width: 1920, height: 1200)))
    }
    func testPixelRectFlipsToBottomLeftOrigin() {
        // 1920x1200 with 5% bars top and bottom: the picture is 1920x1080, 60 px up from the bottom.
        let unit = StageCropRules.validated(x: 0, y: 0.05, w: 1, h: 0.9)
        let r = StageCropRules.pixelRect(for: unit, in: CGRect(x: 0, y: 0, width: 1920, height: 1200))
        XCTAssertEqual(r, CGRect(x: 0, y: 60, width: 1920, height: 1080))
    }
    func testPillarbox() {
        let unit = StageCropRules.validated(x: 0.1, y: 0, w: 0.8, h: 1)
        let r = StageCropRules.pixelRect(for: unit, in: CGRect(x: 0, y: 0, width: 2000, height: 1000))
        XCTAssertEqual(r, CGRect(x: 200, y: 0, width: 1600, height: 1000))
    }
    func testParsesCropMessage() {
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"crop","x":0,"y":0.05,"w":1,"h":0.9}"#),
                       .crop(CGRect(x: 0, y: 0.05, width: 1, height: 0.9)))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"crop","x":0,"y":0,"w":1,"h":1}"#), .crop(StageCropRules.full))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"crop"}"#), .crop(StageCropRules.full))
    }
}
