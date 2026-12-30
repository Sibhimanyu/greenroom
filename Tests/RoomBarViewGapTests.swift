import XCTest

/// The bar while you share, its menus, and what your view shows (plans/rooms/reports/n4-mac-fixes-2.md).
@MainActor final class RoomBarViewGapTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/" + path), encoding: .utf8)
    }

    func testAQuestionAskedFromTheBarOpensTheRoomThatShowsIt() throws {
        XCTAssertTrue(RoomSharing.needsRoom(sheet: false, page: .room, phonePairing: false, question: true))
        XCTAssertFalse(RoomSharing.needsRoom(sheet: false, page: .room, phonePairing: false))
        XCTAssertTrue(try source("Live/LiveRoomStore+Model.swift").contains("question: deleteQuestion != nil"))
    }

    func testAMirroredScreenIsAnsweredInTheAudienceWindow() {
        var audience = RoomAudience()
        audience.hasNewScreen = true
        XCTAssertTrue(audience.asksOnTheBar)
        audience.isMirrored = true
        XCTAssertFalse(audience.asksOnTheBar, "nothing on the bar can answer it")
    }

    func testThePausedTimeSaysSo() {
        XCTAssertEqual(RoomRecordingRules.barTime(seconds: 252, paused: false), "4:12")
        XCTAssertEqual(RoomRecordingRules.barTime(seconds: 252, paused: true), "Paused 4:12")
    }

    func testAPressInAnotherAppClosesTheMenu() {
        var added = 0, removed = 0, closed = 0
        var press: () -> Void = {}
        let clicks = RoomOutsideClicks(add: { press = $0; added += 1; return added }, remove: { _ in removed += 1 })
        clicks.close = { closed += 1 }
        clicks.follow(open: false)
        XCTAssertEqual(added, 0, "nothing is listened for with no menu")
        clicks.follow(open: true)
        clicks.follow(open: true)
        XCTAssertEqual(added, 1)
        press()
        XCTAssertEqual(closed, 1)
        clicks.follow(open: false)
        XCTAssertEqual(removed, 1)
    }

    func testTheBarGoingTakesItsMenusWithIt() throws {
        let code = try source("Bar/SharingBarWindow.swift")
        let hide = try XCTUnwrap(code.range(of: "func hide(room: NSWindow?) {"))
        XCTAssertTrue(code[hide.upperBound...].prefix(400).contains("RoomsMenus.shared.close()"))
        XCTAssertTrue(try source("Bar/SharingBar.swift").contains("clicks.follow(open:"))
    }

    func testAMissingMicrophoneCardCanBePutAway() {
        var model = RoomModel(room: SavedRoom(name: "Room"))
        model.recordingInfo = RoomRecordingInfo(picture: "", sounds: [])
        model.recordingInfo?.sounds = [RoomRecordingRules.phone(id: "p", name: "Phone", level: nil, sending: false, muted: false)]
        model.recordingInfo?.sounds[0].missing = true
        let words = model.recordingInfo!.sounds[0].text
        XCTAssertEqual(RoomBarCard.current(model, seenQuestions: []), .problem(words, button: "OK"))
        XCTAssertNil(RoomBarCard.current(model, seenQuestions: [], putAway: words))
        XCTAssertNotNil(RoomBarCard.current(model, seenQuestions: [], putAway: "another one"))
    }

    func testATurnedAwayKnockOffersOnlyLetIn() {
        var model = RoomModel(room: SavedRoom(name: "Room"))
        model.waiting = [RoomKnock(id: "sam", name: "Sam", detail: "")]
        XCTAssertTrue(RoomPeopleScreenContent.from(model, talking: []).doorWaits)
        model.knocks = [RoomKnock(id: "li", name: "Li", detail: "")]
        XCTAssertFalse(RoomPeopleScreenContent.from(model, talking: []).doorWaits)
    }

    func testSomeoneAskingToHelpIsNotHiddenByTheGuestList() throws {
        var helper = RoomKnock(id: "crew:1", name: "Maya", detail: "maya@example.com")
        let guests = [RoomKnock(id: "a", name: "A", detail: ""), RoomKnock(id: "b", name: "B", detail: "")]
        XCTAssertEqual(RoomLetAll.others(guests + [helper]).map(\.id), ["crew:1"])
        XCTAssertEqual(RoomLetAll.others([guests[0], helper]), [], "with no list the cards show them one at a time")
        helper.wasTurnedAway = false
        for view in ["People/PeoplePanel.swift", "Room/DoorNotice.swift", "Bar/SharingBar.swift"] {
            XCTAssertTrue(try source(view).contains("RoomDoorOthers("), view)
        }
    }

    func testAPresentersLaptopShowsNoMicOrCamera() {
        let presenter = RoomPerson(id: "laptop:1", name: "Maya", tint: .sage, place: "Presenter")
        XCTAssertFalse(presenter.hasMic || presenter.hasCamera)
        let guest = RoomPerson(id: "zoom:4", name: "Li", tint: .sage, place: "")
        XCTAssertTrue(guest.hasMic && guest.hasCamera)
    }

    func testYourPictureIsNotCroppedWithTheCameraOff() {
        var model = RoomModel(room: SavedRoom(name: "Room"))
        XCTAssertTrue(model.fillsPicture)
        model.cameraOn = false
        XCTAssertFalse(model.fillsPicture)
    }
}
