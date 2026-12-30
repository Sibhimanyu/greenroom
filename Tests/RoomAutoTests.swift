import XCTest

/// Greenroom Rooms: who a room's recording shows (`RoomAuto`, day-5 brief A), from made-up talking.
final class RoomAutoTests: XCTestCase {
    private let me = SpeakerDwell.owner

    /// A room that is stepped ten times a second.
    private struct Sim {
        var auto = RoomAuto()
        var inputs = RoomAuto.Inputs()
        var now = 100.0
        var result = RoomAuto.Result(picture: RoomShowing(kind: .full), sentence: "")
        /// Every picture in the order it first appeared.
        var pictures: [RoomShowing] = []

        init(_ others: Int) {
            inputs.others = others > 0 ? (1...UInt32(others)).map { $0 } : []
            inputs.names = [1: "Maya", 2: "Omar", 3: "Li", 4: "Ravi", 5: "Noor", 6: "Lena"]
            run(0.1)
        }

        mutating func run(_ seconds: Double, talking: [UInt32] = []) {
            inputs.sounding = Set(talking)
            for _ in 0..<Int((seconds * 10).rounded()) {
                now += 0.1
                result = auto.step(inputs, now: now)
                if pictures.last != result.picture { pictures.append(result.picture) }
            }
        }

        var picture: RoomShowing { result.picture }
    }

    func testAloneAndTwo() {
        XCTAssertEqual(Sim(0).picture, RoomShowing(kind: .full, main: [me]))
        var two = Sim(1)
        XCTAssertEqual(two.picture, RoomShowing(kind: .grid, main: [me, 1]))
        two.run(8, talking: [1])
        XCTAssertEqual(two.pictures.count, 1, "no switching")
    }

    func testWhoeverIsTalkingFarDownABigRoomIsSeen() {
        var room = Sim(20)
        room.inputs.showsWhoIsHere = true
        // One after another: three at once is laughter, and counts nobody.
        for id: UInt32 in [15, 16, 17] { room.run(7, talking: [id]) }
        XCTAssertTrue(Set([15, 16, 17, me]).isSubset(of: Set(room.picture.main)), "\(room.picture.main)")
        XCTAssertEqual(room.picture.main.count, 9)
        XCTAssertEqual(room.picture.more, 12)
        room.run(20)
        XCTAssertTrue(Set([15, 16, 17]).isSubset(of: Set(room.picture.shown)), "the last to talk keep their places")
    }

    func testThoseWithNoPlaceAreCounted() {
        var room = Sim(20)
        room.inputs.showsWhoIsHere = true
        room.run(8, talking: [3])
        XCTAssertEqual(room.picture.kind, .large)
        XCTAssertEqual(room.picture.more, 21 - room.picture.shown.count)
        XCTAssertGreaterThan(room.picture.more, 0)
    }

    func testNobodyTalkingIsEveryoneUpToNine() {
        XCTAssertEqual(Sim(2).picture, RoomShowing(kind: .grid, main: [me, 1, 2]))
        for count in [8, 39, 199] {
            let room = Sim(count)
            XCTAssertEqual(room.picture.main.count, 9)
            XCTAssertEqual(room.picture.more, count + 1 - 9)
        }
    }

    func testACoughChangesNothing() {
        var room = Sim(4)
        room.run(8)
        room.run(0.6, talking: [3])
        room.run(3)
        room.run(0.6, talking: [3])
        room.run(3)
        XCTAssertEqual(room.pictures.count, 1)
    }

    /// The host talked nobody: absent while others talk, and there with the choice on.
    func testASilentHostIsAbsentUnlessAskedFor() {
        var room = Sim(3)
        room.run(8, talking: [1])
        XCTAssertEqual(room.picture, RoomShowing(kind: .large, main: [1]))
        XCTAssertEqual(room.result.sentence, "Maya is talking")
        room.inputs.alwaysIncludeMe = true
        room.run(0.2, talking: [1])
        XCTAssertEqual(room.picture, RoomShowing(kind: .large, main: [1], side: [me]))
        room.inputs.alwaysIncludeMe = false
        room.run(0.2, talking: [1])
        XCTAssertFalse(room.picture.shown.contains(me))
    }

    func testTwoBackAndForthDoNotMove() {
        var room = Sim(5)
        room.run(7)
        room.run(3, talking: [1])
        room.run(7, talking: [2])
        let pair = room.picture
        XCTAssertEqual(pair.kind, .pair)
        XCTAssertEqual(pair.main, [1, 2])
        let changes = room.pictures.count
        for turn in 0..<20 { room.run(3, talking: [turn % 2 == 0 ? 1 : 2]) }
        XCTAssertEqual(room.pictures.count, changes, "no change for a minute")
        XCTAssertEqual(room.result.sentence, "Maya and Omar are talking")
    }

