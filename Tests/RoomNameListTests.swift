import XCTest

/// The Participants part and piece: who is named, in what order, and the card they are drawn on.
final class RoomNameListTests: XCTestCase {
    private func person(_ name: String, picture: UInt32? = nil) -> RoomPanelPerson {
        RoomPanelPerson(id: name, name: name, picture: picture)
    }

    private func names(_ list: RoomNameList, _ people: [RoomPanelPerson]) -> [String] {
        list.arranged(people).map(\.name)
    }

    func testTheTalkingAndLatelyHeardComeFirstAndStayPut() {
        let people = ["Zoya", "Bala", "asha", "Meera", "Li 10", "Li 2"].map { person($0) }
        var list = RoomNameList()
        XCTAssertEqual(names(list, people), ["asha", "Bala", "Li 2", "Li 10", "Meera", "Zoya"])
        XCTAssertTrue(list.heard(["Zoya"], at: 100))
        XCTAssertEqual(names(list, people).prefix(2), ["Zoya", "asha"])
        XCTAssertTrue(list.heard(["Meera", "Zoya"], at: 101))
        XCTAssertEqual(names(list, people).prefix(3), ["Zoya", "Meera", "asha"], "a newcomer goes under those already there")
        XCTAssertFalse(list.heard(["Meera"], at: 102), "nothing reads differently after a breath")
        XCTAssertEqual(list.arranged(people).filter(\.talking).map(\.name), ["Zoya", "Meera"])
        XCTAssertTrue(list.heard([], at: 104), "Talking goes")
        XCTAssertEqual(list.arranged(people).filter(\.talking), [])
        XCTAssertEqual(names(list, people).prefix(2), ["Zoya", "Meera"], "lately heard, so still on top")
        XCTAssertTrue(list.heard([], at: 101 + RoomNameList.latelyFor))
        XCTAssertEqual(names(list, people).prefix(2), ["Meera", "asha"], "Zoya was last heard first")
        XCTAssertTrue(list.heard([], at: 200))
        XCTAssertEqual(names(list, people).first, "asha")
    }

    func testTheCountAndThoseHereAreNamed() {
        XCTAssertEqual(RoomPanelPerson.count(1), "1 participant")
        XCTAssertEqual(RoomPanelPerson.count(12), "12 participants")
        var model = RoomModel(room: SavedRoom(name: "Room"))
        model.micOn = false
        model.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true),
                         RoomPerson(id: "7", name: "Noor", tint: .oat, place: "Participant", micOn: false),
                         RoomPerson(id: "phone", name: "Phone", tint: .oat, place: "Phone", isYourDevice: true),
                         RoomPerson(id: "gone", name: "Gone", tint: .oat, place: "Presenter \u{00B7} Away", away: RoomPersonAway()),
                         RoomPerson(id: "laptop:1", name: "Kit", tint: .oat, place: "Presenter, sharing"),
                        RoomPerson(id: "crew:1", name: "Omar", tint: .oat, pass: .crew, place: "Moderator", menu: [.makeOperator])]
        model.knocks = [RoomKnock(id: "k", name: "At the door", detail: "")]
        let made = RoomNamesRules.people(model) { UInt32($0) }
        XCTAssertEqual(made.map(\.name), ["You", "Noor"], "participants only")
        XCTAssertEqual(made.map(\.muted), [true, true])
        XCTAssertEqual(made.map(\.picture), [SpeakerDwell.owner, 7])
        XCTAssertEqual(made.map(\.role), [nil, nil])
        XCTAssertEqual(made.map(\.hasSound), [true, true])
    }

    func testTheCardIsDrawnAndCountsWhoDoesNotFit() throws {
        XCTAssertNil(RoomPanelArt.list([], size: CGSize(width: 500, height: 600)))
        let size = CGSize(width: 500, height: 400)
        let many = (1...40).map { person(String(format: "Person %02d", $0)) }
        let all = try XCTUnwrap(RoomPanelArt.list(many, size: size))
        XCTAssertEqual(all.width, 500)
        // Those past the last row are only counted: who they are changes nothing.
        var changed = many
        changed[39].name = "Somebody else"
        XCTAssertEqual(all.dataProvider?.data as Data?, RoomPanelArt.list(changed, size: size)?.dataProvider?.data as Data?)
        changed = many
        changed[0].muted = true
        XCTAssertNotEqual(all.dataProvider?.data as Data?, RoomPanelArt.list(changed, size: size)?.dataProvider?.data as Data?)
    }

    func testTheFeedDrawsAgainOnlyWhenTheListReadsDifferently() {
        let feed = RoomPanelFeed()
        let size = CGSize(width: 500, height: 600)
        func ask() {
            _ = feed.image(.list, size: size, host: "Asha")
            feed.settle()
        }
        ask()
        XCTAssertEqual(feed.drawn, 0, "nobody to name")
        feed.set(people: [person("Noor", picture: 7), person("Li", picture: 8)])
        ask()
        XCTAssertEqual(feed.drawn, 1)
        feed.heard([], at: 10)
        ask()
        XCTAssertEqual(feed.drawn, 1)
        feed.heard([8], at: 11)
        ask()
        XCTAssertEqual(feed.drawn, 2)
        feed.heard([8], at: 11.5)
        ask()
        XCTAssertEqual(feed.drawn, 2)
        feed.clear()
        XCTAssertNil(feed.image(.list, size: size, host: "Asha"))
    }

    func testYourOwnRowCarriesYourName() {
        var you = person("You")
        you.isYou = true
        XCTAssertEqual(RoomPanelFeed.named([you], host: "Asha", names: RoomNameList()).map(\.name), ["Asha"])
        XCTAssertEqual(RoomPanelFeed.named([you], host: "You", names: RoomNameList()).map(\.name), ["Host"])
    }

    func testTheNewPartIsAWordsCardAndTheGridIsTheGallery() {
        XCTAssertEqual(RoomLayoutRole.everyone.title, "Gallery")
        XCTAssertEqual(RoomLayoutRole.everyone.rawValue, "everyone", "saved layouts keep working")
        XCTAssertEqual(RoomLayoutRole.list.title, "Participants")
        XCTAssertTrue(RoomLayoutRole.list.isPanel)
        XCTAssertEqual(RoomPanelKind(role: .list), .list)
        var layout = RoomOwnLayout(name: "L")
        layout.add(.list)
        layout.add(.everyone)
        XCTAssertEqual(RoomMineLayouts.pieces(layout), [.everyone, .list])
        XCTAssertEqual(SecondDisplayRules.title(.everyone), "Gallery")
        XCTAssertEqual(SecondDisplayRules.title(.list), "Participants")
    }

    func testCamerasComeFirstInTheGallery() {
        var auto = RoomAuto()
        var inputs = RoomAuto.Inputs()
        inputs.others = Array(1...12)
        inputs.cameraOff = [1, 2, 3, 4]
        inputs.mode = .everyone
        let picture = auto.step(inputs, now: 1).picture
        XCTAssertEqual(picture.main, [SpeakerDwell.owner, 5, 6, 7, 8, 9, 10, 11, 12])
        XCTAssertEqual(picture.more, 4)
        inputs.others = Array(1...5)
        XCTAssertEqual(auto.step(inputs, now: 2).picture.main, [SpeakerDwell.owner, 5, 1, 2, 3, 4])
    }
}

