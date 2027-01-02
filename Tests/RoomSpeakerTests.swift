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

extension RoomSpeakerTests {
    /// The engine is not compiled into the tests, so its source is read: until the picture is up, a call that waits
    /// for an open session does nothing, and the room opens without what it was asked for.
    func testNothingARoomOpensWithIsSetTooEarly() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")
        let files = try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("CoordinatorController") }
        let engine = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
        func body(_ name: String) throws -> Substring {
            let start = try XCTUnwrap(engine.range(of: "func \(name)("), name).upperBound
            let end = try XCTUnwrap(engine.range(of: "\n    }\n", range: start..<engine.endIndex)).lowerBound
            return engine[start..<end]
        }
        let open = try body("openSoloRoom")
        let early = open[..<(try XCTUnwrap(open.range(of: "startRecordingFlow()"))).lowerBound]
        XCTAssertTrue(early.contains("speakerDeviceUID = uid"))
        for call in early.matches(of: /\b(chooseRoom\w+)\(/) {
            XCTAssertFalse(try body(String(call.1)).contains("phase.isSessionUp"), String(call.1))
        }
    }
}
