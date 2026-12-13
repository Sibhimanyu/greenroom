import XCTest

// Spec: studio-recording R36.2, the meeting camera.
final class MeetingCameraRulesTests: XCTestCase {
    private func design(_ id: String, _ roles: [ShotRole]) -> ShotDesign {
        ShotDesign(id: id, name: id, boxes: roles.map { ShotBox(role: $0, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5)) })
    }
    private func library(_ extra: [ShotDesign] = []) -> ShotLibrary { ShotLibrary(saved: extra) }

    // Spec: studio-recording R36.2
    func testOnlyCameraOnlyDesignsAreEligible() {
        let lib = library([design("custom-a", [.camera1, .camera2]), design("custom-b", [.camera1, .share]), design("custom-c", [.camera2])])
        let ids = MeetingCameraRules.eligible(lib).map(\.id)
        XCTAssertTrue(ids.contains("custom-a"))
        XCTAssertTrue(ids.contains("custom-c"))
        XCTAssertFalse(ids.contains("custom-b"))
        XCTAssertTrue(ids.contains(ShotBuiltIns.meAndCamera2ID), "the built-in Camera 1 + Camera 2 qualifies")
        XCTAssertFalse(ids.contains(ShotBuiltIns.myStageID))
        XCTAssertFalse(ids.contains(ShotBuiltIns.shareCameraID))
    }

    // Spec: studio-recording R36.2
    func testNothingChosenIsCamera1AloneWithNoNotice() {
        let r = MeetingCameraRules.resolve(saved: "", library: library(), camera2Available: true)
        XCTAssertEqual(r.plan, .camera1Alone)
        XCTAssertNil(r.fallback)
    }

    // Spec: studio-recording R36.2
    func testAnArrangementWithCamera2NeedsCamera2() {
        let lib = library([design("custom-a", [.camera1, .camera2])])
        XCTAssertEqual(MeetingCameraRules.resolve(saved: "custom-a", library: lib, camera2Available: true).plan.design?.id, "custom-a")
        let off = MeetingCameraRules.resolve(saved: "custom-a", library: lib, camera2Available: false)
        XCTAssertEqual(off.plan, .camera1Alone)
        XCTAssertEqual(off.fallback, .camera2Off)
    }

    // Spec: studio-recording R36.2
    func testAnArrangementOfCamera1OnlyNeedsNoCamera2() {
        let lib = library([design("custom-a", [.camera1])])
        XCTAssertNotNil(MeetingCameraRules.resolve(saved: "custom-a", library: lib, camera2Available: false).plan.design)
        XCTAssertFalse(MeetingCameraRules.needsCamera2(.arrangement(design("x", [.camera1]))))
        XCTAssertTrue(MeetingCameraRules.needsCamera2(.arrangement(design("x", [.camera1, .camera2]))))
        XCTAssertFalse(MeetingCameraRules.needsCamera2(.camera1Alone))
    }

    // Spec: studio-recording R36.2
    func testADeletedOrEditedArrangementFallsBack() {
        XCTAssertEqual(MeetingCameraRules.resolve(saved: "custom-gone", library: library(), camera2Available: true).fallback, .designGone)
        let edited = library([design("custom-a", [.camera1, .share])])
        let r = MeetingCameraRules.resolve(saved: "custom-a", library: edited, camera2Available: true)
        XCTAssertEqual(r.plan, .camera1Alone, "an arrangement that gained a screen box is never sent")
        XCTAssertEqual(r.fallback, .designGone)
    }

    // Spec: studio-recording R36.2
    func testTheRowShowsOnlyWithACamera2OrAChosenArrangement() {
        XCTAssertFalse(MeetingCameraRules.showsRow(camera2Chosen: false, saved: ""))
        XCTAssertTrue(MeetingCameraRules.showsRow(camera2Chosen: true, saved: ""))
        XCTAssertTrue(MeetingCameraRules.showsRow(camera2Chosen: false, saved: "custom-a"))
    }

    // Spec: studio-recording R36.2
    func testTheNoticeSaysTheFallbackOnceNotEveryRefresh() {
        XCTAssertEqual(MeetingCameraRules.notice(old: nil, new: .camera2Off), "The second camera is off, so everyone sees your main camera alone.")
        XCTAssertNil(MeetingCameraRules.notice(old: .camera2Off, new: .camera2Off))
        XCTAssertNil(MeetingCameraRules.notice(old: .camera2Off, new: nil), "Camera 2 coming back says nothing")
        XCTAssertNotNil(MeetingCameraRules.notice(old: .camera2Off, new: .designGone))
        XCTAssertNil(MeetingCameraRules.notice(old: nil, new: nil))
    }

    // Spec: studio-recording R36.2
    func testTheArrangementDrawsOnlyWhileCamera2HasAFreshPicture() {
        let both = design("a", [.camera1, .camera2]), one = design("b", [.camera1])
        XCTAssertTrue(MeetingCameraRules.drawsArrangement(both, camera2Age: 0.2))
        XCTAssertTrue(MeetingCameraRules.drawsArrangement(both, camera2Age: 1.5))
        XCTAssertFalse(MeetingCameraRules.drawsArrangement(both, camera2Age: 1.6), "unplugged or stalled mid-meeting")
        XCTAssertFalse(MeetingCameraRules.drawsArrangement(both, camera2Age: nil), "no frame yet")
        XCTAssertTrue(MeetingCameraRules.drawsArrangement(one, camera2Age: nil))
    }

    // Spec: studio-recording R36.2
    func testTheSizeIsSmallAndKeepsTheProgramsShape() {
        XCTAssertEqual(MeetingCameraRules.size, CGSize(width: 1280, height: 720))
        XCTAssertEqual(MeetingCameraRules.scale, 2.0 / 3.0, accuracy: 0.0001)
    }

    // Spec: studio-recording R36.2
    func testCardsSayForTheMeetingOrMeetingCamera() {
        let lib = library([design("custom-a", [.camera1, .camera2]), design("custom-b", [.camera1, .share])])
        XCTAssertEqual(ShotEditorRules.caption("custom-a", library: lib, live: .myStage), "For the meeting")
        XCTAssertEqual(ShotEditorRules.caption("custom-a", library: lib, live: .myStage, meetingCameraID: "custom-a"), "Meeting camera")
        XCTAssertNil(ShotEditorRules.caption("custom-b", library: lib, live: .myStage), "a screen box keeps it off the list")
        XCTAssertEqual(ShotEditorRules.caption("custom-a", library: lib, live: .design(design("custom-a", [.camera1]))), "Live on the recording")
    }
}
