import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Day 29, "Participants see" (plans/rooms/briefs/day-29-one-picture.md): the rules, the menu, what the room keeps,
/// and the pictures through the real Stage and program with made-up pictures. No window, camera, capture or call.
@MainActor final class RoomOnePictureRulesTests: XCTestCase {
    private func model(_ see: RoomPeopleSeeShown?) -> RoomModel {
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        model.peopleSee = see
        return model
    }

    private func own(_ name: String, forPicture: Bool) -> RoomOwnLayout {
        var layout = RoomOwnLayout(id: name, name: name, parts: RoomPictureLayout.Preset.corner.parts)
        layout.forPicture = forPicture ? true : nil
        return layout
    }

    func testAloneThereIsNoRow() {
        XCTAssertTrue(RoomBarMenus.peopleSee(model(nil), RoomActions()).isEmpty)
        XCTAssertFalse(RoomBarMenus.entries(.share, model: model(nil), actions: RoomActions())
            .contains { $0.title == RoomPictureLayout.heading })
    }

    func testTheRowComesAfterWhatCanBeSharedAndSaysWhatIsChosen() throws {
        let entries = RoomBarMenus.entries(.share, model: model(RoomPeopleSeeShown()), actions: RoomActions())
        XCTAssertEqual(entries.last?.title, RoomPictureLayout.heading)
        XCTAssertEqual(entries.last?.answer, "Screen and camera")
        XCTAssertEqual(entries.last?.startsGroup, true)
    }

    func testTwoChoicesEachWithADrawingAndLayoutOnlyWithOnePicture() throws {
        var see = RoomPeopleSeeShown()
        see.own = [own("Mine", forPicture: true), own("Recording one", forPicture: false)]
        var chosen: [Bool] = [], words: [String?] = []
        var actions = RoomActions()
        actions.chooseOnePicture = { chosen.append($0) }
        actions.choosePictureLayout = { words.append($0) }
        var rows = RoomBarMenus.peopleSeeChoices(model(see), see, actions)
        XCTAssertEqual(rows.count, 1, "Screen and camera: no layout")
        let segments = try XCTUnwrap(rows[0].segments)
        XCTAssertEqual(segments.map(\.title), ["Screen and camera", "One picture"])
        XCTAssertEqual(segments.map(\.isChosen), [true, false])
        XCTAssertTrue(segments.allSatisfy { ($0.tiles?.count ?? 0) > 0 }, "a true drawing each")
        segments[1].action()
        XCTAssertEqual(chosen, [true])

        see.onePicture = true
        rows = RoomBarMenus.peopleSeeChoices(model(see), see, actions)
        XCTAssertEqual(rows.dropFirst().map(\.title), ["Same as recording", "You cut out", "You in the corner", "You beside it",
                                                       "Mine", "Make your own"], "nothing of the room\u{2019}s to reset")
        XCTAssertEqual(rows[1].heading, "Layout")
        XCTAssertEqual(rows.first { $0.isChosen == true }?.title, "Same as recording")
        XCTAssertTrue(rows.filter { $0.isChosen != nil }.allSatisfy { $0.stays && !($0.tiles ?? []).isEmpty })
        rows.first { $0.title == "You cut out" }?.action()
        XCTAssertEqual(words, ["cutout"])

        // One the app offers no more is listed only where it is the one chosen.
        see.layout = "column"
        rows = RoomBarMenus.peopleSeeChoices(model(see), see, actions)
        var room = model(see)
        room.room.setup = RoomSetup()
        room.room.setup?.ownLayouts = see.own
        XCTAssertEqual(RoomBarMenus.peopleSeeChoices(room, see, actions).suffix(2).map(\.title),
                       ["Edit layout", "Reset layouts"])
        var asked: RoomLayoutEditRequest?
        actions.editLayout = { asked = $0 }
        rows = RoomBarMenus.peopleSeeChoices(model(see), see, actions)
        rows.first { $0.title == "Edit layout" }?.action()
        let request = try XCTUnwrap(asked)
        XCTAssertTrue(request.forPicture && request.isNew, "a ready-made one is edited as a copy")
        XCTAssertEqual(request.heading, "Participants see")
        XCTAssertEqual(request.title(.everyone), "Participants")
        XCTAssertEqual(RoomPictureLayout.roles.last, .everyone, "last: they would see themselves twice")
        XCTAssertFalse(RoomPictureLayout.roles.contains(.chat))

        see.layout = "own:Mine"
        rows = RoomBarMenus.peopleSeeChoices(model(see), see, actions)
        rows.first { $0.title == "Edit layout" }?.action()
        XCTAssertEqual(asked?.layout.id, "Mine")
        XCTAssertEqual(asked?.isNew, false)
    }

