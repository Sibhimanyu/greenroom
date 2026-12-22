import XCTest

/// Studio recording R139 to R142: you once in a scene, steady places, hidden people, and what the recording asks Zoom for.
final class EveryoneBoxTests: XCTestCase {
    private let owner = SpeakerDwell.owner

    private func person(_ id: UInt32, camera: Bool = true) -> PanelPerson { PanelPerson(id: id, name: "P\(id)", cameraOn: camera) }

    private func box(_ role: ShotRole, _ x: Double = 0, _ w: Double = 1) -> ShotBox {
        ShotBox(id: "\(role)-\(x)", role: role, rect: UnitRect(x: x, y: 0, w: w, h: 1))
    }

    private func people(in shot: Shot, _ s: DirectorSources) -> [ProgramSource] {
        ShotDesignRules.resolve(shot, s).boxes.first { $0.role == .everyoneGrid }?.sources ?? []
    }

    // MARK: R139 you once

    // Spec: studio-recording R139
    func testASceneThatAlreadyShowsYouLeavesYouOutOfEveryone() {
        let s = DirectorSources(people: [1, 2], ownerCameraOn: true, ownerScreenOn: true, shareOn: true, camera2On: true)
        for role: ShotRole in [.myCamera, .mainCamera, .secondCamera, .myScreen] {
            let design = ShotDesign(name: "S", boxes: [box(.everyoneGrid, 0, 0.5), box(role, 0.5, 0.5)])
            XCTAssertEqual(people(in: Shot(design), s), [.person(1), .person(2)], "\(role)")
        }
        for role: ShotRole in [.share, .activeSpeaker, .secondSpeaker, .sharer, .chat, .reactions] {
            let design = ShotDesign(name: "S", boxes: [box(.everyoneGrid, 0, 0.5), box(role, 0.5, 0.5)])
            XCTAssertEqual(people(in: Shot(design), s), [.ownerCamera, .person(1), .person(2)], "\(role)")
        }
        XCTAssertEqual(people(in: .everyone, s), [.ownerCamera, .person(1), .person(2)], "a scene with no box of you starts with you")
    }

    // Spec: studio-recording R139
    func testEveryoneWithNobodyElseIsHiddenWhereYouAreAlreadyShown() {
        let s = DirectorSources(ownerCameraOn: true)
        let design = ShotDesign(name: "S", boxes: [box(.myCamera, 0, 0.5), box(.everyoneGrid, 0.5, 0.5)])
        XCTAssertEqual(ShotDesignRules.resolve(design, s).boxes.map(\.role), [.myCamera])
        XCTAssertTrue(ShotEditorRules.emptyBoxes(design, s, hasMessages: false, hasReactions: false).contains(design.boxes[1].id))
    }

    // MARK: R140 steady places

    // Spec: studio-recording R140
    func testPeopleKeepTheirPlaceNewOnesGoLastAndTheRestCloseUp() {
        var seats = EveryoneSeats()
        XCTAssertEqual(seats.update(present: [1, 2, 3], speaker: nil, recent: []), [1, 2, 3])
        XCTAssertEqual(seats.update(present: [1, 2, 3], speaker: 3, recent: [3, 2]), [1, 2, 3], "speaking moves nobody who is visible")
        XCTAssertEqual(seats.update(present: [4, 1, 2, 3], speaker: 3, recent: [3]), [1, 2, 3, 4])
        XCTAssertEqual(seats.update(present: [4, 1, 3], speaker: 3, recent: [3]), [1, 3, 4])
        XCTAssertEqual(seats.update(present: [4, 1, 3, 2], speaker: 3, recent: [3]), [1, 3, 4, 2], "camera back on: last")
    }

