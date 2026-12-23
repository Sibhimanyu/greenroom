import XCTest

/// When an old privacy entry is cleared, under which `tccutil` name, and where the drag tile goes.
final class HelperPermissionResetTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testOnlyTheSwitchPermissionsHaveATccutilName() {
        XCTAssertEqual(SetupPermission.allCases.map(PermissionResetRules.service), [nil, nil, "ScreenCapture", "Accessibility", "ListenEvent"])
        XCTAssertEqual(PermissionResetRules.arguments(.accessibility, bundleID: "a.b"), ["reset", "Accessibility", "a.b"])
        XCTAssertNil(PermissionResetRules.arguments(.camera, bundleID: "a.b"))
    }

    private func should(_ p: SetupPermission, here: HelperPermissions = .init(), fresh: HelperPermissions? = .init(), lastReset: Date? = nil) -> Bool {
        PermissionResetRules.shouldReset(p, here: here, fresh: fresh, lastReset: lastReset, now: now)
    }

    func testResetOnlyWhenNotGranted() {
        XCTAssertTrue(should(.accessibility))
        XCTAssertFalse(should(.accessibility, here: HelperPermissions(accessibility: true)))
        XCTAssertFalse(should(.screen, fresh: HelperPermissions(screen: true)), "switched on, waiting for a restart")
        XCTAssertFalse(should(.inputMonitoring, fresh: HelperPermissions(input: true)))
        XCTAssertFalse(should(.accessibility, fresh: nil), "not known, so left alone")
        XCTAssertFalse(should(.camera))
        XCTAssertFalse(should(.microphone))
    }

    func testNotTwiceInARow() {
        XCTAssertFalse(should(.accessibility, lastReset: now.addingTimeInterval(-10)))
        XCTAssertTrue(should(.accessibility, lastReset: now.addingTimeInterval(-31)))
    }

    func testTheTileSitsBesideSettings() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875), size = CGSize(width: 260, height: 180)
        XCTAssertEqual(DragTileRules.origin(size: size, settings: CGRect(x: 300, y: 200, width: 700, height: 500), screen: screen), CGPoint(x: 1012, y: 200))
        XCTAssertEqual(DragTileRules.origin(size: size, settings: CGRect(x: 600, y: 200, width: 700, height: 500), screen: screen), CGPoint(x: 328, y: 200))
        XCTAssertEqual(DragTileRules.origin(size: size, settings: CGRect(x: 100, y: 0, width: 1300, height: 800), screen: screen), CGPoint(x: 590, y: 12))
        XCTAssertEqual(DragTileRules.origin(size: size, settings: nil, screen: screen), CGPoint(x: 590, y: 12))
        XCTAssertEqual(DragTileRules.appKitRect(fromWindowList: CGRect(x: 10, y: 100, width: 700, height: 500), mainScreenHeight: 900),
                       CGRect(x: 10, y: 300, width: 700, height: 500))
    }

    func testTheTileSaysWhereTheAppIs() {
        XCTAssertEqual(DragTileRules.location(of: URL(fileURLWithPath: "/usr/local/libexec/greenroomlab/GreenroomLabHelper.app")),
                       "It is in /usr/local/libexec/greenroomlab.")
    }

    func testTheTileIsOfferedForListsThatTakeADrop() {
        XCTAssertEqual(SetupPermission.allCases.filter(DragTileRules.offered), [.screen, .accessibility, .inputMonitoring])
    }
}
