import XCTest

// Spec: stage-mode S2.6. Stage is its own session mode with one layout value; it takes Record's path, in Stage's words.
final class StageSessionModeTests: XCTestCase {
    private let screenOne = RecordCombo(twoCameras: false, screen: true)

    func testStageTakesTheRecordPathAndMeetingDoesNot() {
        XCTAssertTrue(SessionMode.record.takesTheRecordPath)
        XCTAssertTrue(SessionMode.stage.takesTheRecordPath)
        XCTAssertFalse(SessionMode.meeting.takesTheRecordPath)
    }

    func testStageIsARecordTakeToTheDirectorTheRoomAndTheStorage() {
        var d = ProgramDirector()
        _ = d.set { $0.mode = .stage }
        _ = d.set { $0.combo = screenOne }
        let first = d.handle(.programStarted)
        XCTAssertEqual(first?.shot, .design(RecordArrangementRules.design(combo: screenOne, arrangement: RecordArrangement())))
        XCTAssertEqual(ShareDeliveryRules.effective(.init(delivery: .inMyVideo, session: .stage)), .asShare)
        XCTAssertEqual(TakeLayerPolicy.layers(mode: .stage, layerSource: true), .own)
        XCTAssertFalse(RecordModeRules.overlays(OverlaySettings(), mode: .stage).available, "a stage has no meeting chat")
        XCTAssertFalse(RecordingStartRules.startsWithMeeting(autoRecord: true, session: .stage))
    }

    func testTheSampleChatPlaysOnlyForAMeetingSession() {
        func demo(_ mode: SessionMode) -> Bool {
            ProgramConfigurationRules.demoOverlays(inMeeting: false, recording: false, mode: mode, onlyHomePreviewWatches: true)
        }
        XCTAssertTrue(demo(.meeting))
        XCTAssertFalse(demo(.record))
        XCTAssertFalse(demo(.stage))
    }

    // MARK: The layout tile: one value, Stage's words

    func testTheStagePanelHasNoRecordingWordsResetOrFolder() {
        let R = RecordLayoutRules.self
        XCTAssertEqual(R.tileLabel(session: .stage), "Layout")
        XCTAssertEqual(R.panelSummary(session: .stage), "How you and the presenter\u{2019}s screen sit on the stage.")
        XCTAssertNil(R.moreTitle(session: .stage))
        XCTAssertFalse(R.showsReset(session: .stage, edited: true))
        XCTAssertTrue(R.showsReset(session: .record, edited: true))
        XCTAssertFalse(R.sections(combo: screenOne, cameraOff: false, session: .stage).contains(.folder))
        XCTAssertTrue(R.sections(combo: screenOne, cameraOff: false, session: .record).contains(.folder))
        for words in [R.tileLabel(session: .stage), R.tileHelp(session: .stage), R.panelSummary(session: .stage),
                      R.cardsHint(session: .stage, combo: screenOne), R.consoleEmptyNote(session: .stage),
                      R.emptyNote(cameraOff: true, sharing: true, session: .stage) ?? ""] {
            XCTAssertFalse(words.lowercased().contains("record"), words)
        }
        XCTAssertEqual(R.tileLabel(session: .record), RecordTileRules.label, "Record keeps its words")
    }

    func testTheStageAndTheConsoleOfferTheSameCardsForTheSameValue() {
        // Home's panel and the console's row both read `cards(arrangement, combo)`; Stage's combo always has the screen slot.
        let cards = RecordLayoutRules.cards(RecordArrangement(), screenOne)
        XCTAssertEqual(cards.map(\.title), ["Corner camera", "Side by side", "Camera large"])
        var chosen = RecordArrangement()
        let split = RecordLayoutRules.presets(screenOne).first { $0.id == "split" }!
        chosen = RecordLayoutRules.applying(split, to: chosen, screenOne)
        XCTAssertEqual(RecordLayoutRules.tileValue(chosen, screenOne, cameraOff: false), "Side by side")
        XCTAssertEqual(RecordLayoutRules.cards(chosen, screenOne).first { $0.selected }?.id, "split")
    }

    // MARK: Words on the dock

    func testStageCameraAndMicWordsSpeakOfTheStage() {
        XCTAssertEqual(CameraPictureRules.panelSummary(session: .stage), "Your camera on the stage.")
        XCTAssertEqual(CameraPictureRules.caption(mode: .one, arrangement: nil, session: .stage), "The stage shows this camera.")
        XCTAssertEqual(CameraPictureRules.caption(mode: .two, arrangement: .corner, session: .stage), CameraPictureRules.stageTwoBoxesCaption)
        XCTAssertEqual(MicPanelRules.summary(session: .stage), "Which microphone the stage uses.")
        XCTAssertEqual(MicPanelRules.summary(session: .record), "Which microphone everyone hears, and the recording takes.")
        XCTAssertFalse(HomeCameraLookRules.caption(session: .stage, mode: .one).contains("recording"))
        XCTAssertFalse(RecordCameraRules.summary(session: .stage).contains("recording"))
        XCTAssertFalse(RecordCameraRules.stageCapNote.contains("recording"))
        XCTAssertFalse(MicPanelRules.savedMissingNote(session: .stage).contains("Recording"))
    }

    // MARK: The preview is the program (S2.6)

    func testTheScreenSlotIsNeverAnEmptyHoleBeforeAPresenterShares() {
        let R = PresentationRules.self
        XCTAssertTrue(R.slotShowsNoPresenterCard(ownSlide: false, statusCard: false, still: false, image: false))
        XCTAssertFalse(R.slotShowsNoPresenterCard(ownSlide: true, statusCard: false, still: false, image: false))
        XCTAssertFalse(R.slotShowsNoPresenterCard(ownSlide: false, statusCard: true, still: false, image: false))
        XCTAssertFalse(R.slotShowsNoPresenterCard(ownSlide: false, statusCard: false, still: true, image: false))
        XCTAssertFalse(R.slotShowsNoPresenterCard(ownSlide: false, statusCard: false, still: false, image: true))
        XCTAssertFalse(R.noPresenterTitle.isEmpty)
    }
}
