import XCTest

/// `RoomChange`: every one of them applied, read back, worded and listed; what it needs a yes for; the layout said
/// in words; and doing, then taking back.
final class RoomChangeTests: XCTestCase {
    private static let link = RoomGuestLink(meetingID: 111, passcode: "p", joinURL: "https://x/1", account: "a", name: "Mine")

    private static let roomID = UUID()

    static let layout = RoomOwnLayout(id: "one", name: "Demo", parts: [
        RoomLayoutPart(id: "a", role: .screen, rect: .full, shape: .rectangle),
    ])

    /// A room with something of everything, and what is there around it.
    static func room() -> SavedRoom {
        var room = SavedRoom(id: roomID, name: "Studio")
        var setup = RoomSetup()
        setup.uses = RoomScreenUses(audience: true, second: true)
        setup.screens = [ScreenAnswer(identity: ScreenIdentity(uuid: "a"), use: .audience),
                         ScreenAnswer(identity: ScreenIdentity(uuid: "b"), use: .people),
                         ScreenAnswer(identity: ScreenIdentity(uuid: "c"), use: .nothing)]
        setup.ownLayouts = [layout]
        setup.secondCamera = "cam2"
        setup.secondCameraName = "Desk"
        setup.countdown = 3
        setup.background = RoomBackground()
        setup.readScreens()
        room.setup = setup
        return room
    }

    static func facts(strict: Bool = true) -> RoomChangeFacts {
        var facts = RoomChangeFacts()
        facts.strict = strict
        facts.isOpen = true
        facts.onOpenRoom = true
        facts.engineOpen = true
        facts.cameras = [.init(id: "cam1", name: "Built in"), .init(id: "cam2", name: "Desk"), .init(id: "cam3", name: "Wide")]
        facts.firstCamera = "cam1"
        facts.mics = [.init(id: "mic1", name: "Built in"), .init(id: "mic2", name: "Lapel")]
        facts.speakers = [.init(id: "pods", name: "AirPods")]
        facts.alsoMics = [.init(id: "mic2", name: "Also Lapel")]
        facts.pictures = [RoomPictureItem(id: "p1", url: URL(fileURLWithPath: "/p1.jpg"))]
        facts.ownPicture = "custom-1"
        facts.personalLink = link
        facts.appCountdown = 3
        return facts
    }

    /// One change of each kind. No `default`: a new case does not compile until it is here.
    static func sample(_ kind: RoomChange.Kind) -> RoomChange {
        let wish = RoomLayoutWish(parts: [.init(who: .screen, at: .full),
                                          .init(who: .me, at: .bottomRight, size: .small, shape: .circle)])
        switch kind {
        case .name: return .name("Class")
        case .camera: return .camera("cam3")
        case .secondCamera: return .secondCamera("cam3")
        case .callCameras: return .callCameras(.corner)
        case .microphone: return .microphone("mic2")
        case .speaker: return .speaker("pods")
        case .onlyYouShare: return .onlyYouShare(true)
        case .alsoRecord: return .alsoRecord(mic: "mic2", on: true)
        case .background: return .background("blur")
        case .picture: return .picture("planner")
        case .countdown: return .countdown(10)
        case .audiencePart: return .audiencePart(.chat, on: true)
        case .audiencePicture: return .audiencePicture("p1")
        case .audienceLayout: return .audienceLayout(.auto)
        case .secondPiece: return .secondPiece(.questions, on: true)
        case .screenUse: return .screenUse(.audience, on: false)
        case .swapScreens: return .swapScreens
        case .askAboutScreen: return .askAboutScreen("c")
        case .separateRecording: return .separateRecording(true)
        case .recordingLayout: return .recordingLayout(.own("one"))
        case .includeMe: return .includeMe(true)
        case .saveLayout: return .saveLayout(RoomOwnLayout(id: "two", name: "Talk", parts: layout.parts))
        case .makeLayout: return .makeLayout(name: "Lesson", wish: wish, id: "three")
        case .renameLayout: return .renameLayout(id: "one", name: "Slides")
        case .duplicateLayout: return .duplicateLayout(id: "one", as: "copy")
        case .deleteLayout: return .deleteLayout("one")
        case .questions: return .questions(true)
        case .guests: return .guests(true)
        case .webControl: return .webControl(false)
        case .recordOnOpen: return .recordOnOpen(true)
        case .keepsLastFive: return .keepsLastFive(false)
        case .autoAdmit: return .autoAdmit(true)
        case .saysRunsOn: return .saysRunsOn(true)
        case .shareOnOpen: return .shareOnOpen(true)
        case .presenterLaptop: return .presenterLaptop(true)
        case .personalLink: return .personalLink(true)
        case .display: return .display(ScreenIdentity(uuid: "d9"), .mine([.chat], own: nil))
        case .mineLayout: return .mineLayout("one")
        case .myScreens: return .myScreens([RoomMyScreen(id: "mine", name: "Chat screen", pieces: [.chat])])
        case .displayRole: return .displayRole(ScreenIdentity(uuid: "d9"), .mine("mine"))
        case .audienceReactions: return .audienceReactions(true)
        case .shownReactions: return .shownReactions(RoomShownReactions(list: ["🔥"]))
        case .recordingReactions: return .recordingReactions(true)
        case .onePicture: return .onePicture(true)
        case .pictureLayout: return .pictureLayout("beside")
        }
    }

