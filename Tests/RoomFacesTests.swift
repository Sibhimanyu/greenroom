import XCTest

/// Day 26: the Faces window. Who is shown and in what order, when it is up, what the room keeps, and that it stays out
/// of your share.
final class RoomFacesTests: XCTestCase {
    private func run(_ order: inout RoomFacesOrder, _ present: [String], _ talking: Set<String>, at now: TimeInterval,
                     places: Int = 4, one: Bool = false) -> [String] {
        order.step(present: present, talking: talking, places: places, onlyTalking: one, now: now)
    }

    func testYouYourGearAndScreensAreNeverFaces() {
        func person(_ id: String, you: Bool = false, remote: Bool = false, gear: Bool = false,
                    pass: RoomPerson.Pass = .stage) -> RoomPerson {
            RoomPerson(id: id, name: id, tint: .oat, pass: pass, place: "", isYou: you, isRemote: remote,
                       isYourDevice: gear)
        }
        let people = [person("you", you: true), person("phone", gear: true), person("laptop:0"),
                      person("crew:1", pass: .crew), person("zoom:1", remote: true), person("direct:a", remote: true)]
        XCTAssertEqual(people.filter(RoomFacesRules.isFace).map(\.id), ["zoom:1", "direct:a"])
    }

    func testTheTalkingOneAndThenTheLastToSpeakFillTheLine() {
        var order = RoomFacesOrder()
        XCTAssertEqual(run(&order, ["a", "b", "c"], ["c"], at: 1, places: 2), ["c", "a"])
    }

    func testAQuickBackAndForthMovesNothing() {
        var order = RoomFacesOrder()
        _ = run(&order, ["a", "b", "c"], [], at: 0)
        for (second, who) in [(1.0, "b"), (2.0, "a"), (3.0, "b"), (4.0, "a")] {
            XCTAssertEqual(run(&order, ["a", "b", "c"], [who], at: second), ["a", "b", "c"])
        }
    }

    func testFiveInTurnSwapOnlyTheOneQuietLongest() {
        var order = RoomFacesOrder()
        let all = ["a", "b", "c", "d", "e"]
        for (second, who) in all.prefix(4).enumerated() { _ = run(&order, all, [who], at: Double(second)) }
        XCTAssertEqual(order.shown, ["a", "b", "c", "d"])
        XCTAssertEqual(run(&order, all, ["e"], at: 10), ["e", "b", "c", "d"])
        XCTAssertEqual(run(&order, all, ["a"], at: 11), ["e", "a", "c", "d"])
    }

    func testEveryoneShownTalkingAtOnceKeepsTheirPlace() {
        var order = RoomFacesOrder()
        _ = run(&order, ["a", "b", "c"], [], at: 0, places: 2)
        XCTAssertEqual(run(&order, ["a", "b", "c"], ["a", "b", "c"], at: 1, places: 2), ["a", "b"])
    }

    func testSomeoneLeavingGivesUpTheirPlaceAndNobodyElseMoves() {
        var order = RoomFacesOrder()
        let all = ["a", "b", "c", "d", "e"]
        _ = run(&order, all, [], at: 0)
        XCTAssertEqual(run(&order, ["a", "c", "d", "e"], [], at: 1), ["a", "c", "d", "e"])
        XCTAssertEqual(run(&order, [], [], at: 2), [])
    }

    func testASmallerWindowDropsTheQuietest() {
        var order = RoomFacesOrder()
        _ = run(&order, ["a", "b", "c"], ["c"], at: 0)
        _ = run(&order, ["a", "b", "c"], ["b"], at: 1)
        XCTAssertEqual(run(&order, ["a", "b", "c"], [], at: 2, places: 2), ["c", "b"])
        XCTAssertEqual(Set(order.shown), ["b", "c"])
    }