    func testTheSmallVideoIsSaidOnlyWhileItIsSo() {
        var see = RoomPeopleSeeShown()
        XCTAssertNil(RoomBarMenus.peopleSeeChoices(model(see), see, RoomActions()).first { $0.unavailable != nil })
        see.blurry = true
        let row = RoomBarMenus.peopleSeeChoices(model(see), see, RoomActions()).first { $0.unavailable != nil }
        XCTAssertEqual("\(row?.title ?? "") \(row?.unavailable ?? "")", "Text may look blurry. Zoom is limiting your video.")
    }

    func testTheWordsForALine() {
        XCTAssertEqual(RoomPictureLayout.line(onePicture: false, layout: "beside", own: []), "Screen and camera")
        XCTAssertEqual(RoomPictureLayout.line(onePicture: true, layout: nil, own: []), "One picture")
        XCTAssertEqual(RoomPictureLayout.line(onePicture: true, layout: "beside", own: []), "One picture, you beside it")
        XCTAssertEqual(RoomPictureLayout.line(onePicture: true, layout: "own:Mine", own: [own("Mine", forPicture: true)]),
                       "One picture, Mine")
        XCTAssertEqual(RoomPictureLayout.line(onePicture: true, layout: "own:gone", own: []), "One picture")
    }

    func testTheAppOffersThreeAndTheCutoutAsksForThePersonAlone() {
        XCTAssertEqual(RoomPictureLayout.Preset.listed(chosen: nil), [.cutout, .corner, .beside])
        XCTAssertEqual(RoomPictureLayout.Preset.listed(chosen: "screenOnly"), [.cutout, .corner, .beside, .screenOnly])
        XCTAssertTrue(RoomPictureLayout.Preset.cutout.layout.cutouts().me)
        for other in RoomPictureLayout.Preset.allCases where other != .cutout { XCTAssertFalse(other.layout.cutouts().me) }
    }

    func testWithTheCameraOffYouAreNotInItAndTheScreenFillsIt() {
        for preset in RoomPictureLayout.Preset.allCases {
            let out = RoomPictureLayout.withoutMe(preset.layout)
            XCTAssertEqual(out.parts.map(\.known), [.screen], preset.rawValue)
            XCTAssertEqual(out.parts[0].rect, UnitRect(x: 0, y: 0, w: 1, h: 1))
        }
        var two = RoomPictureLayout.Preset.beside.layout
        two.parts.append(RoomLayoutPart(role: .second, rect: UnitRect(x: 0, y: 0, w: 0.2, h: 0.2)))
        XCTAssertEqual(RoomPictureLayout.withoutMe(two).parts.map(\.known), [.screen, .second])
    }

    // MARK: What the room keeps

    private func apply(_ changes: [RoomChange], to room: SavedRoom) -> RoomChangeResult {
        RoomChangeRules.apply(changes, to: room, RoomChangeFacts(), confirmed: true)
    }

    func testItStartsAsScreenAndCameraAndIsKept() throws {
        var room = SavedRoom(name: "Hall")
        XCTAssertFalse((room.setup ?? RoomSetup()).onePicture)
        let out = apply([.onePicture(true), .pictureLayout("corner")], to: room)
        XCTAssertEqual(out.refused.count, 0)
        room = out.room
        let back = try JSONDecoder().decode(SavedRoom.self, from: JSONEncoder().encode(room))
        XCTAssertEqual(back.setup?.onePicture, true)
        XCTAssertEqual(back.setup?.pictureLayout, "corner")
        XCTAssertEqual(apply([.pictureLayout("own:none")], to: room).refused.count, 1)
    }