    private func saved(_ room: SavedRoom) -> SavedRoom {
        try! JSONDecoder().decode(SavedRoom.self, from: JSONEncoder().encode(room))
    }

    func testEveryChangeIsDoneKeptReadAndWorded() throws {
        let facts = Self.facts(), before = Self.room()
        for kind in RoomChange.Kind.allCases {
            let change = Self.sample(kind)
            XCTAssertEqual(change.kind, kind)
            var live = facts
            // A swap on the open room is the screens\u{2019} own; here the stored answers are swapped.
            if kind == .swapScreens { live.onOpenRoom = false }
            let result = RoomChangeRules.apply([change], to: before, live, confirmed: true)
            XCTAssertEqual(result.done, [change], "\(kind): \(result.refused.map(\.reason))")
            XCTAssertNotEqual(result.room, before, "\(kind) changes nothing")
            XCTAssertEqual(saved(result.room), result.room, "\(kind) is not kept")
            let read = try JSONDecoder().decode(RoomChange.self, from: JSONEncoder().encode(change))
            XCTAssertEqual(read, change)
            let line = RoomChangeWords.line(change, before: before, after: result.room, live)
            XCTAssertTrue(line.hasPrefix(RoomChangeWords.title(kind).prefix(4)) || kind == .screenUse, line)
        }
    }

    func testWordsBeforeAndAfter() {
        var facts = Self.facts()
        let before = Self.room()
        func line(_ change: RoomChange) -> String {
            let after = RoomChangeRules.apply([change], to: before, facts, confirmed: true).room
            return RoomChangeWords.line(change, before: before, after: after, facts)
        }
        XCTAssertEqual(line(.background("ocean")), "Background: None \u{2192} Blue room")
        XCTAssertEqual(line(.countdown(0)), "Count down: 3 seconds \u{2192} Off")
        XCTAssertEqual(line(.secondCamera(nil)), "Second camera: Desk \u{2192} Off")
        XCTAssertEqual(line(.audiencePart(.chat, on: true)), "Audience screen, Chat: Off \u{2192} On")
        XCTAssertEqual(line(.camera("cam3")), "Camera: Same as in Settings \u{2192} Wide")
        facts.strict = false
        XCTAssertEqual(line(.deleteLayout("one")), "Delete a layout: Demo \u{2192} None")
    }

