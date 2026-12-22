import XCTest

final class LabStreamQualityTests: XCTestCase {
    private let suite = "LabStreamQualityTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testSettings() {
        let auto = LabStreamQuality.auto.settings, sharp = LabStreamQuality.sharp.settings, smooth = LabStreamQuality.smooth.settings
        XCTAssertEqual(auto, .init(fps: 30, maxWidth: 1920, bitrate: 8_000_000), "what a session asks for today")
        XCTAssertGreaterThan(sharp.bitrate, auto.bitrate)
        XCTAssertLessThan(sharp.fps, auto.fps)
        XCTAssertGreaterThan(sharp.maxWidth, auto.maxWidth)
        XCTAssertGreaterThan(smooth.fps, auto.fps)
        XCTAssertLessThan(smooth.maxWidth, auto.maxWidth)
        XCTAssertTrue(LabStreamQuality.allCases.allSatisfy { (1...60).contains($0.settings.fps) }, "the helper clamps outside this")
    }

    func testStoredPerMachine() {
        XCTAssertEqual(LabStreamQuality.stored(machine: "a", in: defaults), .auto)
        LabStreamQuality.sharp.store(machine: "a", in: defaults)
        LabStreamQuality.smooth.store(machine: "b", in: defaults)
        XCTAssertEqual(LabStreamQuality.stored(machine: "a", in: defaults), .sharp)
        XCTAssertEqual(LabStreamQuality.stored(machine: "b", in: defaults), .smooth)
        LabStreamQuality.auto.store(machine: "a", in: defaults)
        XCTAssertNil(defaults.object(forKey: LabStreamQuality.key(machine: "a")))
        defaults.set("nonsense", forKey: LabStreamQuality.key(machine: "b"))
        XCTAssertEqual(LabStreamQuality.stored(machine: "b", in: defaults), .auto)
    }

    private let main = LabDisplayInfo(id: 1, name: "Built-in", size: CGSize(width: 1470, height: 956), scale: 2)
    private let other = LabDisplayInfo(id: 2, name: "Dell", size: CGSize(width: 1920, height: 1080), scale: 1)

    func testThePickerNeedsTwoDisplays() {
        XCTAssertFalse(LabDisplayRules.showsPicker([]))
        XCTAssertFalse(LabDisplayRules.showsPicker([main]))
        XCTAssertTrue(LabDisplayRules.showsPicker([main, other]))
    }

    func testSelectedDisplay() {
        XCTAssertNil(LabDisplayRules.selected(nil, in: []))
        XCTAssertEqual(LabDisplayRules.selected(nil, in: [main, other]), 1)
        XCTAssertEqual(LabDisplayRules.selected(2, in: [main, other]), 2)
        XCTAssertEqual(LabDisplayRules.selected(2, in: [main]), 1, "unplugged")
    }

    func testDisplayTitleIsInPixels() {
        XCTAssertEqual(main.menuTitle, "Built-in (2940 \u{00D7} 1912)")
    }
}