    // Spec: studio-recording R140
    func testAHiddenSpeakerSwapsWithTheQuietestVisiblePerson() {
        var seats = EveryoneSeats()
        let all = (1...12).map { UInt32($0) }
        seats.update(present: all, speaker: nil, recent: [])
        // Nobody has spoken: everyone is equally quiet, so the later place gives way.
        XCTAssertEqual(seats.update(present: all, speaker: 11, recent: [11]), [1, 2, 3, 4, 5, 6, 7, 11, 9, 10, 8, 12])
        // 1 to 6 have spoken, 3 the longest ago; 7 never did.
        let recent: [UInt32] = [12, 11, 1, 2, 4, 5, 6, 3]
        XCTAssertEqual(seats.update(present: all, speaker: 12, recent: recent)[6], 12, "never spoke counts as quietest")
        XCTAssertEqual(seats.order[11], 7)
        // All visible have spoken: the one furthest down goes.
        let next = seats.update(present: all, speaker: 9, recent: [9, 12, 11, 1, 2, 4, 5, 6, 3])
        XCTAssertEqual(next[2], 9)
        XCTAssertEqual(next[8], 3)
        XCTAssertEqual(seats.update(present: all, speaker: 9, recent: [9]), next, "the same again changes nothing")
        XCTAssertEqual(seats.update(present: all, speaker: owner, recent: [owner]), next)
    }

    // Spec: studio-recording R140
    func testTheProgramSwapsOnTheDwelledSpeakerOnly() {
        var room = Room()
        room.others = (1...10).map { person($0) }
        var seats = EveryoneSeats()
        var live = ProgramFreshnessRules.Live()
        live.speaker = 1
        live.recent = [10, 1]   // 10 is talking but has not been dwelled on
        let before = ProgramFreshnessRules.sources(room: room, live: live, seats: &seats)
        XCTAssertEqual(before.everyone, (1...10).map { UInt32($0) })
        live.speaker = 10
        let after = ProgramFreshnessRules.sources(room: room, live: live, seats: &seats)
        XCTAssertTrue(people(in: .everyone, after).contains(.person(10)))
    }

    // MARK: R141 choose who

    // Spec: studio-recording R141
    func testHiddenPeopleLeaveTheEveryoneBoxOnly() {
        var room = Room()
        room.others = [person(1), person(2), person(3, camera: false)]
        room.hidden = [2]
        var seats = EveryoneSeats()
        var live = ProgramFreshnessRules.Live()
        live.speaker = 2
        let s = ProgramFreshnessRules.sources(room: room, live: live, seats: &seats)
        XCTAssertEqual(people(in: .everyone, s).filter { $0 != .ownerCamera }, [.person(1)])
        XCTAssertEqual(ShotDesignRules.sources(for: .activeSpeaker, s), [.person(2)], "the speaker scenes still show them")
        room.hidden = [1, 2]
        let none = ProgramFreshnessRules.sources(room: room, live: live, seats: &seats)
        XCTAssertEqual(ShotDesignRules.sources(for: .everyoneGrid, none, youShown: true), [])
        room.hidden = []
        XCTAssertEqual(ProgramFreshnessRules.sources(room: room, live: live, seats: &seats).everyone, [1, 2], "shown again")
    }

    // Spec: studio-recording R141
    func testTheHiddenSetGoesThroughTheRoom() {
        struct Fake: RoomSource {
            func reconcileShare() {}
            func roomMembers() -> [RoomMember] { [RoomMember(id: 1, name: "A", videoOn: true, isMyself: false)] }
            func remoteShare() -> RoomRemoteShare? { nil }
        }
        var facts = RoomFacts()
        facts.hidden = [1]
        XCTAssertEqual(RoomRules.make(Fake(), facts).hidden, [1])
    }