    func testUnknownAndDamagedAreRefusedWithAReason() {
        let read = RoomChange.read(Data("""
        [{"change":"guests","on":true}, {"change":"lasers","on":true}, {"change":"countdown","to":"five"},
         {"change":"camera"}, {"change":"camera","to":null}, {"change":"background","too":"blur"},
         {"change":"recordingLayout","to":"diagonal"}, {"on":true},
         {"change":"saveLayout","layout":{"id":"x","name":"n","parts":[{"id":"1"}]}}]
        """.utf8))
        XCTAssertEqual(read.changes, [.guests(true), .camera(nil)])
        XCTAssertEqual(read.refused.count, 7)
        XCTAssertEqual(read.refused[0], "There is no setting called \u{201C}lasers\u{201D}")
        XCTAssertEqual(RoomChange.read(Data("{}".utf8)).refused, ["This is not a list of changes"])
    }

    /// The example in plans/rooms/reports/n3-F.md.
    func testTheWorkedExample() {
        let read = RoomChange.read(Data("""
        [{"change":"screenUse","use":"audience","on":true},
         {"change":"audiencePart","part":"sharedScreen","on":true},
         {"change":"separateRecording","on":true},
         {"change":"recordingLayout","to":"own:lesson"},
         {"change":"makeLayout","name":"Lesson","id":"lesson",
          "wish":{"parts":[{"who":"screen","at":"left","size":"large"},{"who":"me","at":"beside"}]}},
         {"change":"questions","on":true}]
        """.utf8))
        XCTAssertEqual(read.refused, [])
        let result = RoomChangeRules.apply(read.changes, to: SavedRoom(name: "Class"), Self.facts())
        XCTAssertEqual(result.refused.map(\.reason), [])
        XCTAssertEqual(result.room.setup?.recordingLayout, .own("lesson"))
        XCTAssertEqual(result.room.setup?.audience.wanted, [.sharedScreen])
        XCTAssertTrue(result.room.questionsOn)
    }

    func testRefusedForWhatIsNotThere() {
        var facts = Self.facts()
        facts.personalLink = nil
        let changes: [RoomChange] = [.secondCamera("gone"), .secondCamera("cam1"), .camera("gone"),
                                     .recordingLayout(.own("none")), .personalLink(true), .audiencePicture("p9"),
                                     .screenUse(.nothing, on: true), .name("  ")]
        let result = RoomChangeRules.apply(changes, to: Self.room(), facts)
        XCTAssertEqual(result.done, [])
        XCTAssertEqual(result.refused.count, changes.count)
        XCTAssertEqual(result.room, Self.room())
        XCTAssertTrue(result.refused.contains { $0.reason == "There is no second camera connected" })
    }

    func testWhatAsksFirstWaitsForAYes() {
        var facts = Self.facts()
        facts.questionsLost = 2
        var room = Self.room()
        room.questionsOn = true
        room.guestLink = Self.link
        let changes: [RoomChange] = [.deleteLayout("one"), .questions(false), .personalLink(true)]
        let asked = RoomChangeRules.apply(changes, to: room, facts)
        XCTAssertEqual(asked.done, [])
        XCTAssertEqual(asked.room, room)
        XCTAssertEqual(asked.refused.compactMap { $0.question?.button }, ["Delete", "Turn off", "Use it"])
        XCTAssertEqual(RoomChangeRules.apply(changes, to: room, facts, confirmed: true).done.count, 3)
    }

    func testOrderDoesNotMatterWhereItShouldNot() {
        let facts = Self.facts()
        let made = Self.sample(.makeLayout)
        let changes: [RoomChange] = [.recordingLayout(.own("three")), .separateRecording(true), made,
                                     .secondCamera("cam1"), .camera("cam3")]
        var live = facts
        live.firstCamera = "cam3"
        let one = RoomChangeRules.apply(changes, to: Self.room(), live)
        let other = RoomChangeRules.apply(changes.reversed(), to: Self.room(), live)
        XCTAssertEqual(one.refused, [])
        XCTAssertEqual(one.room, other.room)
        XCTAssertEqual(one.effects, [.camera, .secondCamera, .screens, .layouts, .recording])
    }

