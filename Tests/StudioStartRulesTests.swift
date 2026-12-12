import XCTest

// Spec: studio-recording R24 (Recording studio settings, the lite Recording pop-out).
final class StudioStartRulesTests: XCTestCase {

    // R24.1: the starting shots are the ones that mean something before anyone has joined.
    func testStartingShotsNeedNobody() {
        XCTAssertEqual(StartingShot.allCases, [.myStage, .activeSpeaker, .shareAndCamera, .everyone])
        XCTAssertEqual(StartingShot.allCases.first, .myStage, "My stage is the default")
        for s in StartingShot.allCases { XCTAssertTrue(s.shot.people.isEmpty, "\(s) names nobody") }
        XCTAssertEqual(StartingShot.myStage.shot, .myStage)
        XCTAssertEqual(StartingShot.everyone.shot, .everyone)
        XCTAssertEqual(StartingShot.activeSpeaker.shot, .activeSpeaker)
        XCTAssertEqual(StartingShot.shareAndCamera.shot,
                       .shareAndCamera(personID: nil, corner: DirectorRules.defaultCorner, widthFraction: DirectorRules.defaultWidthFraction))
        XCTAssertEqual(StartingShot.shareAndCamera.title, "Share + camera")
    }

    // R24.1: a saved name that is not a shot reads as My stage.
    func testSavedStartingShotRoundTripsAndFallsBack() {
        let suite = UserDefaults(suiteName: "StudioStartRulesTests")!
        suite.removePersistentDomain(forName: "StudioStartRulesTests")
        XCTAssertEqual(SavedSettings.startingShot.load(from: suite), .myStage)
        SavedSettings.startingShot.save(.everyone, to: suite)
        XCTAssertEqual(SavedSettings.startingShot.load(from: suite), .everyone)
        suite.set("onePerson", forKey: "startingShot")
        XCTAssertEqual(SavedSettings.startingShot.load(from: suite), .myStage)
        XCTAssertFalse(SavedSettings.sendProgramAtStart.load(from: suite), "off by default")
    }

    // R24.2 to R24.5: what Settings shows depends on its switches; dependants fold away, never grey.
    func testSettingsRowsFollowTheirSwitches() {
        XCTAssertFalse(StudioSettingsRules.showsChatPosition(style: .off))
        XCTAssertTrue(StudioSettingsRules.showsChatPosition(style: .window))
        XCTAssertTrue(StudioSettingsRules.showsChatPosition(style: .liveComments))
        XCTAssertFalse(StudioSettingsRules.showsModeration(style: .off))
        XCTAssertTrue(StudioSettingsRules.showsModeration(style: .window))
        XCTAssertFalse(StudioSettingsRules.showsWordList(style: .off, filterOn: true))
        XCTAssertFalse(StudioSettingsRules.showsWordList(style: .window, filterOn: false))
        XCTAssertTrue(StudioSettingsRules.showsWordList(style: .liveComments, filterOn: true))
        // R19.5: with camera and screen separate, the single picture is not offered.
        XCTAssertTrue(StudioSettingsRules.offersSendToMeeting(separateChannels: false))
        XCTAssertFalse(StudioSettingsRules.offersSendToMeeting(separateChannels: true))
    }

    // R24.6: the read-only line lists every key, in order.
    func testKeysLineListsEveryShotKey() {
        let line = StudioSettingsRules.keysLine
        for part in ["1 Active speaker", "2 One person", "3 Share + camera", "4 Side by side", "5 Everyone", "6 My stage", "S cuts to the person sharing"] {
            XCTAssertTrue(line.contains(part), part)
        }
        XCTAssertFalse(line.lowercased().contains("class"))
    }

    // R24.8: one switch for "chat and reactions on the recording".
    func testChatAndReactionsSwitch() {
        XCTAssertFalse(RecordLiteRules.chatAndReactionsOn(OverlaySettings()))
        XCTAssertTrue(RecordLiteRules.chatAndReactionsOn(OverlaySettings(chatStyle: .liveComments)))
        XCTAssertTrue(RecordLiteRules.chatAndReactionsOn(OverlaySettings(chatStyle: .off, reactionsChosen: true)))
        let on = RecordLiteRules.settingChatAndReactions(true, from: OverlaySettings())
        XCTAssertEqual(on.chatStyle, .window)
        XCTAssertTrue(on.reactionsOn)
        let keep = RecordLiteRules.settingChatAndReactions(true, from: OverlaySettings(chatStyle: .liveComments, chatCorner: .topRight))
        XCTAssertEqual(keep.chatStyle, .liveComments, "an existing choice is kept")
        XCTAssertEqual(keep.chatCorner, .topRight)
        let off = RecordLiteRules.settingChatAndReactions(false, from: keep)
        XCTAssertEqual(off.chatStyle, .off)
        XCTAssertFalse(off.reactionsOn)
        XCTAssertEqual(off.chatCorner, .topRight, "moderation and position stay as they were")
        XCTAssertFalse(RecordLiteRules.chatAndReactionsOn(off))
    }

    // R24.7: the pop-out's one line and the tile.
    func testSummaryAndTile() {
        XCTAssertEqual(RecordLiteRules.summary(autoRecord: true, shot: .myStage),
                       "Recording starts with the meeting, on My stage.")
        XCTAssertEqual(RecordLiteRules.summary(autoRecord: false, shot: .shareAndCamera),
                       "Recording starts when you press Record, on Share + camera.")
        XCTAssertEqual(RecordLiteRules.tileLabel, "Recording")
        XCTAssertEqual(RecordLiteRules.headerValue(shot: .everyone), "Everyone")
        XCTAssertEqual(RecordLiteRules.tileHelp(autoRecord: true), "Recording starts by itself with the meeting.")
        XCTAssertEqual(RecordLiteRules.tileHelp(autoRecord: false), "Recording starts when you press Record.")
        // The label has to fit a dock tile (about 56 pt at 10.5 pt): short.
        XCTAssertLessThanOrEqual(RecordLiteRules.tileLabel.count, 10)
    }

    // R24.7: the lite pop-out's sections; clip buffer moved to Settings.
    func testLiteSections() {
        XCTAssertEqual(RecordPanelRules.sections(isLive: false), [.shot, .switches, .folder])
        XCTAssertEqual(RecordPanelRules.sections(isLive: true), [])
    }
}