/// "Picture and working" (UI-RULES), read from the source: views and windows can't be built here.
final class RoomPictureAndWorkingTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testEveryPieceOfAPrivateDisplayIsGivenTheActions() throws {
        let page = try source("App/UI/Rooms/PeopleScreen/PeopleScreenView.swift")
        let cards = try XCTUnwrap(page.components(separatedBy: "switch piece {").last?.components(separatedBy: "case .recording: EmptyView()").first)
        for piece in SecondPiece.allCases where piece != .recording && piece != .speaker {
            let body = try XCTUnwrap(cards.components(separatedBy: "case .\(piece.rawValue):").dropFirst().first, piece.rawValue)
            XCTAssertTrue(body.components(separatedBy: "case .")[0].contains("actions: actions"), "\(piece.rawValue)")
        }
        XCTAssertTrue(page.contains("RoomPersonPress(person: people.roster[one.id], actions: actions)"), "the speaker")
        // The recording piece is the recording panel, built with the display\u{2019}s own actions.
        XCTAssertTrue(try source("App/UI/Rooms/PeopleScreen/LiveRoomPeopleScreen.swift")
            .contains("RoomRecordingPanel(model: model, actions: actions)"))
    }

    func testADisplayThatIsBeingSharedIsKnown() {
        var share = RoomSeenShare(sharing: true, wholeDisplay: true, display: "AAA|BBB")
        XCTAssertTrue(share.shows(display: "AAA"))
        XCTAssertTrue(share.shows(display: "BBB"))
        XCTAssertFalse(share.shows(display: "CCC"))
        share.wholeDisplay = false
        XCTAssertFalse(share.shows(display: "AAA"), "one app\u{2019}s windows, not the display")
    }

    func testTheAudiencePictureTakesNoClicks() throws {
        XCTAssertEqual(RoomWindowKind.audienceCopy.rules.presses, .through)
        let projector = try source("App/Layout/RoomScreenWindow.swift")
        for handler in ["mouseDown", "mouseUp", "NSClickGestureRecognizer"] { XCTAssertFalse(projector.contains(handler), handler) }
    }
}