    func testDeletingTheLayoutInUseGoesBackToSameAsRecording() {
        var room = SavedRoom(name: "Hall")
        let layout = own("Mine", forPicture: true)
        room = apply([.saveLayout(layout), .pictureLayout("own:Mine"), .onePicture(true)], to: room).room
        XCTAssertEqual(room.setup?.pictureLayout, "own:Mine")
        XCTAssertEqual(room.setup?.ownLayouts.first?.forPicture, true)
        room = apply([.deleteLayout("Mine")], to: room).room
        XCTAssertNil(room.setup?.pictureLayout)
        XCTAssertEqual(room.setup?.onePicture, true)
    }

    func testAChangeAndItsCardGoBothWays() throws {
        for change in [RoomChange.onePicture(true), .pictureLayout("beside"), .pictureLayout(nil)] {
            XCTAssertEqual(try JSONDecoder().decode(RoomChange.self, from: JSONEncoder().encode(change)), change)
        }
        let there = apply([.onePicture(true), .pictureLayout("column")], to: SavedRoom(name: "Hall")).room
        let card = RoomWebCard.make(there)
        XCTAssertEqual(card.fields["onePicture"], .bool(true))
        XCTAssertEqual(card.fields["pictureLayout"], .string("column"))
        let here = apply(RoomWebCard.changes(name: nil, fields: card.fields, in: SavedRoom(name: "Hall")), to: SavedRoom(name: "Hall")).room
        XCTAssertEqual(here.setup?.onePicture, true)
        XCTAssertEqual(here.setup?.pictureLayout, "column")
        let plain = RoomWebCard.make(SavedRoom(name: "Hall")).fields
        XCTAssertEqual(plain["onePicture"], .bool(false))
        XCTAssertEqual(plain["pictureLayout"], .string("recording"))
    }

    func testDescribeItKnowsIt() {
        for (said, on, layout) in [("share as one picture with me in the corner", true, "corner"),
                                   ("screen and camera", false, nil as String?)] {
            let heard = RoomWordRules.heard(said)
            XCTAssertEqual(heard[.onePicture], on ? "on" : "off", said)
            XCTAssertEqual(heard[.pictureLayout], layout, said)
            let room = SavedRoom(name: "Hall")
            let understood = RoomMeaning.understand(heard, room, RoomChangeFacts())
            XCTAssertTrue(understood.changes.contains(.onePicture(on)), said)
            if let layout { XCTAssertTrue(understood.changes.contains(.pictureLayout(layout)), said) }
        }
    }

    // MARK: Turning while you share

    func testTheOldWayStaysUntilTheNewOneIsUp() {
        var turn = RoomPictureTurn()
        turn.turned(onePicture: true, inCall: true, sharing: true, now: 100)
        XCTAssertNil(turn.lingersUntil)
        XCTAssertTrue(turn.holdsShare(videoStopped: false, videoCarriesPicture: false, now: 100.1))
        XCTAssertFalse(turn.holdsShare(videoStopped: false, videoCarriesPicture: true, now: 100.1), "the picture is out")
        XCTAssertFalse(turn.holdsShare(videoStopped: true, videoCarriesPicture: false, now: 100.1), "no video to wait for")
        XCTAssertFalse(turn.holdsShare(videoStopped: false, videoCarriesPicture: false, now: 102), "never for good")
        turn.turned(onePicture: false, inCall: true, sharing: true, now: 200)
        XCTAssertNil(turn.holdsShareUntil)
        XCTAssertEqual(turn.lingersUntil, 200 + RoomPictureTurn.overlap)
        for (inCall, sharing) in [(false, true), (true, false)] {
            turn.turned(onePicture: true, inCall: inCall, sharing: sharing, now: 1)
            XCTAssertEqual(turn, RoomPictureTurn(), "nothing to keep up")
        }
    }