    func testOnlyWhoIsTalkingStaysOnTheLastOneAndDoesNotFlicker() {
        var order = RoomFacesOrder()
        XCTAssertEqual(run(&order, ["a", "b"], [], at: 0, one: true), ["a"])
        XCTAssertEqual(run(&order, ["a", "b"], ["b"], at: 0.5, one: true), ["b"], "The first to speak comes at once.")
        XCTAssertEqual(run(&order, ["a", "b"], ["a"], at: 1, one: true), ["b"], "Held for a moment.")
        XCTAssertEqual(run(&order, ["a", "b"], ["a"], at: 3, one: true), ["a"])
        XCTAssertEqual(run(&order, ["a", "b"], [], at: 30, one: true), ["a"], "All quiet.")
        XCTAssertEqual(run(&order, ["a", "b"], ["a", "b"], at: 40, one: true), ["a"], "Still talking: kept.")
        XCTAssertEqual(run(&order, ["b"], [], at: 41, one: true), ["b"], "They left.")
    }

    // MARK: Which arrangement

    func testByHowManyThereAre() {
        XCTAssertEqual((1...6).map(RoomFacesRules.automatic), [1, 1, 1, 2, 2, 2])
        XCTAssertEqual((1...6).map { RoomFacesRules.rows($0, across: RoomFacesRules.automatic($0)) }, [1, 2, 3, 2, 3, 3])
        let area = CGSize(width: 472, height: 400)
        let five = RoomFacesRules.places(5, in: area, across: 2)
        XCTAssertEqual(five.map(\.width), Array(repeating: 232, count: 5))
        XCTAssertEqual(five[4].midX, area.width / 2, accuracy: 0.01, "The fifth is in the middle.")
    }

    func testSixAreShownAndTheSeventhWaitsToTalk() {
        var order = RoomFacesOrder()
        let all = (1...9).map { "\($0)" }
        XCTAssertEqual(run(&order, all, [], at: 0, places: RoomFacesRules.most).count, 6)
        let now = run(&order, all, ["9"], at: 1, places: RoomFacesRules.most)
        XCTAssertEqual(now.count, 6)
        XCTAssertEqual(now.filter { $0 != "9" }, ["1", "2", "3", "4", "5"], "One place changes; nobody moves.")
    }

    func testTallCamerasKeepTheirShapeOnlyInOneLineOfOneShape() {
        let tall = RoomFacesRules.aspect(CGSize(width: 360, height: 640))
        XCTAssertEqual(tall, 4.0 / 3)
        XCTAssertEqual(RoomFacesRules.aspect(nil), 16.0 / 9)
        XCTAssertEqual(RoomFacesRules.shape([tall], across: 1), tall)
        XCTAssertEqual(RoomFacesRules.shape([tall, tall, tall], across: 1), tall)
        XCTAssertEqual(RoomFacesRules.shape([tall, 16.0 / 9], across: 1), 16.0 / 9)
        XCTAssertEqual(RoomFacesRules.shape([tall, tall, tall, tall], across: 2), 16.0 / 9)
    }

    // MARK: The window fits its faces

    private static let screens = [CGRect(x: 0, y: 0, width: 1440, height: 875), CGRect(x: -1024, y: 30, width: 1024, height: 570),
                                  CGRect(x: 0, y: 0, width: 800, height: 575), CGRect(x: 0, y: 0, width: 2560, height: 1415)]

    private func mixes(_ count: Int) -> [[CGFloat]] {
        let (wide, tall): (CGFloat, CGFloat) = (16 / 9, 4 / 3)
        return [Array(repeating: wide, count: count), Array(repeating: tall, count: count),
                (0..<count).map { $0 % 2 == 0 ? tall : wide }]
    }

