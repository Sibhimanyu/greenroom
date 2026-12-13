import XCTest

/// What is left of the camera piece (studio-recording R54): the share key, and the old bubble keys that are only removed.
final class LayoutCameraTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "layout-camera-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testTheOldBubbleKeysAreTheSevenTheAppWrote() {
        XCTAssertEqual(Set(LayoutCamera.oldBubbleKeys),
                       ["webcamShape", "bubbleWidthFraction", "bubbleRightInset", "bubbleBottomInset",
                        "cutoutHeightFraction", "cutoutRightInset", "backgroundRemoval"])
    }

    func testTheShareKeepsItsKeyAndAnAppReadsAsTheWholeScreen() throws {
        let d = defaults()
        var s = ShareTarget(); s.kind = .app
        d.set(try JSONEncoder().encode(s), forKey: LayoutCamera.shareDefaultsKey)
        XCTAssertEqual(LayoutCamera.globalShare(from: d).kind, .display)
        XCTAssertEqual(LayoutCamera.globalShare(from: defaults()), ShareTarget())
    }
}