    /// The engine\u{2019}s own answers, both ways, mid-share: the video carries the picture while the share comes back, the
    /// share\u{2019}s sound has one way at a time, and the camera off or on changes neither.
    func testTheEnginesAnswersMidShare() {
        var s = ShareDeliveryRules.State()
        s.inMeeting = true
        s.sharesNothing = false
        s.soundInMicrophone = true
        XCTAssertTrue(ShareDeliveryRules.startsZoomShare(s))
        XCTAssertEqual(ShareDeliveryRules.meetingVideo(s), .plainCamera)
        s.delivery = .inMyVideo
        for off in [false, true] {
            s.cameraOff = off
            XCTAssertEqual(ShareDeliveryRules.meetingVideo(s), .yourScene, "the screen goes, camera or not")
            XCTAssertFalse(ShareDeliveryRules.startsZoomShare(s))
            XCTAssertEqual(ShareDeliveryRules.soundDestination(s, shareChannelRunning: true), .microphone)
        }
        // Back, the video still holding the picture: a share starts, the picture stays, nothing is given back.
        s.delivery = .asShare
        s.cameraOff = false
        s.showsScene = true
        XCTAssertTrue(ShareDeliveryRules.startsZoomShare(s))
        XCTAssertEqual(ShareDeliveryRules.meetingVideo(s), .yourScene)
        let wanted = ShareDeliveryRules.soundDestination(s, shareChannelRunning: false)
        XCTAssertTrue(ShareDeliveryRules.keepsSoundRoute(s, wanted: wanted, channelIdle: true, microphoneIsOurs: true))
        XCTAssertFalse(ShareDeliveryRules.keepsSoundRoute(s, wanted: wanted, channelIdle: false, microphoneIsOurs: true), "refused")
        XCTAssertEqual(ShareDeliveryRules.soundDestination(s, shareChannelRunning: true), .microphone, "one way only")
        s.sharesNothing = true
        s.showsScene = false
        s.delivery = .inMyVideo
        XCTAssertEqual(ShareDeliveryRules.meetingVideo(s), .plainCamera, "nothing shared: the camera alone")
    }

    // MARK: The end of a room

    /// The engine is not test-compiled: read from its source. The picture stops at the press, before the share.
    func testAClosedRoomsPictureStopsAtThePress() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")
        func source(_ file: String) throws -> String { try String(contentsOf: app.appendingPathComponent(file), encoding: .utf8) }
        let hush = try source("CoordinatorController+RoomLife.swift")
        let picture = try XCTUnwrap(hush.range(of: "hushRoomPicture()"))
        XCTAssertLessThan(picture.lowerBound, try XCTUnwrap(hush.range(of: "stopRoomShare()")).lowerBound)
        let engine = try source("CoordinatorController+RoomPicture.swift")
        XCTAssertTrue(engine.contains("program?.setOnePicture(nil)"))
        XCTAssertTrue(engine.contains("guard RoomsSurface.isOn, roomIsThere,"), "and is not made again while the engine lets go")
    }

    // MARK: The beat

    func testTheEngineIsToldAndTheSmallVideoIsSaidOnce() throws {
        let world = try RoomWorld()
        defer { world.remove() }
        let hall = world.visit.library.rooms[0].id
        XCTAssertTrue(world.visit.open(hall))
        _ = world.visit.start(world.visit.library.room(hall)!)
        world.engine.roomFacts = RoomEngineFacts(isOpen: true, isLive: true, isCall: true, isSettled: true)
        world.beat.run()
        XCTAssertEqual(world.engine.peopleSee, RoomPeopleSee())
        world.visit.library.keep(hall) { $0.onePicture = true; $0.pictureLayout = "beside" }
        world.engine.roomPictureBlurry = true
        world.beat.run()
        XCTAssertEqual(world.engine.peopleSee.onePicture, true)
        XCTAssertEqual(world.engine.peopleSee.layout, "beside")
        XCTAssertEqual(world.visit.state.toast?.text, RoomPictureLayout.blurry)
        world.visit.state.toast = nil
        world.beat.run()
        XCTAssertNil(world.visit.state.toast, "once")
        world.visit.library.keep(hall) { $0.onePicture = false }
        world.beat.run()
        world.visit.library.keep(hall) { $0.onePicture = true }
        world.beat.run()
        XCTAssertEqual(world.visit.state.toast?.text, RoomPictureLayout.blurry, "switched on again")
    }
}