    func testALayoutSaidInWords() throws {
        let wish = RoomLayoutWish(parts: [.init(who: .screen, at: .left, size: .large), .init(who: .me, at: .beside),
                                          .init(who: .person1, at: .bottomLeft, shape: .circle)])
        let made = try wish.layout(name: "Lesson", id: "x").get()
        XCTAssertEqual(made.parts.map(\.role), ["screen", "me", "talking"])
        XCTAssertEqual(made.parts.map(\.shape), ["rounded", "rounded", "circle"])
        let screen = made.parts[0].rect, me = made.parts[1].rect
        XCTAssertEqual(screen.x, RoomLayoutWish.marginX, accuracy: 1e-9)
        XCTAssertEqual(1 - (me.x + me.w), RoomLayoutWish.marginX, accuracy: 1e-9, "even margins")
        XCTAssertEqual(me.x - (screen.x + screen.w), RoomLayoutWish.marginX, accuracy: 1e-9, "and between them")
        XCTAssertEqual(screen.w, (1 - 2 * RoomLayoutWish.marginX - RoomLayoutWish.marginX) * 0.65, accuracy: 1e-9)

        func reason(_ parts: [RoomLayoutWish.Part]) -> String? {
            if case .failure(let why) = RoomLayoutWish(parts: parts).layout(name: "n", id: "i") { return why.reason }
            return nil
        }
        XCTAssertEqual(reason([]), "A layout needs at least one part")
        XCTAssertEqual(reason([.init(who: .screen, at: .full, shape: .cutout)]), "Only your own cameras can be cut out")
        XCTAssertEqual(reason([.init(who: .me, at: .topLeft), .init(who: .second, at: .topLeft)]),
                       "Two parts cannot be in the same place")
        XCTAssertEqual(reason([.init(who: .me, at: .left), .init(who: .screen, at: .right), .init(who: .second, at: .left)]),
                       "There is not room for all of those side by side")
        // No two side parts overlap.
        let sides = try RoomLayoutWish(parts: [.init(who: .screen, at: .top, size: .large), .init(who: .me, at: .left, size: .small),
                                               .init(who: .everyone, at: .beside)]).layout(name: "n", id: "i").get().parts.map(\.rect)
        for (i, a) in sides.enumerated() {
            for b in sides.dropFirst(i + 1) {
                XCTAssertFalse(a.x < b.x + b.w - 1e-9 && b.x < a.x + a.w - 1e-9 && a.y < b.y + b.h - 1e-9 && b.y < a.y + a.h - 1e-9)
            }
        }
    }

    func testAWalkOfChangesIsTakenBackWhole() {
        var facts = Self.facts(strict: false)
        facts.questionsLost = 0
        var random = RoomChangeDice()
        for start in [Self.room(), SavedRoom(name: "Bare")] {
            var room = start
            for _ in 0..<600 {
                let changes = (0..<Int.random(in: 1...4, using: &random)).map { _ in
                    Self.sample(RoomChange.Kind.allCases.randomElement(using: &random)!)
                }
                let after = RoomChangeRules.apply(changes, to: room, facts, confirmed: true).room
                XCTAssertEqual(RoomChangeRules.restore(room, after, on: after), room, "\(changes.map(\.kind))")
                if Bool.random(using: &random) { room = after }
            }
        }
    }

    func testWhatHappenedSinceStaysWhenTakenBack() {
        let before = Self.room()
        let after = RoomChangeRules.apply([.guests(true), .countdown(10)], to: before, Self.facts()).room
        var later = after
        later.sessionIDs = ["a take"]
        later.setup?.laptop = "theirs"
        let back = RoomChangeRules.restore(before, after, on: later)
        XCTAssertEqual(back.sessionIDs, ["a take"])
        XCTAssertEqual(back.setup?.laptop, "theirs")
        XCTAssertEqual(back.remotePeople, .nobody)
        XCTAssertEqual(back.setup?.countdown, 3)
    }
}

/// The same walk of changes every run (SplitMix64).
struct RoomChangeDice: RandomNumberGenerator {
    private var state: UInt64 = 7
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
