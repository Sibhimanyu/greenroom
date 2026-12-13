import XCTest

// Spec: studio-recording R34, Camera 2 (the second local camera, recording only).
final class Camera2RulesTests: XCTestCase {
    private let cams = ["built-in", "usb", "phone", "wifi"]

    // MARK: R34.1 The picker's list

    // Spec: studio-recording R34.1
    func testTheListLeavesOutTheMainCamera() {
        XCTAssertEqual(Camera2Rules.choiceIDs(available: cams, main: "built-in", switchList: [], switchEnabled: false),
                       ["usb", "phone", "wifi"])
    }

    // Spec: studio-recording R34.1
    func testTheListLeavesOutSwitchCamerasOnlyWhileSwitchingIsOn() {
        XCTAssertEqual(Camera2Rules.choiceIDs(available: cams, main: "built-in", switchList: ["built-in", "usb"], switchEnabled: true),
                       ["phone", "wifi"])
        XCTAssertEqual(Camera2Rules.choiceIDs(available: cams, main: "built-in", switchList: ["built-in", "usb"], switchEnabled: false),
                       ["usb", "phone", "wifi"], "a stale list with switching off takes nothing")
    }

    // Spec: studio-recording R34.1
    func testNoMainCameraAndNoCamerasAreHandled() {
        XCTAssertEqual(Camera2Rules.choiceIDs(available: cams, main: nil, switchList: [], switchEnabled: false), cams)
        XCTAssertEqual(Camera2Rules.choiceIDs(available: [], main: "x", switchList: [], switchEnabled: true), [])
        XCTAssertEqual(Camera2Rules.choiceIDs(available: ["a", "a"], main: nil, switchList: [], switchEnabled: false), ["a"])
    }

    // Spec: studio-recording R34.1
    func testASavedChoiceThatStillWorksCounts() {
        XCTAssertEqual(Camera2Rules.effectiveUID(saved: "phone", available: cams, main: "built-in", switchList: [], switchEnabled: false), "phone")
    }

    // Spec: studio-recording R34.1
    func testASavedChoiceBecomesNoneWhenEmptyMissingOrTaken() {
        func eff(_ saved: String, main: String? = "built-in", list: [String] = [], on: Bool = false, available: [String]? = nil) -> String? {
            Camera2Rules.effectiveUID(saved: saved, available: available ?? cams, main: main, switchList: list, switchEnabled: on)
        }
        XCTAssertNil(eff(""), "nothing saved")
        XCTAssertNil(eff("phone", available: ["built-in", "usb"]), "unplugged")
        XCTAssertNil(eff("phone", main: "phone"), "it became the main camera")
        XCTAssertNil(eff("phone", list: ["built-in", "phone"], on: true), "it joined the camera-switch list")
        XCTAssertEqual(eff("phone", list: ["built-in", "phone"], on: false), "phone")
    }

    // Spec: studio-recording R34.1
    func testTheSettingsCaptionSaysItIsRecordingOnly() {
        XCTAssertTrue(StudioSettingsRules.camera2Caption(chosen: true).contains("in the recording"))
        XCTAssertFalse(StudioSettingsRules.camera2Caption(chosen: true).lowercased().contains("class"))
        XCTAssertFalse(StudioSettingsRules.camera2Caption(chosen: false).lowercased().contains("class"))
    }

    // MARK: R39.1 Phone over wifi

    // Spec: studio-recording R39.1
    func testPhoneOverWifiIsAlwaysAKeptChoice() {
        let w = Camera2Rules.wifiPhoneUID
        XCTAssertEqual(Camera2Rules.effectiveUID(saved: w, available: [], main: nil, switchList: [], switchEnabled: false), w)
        XCTAssertEqual(Camera2Rules.effectiveUID(saved: w, available: cams, main: "built-in", switchList: cams, switchEnabled: true), w)
        XCTAssertTrue(Camera2Rules.isWifiPhone(w))
        XCTAssertFalse(Camera2Rules.isWifiPhone("usb"))
        XCTAssertFalse(Camera2Rules.isWifiPhone(nil))
        XCTAssertFalse(Camera2Rules.choiceIDs(available: cams, main: nil, switchList: [], switchEnabled: false).contains(w),
                       "it is not a capture device, the picker adds it itself")
    }

    // Spec: studio-recording R39.1
    func testPhoneCountsOnlyWhileConnectedAndKeepsTheChoice() {
        let w = Camera2Rules.wifiPhoneUID
        XCTAssertNil(Camera2Rules.effectiveUID(saved: w, available: cams, main: nil, switchList: [], switchEnabled: false, wifiConnected: false))
        XCTAssertEqual(Camera2Rules.effectiveUID(saved: w, available: cams, main: nil, switchList: [], switchEnabled: false, wifiConnected: true), w)
    }
}