/// The pictures: a magenta laptop screen is what is shared.
final class RoomOnePicturePictureTests: XCTestCase {
    private class Taken: StageFrameSink {
        private let lock = NSLock()
        private var held: CVPixelBuffer?
        private var count = 0, black = 0
        var newest: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return held }
        var frames: Int { lock.lock(); defer { lock.unlock() }; return count }
        var blackFrames: Int { lock.lock(); defer { lock.unlock() }; return black }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
            let empty = RoomOnePicturePictureTests.isBlack(frame)
            lock.lock(); held = frame; count += 1; if empty { black += 1 }; lock.unlock()
        }
    }
    private final class Recorder: Taken, StageOverlayFreeSink {}
    /// What the meeting\u{2019}s program tap and the direct line\u{2019}s sink are.
    private final class People: Taken, StagePictureSink {}

    private static let context = CIContext()
    private static func pixel(_ buffer: CVPixelBuffer?, _ x: CGFloat, _ y: CGFloat) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 4)
        guard let buffer else { return out }
        let image = CIImage(cvPixelBuffer: buffer)
        // `y` from the top, as layouts are.
        context.render(image, toBitmap: &out, rowBytes: 4,
                       bounds: CGRect(x: image.extent.width * x, y: image.extent.height * (1 - y), width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return out
    }
    fileprivate static func isBlack(_ buffer: CVPixelBuffer) -> Bool {
        [0.2, 0.5, 0.8].allSatisfy { x in pixel(buffer, x, 0.5).prefix(3).allSatisfy { $0 < 8 } }
    }
    private func magenta(_ buffer: CVPixelBuffer?, _ x: CGFloat = 0.4, _ y: CGFloat = 0.5) -> Bool {
        let p = Self.pixel(buffer, x, y)
        return p[0] > 200 && p[1] < 60 && p[2] > 200
    }
    private func look(_ buffer: CVPixelBuffer?) -> [UInt8] {
        (0..<16).flatMap { x in (0..<9).flatMap { y in Self.pixel(buffer, (CGFloat(x) + 0.5) / 16, (CGFloat(y) + 0.5) / 9) } }
    }
    private func differ(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).filter { abs(Int($0) - Int($1)) > 12 }.count }

    private func wait(_ seconds: TimeInterval = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }
    private func settle() { RunLoop.current.run(until: Date().addingTimeInterval(1.2)) }

    private func started(camera: Bool) throws -> ProgramCompositor {
        let feed = PresentationFeed.shared
        feed.reset()
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = camera
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(members: [RoomMember(id: 7, name: "Noor", videoOn: false, isMyself: false)]), facts)
        room.showsCameraOff = true
        var configuration = ProgramConfiguration()
        configuration.room = room
        var layout = StageLayoutRules.State()
        layout.screenOn = true
        configuration.shot = Shot(StageLayoutRules.design(layout.layout(cameras: ["room.you"])))
        program.apply(configuration, shotFade: nil)
        program.setRoomView(RoomViewChoice()) { _ in }
        feed.presenterHello()
        feed.offerFrame(CIImage(color: CIColor(red: 1, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080)))
        var share = ShareTarget()
        share.kind = .presentation
        addTeardownBlock {
            program.stop()
            stage.stop()
            PresentationFeed.shared.setCards(StageCards())
            PresentationFeed.shared.reset()
        }
        stage.start(StageConfiguration(layout: StageLayout(showsContent: true, showsCamera: false), share: share))
        return program
    }

    private func separate(_ program: ProgramCompositor) {
        program.setRoomView(RoomViewChoice(mode: .justMe, separate: true)) { _ in }
    }

    /// Off, it is a viewer like any other; "Same as recording" is the recording\u{2019}s own buffer and nothing more is
    /// drawn; a layout of its own is a third picture, and the recording and your view do not move.
    func testWhatPeopleGetEachWay() throws {
        let program = try started(camera: true)
        let recorder = Recorder(), people = People()
        program.addSink(recorder)
        program.addSink(people)
        separate(program)
        // Kept for the report where its folder is there: made-up pictures only.
        let shots = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".context/d29-one-picture")
        func save(_ name: String) {
            guard FileManager.default.fileExists(atPath: shots.path), let frame = people.newest,
                  let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
            try? Self.context.writePNGRepresentation(of: CIImage(cvPixelBuffer: frame),
                                                     to: shots.appendingPathComponent("sent-\(name).png"), format: .RGBA8, colorSpace: space)
        }
        wait { !magenta(recorder.newest) && magenta(people.newest) }
        settle()
        XCTAssertTrue(magenta(people.newest), "off: your view")
        XCTAssertEqual(program.pictureDrawn, 0)

        program.setOnePicture(RoomOnePictureChoice(layout: nil))
        wait { !magenta(people.newest) }
        settle()
        XCTAssertLessThan(differ(look(people.newest), look(recorder.newest)), 8, "the recording\u{2019}s picture")
        XCTAssertEqual(program.pictureDrawn, 0, "nothing more is drawn")

        let recorded = look(recorder.newest)
        program.setOnePicture(RoomOnePictureChoice(layout: RoomPictureLayout.Preset.beside.layout))
        wait { program.pictureDrawn > 5 && magenta(people.newest, 0.3, 0.5) }
        settle()
        XCTAssertTrue(magenta(people.newest, 0.3, 0.5), "the screen on the left")
        XCTAssertFalse(magenta(people.newest, 0.87, 0.5), "you beside it")
        save("beside")
        XCTAssertLessThan(differ(recorded, look(recorder.newest)), 8, "the recording did not move")

        program.setOnePicture(RoomOnePictureChoice(layout: RoomPictureLayout.Preset.screenOnly.layout))
        wait { magenta(people.newest, 0.87, 0.5) }
        XCTAssertTrue(magenta(people.newest, 0.87, 0.5))
        XCTAssertEqual(people.blackFrames, 0, "no empty moment through the changes")

        program.setOnePicture(nil)
        settle()
        let drawn = program.pictureDrawn
        settle()
        XCTAssertEqual(program.pictureDrawn, drawn, "off again: nothing more is made")
    }

    /// The camera off: your screen still goes, without you.
    func testWithTheCameraOffTheScreenGoesAlone() throws {
        let program = try started(camera: false)
        let people = People()
        program.addSink(people)
        program.setOnePicture(RoomOnePictureChoice(layout: RoomPictureLayout.Preset.column.layout))
        wait { magenta(people.newest, 0.85, 0.5) }
        settle()
        XCTAssertTrue(magenta(people.newest, 0.85, 0.5), "where you would be")
        XCTAssertTrue(magenta(people.newest, 0.1, 0.05), "and the whole picture")
    }

    /// The meeting\u{2019}s video switch carries it, and reactions rising over the recording are not in it.
    func testTheCallIsSentItAndReactionsAreNotInIt() throws {
        let program = try started(camera: true)
        let recorder = Recorder(), call = Taken()
        program.addSink(recorder)
        let video = MeetingVideoSwitch(plain: StageTestPattern())
        video.addSink(call)
        var state = ShareDeliveryRules.State()
        state.inMeeting = true
        state.delivery = .inMyVideo
        state.sharesNothing = false
        program.setOnePicture(RoomOnePictureChoice(layout: RoomPictureLayout.Preset.corner.layout))
        video.configure(state: state, program: program)
        addTeardownBlock { video.stop() }
        wait { video.carriesProgram && magenta(call.newest, 0.3, 0.5) }
        settle()
        XCTAssertTrue(magenta(call.newest, 0.3, 0.5))
        let before = look(call.newest)
        var floats = RoomFloats()
        for i in 0..<12 { floats.add(id: "r\(i)", emoji: "\u{1F44D}", at: ProcessInfo.processInfo.systemUptime - Double(i) * 0.05) }
        program.setRoomFloats(floats, recording: true)
        settle()
        XCTAssertLessThan(differ(before, look(call.newest)), 8)
    }
}
