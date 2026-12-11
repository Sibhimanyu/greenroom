import XCTest

final class RecordingPanelRulesTests: XCTestCase {
    private typealias R = RecordingPanelRules
    private let ana = PanelPerson(id: 10, name: "Ana")
    private let ben = PanelPerson(id: 11, name: "Ben")
    private let cy = PanelPerson(id: 12, name: "Cy")

    func testSixButtonsInKeyOrder() {
        XCTAssertEqual(R.buttons.map(\.key), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(R.buttons.map(\.label),
                       ["Active speaker", "One person", "Share + camera", "Side by side", "Everyone", "My stage"])
        XCTAssertEqual(Set(R.buttons.map { R.symbol(for: $0) }).count, 6)
    }

    func testChoicesShowForTheSelectedShotOnly() {
        XCTAssertEqual(R.choiceRow(for: .onePerson(1)), .init(firstPerson: true))
        XCTAssertEqual(R.choiceRow(for: .shareAndCamera(personID: nil, corner: .topLeft, widthFraction: 0.25)),
                       .init(firstPerson: true, corner: true))
        XCTAssertEqual(R.choiceRow(for: .sideBySide(1, 2)), .init(firstPerson: true, secondPerson: true))
        for shot in [Shot.activeSpeaker, .everyone, .myStage] { XCTAssertTrue(R.choiceRow(for: shot).isEmpty) }
    }

    func testPeopleShotsNeedPeople() {
        XCTAssertFalse(R.isAvailable(key: 2, people: []))
        XCTAssertTrue(R.isAvailable(key: 2, people: [ana]))
        XCTAssertFalse(R.isAvailable(key: 4, people: [ana]))
        XCTAssertTrue(R.isAvailable(key: 4, people: [ana, ben]))
        for key in [1, 3, 5, 6] { XCTAssertTrue(R.isAvailable(key: key, people: [])) }
        XCTAssertFalse(R.isAvailable(key: 7, people: [ana, ben]))
        XCTAssertNotNil(R.unavailableReason(key: 2))
        XCTAssertNil(R.unavailableReason(key: 5))
    }

    func testPickFillsTheFirstPeopleFromTheRoster() {
        let one = R.pick(key: 2, choices: ShotChoices(), people: [ana, ben])
        XCTAssertEqual(one?.shot, .onePerson(10))
        let two = R.pick(key: 4, choices: ShotChoices(), people: [ana, ben, cy])
        XCTAssertEqual(two?.shot, .sideBySide(10, 11))
    }

    func testPickKeepsAChoiceThatIsStillThere() {
        var c = ShotChoices(); c.person = 12; c.second = 10
        XCTAssertEqual(R.pick(key: 4, choices: c, people: [ana, ben, cy])?.shot, .sideBySide(12, 10))
    }

    func testPickDropsSomeoneWhoLeft() {
        var c = ShotChoices(); c.person = 99
        XCTAssertEqual(R.pick(key: 2, choices: c, people: [ana, ben])?.shot, .onePerson(10))
    }

    func testSecondIsNeverTheFirst() {
        var c = ShotChoices(); c.person = 10; c.second = 10
        XCTAssertEqual(R.pick(key: 4, choices: c, people: [ana, ben])?.shot, .sideBySide(10, 11))
    }

    func testShareAndCameraStartsOnTheShareAlone() {
        let p = R.pick(key: 3, choices: ShotChoices(), people: [ana])
        XCTAssertEqual(p?.shot, .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25))
        var c = ShotChoices(); c.person = 10; c.corner = .topLeft
        XCTAssertEqual(R.pick(key: 3, choices: c, people: [ana])?.shot,
                       .shareAndCamera(personID: 10, corner: .topLeft, widthFraction: 0.25))
    }

    func testPickRefusesWhatCannotBeBuilt() {
        XCTAssertNil(R.pick(key: 2, choices: ShotChoices(), people: []))
        XCTAssertNil(R.pick(key: 4, choices: ShotChoices(), people: [ana]))
        XCTAssertNil(R.pick(key: 0, choices: ShotChoices(), people: [ana, ben]))
        XCTAssertEqual(R.pick(key: 1, choices: ShotChoices(), people: [])?.shot, .activeSpeaker)
        XCTAssertEqual(R.pick(key: 6, choices: ShotChoices(), people: [])?.shot, .myStage)
    }

    func testAChoiceChangeRebuildsTheLiveShot() {
        var c = ShotChoices(); c.person = 11; c.corner = .topRight
        XCTAssertEqual(R.rebuilt(live: .onePerson(10), choices: c), .onePerson(11))
        XCTAssertEqual(R.rebuilt(live: .shareAndCamera(personID: 10, corner: .bottomRight, widthFraction: 0.25), choices: c),
                       .shareAndCamera(personID: 11, corner: .topRight, widthFraction: 0.25))
        XCTAssertNil(R.rebuilt(live: .everyone, choices: c))
    }

    func testPickersShowWhatIsOnAir() {
        let shown = R.choices(ShotChoices(), showing: .sideBySide(11, 12))
        XCTAssertEqual(shown.person, 11)
        XCTAssertEqual(shown.second, 12)
        let share = R.choices(ShotChoices(), showing: .shareAndCamera(personID: 10, corner: .topLeft, widthFraction: 0.4))
        XCTAssertEqual(share.corner, .topLeft)
        XCTAssertEqual(share.widthFraction, 0.4)
        var kept = ShotChoices(); kept.person = 5
        XCTAssertEqual(R.choices(kept, showing: .everyone), kept)
    }

    func testNumberKeysOneToSixOnly() {
        for n in 1...6 { XCTAssertEqual(R.shotKey(characters: "\(n)", holdsChordModifier: false), n) }
        XCTAssertNil(R.shotKey(characters: "0", holdsChordModifier: false))
        XCTAssertNil(R.shotKey(characters: "7", holdsChordModifier: false))
        XCTAssertNil(R.shotKey(characters: "12", holdsChordModifier: false))
        XCTAssertNil(R.shotKey(characters: "a", holdsChordModifier: false))
        XCTAssertNil(R.shotKey(characters: nil, holdsChordModifier: false))
        XCTAssertNil(R.shotKey(characters: "1", holdsChordModifier: true), "Command-1 is someone else's")
    }

    func testTheTagFollowsTheTake() {
        XCTAssertEqual(R.tag(recording: false, paused: false, saving: false).text, "Not recording")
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

    func testTheMeetingCaptionIsPlainAndNeverSaysClass() {
        XCTAssertEqual(R.sendCaption, "Everyone in the meeting sees this picture instead of yours.")
        XCTAssertFalse(R.sendCaption.lowercased().contains("class"))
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

    // Spec: studio-recording R14.6
    func testShotButtonsWrapToTheWidthTheyAreGiven() {
        XCTAssertEqual(R.shotColumns(width: 408), 6, "the floating panel keeps one row")
        XCTAssertEqual(R.shotColumns(width: 296), 3, "the side panel is 320 wide less its padding")
        XCTAssertEqual(R.shotColumns(width: 200), 2)
        XCTAssertEqual(R.shotColumns(width: 0), 2)
        for width in stride(from: 100.0, through: 600.0, by: 10.0) {
            XCTAssertEqual(6 % R.shotColumns(width: width), 0, "a whole number of rows at \(width)")
        }
    }
}