    func testThreeAreEqualAndFiveHaveALargeOneWithTheLastFour() {
        var room = Sim(8)
        room.run(7)
        for id: UInt32 in [1, 2, 3] { room.run(2, talking: [id]) }
        room.run(6, talking: [3])
        XCTAssertEqual(room.picture, RoomShowing(kind: .grid, main: [1, 2, 3]))
        for id: UInt32 in [4, 5, 6] { room.run(2, talking: [id]) }
        room.run(4, talking: [6])
        XCTAssertEqual(room.picture.kind, .large)
        XCTAssertEqual(room.picture.main, [6])
        XCTAssertEqual(Set(room.picture.side), [2, 3, 4, 5])
    }

    func testEverybodyAtOnceMovesNothing() {
        var room = Sim(6)
        room.run(8, talking: [1])
        let before = room.pictures.count
        room.run(6, talking: [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(room.pictures.count, before)
    }

    func testATalkerWhoLeavesGoesAtOnce() {
        var room = Sim(4)
        room.run(8, talking: [2])
        room.inputs.others = [1, 3, 4]
        room.run(0.1, talking: [2])
        XCTAssertFalse(room.picture.shown.contains(2))
    }

    func testAScreenAndItsSharer() {
        var room = Sim(5)
        room.inputs.screen = true
        room.inputs.sharer = 1
        room.run(0.1)
        XCTAssertEqual(room.picture, RoomShowing(kind: .screen, side: [1]))
        room.run(3, talking: [1])
        room.run(3, talking: [2])
        XCTAssertEqual(room.picture.side, [1, 2])
        XCTAssertEqual(room.result.sentence, "Omar is talking over Maya\u{2019}s screen")
        room.run(25, talking: [2])
        XCTAssertEqual(room.picture.side, [2], "a quiet sharer is gone after 20 s")
        for id: UInt32 in [3, 4, 5] { room.run(3, talking: [id]) }
        XCTAssertEqual(room.picture.side.count, 4)
        room.inputs.screen = false
        room.inputs.sharer = nil
        room.run(0.1)
        XCTAssertNotEqual(room.picture.kind, .screen, "a screen stopping acts at once")
    }

    func testAPickStaysAndGoesBackToAutoWhenItsNeedIsGone() {
        var room = Sim(4)
        room.inputs.mode = .person(3)
        room.run(10, talking: [1])
        XCTAssertEqual(room.picture, RoomShowing(kind: .full, main: [3]))
        room.inputs.others = [1, 2, 4]
        room.run(0.1)
        XCTAssertTrue(room.result.backToAuto)
        XCTAssertEqual(room.result.sentence, "Li left, so Auto is back")
        room.inputs.mode = .screenOnly
        room.run(0.1)
        XCTAssertFalse(room.result.backToAuto, "a screen layout waits for its screen")
        XCTAssertEqual(room.result.sentence, RoomAuto.waitsForScreen)
        room.inputs.mode = .justMe
        room.inputs.alwaysIncludeMe = true
        room.run(0.1)
        XCTAssertEqual(room.picture, RoomShowing(kind: .full, main: [me]))
    }

    /// The room kept "Screen + speaker" or "Screen only": opened with no screen, recorded, shared, stopped, shared.
    func testAKeptScreenLayoutWaitsForItsScreen() {
        for kept in ["screenAndSpeaker", "screenOnly"] {
            for others in [0, 3] {
                var room = Sim(others)
                room.inputs.mode = RoomRecordingMode(kept: kept)
                var plain = Sim(others)
                func check(_ screen: Bool, _ step: String) {
                    let what = "\(kept), \(others) others, \(step)"
                    (room.inputs.screen, plain.inputs.screen) = (screen, screen)
                    (room.inputs.sharer, plain.inputs.sharer) = (screen ? me : nil, screen ? me : nil)
                    room.run(2)
                    plain.run(2)
                    XCTAssertFalse(room.result.backToAuto, what)
                    XCTAssertFalse(room.picture.kind != .screen && room.picture.shown.isEmpty, "never an empty picture: \(what)")
                    if screen {
                        XCTAssertEqual(room.picture.kind, .screen, what)
                        if kept == "screenOnly" { XCTAssertEqual(room.picture.shown, [], what) }
                        XCTAssertNotEqual(room.result.sentence, RoomAuto.waitsForScreen, what)
                    } else {
                        XCTAssertEqual(room.picture, plain.picture, "Auto until then: \(what)")
                        XCTAssertEqual(room.result.sentence, RoomAuto.waitsForScreen, what)
                    }
                }
                check(false, "opened")
                check(true, "shared")
                check(false, "stopped")
                check(true, "shared again")
            }
        }
    }

    /// Five taking turns at random for five minutes: one person changes at most every two seconds, the same way each time.
    func testFiveAtRandomAreSteadyAndRepeatable() {
        func run() -> ([RoomShowing], [Double]) {
            var room = Sim(8)
            var seed: UInt64 = 7
            var changed: [Double] = []
            for _ in 0..<150 {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                let before = room.pictures.count
                room.run(2, talking: [UInt32(1 + (seed >> 33) % 5)])
                if room.pictures.count > before { changed.append(room.now) }
                XCTAssertEqual(Set(room.picture.shown).count, room.picture.shown.count, "nobody twice")
                XCTAssertLessThanOrEqual(room.picture.side.count, 4)
            }
            return (room.pictures, changed)
        }
        XCTAssertEqual(run().0, run().0)
        XCTAssertLessThan(run().0.count, 150)
    }

    // MARK: Who is talking

    func testAPersonsOwnSoundDecidesAndTheListOnlyWithoutIt() {
        var talk = RoomTalking()
        _ = talk.listed([1, 2], at: 10)
        talk.voice(1, loud: false, at: 10)
        XCTAssertEqual(talk.talking(at: 10.1), [2], "1 has sound and it is quiet; 2 has none, the list stands")
        talk.voice(1, loud: true, at: 11)
        talk.voice(1, loud: false, at: 11.2)
        XCTAssertTrue(talk.talking(at: 11.3).contains(1), "a short hold")
        talk.voice(1, loud: false, at: 11.6)
        XCTAssertFalse(talk.talking(at: 11.6).contains(1))
    }

    func testAnOldListWithAQuietMixIsNobody() {
        var talk = RoomTalking()
        _ = talk.listed([2], at: 10)
        for tick in 100...200 { talk.mixed(loud: false, at: Double(tick) / 10) }
        XCTAssertEqual(talk.talking(at: 14.9), [2])
        XCTAssertEqual(talk.talking(at: 15.1), [])
        talk.mixed(loud: true, at: 15.2)
        XCTAssertEqual(talk.talking(at: 15.3), [2], "still being heard")
        talk.mixed(loud: false, at: 17)
        XCTAssertEqual(talk.talking(at: 17), [])
    }

    func testATwoMinuteTalkWithSoundStaysTalking() {
        var talk = RoomTalking()
        _ = talk.listed([1], at: 0)
        for tick in 0...1200 {
            let now = Double(tick) / 10
            talk.voice(1, loud: true, at: now)
            talk.mixed(loud: true, at: now)
            XCTAssertEqual(talk.talking(at: now), [1], "\(now)")
        }
    }

    func testAMinuteWithoutSoundKeepsTheLastTalker() {
        var talk = RoomTalking()
        _ = talk.listed([1], at: 0)
        for second in 0...60 { XCTAssertEqual(talk.talking(at: Double(second)), [1], "\(second)") }
        XCTAssertEqual(talk.talking(at: 61), [])
        XCTAssertEqual(talk.talking(at: 10, muted: [1]), [])
        _ = talk.listed([], at: 11)
        XCTAssertEqual(talk.talking(at: 11.1), [])
    }

    func testTheHostIsJudgedByTheirOwnMicrophone() {
        let me = SpeakerDwell.owner
        var talk = RoomTalking()
        _ = talk.listed([], at: 0)
        for tick in 0...600 {
            let now = Double(tick) / 10
            talk.host(dB: -20, muted: false, at: now)
            XCTAssertEqual(talk.talking(at: now), [me], "\(now)")
        }
        _ = talk.listed([me], at: 61)
        talk.host(dB: -60, muted: false, at: 61)
        XCTAssertEqual(talk.talking(at: 61), [], "the list does not speak for you")
        talk.host(dB: -10, muted: true, at: 62)
        XCTAssertEqual(talk.talking(at: 62), [], "muted")
    }

    func testAMutedGuestIsKnownOnlyInARoom() {
        struct Meeting: RoomSource {
            func reconcileShare() {}
            func roomMembers() -> [RoomMember] { [RoomMember(id: 1, name: "Maya", videoOn: true, isMyself: false, muted: true)] }
            func remoteShare() -> RoomRemoteShare? { nil }
        }
        var facts = RoomFacts()
        facts.mode = .meeting
        XCTAssertEqual(RoomRules.make(RoomReading.read(Meeting(), mode: .meeting), facts).muted, [])
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0, green: 0, blue: 0), guest: .init(red: 0, green: 0, blue: 0),
                                ink: .init(red: 0, green: 0, blue: 0))
        XCTAssertEqual(RoomRules.make(RoomReading.read(Meeting(), mode: .meeting), facts).muted, [1])
    }

