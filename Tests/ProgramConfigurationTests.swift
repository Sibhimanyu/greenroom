import XCTest

// Spec: studio-recording R62.3, R62.4, R62.2
final class ProgramConfigurationTests: XCTestCase {
    private func inputs(_ edit: (inout ProgramConfigurationRules.Inputs) -> Void = { _ in }) -> ProgramConfigurationRules.Inputs {
        var i = ProgramConfigurationRules.Inputs()
        edit(&i)
        return i
    }

    // Spec: studio-recording R62.3
    func testEverySettingReachesTheConfiguration() {
        var chat = OverlaySettings()
        chat.savedChatOn = true
        let config = ProgramConfigurationRules.make(inputs {
            $0.shot = .everyone
            $0.cameraShape = .cutout
            $0.overlaySettings = chat
            $0.arrangement = .sideBySide
            $0.speakerFades = false
            $0.inMeeting = true
            var room = Room()
            room.owner = PanelPerson(id: SpeakerDwell.owner, name: "Ms Rao")
            room.others = [PanelPerson(id: 7, name: "Ana")]
            room.share = ShotTileRules.Share(sharerID: 7)
            $0.room = room
        })
        XCTAssertEqual(config.shot, .everyone)
        XCTAssertEqual(config.cameraShape, .cutout)
        XCTAssertTrue(config.overlays.savedChatOn)
        XCTAssertEqual(config.arrangement, .sideBySide)
        XCTAssertTrue(config.wantsSecondCamera)
        XCTAssertFalse(config.speakerFades)
        XCTAssertEqual(config.ownerName, "Ms Rao")
        XCTAssertEqual(config.names, [7: "Ana"])
        XCTAssertEqual(config.onCamera, [7])
        XCTAssertEqual(config.sharer, 7)
    }

    func testDefaultsAreTheStandardLook() {
        let config = ProgramConfigurationRules.make(inputs())
        XCTAssertEqual(config.shot, .myStage)
        XCTAssertEqual(config.cameraShape, .rounded)
        XCTAssertNil(config.arrangement)
        XCTAssertFalse(config.wantsSecondCamera)
        XCTAssertTrue(config.speakerFades)
    }

    func testSameInputsMakeEqualConfigurations() {
        XCTAssertEqual(ProgramConfigurationRules.make(inputs()), ProgramConfigurationRules.make(inputs()))
        XCTAssertNotEqual(ProgramConfigurationRules.make(inputs()),
                          ProgramConfigurationRules.make(inputs { $0.cameraShape = .circle }))
    }

    // Spec: studio-recording R62.3, R36.3
    func testRecordModeTakesChatAndReactionsOffButMeetingKeepsThem() {
        var saved = OverlaySettings()
        saved.savedChatOn = true
        saved.reactionsChosen = true
        let meeting = ProgramConfigurationRules.make(inputs { $0.overlaySettings = saved; $0.inMeeting = true })
        XCTAssertTrue(meeting.overlays.savedChatOn)
        XCTAssertTrue(meeting.overlays.reactionsOn)
        XCTAssertFalse(meeting.recordMode)
        let record = ProgramConfigurationRules.make(inputs { $0.overlaySettings = saved; $0.mode = .record })
        XCTAssertTrue(record.overlays.isOff)
        XCTAssertTrue(record.recordMode)
    }

    // Spec: studio-recording R62.4
    func testSampleOverlaysOnlyBeforeAMeetingAndNeverForATake() {
        func demo(_ edit: (inout ProgramConfigurationRules.Inputs) -> Void) -> Bool {
            ProgramConfigurationRules.make(inputs { $0.onlyHomePreviewWatches = true; edit(&$0) }).demoOverlays
        }
        XCTAssertTrue(demo { _ in }, "Home's preview before a meeting")
        XCTAssertFalse(demo { $0.inMeeting = true }, "a meeting draws the real chat")
        XCTAssertFalse(demo { $0.recording = true }, "never into a recording")
        XCTAssertFalse(demo { $0.recording = true; $0.inMeeting = true })
        XCTAssertFalse(demo { $0.mode = .record }, "Record mode has no chat")
        XCTAssertFalse(demo { $0.mode = .stage }, "Stage never plays the sample: it is its own session mode")
        XCTAssertFalse(ProgramConfigurationRules.make(inputs()).demoOverlays, "the audience screen or the panel watching: no sample chat")
    }

    // Spec: studio-recording R62.2
    func testProgramRunsWhileAnyViewerExists() {
        XCTAssertFalse(ProgramViewerRules.shouldRun(viewers: []))
        for viewer in ProgramViewer.allCases {
            XCTAssertTrue(ProgramViewerRules.shouldRun(viewers: [viewer]))
        }
    }

    func testFirstViewerStartsAndLastStops() {
        XCTAssertEqual(ProgramViewerRules.change(from: [], to: [.homePreview]), .started(first: .homePreview))
        XCTAssertEqual(ProgramViewerRules.change(from: [.homePreview], to: []), .stopped)
    }

    func testOverlappingViewersChangeNothingUntilTheLastGoes() {
        XCTAssertNil(ProgramViewerRules.change(from: [.homePreview], to: [.homePreview, .take]))
        XCTAssertNil(ProgramViewerRules.change(from: [.homePreview, .take], to: [.take]), "Home's preview went, the take still watches")
        XCTAssertEqual(ProgramViewerRules.change(from: [.take], to: []), .stopped)
        XCTAssertNil(ProgramViewerRules.change(from: [], to: []))
        XCTAssertNil(ProgramViewerRules.change(from: [.projector], to: [.projector]))
    }

    func testLogLines() {
        XCTAssertEqual(ProgramViewerRules.line(for: .started(first: .homePreview)), "The recording picture started for Home\u{2019}s preview.")
        XCTAssertEqual(ProgramViewerRules.line(for: .stopped), "The recording picture stopped: nothing shows it now.")
    }
}