    // Spec: studio-recording R141
    func testTheSectionAndItsRows() {
        let everyone = ShotBuiltIns.design(ShotBuiltIns.everyoneID)!, me = ShotBuiltIns.design(ShotBuiltIns.myStageID)!
        let people = [person(1), person(2, camera: false), person(3, camera: false)]
        typealias R = RecordingPanelRules
        XCTAssertTrue(R.showsEveryone(mode: .meeting, people: people, onAir: everyone, next: nil))
        XCTAssertTrue(R.showsEveryone(mode: .meeting, people: people, onAir: me, next: everyone))
        XCTAssertFalse(R.showsEveryone(mode: .meeting, people: people, onAir: me, next: nil))
        XCTAssertFalse(R.showsEveryone(mode: .meeting, people: [], onAir: everyone, next: nil))
        XCTAssertFalse(R.showsEveryone(mode: .record, people: people, onAir: everyone, next: nil))
        let rows = R.everyoneRows(people: people, hidden: [3])
        XCTAssertEqual(rows.map(\.id), [1, 3], "camera on, plus anyone hidden")
        XCTAssertEqual(R.hiddenNote(rows), "1 hidden")
        XCTAssertNil(R.everyoneNote(rows))
        XCTAssertNil(R.hiddenNote(R.everyoneRows(people: people, hidden: [])))
        XCTAssertEqual(R.everyoneNote(R.everyoneRows(people: people, hidden: [1, 3])), "Everyone is hidden from the Everyone box.")
        XCTAssertEqual(R.everyoneSpoken(rows[1]), "Show P3 in the Everyone box")
        XCTAssertEqual(R.everyoneSpoken(rows[0]), "Hide P1 from the Everyone box")
    }

    // MARK: R142 what the recording asks for

    private func demand(_ count: Int, onAir: [PeopleFeedRules.Drawn] = [], next: [PeopleFeedRules.Drawn] = [],
                        speakers: [UInt32] = [], off: Set<UInt32> = []) -> PeopleFeedRules.Demand {
        let all = count == 0 ? [] : (1...UInt32(count)).map { $0 }
        return PeopleFeedRules.Demand(onCamera: all.filter { !off.contains($0) }, present: Set(all), onAir: onAir, next: next, speakers: speakers)
    }

    private func drawn(_ id: UInt32, _ height: CGFloat) -> PeopleFeedRules.Drawn { .init(id: id, height: height) }

    private func assertInBudget(_ tiers: [PeopleTier], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(PeopleFeedRules.over720(tiers), "\(tiers)", file: file, line: line)
        XCTAssertFalse(PeopleFeedRules.overUnits(tiers), "\(tiers)", file: file, line: line)
    }

    // Spec: studio-recording R142
    func testSizeFollowsTheBoxHeight() {
        XCTAssertEqual([1080, 500, 499, 250, 249, 120, 119].map { PeopleFeedRules.tier(boxHeight: $0) },
                       [.p720, .p720, .p360, .p360, .p180, .p180, .p90])
        XCTAssertEqual(PeopleTier.p360.lower, .p180)
        XCTAssertNil(PeopleTier.p90.lower)
    }

    // Spec: studio-recording R142
    func testSmallMeetingsAskForEveryoneWithACamera() {
        XCTAssertEqual(PeopleFeedRules.target(demand(4)), (1...4).map { .init(id: $0, tier: .p720) })
        XCTAssertEqual(PeopleFeedRules.target(demand(4, onAir: [drawn(2, 270)])).first, .init(id: 2, tier: .p360), "a small box")
        for n in 5...8 {
            let target = PeopleFeedRules.target(demand(n))
            XCTAssertEqual(Set(target.map(\.id)), Set(1...UInt32(n)), "n=\(n)")
            assertInBudget(target.map(\.tier))
        }
        XCTAssertEqual(PeopleFeedRules.target(demand(8, off: [3])).count, 7, "camera off is not asked for")
    }

    // Spec: studio-recording R142
    func testTheBudgetIsKeptByLoweringTheLeastImportantFirst() {
        let target = PeopleFeedRules.target(demand(8, onAir: [drawn(1, 1080)]))
        XCTAssertEqual(target.first, .init(id: 1, tier: .p720), "on air is lowered last")
        XCTAssertEqual(target.map(\.tier), [.p720, .p360, .p360, .p360, .p180, .p180, .p180, .p180])
        let three = PeopleFeedRules.target(demand(20, onAir: [drawn(1, 540), drawn(2, 540)], next: [drawn(3, 1080)]))
        XCTAssertEqual(three.map(\.tier), [.p720, .p720, .p360], "only two 720p places")
    }

