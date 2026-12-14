import XCTest

// Spec: studio-recording R34, Camera 2 (the second local camera, recording only).
final class Camera2RulesTests: XCTestCase {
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
        XCTAssertTrue(Camera2Rules.isWifiPhone(w))
        XCTAssertFalse(Camera2Rules.isWifiPhone("usb"))
        XCTAssertFalse(Camera2Rules.isWifiPhone(nil))
    }
}
