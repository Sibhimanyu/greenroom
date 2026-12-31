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

    // R24.6: the read-only line lists every key, in order.
    func testKeysLineListsEveryShotKey() {
        let line = StudioSettingsRules.keysLine
        for part in ["1 Active speaker", "2 One person", "3 Share + camera", "4 Side by side", "5 Everyone", "6 Me", "S lines up the person sharing"] {
            XCTAssertTrue(line.contains(part), part)
        }
        XCTAssertFalse(line.lowercased().contains("class"))
    }

    // Spec: studio-recording R149.1 (no chat switch; reactions are the only one)
    func testReactionsAreASwitchAndTheSavedChatKeyIsLeftAlone() {
        for saved in [false, true] {
            let on = RecordLiteRules.settingReactions(true, from: OverlaySettings(savedChatOn: saved))
            XCTAssertTrue(on.reactionsOn)
            XCTAssertEqual(on.savedChatOn, saved)
            let off = RecordLiteRules.settingReactions(false, from: on)
            XCTAssertFalse(off.reactionsOn)
            XCTAssertEqual(off.savedChatStyle, saved ? "liveComments" : "off")
        }
    }

    // R24.7: the pop-out's one line and the tile.
    func testSummaryAndTile() {
        XCTAssertEqual(RecordLiteRules.summary(autoRecord: true, scene: "Me"),
                       "Recording starts with the meeting, on Me.")
        XCTAssertEqual(RecordLiteRules.summary(autoRecord: false, scene: "Share + camera"),
                       "Recording starts when you press Record, on Share + camera.")
        XCTAssertEqual(RecordLiteRules.tileLabel, "Recording")
        XCTAssertEqual(RecordLiteRules.tileLabel, RecordTileRules.label, "one name in both modes (R38.9)")
        XCTAssertEqual(RecordLiteRules.headerValue(scene: "Everyone"), "Everyone")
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
