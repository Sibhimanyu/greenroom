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
    }

    // R24.2 to R24.5: what Settings shows depends on its switches; dependants fold away, never grey.
    func testSettingsRowsFollowTheirSwitches() {
        XCTAssertFalse(StudioSettingsRules.showsModeration(chatOn: false))
        XCTAssertTrue(StudioSettingsRules.showsModeration(chatOn: true))
        XCTAssertFalse(StudioSettingsRules.showsWordList(chatOn: false, filterOn: true))
        XCTAssertFalse(StudioSettingsRules.showsWordList(chatOn: true, filterOn: false))
        XCTAssertTrue(StudioSettingsRules.showsWordList(chatOn: true, filterOn: true))
    }

    // R24.6: the read-only line lists every key, in order.
    func testKeysLineListsEveryShotKey() {
        let line = StudioSettingsRules.keysLine
        for part in ["1 Active speaker", "2 One person", "3 Share + camera", "4 Side by side", "5 Everyone", "6 My stage", "S cuts to the person sharing"] {
            XCTAssertTrue(line.contains(part), part)
        }
        XCTAssertFalse(line.lowercased().contains("class"))
    }

    // Spec: studio-recording R44.6 (R24.8 was one switch for both; now two)
    func testChatAndReactionsAreTwoIndependentSwitches() {
        XCTAssertFalse(RecordLiteRules.chatOn(OverlaySettings()))
        XCTAssertTrue(RecordLiteRules.chatOn(OverlaySettings(chatOn: true)))
        XCTAssertFalse(RecordLiteRules.chatOn(OverlaySettings(chatOn: false, reactionsChosen: true)), "reactions alone are not chat")
        let chat = RecordLiteRules.settingChat(true, from: OverlaySettings())
        XCTAssertTrue(chat.chatOn)
        XCTAssertFalse(chat.reactionsOn, "turning chat on does not turn reactions on")
        let reactions = RecordLiteRules.settingReactions(true, from: chat)
        XCTAssertTrue(reactions.reactionsOn)
        XCTAssertTrue(reactions.chatOn, "reactions on leaves the chat as it was")
        let chatOff = RecordLiteRules.settingChat(false, from: reactions)
        XCTAssertFalse(chatOff.chatOn)
        XCTAssertTrue(chatOff.reactionsOn, "chat off leaves reactions on")
        let reactionsOff = RecordLiteRules.settingReactions(false, from: reactions)
        XCTAssertFalse(reactionsOff.reactionsOn)
        XCTAssertTrue(reactionsOff.chatOn, "reactions off leaves the chat on")
        var moderated = OverlaySettings(); moderated.approveFirst = false; moderated.ownerWords = ["x"]
        XCTAssertEqual(RecordLiteRules.settingChat(true, from: moderated).ownerWords, ["x"], "moderation stays as it was")
    }

    // R24.7: the pop-out's one line and the tile.
    func testSummaryAndTile() {
        XCTAssertEqual(RecordLiteRules.summary(autoRecord: true, shot: .myStage),
                       "Recording starts with the meeting, on My stage.")
        XCTAssertEqual(RecordLiteRules.summary(autoRecord: false, shot: .shareAndCamera),
                       "Recording starts when you press Record, on Share + camera.")
        XCTAssertEqual(RecordLiteRules.tileLabel, "Scenes")
        XCTAssertEqual(RecordLiteRules.tileLabel, RecordModeRules.tileLabel, "one name in both modes (R38.9)")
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
