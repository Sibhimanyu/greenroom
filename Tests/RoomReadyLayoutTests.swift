import XCTest

/// One list of ready-made layouts (plans/rooms/briefs/jan-2-one-list-of-layouts.md): a copy draws what was on, through
/// the same path, tick by tick.
final class RoomReadyLayoutTests: XCTestCase {
    private let me = SpeakerDwell.owner

    private func sources(_ others: Int, screen: Bool) -> DirectorSources {
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = true
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        facts.directGuests = (0..<others).map {
            RoomMember(id: UInt32($0 + 1), name: "Guest \($0 + 1)", videoOn: true, isMyself: false)
        }
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        var seats = EveryoneSeats()
        var made = ProgramFreshnessRules.sources(room: room, live: .init(ownerScreenOn: screen), seats: &seats)
        made.faces[me] = nil
        return made
    }

    /// Who is where: the picture, its place to half a point, the count beside it and whether it has a name.
    private func drawn(_ picture: RoomShowing, _ sources: DirectorSources) -> [String] {
        let shot = RoomStageLook.place(picture, sources, over: ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false))
        func half(_ x: CGFloat) -> CGFloat { (x * 2).rounded() / 2 }
        return shot.boxes.map { box in
            let r = box.rect
            // Your own camera goes by two names.
            let who = box.sources.first.map { $0 == .camera1 ? "\(ProgramSource.ownerCamera)" : "\($0)" } ?? "none"
            return "\(who) \(half(r.minX)) \(half(r.minY)) \(half(r.width)) \(half(r.height)) +\(box.more) \(box.nameChip) \(box.fit)"
        }.sorted()
    }

    /// The people who talk, one turn after another; `[]` is nobody. `0` is you.
    private var orders: [[[Int]]] {
        [[], [[1]], [[2], [1]], [[0]], [[1], [0]], [[3], [1], [0], [2], [4], [5]], [[1, 2]], [[5], [4], [3], [2], [1], [6], [7]]]
    }

    private func compare(_ mode: RoomRecordingMode, screen: Bool, file: StaticString = #filePath, line: UInt = #line) {
        var failures = 0
        for others in 1...12 {
            let copy = RoomOwnLayout(id: "copy", name: "Copy",
                                     parts: RoomStageLook.startingParts(of: mode, screen: screen, others: others))
            let seen = sources(others, screen: screen)
            for (number, order) in orders.enumerated() {
                var ready = RoomAuto(), mine = RoomAuto()
                var inputs = RoomAuto.Inputs()
                inputs.others = (1...others).map(UInt32.init)
                inputs.screen = screen
                inputs.sharer = screen ? me : nil
                var now: TimeInterval = 0
                func run(_ sounding: [Int], _ seconds: TimeInterval) {
                    inputs.sounding = Set(sounding.filter { $0 <= others }.map { $0 == 0 ? me : UInt32($0) })
                    for _ in 0..<Int(seconds * 4) {
                        var a = inputs, b = inputs
                        a.mode = mode
                        b.mode = copy.mode
                        b.own = copy
                        let was = drawn(ready.step(a, now: now).picture, seen)
                        let got = drawn(mine.step(b, now: now).picture, seen)
                        if was != got && failures < 3 {
                            failures += 1
                            XCTFail("\(mode) screen \(screen), \(others) others, order \(number), at \(now):\nready \(was)\ncopy  \(got)",
                                    file: file, line: line)
                        }
                        now += 0.25
                    }
                }
                run([], 1)
                for turn in order { run(turn, 2); run([], 1) }
                run([], 8)
            }
        }
    }

    func testACopyOfActiveSpeakerDrawsWhatWasOn() {
        compare(.activeSpeaker, screen: false)
        compare(.activeSpeaker, screen: true)
    }

    func testACopyOfSideBySideDrawsWhatWasOn() {
        compare(.sideBySide, screen: false)
        compare(.sideBySide, screen: true)
    }

    func testACopyOfScreenAndSpeakerDrawsWhatWasOn() {
        compare(.screenAndSpeaker, screen: true)
        compare(.screenAndSpeaker, screen: false)
    }

    func testACopyOfGalleryDrawsWhatWasOn() {
        compare(.everyone, screen: false)
        compare(.everyone, screen: true)
    }

    func testACopyOfScreenOnlyAndJustMeDrawsWhatWasOn() {
        compare(.screenOnly, screen: true)
        compare(.justMe, screen: false)
    }

    func testACopyOfScreenAndMeAndMeInTheCornerDrawsWhatWasOn() {
        compare(.screenAndMe, screen: true)
        compare(.meCorner, screen: true)
    }

    func testALayoutSavedBeforeIsKeptAsItWas() throws {
        let json = #"{"id":"a","name":"Mine","parts":[{"id":"1","picture":null,"rect":{"h":0.5,"w":0.5,"x":0,"y":0},"role":"talking","shape":"rounded","whole":false},{"id":"2","rect":{"h":0.5,"w":0.5,"x":0.5,"y":0},"role":"everyone","shape":"rounded","whole":false}]}"#
        let kept = try JSONDecoder().decode(RoomOwnLayout.self, from: Data(json.utf8))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(kept), as: UTF8.self), json.replacingOccurrences(of: #""picture":null,"#, with: ""))
    }

    func testAPartKeepsHowManyItHolds() throws {
        var part = RoomLayoutPart(id: "a", role: .everyone, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(part), as: UTF8.self).contains("most"))
        part.most = 4
        XCTAssertEqual(try JSONDecoder().decode(RoomLayoutPart.self, from: JSONEncoder().encode(part)), part)
        for bad in [#""most":"x""#, #""most":0"#, #""most":-2"#] {
            let json = #"{"id":"a","role":"everyone","rect":{"x":0,"y":0,"w":1,"h":1},\#(bad)}"#
            XCTAssertNil(try JSONDecoder().decode(RoomLayoutPart.self, from: Data(json.utf8)).most, bad)
        }
    }

    /// A copy somebody added yourself to keeps to its limits, and counts who has no place in a gallery.
    func testAChangedCopyStillHoldsNoMoreThanItDid() {
        var gallery = RoomOwnLayout(id: "g", name: "G", parts: RoomStageLook.startingParts(of: .everyone, screen: false, others: 12))
        gallery.add(.me)
        var auto = RoomAuto()
        var inputs = RoomAuto.Inputs()
        inputs.others = (1...12).map(UInt32.init)
        inputs.mode = gallery.mode
        inputs.own = gallery
        let got = auto.step(inputs, now: 0).picture
        XCTAssertEqual(got.placed[gallery.parts[0].id]?.count, 9)
        XCTAssertEqual(got.more, 3)
    }

    func testAButtonIsDrawnFromThePlaces() {
        let cards = RoomRecordingViewRules.readyCards()
        let tiles = Dictionary(uniqueKeysWithValues: cards.map { ($0.mode.kept, $0.tiles.count) })
        XCTAssertEqual(tiles, ["auto": 1, "activeSpeaker": 5, "screenAndSpeaker": 2, "sideBySide": 5, "everyone": 9,
                               "screenOnly": 1, "justMe": 1, "screenAndMe": 2, "meCorner": 2])
        // A copy\u{2019}s button is its original\u{2019}s.
        for card in cards where card.mode != .auto {
            let copy = RoomOwnLayout(id: "c", name: "C", parts: RoomStageLook.startingParts(of: card.mode, screen: true, others: 9))
            let drawn = RoomRecordingViewRules.card(copy).tiles
            XCTAssertEqual(drawn.count, card.tiles.count, card.title)
            for (a, b) in zip(drawn, card.tiles) {
                XCTAssertEqual(a.rect.midX, b.rect.midX, accuracy: 0.001, card.title)
                XCTAssertEqual(a.rect.width, b.rect.width, accuracy: 0.001, card.title)
                XCTAssertEqual(a.rect.midY, b.rect.midY, accuracy: 0.001, card.title)
            }
        }
    }

    func testOneRuleForACopyOfWhatIsOn() {
        let lit: Set<RoomAudiencePart> = [.sharedScreen]
        XCTAssertEqual(RoomLayoutAsk.copyOfNow(.own("a"), shown: lit), .make(.own("a")))
        XCTAssertEqual(RoomLayoutAsk.copyOfNow(.parts([.chat, .code]), shown: lit), .audience([.chat, .code]))
        XCTAssertEqual(RoomLayoutAsk.copyOfNow(.auto, shown: lit), .audience(lit))
        XCTAssertEqual(RoomLayoutAsk.copyOfNow(.everyone, audience: .own("a"), shown: lit), .make(.everyone))
        XCTAssertEqual(RoomLayoutAsk.copyOfNow(.audience, audience: .own("a"), shown: []), .make(.own("a")))
        XCTAssertEqual(RoomLayoutAsk.copyOfNow(.audience, audience: .auto, shown: lit), .audience(lit))
    }
}
