import XCTest

/// Day 28: emoji on people, the questions page’s taps grouped, raised hands, and what the web is told of them.
@MainActor final class RoomReactionTests: XCTestCase {
    private let clap = "\u{1F44F}", heart = "\u{2764}\u{FE0F}", thumb = "\u{1F44D}", joy = "\u{1F602}"

    func testAPersonsNewEmojiReplacesTheOldAndGoesAfterThreeSeconds() {
        var r = RoomReactions()
        r.person("zoom:1", clap, at: 10)
        r.person("zoom:1", heart, at: 11)
        XCTAssertEqual(r.byPerson["zoom:1"]?.emoji, heart)
        XCTAssertEqual(r.byPerson.count, 1)
        r.prune(at: 13.9)
        XCTAssertNotNil(r.byPerson["zoom:1"])
        r.prune(at: 14)
        XCTAssertNil(r.byPerson["zoom:1"])
        // A call's emoji is on their tile, never at the edge; the audience screen counts it without a name.
        r.person("you", clap, at: 20)
        XCTAssertTrue(r.crowd.isEmpty)
        XCTAssertEqual(r.everyone.map(\.text), [clap])
    }

    func testTapsOfAKindCountUpInPlaceAndGoThreeSecondsAfterTheLast() {
        var r = RoomReactions()
        r.taps([clap: 2], at: 0)
        r.taps([heart: 1], at: 1)
        r.taps([clap: 10], at: 2)
        XCTAssertEqual(r.crowd.map(\.text), ["\(clap) 12", heart])
        XCTAssertEqual(r.crowd.first?.spoken, "12 claps from the audience")
        XCTAssertEqual(r.next(after: 2), 4)
        r.prune(at: 4.5)
        XCTAssertEqual(r.crowd.map(\.emoji), [clap])
        r.prune(at: 5)
        XCTAssertTrue(r.isEmpty)
        XCTAssertNil(r.next(after: 5))
    }

    func testAtMostThreeKindsTheMostTappedInTheOrderTheyCame() {
        var r = RoomReactions()
        r.taps([clap: 1], at: 0)
        r.taps([heart: 5], at: 0.1)
        r.taps([thumb: 2], at: 0.2)
        r.taps([joy: 3], at: 0.3)
        XCTAssertEqual(r.crowd.map(\.emoji), [heart, thumb, joy])
        r.taps([clap: 9], at: 0.4)
        XCTAssertEqual(r.crowd.map(\.emoji), [clap, heart, joy])
    }

    func testAFloodStaysThreeGroupsAndNothingIsLeft() {
        var r = RoomReactions()
        for i in 0..<2000 { r.taps([[clap, heart, thumb, joy][i % 4]: 1], at: Double(i) / 200) }
        XCTAssertEqual(r.crowd.count, 3)
        XCTAssertEqual(r.everyone.count, 3)
        XCTAssertEqual(r.crowd.first?.count, 500)
        r.prune(at: 13)
        XCTAssertTrue(r.isEmpty)
    }

    func testHandsKeepTheOrderTheyWentUp() {
        var r = RoomReactions()
        XCTAssertEqual(r.raised(["zoom:2"]), ["zoom:2"])
        XCTAssertEqual(r.raised(["zoom:1", "zoom:2"]), ["zoom:1"])
        XCTAssertEqual(r.hands, ["zoom:2", "zoom:1"])
        XCTAssertEqual(r.hand("zoom:1"), 2)
        XCTAssertEqual(r.raised(["zoom:1"]), [])
        XCTAssertEqual(r.hand("zoom:1"), 1)
        XCTAssertNil(r.hand("zoom:2"))
    }

    func testTheLineForHandsGroupsAndSaysNothingOfOnesAlreadyUp() {
        var news = RoomHandNews()
        // Up as the call came up: shown, not said.
        XCTAssertNil(news.step(new: ["a"], up: ["a"], inCall: true, listIsOpen: false, now: 0))
        XCTAssertEqual(news.step(new: ["b"], up: ["a", "b"], inCall: true, listIsOpen: false, now: 5), ["b"])
        XCTAssertEqual(news.step(new: ["c"], up: ["a", "b", "c"], inCall: true, listIsOpen: false, now: 6), ["b", "c"])
        XCTAssertNil(news.step(new: [], up: ["a", "b", "c"], inCall: true, listIsOpen: false, now: 7))
        // With Participants up there is nothing to say, now or later.
        XCTAssertNil(news.step(new: ["d"], up: ["d"], inCall: true, listIsOpen: true, now: 8))
        XCTAssertEqual(news.step(new: ["e"], up: ["d", "e"], inCall: true, listIsOpen: false, now: 9), ["e"])
        XCTAssertNil(news.step(new: ["f"], up: ["f"], inCall: false, listIsOpen: false, now: 10))
        XCTAssertEqual(RoomHandWords.said(["Maya Rao"]), "Maya raised a hand")
        XCTAssertEqual(RoomHandWords.said(["Maya Rao", "Ravi"]), "Maya and Ravi raised a hand")
        XCTAssertEqual(RoomHandWords.said(["Maya", "Ravi", "Li"]), "Maya and 2 others raised a hand")
        XCTAssertNil(RoomHandWords.said([]))
    }