    /// The tiles reach all four edges of the page's inside, lie inside it and apart, and are the shape and size meant.
    private func assertFits(_ kept: RoomFacesKept, _ aspects: [CGFloat], _ screen: CGRect, _ note: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        let frame = RoomFacesRules.frame(kept, screen: screen, aspects: aspects)
        XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(note) \(frame)", file: file, line: line)
        let a = RoomFacesRules.arrange(kept, screen: screen.size, aspects: aspects)
        let area = RoomFacesRules.area(frame.size)
        let places = RoomFacesRules.places(aspects.count, in: area, across: a.across)
        let all = places.reduce(places[0]) { $0.union($1) }
        for (had, want) in [(all.minX, 0), (all.minY, 0), (all.maxX, area.width), (all.maxY, area.height)] {
            XCTAssertEqual(had, want, accuracy: 0.6, "\(note): a band", file: file, line: line)
        }
        for (index, place) in places.enumerated() {
            XCTAssertEqual(place.width / place.height, a.aspect, accuracy: 0.03, note, file: file, line: line)
            XCTAssertEqual(place.width, a.face, accuracy: 1, note, file: file, line: line)
            XCTAssertFalse(places.dropFirst(index + 1).contains { $0.insetBy(dx: 0.5, dy: 0.5).intersects(place) }, note,
                           file: file, line: line)
        }
        XCTAssertGreaterThanOrEqual(a.face, RoomFacesRules.smallestFace - 0.5, "\(note): too small", file: file, line: line)
        XCTAssertLessThanOrEqual(a.face, RoomFacesRules.largestFace, note, file: file, line: line)
    }

    func testEveryCountShapeWayAndSizeFitsItsWindowAndTheScreen() {
        for count in 1...9 {
            for aspects in mixes(min(count, RoomFacesRules.most)) {
                for screen in Self.screens {
                    for way in [nil, "column", "row", "grid", "wide"] as [String?] {
                        for face in [nil, 100, 264, 900] as [Double?] {
                            var kept = RoomFacesKept(face: face, run: way)
                            // A long line may only fit small; then another way is taken instead.
                            assertFits(kept, aspects, screen, "\(count) \(way ?? "auto") \(face ?? 0) \(screen.size)")
                            kept.one = true
                            assertFits(kept, [aspects[0]], screen, "talking \(screen.size)")
                        }
                    }
                }
            }
        }
    }

    func testAloneIsLargerThanOneOfAGroupAndTheTalkingOneKeepsItsOwnSize() {
        let screen = Self.screens[0]
        func face(_ kept: RoomFacesKept, _ count: Int) -> CGFloat {
            RoomFacesRules.arrange(kept, screen: screen.size, aspects: Array(repeating: 16 / 9, count: count)).face
        }
        XCTAssertEqual(face(RoomFacesKept(), 1), 320, accuracy: 0.5)
        for count in 2...6 { XCTAssertTrue((200...264).contains(face(RoomFacesKept(), count)), "\(count)") }
        XCTAssertEqual(face(RoomFacesKept(one: true), 1), 416, accuracy: 0.5)
        XCTAssertEqual(RoomFacesRules.frame(RoomFacesKept(), screen: screen, aspects: [16 / 9]).size,
                       CGSize(width: 320 + 24, height: 180 + 70))
    }

    func testComingAndGoingChangeTheShapeAroundTheTopRightAndNeverLoseIt() {
        let screen = Self.screens[0]
        var kept = RoomFacesKept(corner: [0.5, 0.9])
        for count in [1, 2, 3, 4, 5, 6, 3, 1] {
            let aspects = [CGFloat](repeating: 16 / 9, count: count)
            let frame = RoomFacesRules.frame(kept, screen: screen, aspects: aspects)
            XCTAssertEqual(frame.maxX, 720, accuracy: 0.5)
            XCTAssertEqual(frame.maxY, 787.5, accuracy: 0.5)
            RoomFacesRules.keep(frame, screen: screen, aspects: aspects, in: &kept)
        }
        // Too near the left edge for a row: it is pushed on, and the kept corner stays for the next one that fits.
        kept = RoomFacesKept(corner: [0.2, 0.5], run: "row")
        let many = [CGFloat](repeating: 16 / 9, count: 4)
        let pushed = RoomFacesRules.frame(kept, screen: screen, aspects: many)
        XCTAssertEqual(pushed.minX, screen.minX)
        RoomFacesRules.keep(pushed, screen: screen, aspects: many, in: &kept)
        XCTAssertEqual(kept.corner, [0.2, 0.5])
        RoomFacesRules.keep(pushed.offsetBy(dx: 100, dy: 0), screen: screen, aspects: many, in: &kept)
        XCTAssertNotEqual(kept.corner, [0.2, 0.5], "Moved by you.")
    }

