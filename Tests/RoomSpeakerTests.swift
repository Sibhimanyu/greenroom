import XCTest

/// The speaker a room plays through (day 31).
final class RoomSpeakerTests: XCTestCase {
    func testAnUnpluggedSpeakerGivesWayToTheMacsOwn() {
        XCTAssertEqual(RoomSpeakerRules.inUse(chosen: "pods", present: ["mac", "pods"]), "pods")
        XCTAssertEqual(RoomSpeakerRules.inUse(chosen: "pods", present: ["mac"]), "")
        XCTAssertEqual(RoomSpeakerRules.inUse(chosen: "", present: ["mac"]), "")
    }

    func testTheCallIsOnlyToldOnceSomethingWasChosen() {
        XCTAssertEqual(RoomSpeakerRules.call(inUse: "", told: nil, macs: "mac"), .leave)
        XCTAssertEqual(RoomSpeakerRules.call(inUse: "pods", told: nil, macs: "mac"), .device("pods"))
        // Back to the Mac's own, or unplugged: it is named, or the call would stay where it was.
        XCTAssertEqual(RoomSpeakerRules.call(inUse: "", told: "pods", macs: "mac"), .device("mac"))
        XCTAssertEqual(RoomSpeakerRules.call(inUse: "", told: "pods", macs: nil), .leave)
    }

    func testLoudspeakersOnEitherOutputCountForTheEcho() {
        XCTAssertFalse(RoomSpeakerRules.loud(macs: false, chosen: nil))
        XCTAssertFalse(RoomSpeakerRules.loud(macs: false, chosen: false))
        XCTAssertTrue(RoomSpeakerRules.loud(macs: false, chosen: true))
        XCTAssertTrue(RoomSpeakerRules.loud(macs: true, chosen: false))
    }

    func testWorkingDevicesAreNotSpeakers() {
        XCTAssertTrue(RoomSpeakerRules.isListed(uid: "BuiltInSpeakerDevice", name: "MacBook Speakers"))
        XCTAssertFalse(RoomSpeakerRules.isListed(uid: "CADefaultDeviceAggregate-1", name: "x"))
        XCTAssertFalse(RoomSpeakerRules.isListed(uid: "zz", name: "ZoomAudioDevice"))
    }

    func testARoomKeepsItsSpeakerAndTheChangeGoesBack() {
        var room = SavedRoom(name: "Hall")
        room.speakerUID = "pods"
        let kept = try? JSONDecoder().decode(SavedRoom.self, from: JSONEncoder().encode(room))
        XCTAssertEqual(kept?.speakerUID, "pods")
    }

    func testTheSpeakerIsAskedOnlyWhereThereIsMoreThanOne() {
        let two = [RoomDeviceChoice(id: "mac", name: "MacBook Speakers"), RoomDeviceChoice(id: "pods", name: "AirPods")]
        var page = RoomSetupPage(room: SavedRoom(name: "Hall"))
        page.speakers = [two[0]]
        XCTAssertFalse(RoomSetupRules.youRows(page).contains(.speaker))
        page.speakers = two
        XCTAssertTrue(RoomSetupRules.youRows(page).contains(.speaker))
        page.speakers = [two[0]]
        page.room.speakerUID = "gone"
        XCTAssertTrue(RoomSetupRules.youRows(page).contains(.speaker))
    }
}

extension RoomSpeakerTests {
    func testTheMicrophoneMenuAsksForTheSpeakerBesideIt() {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.micChoices = [RoomDeviceChoice(id: "", name: "Same as the Mac", isChosen: true), RoomDeviceChoice(id: "m1", name: "Yeti")]
        var chosen: [String] = []
        var actions = RoomActions()
        actions.chooseSpeaker = { chosen.append($0) }
        XCTAssertFalse(RoomBarMenus.entries(.mic, model: m, actions: actions).contains { $0.title == RoomBarMenus.speaker })
        m.speakerChoices = [RoomDeviceChoice(id: "", name: "Same as the Mac", isChosen: true), RoomDeviceChoice(id: "pods", name: "AirPods")]
        let row = RoomBarMenus.entries(.mic, model: m, actions: actions).first { $0.title == RoomBarMenus.speaker }
        row?.choices?().last?.action()
        XCTAssertEqual(chosen, ["pods"])
    }
}
