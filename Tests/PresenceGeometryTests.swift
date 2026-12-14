import XCTest

/// The camera's place in the picture, kept for old recordings' layers (studio-recording R54).
final class PresenceGeometryTests: XCTestCase {
    // R54: the shipped box is the one standard corner (ShotStandard.cornerCamera: bottom right, a quarter wide).
    // Spec: studio-recording R71.5 (intended change: the margin is ShotStandard's 0.02 / 0.0356, was 0.025 / 0.044).
    func testTheDefaultBoxIsTheStandardCorner() {
        let r = PresenceGeometry.cameraRect(for: PresenceBox(), aspect: 16.0 / 9, canvas: PresenceGeometry.defaultCanvas)
        XCTAssertEqual(r.width, 480, accuracy: 1)
        XCTAssertEqual(r.height, 270, accuracy: 1)
        XCTAssertEqual(r.minX, ShotStandard.cornerCamera.x * 1920, accuracy: 1)
        XCTAssertEqual(r.minY, ShotStandard.cornerCamera.y * 1080, accuracy: 1)
        XCTAssertEqual(r.minX, 0.73 * 1920, accuracy: 1)
    }

    func testABoxIsSlidInsideItsBounds() {
        let bounds = CGRect(x: 100, y: 0, width: 1000, height: 1080)
        let r = PresenceGeometry.cameraRect(for: PresenceBox(), aspect: 16.0 / 9, canvas: PresenceGeometry.defaultCanvas, bounds: bounds)
        XCTAssertLessThanOrEqual(r.maxX, bounds.maxX + 0.5)
        XCTAssertGreaterThanOrEqual(r.minX, bounds.minX)
    }
}
