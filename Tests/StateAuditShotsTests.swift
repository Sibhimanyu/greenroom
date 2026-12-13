import XCTest

/// Spec: studio-recording R30, the state audit: trivial states thought through (nothing shown that cannot apply,
/// no dead ends, nothing leaking between meetings).
final class StateAuditShotsTests: XCTestCase {
    // MARK: R30.3 keys in the side panel

    // Spec: studio-recording R30.3, R35.2
    func testThePanelKeysAreTheSameInBothHosts() {
        typealias R = RecordingPanelRules
        XCTAssertEqual(R.panelKey(characters: "4", keyCode: 21, holdsChordModifier: false), .queue(4))
        XCTAssertEqual(R.panelKey(characters: "s", keyCode: 1, holdsChordModifier: false), .queueSharer)
        XCTAssertEqual(R.panelKey(characters: "\r", keyCode: 36, holdsChordModifier: false), .cut)
        XCTAssertEqual(R.panelKey(characters: nil, keyCode: 51, holdsChordModifier: false), .back)
        XCTAssertNil(R.panelKey(characters: "4", keyCode: 21, holdsChordModifier: true), "Command-4 is someone else's")
        XCTAssertNil(R.panelKey(characters: "x", keyCode: 7, holdsChordModifier: false))
    }

    // Spec: studio-recording R30.3
    func testTheSidePanelTakesKeysOnlyWhenOpenKeyAndNotTyping() {
        typealias R = RecordingPanelRules
        XCTAssertTrue(R.sidePanelTakesKeys(sideOpen: true, meetingWindowIsKey: true, textFieldFocused: false))
        XCTAssertFalse(R.sidePanelTakesKeys(sideOpen: false, meetingWindowIsKey: true, textFieldFocused: false))
        XCTAssertFalse(R.sidePanelTakesKeys(sideOpen: true, meetingWindowIsKey: false, textFieldFocused: false))
        XCTAssertFalse(R.sidePanelTakesKeys(sideOpen: true, meetingWindowIsKey: true, textFieldFocused: true),
                       "typing in Chat or a filter field is never a shot key")
    }

    // MARK: R30.6 chat and reactions on the recording are visible

    // Spec: studio-recording R30.6
    func testTheIndicatorSaysWhatIsOnTheRecordingAndHowManyWait() {
        var s = OverlaySettings()
        XCTAssertNil(OverlayIndicator.line(settings: s, waiting: 5), "nothing on: nothing to say")
        s.chatOn = true
        XCTAssertEqual(OverlayIndicator.line(settings: s, waiting: 0)?.text, "Chat on the recording", "R44.6: reactions are separate")
        s.reactionsChosen = true
        XCTAssertEqual(OverlayIndicator.line(settings: s, waiting: 0)?.text, "Chat and reactions on the recording")
        s.reactionsChosen = false
        XCTAssertEqual(OverlayIndicator.line(settings: s, waiting: 0)?.text, "Chat on the recording")
        XCTAssertEqual(OverlayIndicator.line(settings: s, waiting: 2)?.text, "Chat on the recording \u{00B7} 2 waiting")
        XCTAssertEqual(OverlayIndicator.line(settings: s, waiting: 2)?.waiting, 2)
        s.approveFirst = false
        XCTAssertEqual(OverlayIndicator.line(settings: s, waiting: 2)?.waiting, 0, "nothing waits when approve-first is off")
        s.chatOn = false
        s.reactionsChosen = true
        XCTAssertEqual(OverlayIndicator.line(settings: s, waiting: 3)?.text, "Reactions on the recording", "no waiting count without chat")
    }

    // MARK: R30.17 the panel fits the screen

    // Spec: studio-recording R30.17
    func testTheFloatingPanelNeverExceedsTheVisibleScreen() {
        typealias R = RecordingPanelRules
        XCTAssertEqual(R.floatingHeight(needed: 600, visibleHeight: 1000), 600, "room to spare: its own height")
        XCTAssertEqual(R.floatingHeight(needed: 880, visibleHeight: 800), 752, "capped, a margin each side")
        XCTAssertEqual(R.floatingHeight(needed: 880, visibleHeight: 200), 240, "a floor on a tiny screen")
        XCTAssertEqual(R.sideGridMinHeight(tileHeight: 90, gap: 8), 188, "the side grid keeps two rows")
        XCTAssertGreaterThan(R.chatListMinHeight, 0)
        XCTAssertLessThan(R.chatListMinHeight, 250)
    }

    // The caption no longer says the meeting might see the program (R29.4).
    func testTheOverlayCaptionDoesNotPromiseTheMeetingSeesIt() {
        XCTAssertFalse(RecordingPanelRules.overlayCaption.localizedCaseInsensitiveContains("meeting sees"))
    }

    // MARK: R30 lower list: who Active speaker shows

    // Spec: studio-recording R30 (lower list)
    func testActiveSpeakerSkipsSomeoneWithTheCameraOffWhenAnotherIsOn() {
        let full = CGRect(origin: .zero, size: DirectorRules.programSize)
        // The speaker (9) has no camera; 3 and 4 do.
        let s = DirectorSources(people: [3, 4], ownerCameraOn: true, speaker: 9)
        XCTAssertEqual(DirectorRules.layout(for: .activeSpeaker, sources: s), [ProgramCell(source: .person(3), rect: full)])
        // Only the owner's camera is on.
        let mine = DirectorSources(people: [], ownerCameraOn: true, speaker: 9)
        XCTAssertEqual(DirectorRules.layout(for: .activeSpeaker, sources: mine), [ProgramCell(source: .ownerCamera, rect: full)])
        // The owner speaks with the camera off; someone else's is on.
        let ownerOff = DirectorSources(people: [3], ownerCameraOn: false, speaker: SpeakerDwell.owner)
        XCTAssertEqual(DirectorRules.layout(for: .activeSpeaker, sources: ownerOff), [ProgramCell(source: .person(3), rect: full)])
        // Nobody has a camera on: the speaker's own name card.
        let none = DirectorSources(people: [], ownerCameraOn: false, speaker: 9)
        XCTAssertEqual(DirectorRules.layout(for: .activeSpeaker, sources: none), [ProgramCell(source: .person(9), rect: full)])
        // A speaker whose camera is on is shown.
        let on = DirectorSources(people: [3, 9], ownerCameraOn: true, speaker: 9)
        XCTAssertEqual(DirectorRules.layout(for: .activeSpeaker, sources: on), [ProgramCell(source: .person(9), rect: full)])
    }
}
