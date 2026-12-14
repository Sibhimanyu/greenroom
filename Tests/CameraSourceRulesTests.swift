import XCTest

// Spec: studio-recording R36, camera sources and camera slots.
final class CameraSourceRulesTests: XCTestCase {
    private func src(_ id: String, _ kind: CameraSourceKind = .external) -> CameraSource { CameraSource(id: id, name: id, kind: kind) }

    // Spec: studio-recording R36.1
    func testDevicesAreClassifiedByTypeAndName() {
        XCTAssertEqual(CameraSourceRules.classify(deviceTypeRaw: "AVCaptureDeviceTypeBuiltInWideAngleCamera", name: "FaceTime HD Camera"), .builtIn)
        XCTAssertEqual(CameraSourceRules.classify(deviceTypeRaw: "AVCaptureDeviceTypeContinuityCamera", name: "Sam\u{2019}s iPhone Camera"), .continuity)
        XCTAssertEqual(CameraSourceRules.classify(deviceTypeRaw: "AVCaptureDeviceTypeExternal", name: "Logitech C920"), .external)
        XCTAssertEqual(CameraSourceRules.classify(deviceTypeRaw: "AVCaptureDeviceTypeDeskViewCamera", name: "Desk View Camera"), .deskView)
        XCTAssertEqual(CameraSourceRules.classify(deviceTypeRaw: "AVCaptureDeviceTypeExternal", name: "Desk View Camera"), .deskView)
    }

    // Spec: studio-recording R36.1
    func testTheWiFiPlaceholderIsHiddenUntilAProviderExists() {
        let all = [src("a", .builtIn), src("wifi", .phoneOverWiFi), src("b", .continuity)]
        XCTAssertEqual(CameraSourceRules.listed(all, hasWiFiProvider: false).map(\.id), ["a", "b"])
        XCTAssertEqual(CameraSourceRules.listed(all, hasWiFiProvider: true).map(\.id), ["a", "wifi", "b"])
        XCTAssertFalse(CameraSourceKind.phoneOverWiFi.isDevice)
    }

    // Spec: studio-recording R36.1
    func testTheListHasNoDuplicates() {
        XCTAssertEqual(CameraSourceRules.listed([src("a"), src("a")], hasWiFiProvider: false).count, 1)
    }

    // MARK: Roles

    // Spec: studio-recording R36.1
    func testASavedDesignThatSaysMeStillDecodesAsMyCamera() throws {
        let json = #"{"id":"x","name":"A","boxes":[{"id":"b","role":"me","rect":{"x":0,"y":0,"w":0.5,"h":1},"radius":0,"border":false,"fit":"fill","nameChip":false}],"background":{"kind":"colour","colour":"ink"},"locked":false}"#
        let d = try JSONDecoder().decode(ShotDesign.self, from: Data(json.utf8))
        XCTAssertEqual(d.boxes.first?.role, .myCamera)
        XCTAssertTrue(String(data: try JSONEncoder().encode(d), encoding: .utf8)!.contains("\"myCamera\""))
    }

    // Spec: studio-recording R36.1
    func testAnUnknownRoleStillFailsToDecode() {
        XCTAssertThrowsError(try JSONDecoder().decode(ShotRole.self, from: Data("\"nobody\"".utf8)))
    }

    private func design(_ roles: [ShotRole]) -> ShotDesign {
        ShotDesign(name: "d", boxes: roles.map { ShotBox(role: $0, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5)) })
    }

    // Spec: studio-recording R36.3
    func testRecordModeDesignsUseOnlyRolesThatExistWithoutAMeeting() {
        XCTAssertTrue(design([.myScreen, .myCamera]).isForRecordMode)
        XCTAssertTrue(design([.myCamera, .chat]).isForRecordMode, "an overlay box is ignored: overlays are off in Record mode")
        XCTAssertFalse(design([.myCamera, .activeSpeaker]).isForRecordMode)
        XCTAssertFalse(design([.chat]).isForRecordMode)
        XCTAssertFalse(design([.share]).isForRecordMode)
    }
}
