import XCTest

// Spec: studio-recording R58 (Record mode: one Recording tile).
final class RecordTileTests: XCTestCase {
    private func custom(_ name: String, _ roles: [ShotRole]) -> ShotDesign {
        ShotDesign(id: "custom-" + name, name: name,
                   boxes: roles.enumerated().map { ShotBox(id: "b\($0.offset)", role: $0.element, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)) })
    }

    // R77.1 (replaces R58.1's merged tile): both modes have the same six tiles; More is last.
    func testBothModesHaveTheRecordingTile() {
        let meeting = HomeDockRules.tiles(session: .meeting)
        XCTAssertEqual(meeting, [.camera, .microphone, .share, .layout, .record, .more])
        let record = HomeDockRules.tiles(session: .record)
        XCTAssertEqual(record, meeting, "Record mode has the Recording tile too (R77.1)")
        XCTAssertEqual(record.last, .more)
    }

    func testTheTileIsCalledRecordingAndTheValueIsTheCamera() {
        XCTAssertEqual(RecordTileRules.label, "Recording")
        XCTAssertEqual(RecordTileRules.moreTitle, "More recording settings\u{2026}")
    }

    // R58.2 (revised): Me and Share + camera are always offered; the rest of the built-ins are about other people.
    func testBuiltInsAloneOfferMeAndShareCameraWithItsNote() {
        guard case .choices(let rows) = RecordTileRules.sceneSection(library: ShotLibrary(), studioOn: true, takeUp: false) else {
            return XCTFail("expected choices")
        }
        XCTAssertEqual(rows.map(\.id), [ShotBuiltIns.myStageID, ShotBuiltIns.shareCameraID])
        XCTAssertNil(rows[0].note)
        XCTAssertEqual(rows[1].note, "when you share")
    }

    func testCustomScenesOfOnlyMyCameraAndMyScreenAreListedAfterThem() {
        var library = ShotLibrary()
        library.saved = [custom("Talk", [.myCamera, .myScreen]), custom("Needs people", [.myCamera, .activeSpeaker]),
                         custom("Chat only", [.chat])]
        guard case .choices(let rows) = RecordTileRules.sceneSection(library: library, studioOn: true, takeUp: false) else {
            return XCTFail("expected choices")
        }
        XCTAssertEqual(rows.map(\.id), [ShotBuiltIns.myStageID, ShotBuiltIns.shareCameraID, "custom-Talk"])
        XCTAssertEqual(rows.map(\.title), ["Me", "Share + camera", "Talk"])
    }

    func testPeopleScenesAreHiddenEvenWhenEdited() {
        var library = ShotLibrary()
        var edited = ShotBuiltIns.design(ShotBuiltIns.activeSpeakerID)!
        edited.name = "Mine"
        library.saved = [edited]
        guard case .choices(let rows) = RecordTileRules.sceneSection(library: library, studioOn: true, takeUp: false) else {
            return XCTFail("expected choices")
        }
        XCTAssertEqual(rows.map(\.id), [ShotBuiltIns.myStageID, ShotBuiltIns.shareCameraID])
        XCTAssertFalse(rows.contains { $0.id == ShotBuiltIns.everyoneID || $0.id == ShotBuiltIns.sideBySideID })
    }

    func testScenesOffSaysTheRecordingFollowsSharing() {
        var library = ShotLibrary()
        library.saved = [custom("Talk", [.myCamera])]
        XCTAssertEqual(RecordTileRules.sceneSection(library: library, studioOn: false, takeUp: false), .studioOff)
        XCTAssertEqual(RecordTileRules.studioOffLine, StudioSwitchRules.panelOffNote.replacingOccurrences(of: " Turn Scenes on in Settings to switch.", with: ""))
    }

    func testWhileATakeRunsThePopoutPointsAtTheRecordingPanel() {
        var library = ShotLibrary()
        library.saved = [custom("Talk", [.myCamera])]
        XCTAssertEqual(RecordTileRules.sceneSection(library: library, studioOn: true, takeUp: true), .takeRunning)
        XCTAssertEqual(RecordTileRules.sceneSection(library: ShotLibrary(), studioOn: true, takeUp: true), .takeRunning)
        XCTAssertEqual(RecordTileRules.sceneSection(library: ShotLibrary(), studioOn: false, takeUp: true), .studioOff)
    }

    func testSelectedFallsBackToMeWhenTheSavedStartIsNotOffered() {
        var library = ShotLibrary()
        library.saved = [custom("Talk", [.myCamera])]
        guard case .choices(let rows) = RecordTileRules.sceneSection(library: library, studioOn: true, takeUp: false) else {
            return XCTFail("expected choices")
        }
        XCTAssertEqual(RecordTileRules.selectedID(startsHere: "custom-Talk", rows: rows), "custom-Talk")
        XCTAssertEqual(RecordTileRules.selectedID(startsHere: ShotBuiltIns.shareCameraID, rows: rows), ShotBuiltIns.shareCameraID)
        XCTAssertEqual(RecordTileRules.selectedID(startsHere: ShotBuiltIns.activeSpeakerID, rows: rows), ShotBuiltIns.myStageID)
    }

    // R49.4, R58.2: no meeting words.
    func testWordsNeverMentionAMeeting() {
        for line in [RecordTileRules.summary, RecordTileRules.studioOffLine, RecordTileRules.sceneSectionTitle,
                     RecordTileRules.openPanelTitle, RecordTileRules.tileHelp, RecordTileRules.label, RecordTileRules.shareNote] {
            XCTAssertFalse(line.localizedCaseInsensitiveContains("meeting"), line)
        }
        XCTAssertEqual(RecordTileRules.summary, "What the recording shows: your camera, and your screen when you share.")
    }

    // R58.3: the Screen tile in Record mode says nothing about everyone or a meeting.
    func testScreenTileWordsInRecordModeHaveNoEveryoneOrMeeting() {
        let lines = [RecordTileRules.screenTitle, RecordTileRules.screenSummary, RecordTileRules.screenGone("Keynote"),
                     RecordTileRules.screenFollowHelp, RecordTileRules.screenDockHelp]
        for line in lines {
            XCTAssertFalse(line.localizedCaseInsensitiveContains("everyone"), line)
            XCTAssertFalse(line.localizedCaseInsensitiveContains("meeting"), line)
        }
        XCTAssertTrue(RecordTileRules.screenGone("Keynote").hasPrefix("Keynote"))
    }

    // R58.5, R77: switching Meeting and Record mode with a pop-out open: the Recording pop-out is a different panel in
    // each mode, so it closes both ways. (The camera pop-out is the same in both and re-draws in place.)
    func testSwitchingModeClosesTheRecordingPopout() {
        XCTAssertTrue(RecordTileRules.closesRecordPopout(session: .record))
        XCTAssertTrue(RecordTileRules.closesRecordPopout(session: .meeting))
    }

    // Spec: studio-recording R61.4
    func testResetArrangementShowsOnlyWhenEdited() {
        XCTAssertEqual(RecordTileRules.resetTitle, "Reset arrangement")
        XCTAssertTrue(RecordTileRules.showsReset(edited: true))
        XCTAssertFalse(RecordTileRules.showsReset(edited: false))
    }

    // Spec: studio-recording R61.2, R49.4
    func testTwoCamerasCaptionInRecordModeHasNoMeetingWords() {
        for line in [CameraPictureRules.twoBoxesCaption, RecordTileRules.resetTitle, RecordTileRules.resetHelp] {
            XCTAssertFalse(line.localizedCaseInsensitiveContains("meeting"), line)
        }
        XCTAssertTrue(CameraPictureRules.twoBoxesCaption.contains("Drag them on the preview"))
    }
}
