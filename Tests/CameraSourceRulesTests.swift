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

    // Spec: studio-recording R36.1
    func testASlotsPickerLeavesOutTheOtherSlotsSource() {
        let all = [src("a"), src("b"), src("c")]
        func ids(_ slot: CameraSlot, c1: String?, c2: String?, list: [String] = [], on: Bool = false) -> [String] {
            CameraSourceRules.choices(for: slot, sources: all, camera1: c1, camera2: c2, switchList: list, switchEnabled: on).map(\.id)
        }
        XCTAssertEqual(ids(.camera1, c1: "a", c2: "b"), ["a", "c"])
        XCTAssertEqual(ids(.camera2, c1: "a", c2: "b"), ["b", "c"])
        XCTAssertEqual(ids(.camera2, c1: "a", c2: nil, list: ["b"], on: true), ["c"], "switch cameras are taken while switching is on")
        XCTAssertEqual(ids(.camera2, c1: "a", c2: nil, list: ["b"], on: false), ["b", "c"])
        XCTAssertEqual(ids(.camera1, c1: nil, c2: ""), ["a", "b", "c"])
    }

    // Spec: studio-recording R36.1
    func testCamera2RowsAreHiddenWithOneCameraOnly() {
        let one = [src("a")]
        let choices = CameraSourceRules.choices(for: .camera2, sources: one, camera1: "a", camera2: nil, switchList: [], switchEnabled: false)
        XCTAssertFalse(CameraSourceRules.showsCamera2(choices: choices))
        XCTAssertTrue(CameraSourceRules.showsCamera2(choices: [src("a"), src("b")]))
    }

    // Spec: studio-recording R36.1
    func testCamera1TakingCamera2sDeviceEmptiesCamera2AndSaysSo() {
        let p = CameraSourceRules.pick("b", for: .camera1, camera1: "a", camera2: "b", nameOf: { _ in "iPhone" })
        XCTAssertEqual(p.camera1, "b")
        XCTAssertEqual(p.camera2, "")
        XCTAssertEqual(p.notice, "iPhone is now your main camera, so it is no longer the second camera. One camera cannot be both.")
    }

    // Spec: studio-recording R36.1
    func testCamera2CannotTakeCamera1sDevice() {
        let p = CameraSourceRules.pick("a", for: .camera2, camera1: "a", camera2: "", nameOf: { _ in "Webcam" })
        XCTAssertEqual(p.camera2, "")
        XCTAssertEqual(p.camera1, "a")
        XCTAssertNotNil(p.notice)
    }

    // Spec: studio-recording R36.1
    func testOrdinaryPicksSayNothing() {
        XCTAssertNil(CameraSourceRules.pick("c", for: .camera1, camera1: "a", camera2: "b").notice)
        XCTAssertEqual(CameraSourceRules.pick("c", for: .camera2, camera1: "a", camera2: "b").camera2, "c")
        XCTAssertEqual(CameraSourceRules.pick("", for: .camera2, camera1: "a", camera2: "b").camera2, "", "None")
    }

    // Spec: studio-recording R36.1
    func testASavedCamera2CountsOnlyWhilePluggedInAndFree() {
        func eff(_ saved: String, c1: String? = "a", avail: [String] = ["a", "b"], list: [String] = [], on: Bool = false) -> String? {
            CameraSourceRules.effectiveCamera2(saved: saved, available: avail, camera1: c1, switchList: list, switchEnabled: on)
        }
        XCTAssertEqual(eff("b"), "b")
        XCTAssertNil(eff(""))
        XCTAssertNil(eff("b", avail: ["a"]), "unplugged mid-take")
        XCTAssertNil(eff("a"), "the same device as Camera 1")
        XCTAssertNil(eff("b", list: ["b"], on: true))
        XCTAssertEqual(eff("b", c1: nil), "b", "no camera 1 at all")
    }

    // Spec: studio-recording R36.1
    func testCamera1IsTheFirstChosenCameraPluggedInElseTheFallback() {
        XCTAssertEqual(CameraSourceRules.effectiveCamera1(chosen: ["x", "b"], available: ["a", "b"], fallback: "a"), "b")
        XCTAssertEqual(CameraSourceRules.effectiveCamera1(chosen: ["x"], available: ["a"], fallback: "a"), "a")
        XCTAssertNil(CameraSourceRules.effectiveCamera1(chosen: [], available: [], fallback: nil))
    }

    // MARK: Roles

    // Spec: studio-recording R36.1
    func testASavedDesignThatSaysMeStillDecodesAsCamera1() throws {
        let json = #"{"id":"x","name":"A","boxes":[{"id":"b","role":"me","rect":{"x":0,"y":0,"w":0.5,"h":1},"radius":0,"border":false,"fit":"fill","nameChip":false}],"background":{"kind":"colour","colour":"ink"},"locked":false}"#
        let d = try JSONDecoder().decode(ShotDesign.self, from: Data(json.utf8))
        XCTAssertEqual(d.boxes.first?.role, .camera1)
        XCTAssertTrue(String(data: try JSONEncoder().encode(d), encoding: .utf8)!.contains("\"camera1\""))
        XCTAssertEqual(ShotRole.me, .camera1)
    }

    // Spec: studio-recording R36.1
    func testAnUnknownRoleStillFailsToDecode() {
        XCTAssertThrowsError(try JSONDecoder().decode(ShotRole.self, from: Data("\"nobody\"".utf8)))
    }

    private func design(_ roles: [ShotRole]) -> ShotDesign {
        ShotDesign(name: "d", boxes: roles.map { ShotBox(role: $0, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5)) })
    }

    // Spec: studio-recording R36.2
    func testOnlyCameraOnlyDesignsAreForTheMeeting() {
        XCTAssertTrue(design([.camera1]).isForMeeting)
        XCTAssertTrue(design([.camera1, .camera2]).isForMeeting)
        XCTAssertTrue(design([.camera2]).isForMeeting)
        XCTAssertFalse(design([.camera1, .share]).isForMeeting)
        XCTAssertFalse(design([.camera1, .chat]).isForMeeting)
        XCTAssertFalse(design([.myScreen]).isForMeeting)
        XCTAssertFalse(design([]).isForMeeting)
    }

    // Spec: studio-recording R36.3
    func testRecordModeDesignsUseOnlyRolesThatExistWithoutAMeeting() {
        XCTAssertTrue(design([.myScreen, .camera1]).isForRecordMode)
        XCTAssertTrue(design([.camera1, .camera2, .chat]).isForRecordMode, "an overlay box is ignored: overlays are off in Record mode")
        XCTAssertFalse(design([.camera1, .activeSpeaker]).isForRecordMode)
        XCTAssertFalse(design([.chat]).isForRecordMode)
        XCTAssertFalse(design([.share]).isForRecordMode)
    }
}