    // Spec: studio-recording R142
    func testABigMeetingAsksInOrderOfImportance() {
        let target = PeopleFeedRules.target(demand(100, onAir: [drawn(50, 1080)], next: [drawn(60, 540)], speakers: [70, 71, 70, 50]))
        XCTAssertEqual(target.map(\.id), [50, 60, 70, 71])
        let grid = (1...9).map { drawn($0, 360) }
        XCTAssertEqual(PeopleFeedRules.target(demand(100, onAir: grid, speakers: [70, 71])).map(\.id), (1...9).map { $0 } + [70], "ten at most")
        XCTAssertEqual(PeopleFeedRules.target(demand(100)), [], "nobody is drawn and nobody speaks")
    }

    private func settle(_ planner: inout PeopleFeedPlanner, _ d: PeopleFeedRules.Demand, from: Double, ticks: Int) -> [UInt32: PeopleFeedRules.Ask] {
        var out: [UInt32: PeopleFeedRules.Ask] = [:]
        for i in 0..<ticks { out = planner.plan(d, now: from + Double(i) * 0.5) }
        return out
    }

    // Spec: studio-recording R142
    func testAtMostFourNewPeopleATick() {
        var planner = PeopleFeedPlanner()
        let d = demand(8)
        XCTAssertEqual(Set(planner.plan(d, now: 0).keys), [1, 2, 3, 4])
        XCTAssertEqual(planner.plan(d, now: 0.1).count, 4, "a second call in the same tick adds none")
        XCTAssertEqual(planner.plan(d, now: 0.5).count, 8)
    }

    // Spec: studio-recording R142
    func testNoLongerNeededIsKeptFiveSecondsAndAPersonGoneAtOnce() {
        var planner = PeopleFeedPlanner()
        _ = settle(&planner, demand(3), from: 0, ticks: 2)
        let off = demand(3, off: [2])
        XCTAssertEqual(planner.plan(off, now: 1)[2]?.needed, false, "camera off: kept a moment")
        XCTAssertEqual(planner.plan(off, now: 5.9).count, 3)
        XCTAssertEqual(planner.plan(demand(3), now: 5.95)[2]?.needed, true, "camera back within the five seconds")
        _ = planner.plan(off, now: 6)
        XCTAssertNil(planner.plan(off, now: 11)[2])
        XCTAssertNotNil(planner.plan(demand(3), now: 11.5)[2])
        XCTAssertNil(planner.plan(demand(2), now: 12)[3], "left the meeting")
    }

    // Spec: studio-recording R142
    func testASizeIsRaisedAfterOneSecondAndLoweredAfterFive() {
        var planner = PeopleFeedPlanner()
        let small = demand(2, onAir: [drawn(1, 270)]), big = demand(2, onAir: [drawn(1, 1080)])
        XCTAssertEqual(planner.plan(small, now: 0)[1]?.tier, .p360)
        XCTAssertEqual(planner.plan(big, now: 1)[1]?.tier, .p360)
        XCTAssertEqual(planner.plan(big, now: 1.5)[1]?.tier, .p360)
        XCTAssertEqual(planner.plan(big, now: 2)[1]?.tier, .p720)
        XCTAssertEqual(planner.plan(small, now: 3)[1]?.tier, .p720)
        XCTAssertEqual(planner.plan(small, now: 7.9)[1]?.tier, .p720)
        XCTAssertEqual(planner.plan(small, now: 8)[1]?.tier, .p360)
    }

    // Spec: studio-recording R142
    func testRoomIsMadeAtOnceForSomeoneNeeded() {
        var planner = PeopleFeedPlanner()
        let first = demand(30, onAir: (1...9).map { drawn($0, 360) })
        _ = settle(&planner, first, from: 0, ticks: 4)
        let second = demand(30, onAir: (11...19).map { drawn($0, 360) })
        for i in 0..<4 {
            let plan = planner.plan(second, now: 2 + Double(i) * 0.5)
            XCTAssertLessThanOrEqual(plan.count, 10)
            assertInBudget(plan.values.map(\.tier))
        }
        XCTAssertTrue((11...19).allSatisfy { planner.plan(second, now: 4)[$0]?.needed == true })
    }

