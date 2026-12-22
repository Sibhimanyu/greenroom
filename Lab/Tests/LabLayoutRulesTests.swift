import XCTest

final class LabLayoutRulesTests: XCTestCase {
    func testCameraInsetCornersAndNearest() {
        let pic = CGRect(x: 0, y: 0, width: 400, height: 225)
        let br = LabCameraInsetRules.rect(in: pic, cameraAspect: 4.0 / 3, corner: .bottomRight)
        let tl = LabCameraInsetRules.rect(in: pic, cameraAspect: 4.0 / 3, corner: .topLeft)
        XCTAssertEqual(br.width, 96, accuracy: 0.001)
        XCTAssertGreaterThan(br.minX, pic.midX); XCTAssertLessThan(br.maxX, pic.maxX)
        XCTAssertLessThan(tl.maxX, pic.midX); XCTAssertGreaterThanOrEqual(tl.minY, pic.minY)
        XCTAssertEqual(LabCameraInsetRules.nearestCorner(to: CGPoint(x: 30, y: 20), in: pic), .topLeft)
        XCTAssertEqual(LabCameraInsetRules.nearestCorner(to: CGPoint(x: 380, y: 20), in: pic), .topRight)
        XCTAssertEqual(LabCameraInsetRules.nearestCorner(to: CGPoint(x: 30, y: 200), in: pic), .bottomLeft)
        XCTAssertEqual(LabCameraInsetRules.nearestCorner(to: CGPoint(x: 380, y: 200), in: pic), .bottomRight)
        // The default (bottom right) matches the older fixed rule.
        let old = LabGeometryRules.cameraRect(in: pic, cameraAspect: 4.0 / 3)
        XCTAssertEqual(br.minX, old.minX, accuracy: 0.001); XCTAssertEqual(br.minY, old.minY, accuracy: 0.001)
    }

    func testSpeakingBars() {
        XCTAssertTrue(LabTileSpeechRules.isSpeaking(level: 0.5))
        XCTAssertFalse(LabTileSpeechRules.isSpeaking(level: 0.1))
        XCTAssertEqual(LabTileSpeechRules.barHeights(speaking: false, phase: 3), [3, 3, 3])
        XCTAssertEqual(LabTileSpeechRules.barHeights(speaking: true, phase: 0).count, 3)
        XCTAssertNotEqual(LabTileSpeechRules.barHeights(speaking: true, phase: 0), LabTileSpeechRules.barHeights(speaking: true, phase: 1))
    }
}