    func testDirectGuestsAreAsTheirSoundWasJudged() {
        var talk = RoomTalking()
        talk.heardFromSound([3])
        XCTAssertEqual(talk.talking(at: 100), [3], "a long turn says nothing new and goes on")
        talk.heardFromSound([])
        XCTAssertEqual(talk.talking(at: 100.1), [])
    }

    func testAnEmptyListIsLoggedOnceAfterAFullOne() {
        var talk = RoomTalking()
        XCTAssertFalse(talk.listed([1], at: 1))
        XCTAssertTrue(talk.listed([], at: 2))
        XCTAssertFalse(talk.listed([], at: 3))
        XCTAssertEqual(talk.emptyLists, 2)
        XCTAssertEqual(talk.lists, 3)
    }

    // MARK: The green edge

    private func shot(_ sources: [ProgramSource]) -> ResolvedShot {
        ResolvedShot(background: ShotStandard.background, boxes: sources.enumerated().map {
            ResolvedBox(id: "\($0.offset)", role: .everyoneGrid, sources: [$0.element], rect: .init(x: 0, y: 0, width: 320, height: 180),
                        radius: 0, border: false, fit: .fill, nameChip: false)
        }, fellBackToStage: false)
    }

    func testTheEdgeFadesInAndOutAndSkipsTheScreenAndALonePerson() {
        var edges = RoomEdges()
        let two = shot([.ownerScreen, .person(1), .ownerCamera])
        XCTAssertEqual(edges.apply(two, talking: [1], now: 1).boxes.map(\.edge), [0, 0, 0])
        XCTAssertEqual(edges.apply(two, talking: [1], now: 1.1).boxes[1].edge, 0.5, accuracy: 0.001)
        XCTAssertEqual(edges.apply(two, talking: [1], now: 1.4).boxes.map(\.edge), [0, 1, 0])
        XCTAssertEqual(edges.apply(two, talking: [], now: 1.5).boxes[1].edge, 0.5, accuracy: 0.001)
        XCTAssertEqual(edges.apply(two, talking: [], now: 1.8).boxes[1].edge, 0)
        _ = edges.apply(two, talking: [1], now: 3)
        XCTAssertEqual(edges.apply(shot([.ownerScreen, .person(1)]), talking: [1], now: 4).boxes.map(\.edge), [0, 0])
    }