    // MARK: Dragging an edge

    private typealias Side = RoomWindowResizeRules.Side

    private func drag(_ kept: inout RoomFacesKept, _ aspects: [CGFloat], _ side: Side, _ by: CGSize,
                      _ screen: CGRect) -> (was: CGRect, now: CGRect, settled: CGRect) {
        let was = RoomFacesRules.frame(kept, screen: screen, aspects: aspects)
        let now = RoomWindowResizeRules.frame(was, side: side, by: by, smallest: RoomFacesRules.smallest)
        RoomFacesRules.dragged(from: was, to: now, screen: screen, aspects: aspects, in: &kept)
        return (was, now, RoomFacesRules.frame(kept, screen: screen, aspects: aspects))
    }

    func testDraggedEveryWayItStillFitsAndKeepsToTheSideLeftAlone() {
        let sides: [Side] = [.left, .right, .top, .bottom, [.left, .top], [.right, .top], [.left, .bottom], [.right, .bottom]]
        for count in 1...6 {
            for aspects in mixes(count) {
                for screen in Self.screens {
                    for side in sides {
                        for amount in [-900, -120, 90, 260, 1400] as [CGFloat] {
                            var kept = RoomFacesKept(corner: [0.6, 0.8])
                            let by = CGSize(width: side.contains(.left) ? -amount : amount,
                                            height: side.contains(.bottom) ? -amount : amount)
                            let d = drag(&kept, aspects, side, by, screen)
                            let note = "\(count) side \(side.rawValue) by \(amount) \(screen.size)"
                            assertFits(kept, aspects, screen, note)
                            // Where the screen leaves room, what you did not drag did not move.
                            guard screen.insetBy(dx: 1, dy: 1).contains(d.settled) else { continue }
                            if side.contains(.right) { XCTAssertEqual(d.settled.minX, d.was.minX, accuracy: 1, note) }
                            else { XCTAssertEqual(d.settled.maxX, d.was.maxX, accuracy: 1, note) }
                            if side.contains(.bottom) || side == .left || side == .right {
                                XCTAssertEqual(d.settled.maxY, d.was.maxY, accuracy: 1, note)
                            } else {
                                XCTAssertEqual(d.settled.minY, d.was.minY, accuracy: 1, note)
                            }
                        }
                    }
                }
            }
        }
    }

    func testTheDraggedShapePicksColumnRowOrGridAndTheSizeOfAFace() {
        let screen = Self.screens[3]
        let four = [CGFloat](repeating: 16 / 9, count: 4)
        var kept = RoomFacesKept()
        _ = drag(&kept, four, [.right, .bottom], CGSize(width: 1400, height: 0), screen)
        XCTAssertEqual(kept.run, "row")
        _ = drag(&kept, four, [.left, .bottom], CGSize(width: 1400, height: -900), screen)
        XCTAssertEqual(kept.run, "column")
        var two = RoomFacesKept(run: "column")
        _ = drag(&two, four, [.right, .bottom], CGSize(width: 240, height: 277), screen)
        kept = two
        XCTAssertNil(kept.run, "Two by two is how four are anyway.")
        let six = [CGFloat](repeating: 16 / 9, count: 6)
        var wide = RoomFacesKept()
        _ = drag(&wide, six, [.right, .bottom], CGSize(width: 240, height: 139), screen)
        XCTAssertEqual(wide.run, "wide", "Three across, two down.")
        var bigger = RoomFacesKept()
        _ = drag(&bigger, four, [.right, .bottom], CGSize(width: 120, height: -68), screen)
        XCTAssertNil(bigger.run)
        XCTAssertGreaterThan(bigger.face ?? 0, 260)
        // Alone: the size is kept as a face's, and the way you chose with more in is not undone.
        var alone = RoomFacesKept(run: "row")
        let d = drag(&alone, [16 / 9], .right, CGSize(width: 100, height: 0), screen)
        XCTAssertEqual(d.settled.width, d.was.width + 100, accuracy: 1)
        XCTAssertEqual(alone.run, "row")
        var same = RoomFacesKept()
        RoomFacesRules.dragged(from: d.was, to: d.was, screen: screen, aspects: [16 / 9], in: &same)
        XCTAssertEqual(same, RoomFacesKept(), "A press that moved nothing keeps nothing.")
    }