    private func room() -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Room"))
        m.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true),
                    RoomPerson(id: "zoom:1", name: "Asha Rao", tint: .oat, place: "Participant", menu: [.mute, .remove]),
                    RoomPerson(id: "zoom:2", name: "Ravi", tint: .oat, place: "Participant", menu: [.mute, .remove])]
        return m
    }

    private func up() -> RoomReactions {
        var r = RoomReactions()
        r.raised(["zoom:2"])
        r.person("you", clap, at: 0)
        r.person("zoom:1", heart, at: 0)
        r.taps([clap: 12], at: 0)
        return r
    }

    func testHandsComeAfterYouAndOfferLowerHandOnlyWhenTheCallLets() {
        var m = room()
        m.react(up(), canLower: false)
        XCTAssertEqual(m.listed.map(\.id), ["you", "zoom:2", "zoom:1"])
        XCTAssertEqual(m.participants.map(\.id), ["you", "zoom:1", "zoom:2"])   // tiles never move
        XCTAssertEqual(m.handsUp, 1)
        XCTAssertEqual(m.people[2].menu, [.mute, .remove])
        XCTAssertEqual(m.people[1].reaction, heart)
        m.react(up(), canLower: true)
        XCTAssertEqual(m.people[2].menu, [.lowerHand, .mute, .remove])
        XCTAssertEqual(m.people[2].cardTitle(.lowerHand), "Lower hand")
        m.react(RoomReactions(), canLower: true)
        XCTAssertEqual(m.people[2].menu, [.mute, .remove])
        XCTAssertNil(m.people[1].reaction)
        XCTAssertTrue(m.crowd.isEmpty)
    }

    func testTilesOfThisMacCarryThemAndTheAudienceScreensNever() {
        var m = room()
        m.people[1].isRemote = true
        m.people[2].isRemote = true
        m.react(up(), canLower: true)
        let mine = RoomPeopleWindowRules.people(m, talking: [])
        XCTAssertEqual(mine.first { $0.id == "zoom:2" }?.handUp, true)
        XCTAssertEqual(mine.first { $0.id == "zoom:1" }?.reaction, heart)
        let audience = RoomPeopleScreenContent.from(m, talking: []).people
        XCTAssertFalse(audience.contains { $0.handUp || $0.reaction != nil })
    }

    func testTheWebIsToldAndItsPressesAreChecked() {
        var m = room()
        m.react(up(), canLower: true)
        let made = RoomWebControls.make(m, hostName: "Sam", share: nil)
        XCTAssertEqual(made.people?.map(\.id), ["you", "zoom:2", "zoom:1"])
        XCTAssertEqual(made.people?[0].reaction, clap)
        XCTAssertEqual(made.people?[1].hand, 1)
        XCTAssertEqual(made.people?[1].lowerHand, true)
        XCTAssertNil(made.people?[2].lowerHand)
        XCTAssertEqual(made.crowd, [.init(emoji: clap, count: 12)])
        XCTAssertTrue(made.can.contains("lowerHand"))
        XCTAssertNil(made.audienceReactions)
        XCTAssertFalse(made.can.contains("audienceReactions"))

        var did: [String] = []
        var actions = RoomActions()
        actions.personMenu = { did.append("\($0) \($1)") }
        actions.setAudienceReactions = { did.append("audience \($0)") }
        actions.setRecordingReactions = { did.append("recording \($0)") }
        let moderator = CoHostRules.RoomSender(role: CoHostRules.roleModerator, name: "Mo")
        let owner = CoHostRules.RoomSender(role: CoHostRules.roleOperator, owner: true)
        func press(_ c: CoHostRules.RoomCommand, _ s: CoHostRules.RoomSender) -> CoHostRules.RoomOutcome {
            RoomWebControls.perform(c, from: s, model: m, hostName: "Sam", share: nil, actions: actions)
        }
        XCTAssertEqual(press(.lowerHand("zoom:2"), moderator), .done)
        XCTAssertEqual(press(.lowerHand("zoom:1"), moderator), .refused(RoomWebControls.changed))
        XCTAssertEqual(press(.audienceReactions(true), owner), .refused(RoomWebControls.cannot))
        m.audienceReactions = false
        m.recordingReactions = true
        XCTAssertEqual(press(.audienceReactions(true), moderator), .refused(RoomWebControls.operatorOnly))
        XCTAssertEqual(press(.audienceReactions(true), owner), .done)
        XCTAssertEqual(press(.recordingReactions(false), owner), .done)
        XCTAssertEqual(did, ["zoom:2 lowerHand", "audience true", "recording false"])
    }

    func testTheCommandsAndTheTapsEventRead() {
        typealias C = CoHostRules.RoomCommand
        XCTAssertEqual(C.decode(type: "lowerHand", args: ["personId": "zoom:1"]), .lowerHand("zoom:1"))
        XCTAssertNil(C.decode(type: "lowerHand", args: ["id": "zoom:1"]))
        XCTAssertEqual(C.decode(type: "setAudienceReactions", args: ["on": true]), .audienceReactions(true))
        XCTAssertEqual(C.decode(type: "setRecordingReactions", args: ["on": false]), .recordingReactions(false))
        XCTAssertNil(C.decode(type: "setRecordingReactions", args: ["on": "yes"]))
        let line = #"{"type":"taps","seq":0,"data":{"recent":{"👏":4,"❤️":-1,"y":"two"}}}"#
        XCTAssertEqual(CoHostRules.decodeHostEvent(Data(line.utf8))?.payload, .taps([clap: 4]))
    }
}