    func testOnlyASecondOfTalkingGetsTheEdge() {
        var room = Sim(3)
        room.run(0.5, talking: [1])
        XCTAssertEqual(room.result.talking, [])
        room.run(1, talking: [1])
        XCTAssertEqual(room.result.talking, [1])
        room.run(0.2)
        XCTAssertEqual(room.result.talking, [])
    }

    // MARK: The host\u{2019}s own view

    private func seen(_ others: [UInt32], screen: Bool = true, sounding: Set<UInt32> = [], for seconds: Int = 3) -> RoomShowing {
        var auto = RoomAuto(), inputs = RoomAuto.Inputs()
        inputs.others = others
        inputs.screen = screen
        inputs.laptop = screen ? "Maya" : nil
        inputs.sounding = sounding
        inputs.showsWhoIsHere = true
        var last = RoomShowing(kind: .full)
        for tick in 0...(seconds * 10) { last = auto.step(inputs, now: Double(tick) / 10).picture }
        return last
    }

    func testYourOwnViewShowsYouAndTheOthersBesideALaptopsScreenWhileNobodyTalks() {
        XCTAssertEqual(seen([]), RoomShowing(kind: .screen, side: [SpeakerDwell.owner]))
        XCTAssertEqual(Set(seen([7]).side), [7, SpeakerDwell.owner])
    }

    func testWithMorePeopleThanPlacesTheTalkerAndYouKeepOne() {
        let picture = seen([1, 2, 3, 4, 5, 6], sounding: [6], for: 9)
        XCTAssertEqual(picture.side.count, RoomAuto.sideSlots)
        XCTAssertTrue(picture.side.contains(6))
        XCTAssertTrue(picture.side.contains(SpeakerDwell.owner))
        XCTAssertEqual(Set(picture.side).count, picture.side.count)
    }

    func testWithoutAScreenYouAreStillInYourOwnViewWhileSomebodyTalks() {
        XCTAssertTrue(seen([1, 2, 3], screen: false, sounding: [2], for: 9).shown.contains(SpeakerDwell.owner))
    }
}