    func testAnOldKeptSizeBecomesASizeOfFaceAndKeepsItsCorner() {
        let column = RoomFacesRules.read(RoomFacesKept(corner: [0.7, 0.6], fewSize: [264, 634], singleSize: [440, 304]))
        XCTAssertEqual(column.corner, [0.7, 0.6])
        XCTAssertEqual(column.face, 240)
        XCTAssertEqual(column.run, "column")
        XCTAssertEqual(column.singleFace, 416)
        XCTAssertNil(column.fewSize)
        XCTAssertNil(column.singleSize)
        let row = RoomFacesRules.read(RoomFacesKept(fewSize: [900, 200]))
        XCTAssertEqual(row.run, "row")
        XCTAssertEqual(row.face ?? 0, 130 * 16 / 9, accuracy: 0.5)
        let one = RoomFacesRules.read(RoomFacesKept(fewSize: [300, 205]))
        XCTAssertNil(one.run)
        XCTAssertEqual(one.face, 276)
        XCTAssertEqual(RoomFacesRules.read(RoomFacesKept(fewSize: [30, 30])).face, 192)
        XCTAssertEqual(RoomFacesRules.read(column), column, "Read once.")
    }

    // MARK: Open, closed, and remembered

    func testItIsUpOnlyWhileYouShareWithSomeoneInUnlessClosed() {
        let new = RoomFacesKept()
        func wanted(_ sharing: Bool, _ someone: Bool, _ kept: RoomFacesKept, board: Bool = false) -> Bool {
            RoomFacesRules.wanted(sharing: sharing, board: board, someone: someone, kept: kept)
        }
        XCTAssertTrue(wanted(true, true, new), "By itself the first time.")
        XCTAssertFalse(wanted(false, true, new))
        XCTAssertFalse(wanted(true, false, new), "Nobody else in.")
        XCTAssertFalse(wanted(true, true, new, board: true))
        XCTAssertFalse(wanted(true, true, RoomFacesKept(open: false)))
        XCTAssertTrue(wanted(true, true, RoomFacesKept(open: true)))
    }

