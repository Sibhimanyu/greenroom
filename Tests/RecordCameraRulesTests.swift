import XCTest

// Spec: studio-recording R81, Record mode's camera pop-out: a plain list of sources, each on or off; the count of
// selected cameras is the number of sources (one or two); the layout is the Recording tile's job.
final class RecordCameraRulesTests: XCTestCase {
    private func state(main: String? = nil, second: String = "", arrangement: CameraArrangement? = nil) -> CameraModeRules.State {
        CameraModeRules.State(main: main, second: second, secondInUse: second, switchList: main.map { [$0] } ?? [], arrangement: arrangement)
    }

    // Spec: studio-recording R81.1
    func testSelectedAreTheMainAndTheSecondInOrder() {
        XCTAssertEqual(RecordCameraRules.selected(state(main: "a", second: "b"), off: false), ["a", "b"])
        XCTAssertEqual(RecordCameraRules.selected(state(main: "a"), off: false), ["a"])
        XCTAssertEqual(RecordCameraRules.selected(state(main: "a", second: "b"), off: true), [], "camera off: nothing is selected")
    }

    // Spec: studio-recording R81.2
    func testTappingWithTheCameraOffTurnsOnOneCamera() {
        guard case .change(let c) = RecordCameraRules.tap("a", state: state(), off: true) else { return XCTFail() }
        XCTAssertEqual(c, CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["a"], camera2UID: "", arrangement: nil))
    }

    func testTappingASecondCameraMakesTwoCameras() {
        guard case .change(let c) = RecordCameraRules.tap("b", state: state(main: "a"), off: false) else { return XCTFail() }
        XCTAssertEqual(c.cameraUIDs, ["a"])
        XCTAssertEqual(c.camera2UID, "b")
        XCTAssertNotNil(c.arrangement, "the picture is Two cameras")
        XCTAssertFalse(c.autoSwitchOn)
    }

    func testTheArrangementAlreadySavedIsKept() {
        guard case .change(let c) = RecordCameraRules.tap("b", state: state(main: "a", arrangement: .corner), off: false) else { return XCTFail() }
        XCTAssertEqual(c.arrangement, .corner)
    }

    func testDeselectingOneOfTwoLeavesTheOtherAsTheOnlyCamera() {
        let s = state(main: "a", second: "b", arrangement: .sideBySide)
        guard case .change(let first) = RecordCameraRules.tap("a", state: s, off: false) else { return XCTFail() }
        XCTAssertEqual(first, CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["b"], camera2UID: "", arrangement: nil))
        guard case .change(let second) = RecordCameraRules.tap("b", state: s, off: false) else { return XCTFail() }
        XCTAssertEqual(second, CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["a"], camera2UID: "", arrangement: nil))
    }

    func testDeselectingTheOnlyCameraTurnsTheCameraOff() {
        guard case .cameraOff = RecordCameraRules.tap("a", state: state(main: "a"), off: false) else { return XCTFail("off") }
    }

    // Spec: studio-recording R81.3
    func testAThirdCameraIsNotTakenAndSaysWhy() {
        let s = state(main: "a", second: "b", arrangement: .sideBySide)
        guard case .full(let note) = RecordCameraRules.tap("c", state: s, off: false) else { return XCTFail("capped") }
        XCTAssertEqual(note, RecordCameraRules.capNote)
        XCTAssertTrue(note.contains("two"))
    }

    // Spec: studio-recording R81.4
    func testLookControlsOnlyOnSelectedRowsAndOnlyWhenTheCameraIsOn() {
        XCTAssertTrue(RecordCameraRules.showsLook(rowSelected: true, cameraOff: false))
        XCTAssertFalse(RecordCameraRules.showsLook(rowSelected: false, cameraOff: false))
        XCTAssertFalse(RecordCameraRules.showsLook(rowSelected: true, cameraOff: true))
    }

    func testTheLookIsOneSettingAndTheNoteSaysSoWithTwoCameras() {
        XCTAssertNil(RecordCameraRules.lookNote(selectedCount: 1))
        XCTAssertNotNil(RecordCameraRules.lookNote(selectedCount: 2))
    }

    func testTheHeaderValueCountsTheSources() {
        XCTAssertEqual(RecordCameraRules.headerValue(selectedNames: []), "Off")
        XCTAssertEqual(RecordCameraRules.headerValue(selectedNames: ["FaceTime HD"]), "FaceTime HD")
        XCTAssertEqual(RecordCameraRules.headerValue(selectedNames: ["a", "b"]), "Two cameras")
    }
}
