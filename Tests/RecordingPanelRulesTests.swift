import XCTest

final class RecordingPanelRulesTests: XCTestCase {
    private typealias R = RecordingPanelRules
    private let ana = PanelPerson(id: 10, name: "Ana")
    private let ben = PanelPerson(id: 11, name: "Ben")
    private let cy = PanelPerson(id: 12, name: "Cy")

    func testTheCornerOnAirIsKept() {
        let share = R.choices(ShotChoices(), showing: .shareAndCamera(personID: 10, corner: .topLeft, widthFraction: 0.4))
        XCTAssertEqual(share.corner, .topLeft)
        XCTAssertEqual(share.widthFraction, 0.4)
        var kept = ShotChoices(); kept.corner = .topRight
        XCTAssertEqual(R.choices(kept, showing: .everyone), kept)
    }

    // Spec: studio-recording R20.3
    func testACornerChangeRebuildsOnlyALiveShareShot() {
        XCTAssertEqual(R.cornered(live: .shareAndCamera(personID: 10, corner: .bottomRight, widthFraction: 0.25), corner: .topLeft),
                       .shareAndCamera(personID: 10, corner: .topLeft, widthFraction: 0.25))
        XCTAssertNil(R.cornered(live: .everyone, corner: .topLeft))
    }

    func testNumberKeysOneToNineOnly() {
        for n in 1...9 { XCTAssertEqual(R.shotKey(characters: "\(n)", holdsChordModifier: false), n) }
        XCTAssertNil(R.shotKey(characters: "0", holdsChordModifier: false))
                XCTAssertNil(R.shotKey(characters: "12", holdsChordModifier: false))
        XCTAssertNil(R.shotKey(characters: "a", holdsChordModifier: false))
        XCTAssertNil(R.shotKey(characters: nil, holdsChordModifier: false))
        XCTAssertNil(R.shotKey(characters: "1", holdsChordModifier: true), "Command-1 is someone else's")
    }

    func testTheTagFollowsTheTake() {
        XCTAssertEqual(R.tag(recording: false, paused: false, saving: false).text, "Preview", "R30.18")
        XCTAssertFalse(R.tag(recording: false, paused: false, saving: false).live)
        XCTAssertEqual(R.tag(recording: true, paused: false, saving: false).text, "REC")
        XCTAssertTrue(R.tag(recording: true, paused: false, saving: false).live)
        XCTAssertEqual(R.tag(recording: true, paused: true, saving: false).text, "Paused")
        XCTAssertEqual(R.tag(recording: true, paused: false, saving: true).text, "Saving")
    }

    func testSpeakerCaption() {
        XCTAssertNil(R.speakerCaption(speaker: nil, ownerName: "Me", people: [ana]))
        XCTAssertEqual(R.speakerCaption(speaker: 10, ownerName: "Me", people: [ana, ben]), "Ana")
        XCTAssertEqual(R.speakerCaption(speaker: SpeakerDwell.owner, ownerName: "Me", people: [ana]), "Me")
        XCTAssertNil(R.speakerCaption(speaker: 77, ownerName: "Me", people: [ana]))
    }

    func testTheRefusalSentenceNeverSaysClass() {
        // Spec: studio-recording R29.7
        for key in ["other-sharing", "host-only", "disabled", "ended", "no-licence", "x"] {
            XCTAssertFalse(ChannelRules.refusalSentence(reason: key).lowercased().contains("class"))
        }
    }
}

// Spec: studio-recording R14.6, where the panel lives follows the live surface.
extension RecordingPanelRulesTests {
    // Spec: studio-recording R14.6
    func testTheHostFollowsTheLiveSurface() {
        XCTAssertEqual(R.host(surfaceIsWindow: true), .sidePanel)
        XCTAssertEqual(R.host(surfaceIsWindow: false), .floating)
    }

    // Spec: studio-recording R14.6
    func testTheShortcutOpensTheHostForTheSurface() {
        XCTAssertEqual(R.toggle(surfaceIsWindow: true, sideOpen: false, floatingOpen: false),
                       .init(openSide: true))
        XCTAssertEqual(R.toggle(surfaceIsWindow: false, sideOpen: false, floatingOpen: false),
                       .init(openFloating: true))
    }

    // Spec: studio-recording R14.6
    func testTheShortcutClosesWhatIsOpenOnThatSurface() {
        XCTAssertEqual(R.toggle(surfaceIsWindow: true, sideOpen: true, floatingOpen: false), .init(closeSide: true))
        XCTAssertEqual(R.toggle(surfaceIsWindow: false, sideOpen: false, floatingOpen: true), .init(closeFloating: true))
    }

    // Spec: studio-recording R14.6
    func testTheShortcutNeverLeavesBothOpen() {
        // The other host is still open (it missed a surface change): close it and open the right one.
        XCTAssertEqual(R.toggle(surfaceIsWindow: true, sideOpen: false, floatingOpen: true),
                       .init(openSide: true, closeFloating: true))
        XCTAssertEqual(R.toggle(surfaceIsWindow: false, sideOpen: true, floatingOpen: false),
                       .init(closeSide: true, openFloating: true))
    }

    // Spec: studio-recording R14.6
    func testASurfaceChangeMovesTheOpenPanelToTheOtherHost() {
        XCTAssertEqual(R.surfaceChanged(surfaceIsWindow: false, sideOpen: true, floatingOpen: false),
                       .init(closeSide: true, openFloating: true))
        XCTAssertEqual(R.surfaceChanged(surfaceIsWindow: true, sideOpen: false, floatingOpen: true),
                       .init(openSide: true, closeFloating: true))
    }

    // Spec: studio-recording R14.6
    func testASurfaceChangeLeavesAClosedPanelAndARightPlacedOneAlone() {
        XCTAssertTrue(R.surfaceChanged(surfaceIsWindow: false, sideOpen: false, floatingOpen: false).isNothing)
        XCTAssertTrue(R.surfaceChanged(surfaceIsWindow: true, sideOpen: true, floatingOpen: false).isNothing)
        XCTAssertTrue(R.surfaceChanged(surfaceIsWindow: false, sideOpen: false, floatingOpen: true).isNothing)
    }

    // Spec: studio-recording R135 (owner, 2026-12-22: the panel was placed, then pulled into the Meeting window)
    func testAPanelTheWorkspacePlacesStaysItsOwnWindow() {
        XCTAssertTrue(R.surfaceChanged(surfaceIsWindow: true, workspacePlaces: true, sideOpen: false, floatingOpen: true).isNothing)
        XCTAssertTrue(R.surfaceChanged(surfaceIsWindow: true, workspacePlaces: true, sideOpen: false, floatingOpen: false).isNothing,
                      "closed stays closed")
    }

    // Spec: studio-recording R135
    func testItsButtonOpensAndClosesThatWindowNotTheSideColumn() {
        XCTAssertEqual(R.toggle(surfaceIsWindow: true, workspacePlaces: true, sideOpen: false, floatingOpen: true), .init(closeFloating: true))
        XCTAssertEqual(R.toggle(surfaceIsWindow: true, workspacePlaces: true, sideOpen: false, floatingOpen: false), .init(openFloating: true))
    }
}