    func testTheRoomKeepsThemAndAnOldFileReadsAsBefore() throws {
        var setup = RoomSetup()
        setup.faces = RoomFacesKept(open: false, one: true, corner: [1, 1], face: 240, singleFace: 400, run: "wide")
        let back = try JSONDecoder().decode(RoomSetup.self, from: JSONEncoder().encode(setup))
        XCTAssertEqual(back.faces, setup.faces)
        XCTAssertNil(try JSONDecoder().decode(RoomSetup.self, from: Data("{}".utf8)).faces)
        XCTAssertNil(try JSONDecoder().decode(RoomSetup.self, from: Data(#"{"faces":7}"#.utf8)).faces)
    }

    @MainActor func testTheToolbarAndMoreOfferItOnlyWithSomeoneInWhileYouShare() {
        var m = SampleRoomStore(state: "room-remote-people").current!
        m.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "", isYou: true)]
        m.iAmSharing = true
        XCTAssertFalse(m.offersFaces)
        XCTAssertFalse(m.moreRows().contains(.faces))
        m.people.append(RoomPerson(id: "zoom:1", name: "Maya", tint: .oat, place: "", isRemote: true))
        XCTAssertTrue(m.offersFaces)
        XCTAssertTrue(m.moreRows().contains(.faces))
        m.iAmSharing = false
        XCTAssertFalse(m.offersFaces)
        XCTAssertFalse(RoomPanel.faces.popsOut, "Never beside the picture.")
        m.facesIsOut = true
        XCTAssertTrue(m.isOut(.faces))
    }

    // MARK: Light, and only yours

    func testOnlyTheFacesDrawnAreAskedForWithinTheAllowance() {
        let plan = RoomPeopleScreenDemand.addingFaces(to: [1: .init(tier: .p720)],
                                                      faces: [(1, .p180), (2, .p360), (9, .p180)], cameraOn: [1, 2])
        XCTAssertEqual(plan[1]?.tier, .p720, "Never lowered.")
        XCTAssertEqual(plan[2]?.tier, .p360)
        XCTAssertNil(plan[9], "Camera off.")
        let many = (1...40).map { (id: UInt32($0), tier: PeopleTier.p360) }
        let full = RoomPeopleScreenDemand.addingFaces(to: [:], faces: many, cameraOn: Set(1...40))
        let units = full.values.reduce(0) { $0 + PeopleFeedRules.videoTier($1.tier)!.sharedUnits }
        XCTAssertLessThanOrEqual(units, VideoBudget.sharedUnits)
        XCTAssertNotNil(full[1], "The talking one first.")
        XCTAssertNil(full[40])
        XCTAssertEqual(RoomPeopleScreenDemand.tier(faceLines: 270), .p180)
        XCTAssertEqual(RoomPeopleScreenDemand.tier(faceLines: 470), .p360)
    }

    /// The window is made by the same component as Chat: off the capture's list until its pill is pressed.
    func testItIsLeftOutOfTheShare() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func read(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        let window = try read("App/UI/Rooms/Live/RoomChatWindow.swift")
        XCTAssertTrue(window.contains("ShareVisibleWindows.remove(number)"))
        XCTAssertTrue(window.contains("static let faces = Kind(identifier: facesIdentifier"))
        // A kind that may be shared, so its frost follows the share like the others'.
        XCTAssertTrue(window.contains("offersSeen ? .sharedPanel : .panel"))
        XCTAssertTrue(window.contains("smallest: RoomFacesRules.smallest, offersSeen: true"))
        XCTAssertFalse(try read("App/UI/Rooms/Live/LiveRoomFaces.swift").contains("ShareVisibleWindows"))
    }

    // MARK: Review V19

    func testNoWindowOpensOnADisplayShowingTheAudienceOrYourSecondOne() {
        func on(_ wanted: UInt32, audience: Set<UInt32>, second: UInt32? = nil, present: [UInt32] = [1, 2, 3]) -> UInt32 {
            RoomBarPlacement.window(wanted: wanted, laptop: 1, present: present, audience: audience, second: second)
        }
        XCTAssertEqual(on(2, audience: [2]), 1)
        XCTAssertEqual(on(3, audience: [2], second: 3), 1)
        XCTAssertEqual(on(3, audience: [2]), 3, "A free display is left as chosen.")
        XCTAssertEqual(on(2, audience: [2], second: 1, present: [1, 2]), 1, "Nothing free: never the audience's.")
        XCTAssertTrue(RoomBarPlacement.movesOff(2, used: [2], before: []))
        XCTAssertFalse(RoomBarPlacement.movesOff(2, used: [2], before: [2]), "Dragged there later: it stays.")
        XCTAssertFalse(RoomBarPlacement.movesOff(1, used: [2], before: []))
    }

    @MainActor func testTheRecordingKeyPopsItOutWhileYouShareAndClosesItAgain() {
        var did: [String] = []
        var actions = RoomActions()
        actions.unfold = { did.append("unfold") }
        actions.openRecordingLayout = { did.append("open") }
        actions.recordingPanelPopOut = { did.append("pop out") }
        actions.closeRecordingPanel = { did.append("close") }
        actions.recordingPanelBringBack = { did.append("back") }
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.iAmSharing = true
        actions.toggleRecordingPanel(in: m)
        XCTAssertEqual(did, ["open", "pop out"], "The room stays folded.")
        did = []
        m.layoutPanel = RoomRecordingView(isOut: true)
        actions.toggleRecordingPanel(in: m)
        XCTAssertEqual(did, ["close", "back"])
        did = []
        m.iAmSharing = false
        m.layoutPanel = RoomRecordingView()
        XCTAssertEqual(m.card, .recordingView)
        actions.toggleRecordingPanel(in: m)
        XCTAssertEqual(did, ["close"])
        did = []
        m.layoutPanel = nil
        actions.toggleRecordingPanel(in: m)
        XCTAssertEqual(did, ["unfold", "open"])
    }

    /// The window itself is App only, so it is read.
    func testTheWindowKeepsOffThoseDisplaysAndAKeptSizeIsNotOneYouGave() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func read(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/" + path), encoding: .utf8)
        }
        let window = try read("RoomChatWindow.swift")
        XCTAssertTrue(window.contains("let screen = Self.allowed(Self.preferred"))
        XCTAssertTrue(try read("LiveRoomAudience.swift").contains("RoomFloatingWindow.keepOff(audience:"))
        let take = try XCTUnwrap(window.range(of: "func takeKeptFrame("))
        let body = window[take.upperBound...].prefix(700)
        let reset = try XCTUnwrap(body.range(of: "sizedByPerson = false"))
        let set = try XCTUnwrap(body.range(of: "panel.setFrame"))
        XCTAssertLessThan(reset.lowerBound, set.lowerBound)
    }