    // Spec: studio-recording R142
    func testARefusalAsksOneSizeLower() {
        XCTAssertEqual(PeopleFeedRules.askTier(.p720, refused: false), .p720)
        XCTAssertEqual(PeopleFeedRules.askTier(.p720, refused: true), .p360)
        XCTAssertEqual(PeopleFeedRules.askTier(.p90, refused: true), .p90)
    }

    // Spec: studio-recording R142
    func testTheLogLineCountsWithoutNames() {
        let plan: [UInt32: PeopleFeedRules.Ask] = [1: .init(tier: .p720), 2: .init(tier: .p360), 3: .init(tier: .p90, needed: false)]
        XCTAssertEqual(PeopleFeedRules.summary(plan, windowUnits: 12, share: true),
                       "wants 2 (720:1 360:1 180:0 90:1), windows use 12 units, share yes")
    }

    // Spec: studio-recording R139, R140, R142
    func testAHundredPersonMeetingWithChangingSpeakers() {
        var room = Room()
        room.others = (1...100).map { person($0) }
        var seats = EveryoneSeats()
        var planner = PeopleFeedPlanner()
        var dwell = SpeakerDwell()
        var recent: [UInt32] = []
        var held: Set<UInt32> = []
        let scenes: [Shot] = [.everyone, .activeSpeaker, .sideBySide(3, 90), .myStage, .everyone]
        var shot = scenes[0]
        var next: Shot?
        var steadySince = 0.0
        var lastOrder: [UInt32] = []
        for tick in 0..<400 {
            let now = Double(tick) * 0.5
            if tick % 40 == 0 { shot = scenes[tick / 40 % scenes.count]; next = scenes[(tick / 40 + 1) % scenes.count]; steadySince = now }
            // A new talker every 6 s, from all over the meeting.
            let talker = UInt32((tick / 12 * 37) % 100 + 1)
            if recent.first != talker { recent.removeAll { $0 == talker }; recent.insert(talker, at: 0); recent = Array(recent.prefix(12)) }
            dwell.feed(speaker: talker, at: now)
            if tick == 150 { room.others.removeAll { $0.id == 5 } }
            if tick == 160 { room.others = room.others.map { $0.id == 6 ? person(6, camera: false) : $0 } }
            if tick == 200 { room.hidden = [1, 2] }
            var live = ProgramFreshnessRules.Live()
            live.speaker = dwell.shown
            live.recent = recent
            let s = ProgramFreshnessRules.sources(room: room, live: live, seats: &seats)
            let d = PeopleFeedRules.demand(onAir: shot, next: next, previews: [], sources: s, pending: talker,
                                           onCamera: room.others.filter(\.cameraOn).map(\.id), present: Set(room.others.map(\.id)))
            let plan = planner.plan(d, now: now)
            XCTAssertLessThanOrEqual(plan.values.filter(\.needed).count, 10, "tick \(tick)")
            XCTAssertLessThanOrEqual(plan.count, 10, "tick \(tick)")
            assertInBudget(plan.values.map(\.tier))
            XCTAssertLessThanOrEqual(Set(plan.keys).subtracting(held).count, 4, "tick \(tick)")
            held = Set(plan.keys)
            // Once a scene has been on a moment, everyone it draws is asked for.
            if now - steadySince >= 2, tick % 12 >= 2 {
                for drawn in d.onAir { XCTAssertNotNil(plan[drawn.id], "tick \(tick): \(drawn.id) drawn, not asked") }
            }
            // Places are steady: at most one visible swap for a speaker, and nobody else moves.
            if let order = s.everyone, lastOrder.count == order.count {
                XCTAssertTrue(zip(order, lastOrder).filter { $0 != $1 }.count <= 2, "tick \(tick)")
            }
            lastOrder = s.everyone ?? []
            if let speaker = dwell.shown, s.everyone?.contains(speaker) == true {
                XCTAssertTrue(s.everyone?.prefix(8).contains(speaker) == true, "tick \(tick): the speaker is visible")
            }
        }
        XCTAssertFalse(seats.order.contains(1) || seats.order.contains(5) || seats.order.contains(6))
    }
}