    // MARK: A press on the header (day 29)

    /// The window it is given is the one it has: asked again, the same frame, and nothing kept moves.
    func testTheFrameItSettlesAtIsStable() {
        let screen = CGRect(x: 0, y: 65, width: 1512, height: 884)
        let corners: [[Double]?] = [nil, [0.987654, 0.913579], [0.3333333, 0.6666667], [1.2, 0.01]]
        let faces: [Double] = [192, 233.33, 317.77, 560]
        let wide: CGFloat = 16.0 / 9, tall: CGFloat = 4.0 / 3
        let shapes: [[CGFloat]] = [[wide], [tall], [wide, tall], Array(repeating: wide, count: 5)]
        for corner in corners {
            for face in faces {
                for aspects in shapes {
                    var kept = RoomFacesKept()
                    (kept.corner, kept.face) = (corner, face)
                    let first = RoomFacesRules.frame(kept, screen: screen, aspects: aspects)
                    XCTAssertEqual(first, first.integral, "\(first)")
                    var after = kept
                    RoomFacesRules.keep(first, screen: screen, aspects: aspects, in: &after)
                    XCTAssertEqual(RoomFacesRules.frame(after, screen: screen, aspects: aspects), first)
                }
            }
        }
    }

    /// The window itself is App only, so it is read.
    func testAWindowDoesNotSizeItselfWhileAButtonIsDown() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let window = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/RoomChatWindow.swift"),
                                encoding: .utf8)
        for name in ["func moveOff(", "func followKeptSize(", "func takeKeptFrame(", "func grow("] {
            let start = try XCTUnwrap(window.range(of: name))
            XCTAssertTrue(window[start.upperBound...].prefix(500).contains("!panel.isPressed"), name)
        }
    }

    func testTheHeaderPressLineSaysWhatItDidOrThatItDidNothing() {
        let at = CGPoint(x: 441, y: 21), size = CGSize(width: 584, height: 708)
        XCTAssertEqual(RoomHeaderPress.words(window: "Faces", did: "Close", at: at, size: size, onButtons: true,
                                             pill: "onlyYou", out: false), "Faces: header press did Close")
        XCTAssertEqual(RoomHeaderPress.words(window: "Faces", did: nil, at: at, size: size, onButtons: true,
                                             pill: "onlyYou", out: false),
                       "Faces: header press at 441,21 did nothing (on the pill or Close, window 584\u{00D7}708, pill onlyYou)")
    }
}
