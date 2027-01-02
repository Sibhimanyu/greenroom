import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Your own recording layouts (plans/rooms/briefs/day-26-own-layouts.md, step C): the kept parts, who is in them, how
/// they are drawn and recorded, the web\u{2019}s list and the presses. With `ROOM_OWN_OUT` set to a folder,
/// `testPictures` writes drawn stand-ins there.
final class RoomOwnLayoutTests: XCTestCase {
    private let me = SpeakerDwell.owner

    private func layout(_ parts: [RoomLayoutPart], _ name: String = "Demo", id: String = "one") -> RoomOwnLayout {
        RoomOwnLayout(id: id, name: name, parts: parts)
    }

    private func part(_ role: RoomLayoutRole, _ shape: LayerShape = .rounded, id: String? = nil,
                      rect: UnitRect = UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.3)) -> RoomLayoutPart {
        RoomLayoutPart(id: id ?? role.rawValue, role: role, rect: rect, shape: shape)
    }

    private func sources(guests: Int, screen: Bool, cameraOff: Bool = false, second: Bool = false) -> DirectorSources {
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = !cameraOff
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        facts.directGuests = (0..<guests).map {
            RoomMember(id: UInt32($0 + 1), name: "Guest \($0 + 1)", videoOn: true, isMyself: false)
        }
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        var seats = EveryoneSeats()
        var made = ProgramFreshnessRules.sources(room: room, live: .init(ownerScreenOn: screen), seats: &seats)
        if !cameraOff { made.faces[me] = nil }
        if second { made.people.append(RoomSecondTile.id) }
        return made
    }

    private func inputs(_ made: RoomOwnLayout?, others: [UInt32] = [1, 2], screen: Bool = false,
                        sounding: Set<UInt32> = []) -> RoomAuto.Inputs {
        var i = RoomAuto.Inputs()
        i.others = others
        i.screen = screen
        i.sharer = screen ? me : nil
        i.sounding = sounding
        i.mode = .own(made?.id ?? "one")
        i.own = made
        i.alwaysIncludeMe = true
        return i
    }

    private func place(_ picture: RoomShowing, _ sources: DirectorSources) -> ResolvedShot {
        RoomStageLook.place(picture, sources, over: ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false))
    }

    // MARK: Kept

    func testKeptWithTheRoomAndWhatANewerBuildWroteIsKept() throws {
        var setup = RoomSetup()
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(setup), as: UTF8.self).contains("ownLayouts"))
        let json = #"{"ownLayouts":[{"id":"a","name":"Mine","parts":[{"id":"1","role":"hologram","shape":"star","rect":{"x":0,"y":0,"w":1,"h":1}},{"id":"2","role":"me","shape":"star","rect":{"x":0,"y":0,"w":0.5,"h":0.5}},{"bad":true}]},{"name":"no id"}],"recordingLayout":"own:a"}"#
        setup = try JSONDecoder().decode(RoomSetup.self, from: Data(json.utf8))
        XCTAssertEqual(setup.ownLayouts.map(\.id), ["a"])
        XCTAssertEqual(setup.ownLayouts[0].parts.map(\.role), ["hologram", "me"])
        XCTAssertEqual(setup.ownLayouts[0].parts[1].drawnShape, .rounded)
        XCTAssertEqual(setup.recordingLayout, .own("a"))
        let again = try JSONDecoder().decode(RoomSetup.self, from: JSONEncoder().encode(setup))
        XCTAssertEqual(again.ownLayouts, setup.ownLayouts)
        XCTAssertEqual(again.ownLayouts[0].parts[0].shape, "star")
        XCTAssertEqual(again.recordingLayout.kept, "own:a")
    }

    // MARK: The editor's and the list's changes

    func testPartsAreAddedOnceAndReordered() {
        var made = layout([])
        XCTAssertFalse(made.canSave)
        XCTAssertFalse(made.addable(secondCamera: false).contains(.second))
        let screen = made.add(.screen)!
        let mine = made.add(.me)!
        XCTAssertNil(made.add(.me))
        XCTAssertFalse(made.addable(secondCamera: true).contains(.me))
        XCTAssertTrue(made.canSave)
        made.move(mine, by: -1)
        XCTAssertEqual(made.parts.map(\.id), [mine, screen])
        made.move(mine, by: -1)
        XCTAssertEqual(made.remove(screen), mine)
        XCTAssertEqual(RoomLayoutRole.me.shapes.last, .cutout)
        XCTAssertFalse(RoomLayoutRole.talking.shapes.contains(.cutout))
        XCTAssertEqual(part(.talking, .cutout).drawnShape, .rounded)
    }

    func testSaveRenameDuplicateAndDelete() {
        var setup = RoomSetup()
        XCTAssertFalse(RoomOwnRules.save(layout([]), in: &setup.ownLayouts))
        RoomOwnRules.save(layout([part(.me)]), in: &setup.ownLayouts)
        RoomOwnRules.save(layout([part(.me)], id: "two"), in: &setup.ownLayouts)
        XCTAssertEqual(setup.ownLayouts.map(\.name), ["Demo", "Demo 2"])
        RoomOwnRules.rename("two", to: "  Talk ", in: &setup.ownLayouts)
        RoomOwnRules.duplicate("two", in: &setup.ownLayouts)
        XCTAssertEqual(setup.ownLayouts.map(\.name), ["Demo", "Talk", "Talk copy"])
        setup.recordingLayout = .own("two")
        RoomSetupRules.delete(layout: "one", &setup)
        XCTAssertEqual(setup.recordingLayout, .own("two"))
        RoomSetupRules.delete(layout: "two", &setup)
        XCTAssertEqual(setup.recordingLayout, .auto)
        XCTAssertEqual(setup.ownLayouts.map(\.name), ["Talk copy"])
        var picture = part(.picture)
        picture.picture = RoomPictureRules.key("abc")
        setup.ownLayouts[0].parts.append(picture)
        RoomPictureRules.drop("abc", from: &setup, [])
        XCTAssertEqual(setup.ownLayouts[0].parts.map(\.role), ["me"])
        XCTAssertEqual(RoomRecordingViewRules.title(.own(setup.ownLayouts[0].id), people: [], own: setup.ownLayouts), "Talk copy")
    }

    func testAReadyMadeLayoutGivesItsParts() {
        func roles(_ mode: RoomRecordingMode, screen: Bool, others: Int) -> [String] {
            RoomStageLook.startingParts(of: mode, screen: screen, others: others).map(\.role)
        }
        XCTAssertEqual(roles(.auto, screen: true, others: 2), ["screen", "talking", "me"])
        XCTAssertEqual(roles(.auto, screen: false, others: 0), ["me"])
        XCTAssertEqual(roles(.sideBySide, screen: false, others: 2), ["talking", "next", "everyone"])
        XCTAssertEqual(roles(.activeSpeaker, screen: false, others: 2), ["talking", "everyone"])
        XCTAssertEqual(roles(.screenOnly, screen: false, others: 2), ["screen"])
        for mode: RoomRecordingMode in [.auto, .activeSpeaker, .screenAndSpeaker, .sideBySide, .everyone, .screenOnly, .justMe, .person(1)] {
            for screen in [false, true] {
                let parts = RoomStageLook.startingParts(of: mode, screen: screen, others: 3)
                XCTAssertFalse(parts.isEmpty)
                for p in parts {
                    XCTAssertTrue(p.rect.x >= 0 && p.rect.y >= 0 && p.rect.maxX <= 1.0001 && p.rect.maxY <= 1.0001, "\(mode) \(p.rect)")
                }
            }
        }
        let kept = layout([part(.everyone)])
        XCTAssertEqual(RoomStageLook.startingParts(of: kept.mode, screen: false, others: 1, own: [kept]), kept.parts)
    }

    // MARK: Who is in it

    func testNobodyIsInTwoPartsAndWhatIsNotHereIsNotThere() {
        var auto = RoomAuto()
        let made = layout([part(.me), part(.talking), part(.next), part(.everyone), part(.second)])
        let got = auto.step(inputs(made, others: [1, 2, 3, 4]), now: 0).picture
        XCTAssertEqual(got.kind, .own)
        XCTAssertNil(got.placed["second"])
        XCTAssertEqual(got.placed["me"], [me])
        XCTAssertEqual(got.placed["talking"], [1])
        XCTAssertEqual(got.placed["next"], [2])
        XCTAssertEqual(got.placed["everyone"], [3, 4])
        XCTAssertEqual(got.main.count, Set(got.main).count)
        let alone = auto.step(inputs(layout([part(.me), part(.talking)]), others: []), now: 10).picture
        XCTAssertNil(alone.placed["talking"])
    }

    func testTalkingFollowsTheVoice() {
        var auto = RoomAuto()
        let made = layout([part(.talking), part(.next)])
        var result = auto.step(inputs(made), now: 0)
        for tick in 1...60 { result = auto.step(inputs(made, sounding: [2]), now: Double(tick) / 10) }
        XCTAssertEqual(result.picture.placed["talking"], [2])
        XCTAssertNotEqual(result.picture.placed["next"], [2])
        XCTAssertEqual(result.sentence, "Your layout \u{201C}Demo\u{201D}")
    }

    func testAScreenLayoutWaitsAndADeletedOneGoesBackToAuto() {
        var auto = RoomAuto()
        let made = layout([part(.screen), part(.me, .cutout)])
        let waiting = auto.step(inputs(made), now: 0)
        XCTAssertNotEqual(waiting.picture.kind, .own)
        XCTAssertEqual(waiting.sentence, RoomAuto.waitsForScreen)
        XCTAssertFalse(waiting.backToAuto)
        let drawn = auto.step(inputs(made, screen: true), now: 1)
        XCTAssertEqual(drawn.picture.kind, .own)
        XCTAssertEqual(made.cutouts(placed: drawn.picture.placed), RoomCutouts(me: true, second: false))
        var gone = inputs(nil)
        gone.mode = .own("one")
        XCTAssertTrue(auto.step(gone, now: 2).backToAuto)
        let nothing = auto.step(inputs(layout([part(.second)])), now: 3)
        XCTAssertNotEqual(nothing.picture.kind, .own)
        XCTAssertFalse(nothing.backToAuto)
    }

    func testTheRecordingAloneHasItAndTheViewStaysAuto() {
        var views = RoomViews()
        let made = layout([part(.me)])
        let room = sources(guests: 2, screen: false)
        let both = views.step(inputs(made), separate: true, now: 0) { self.place($0, room) }
        XCTAssertEqual(both.recording.result.picture.kind, .own)
        XCTAssertNotEqual(both.mine.result.picture.kind, .own)
    }

    // MARK: Drawn and recorded

    func testBoxesStayWhereTheyWerePutAndTheTakeKeepsThem() throws {
        let rect = UnitRect(x: 0.7, y: 0.6, w: 0.25, h: 0.35)
        var picture = part(.picture, id: "p")
        picture.picture = "roompic-abc"
        let made = layout([part(.screen, .rectangle, rect: .full), part(.me, .cutout, rect: rect), part(.second, .circle),
                           part(.talking), picture])
        let room = sources(guests: 2, screen: true, second: true)
        var auto = RoomAuto()
        let shown = auto.step(inputs(made, others: [1, 2, RoomSecondTile.id], screen: true), now: 0).picture
        let shot = place(shown, room)
        XCTAssertEqual(shot.boxes.map(\.sources), [[.ownerScreen], [.camera1], [.camera2], [.person(1)], []])
        XCTAssertEqual(shot.boxes[1].rect, RoomStageLook.pixels(rect))
        XCTAssertEqual(shot.boxes[1].layerShape, .cutout)
        XCTAssertEqual(RoomStageLook.rightInset(shot), 0)
        let recorded = ShotBoxRules.result(shot: .myStage, sources: room, drawn: shot).boxes
        XCTAssertEqual(recorded.map(\.shape), [nil, "cutout", "circle", nil, nil])
        XCTAssertEqual(recorded[4].picture, "roompic-abc")
        let snapshot = ProgramLayoutSnapshot.make(shot: .myStage, sources: room, settings: OverlaySettings(),
                                                  cameraShape: .rounded, drawn: shot)
        let back = try JSONDecoder().decode(ProgramLayoutSnapshot.self, from: JSONEncoder().encode(snapshot))
        let composed = TakeComposer.boxes(from: back, camera: true, screen: true).boxes
        XCTAssertEqual(composed.map(\.layerShape), [nil, .cutout, .circle, nil, nil])
        XCTAssertEqual(composed[4].picture, "roompic-abc")
        XCTAssertEqual(composed[1].rect.minX, shot.boxes[1].rect.minX, accuracy: 0.01)
    }

    func testTheEditorShowsWhatIsNotHereByName() {
        var auto = RoomAuto()
        var i = inputs(layout([part(.screen), part(.second), part(.me)]))
        i.editing = true
        let shot = place(auto.step(i, now: 0).picture, sources(guests: 2, screen: false))
        XCTAssertEqual(shot.boxes.map(\.label), ["Example screen", "Second camera", nil])
    }

    /// Alone in the room, "Active speaker" used to be drawn as you, with your name: it read as "Me".
    func testInTheEditorAPartThatFollowsTheTalkIsNeverAPerson() {
        var auto = RoomAuto()
        var i = inputs(layout([part(.talking), part(.next), part(.me)]))
        i.editing = true
        let shot = place(auto.step(i, now: 0).picture, sources(guests: 2, screen: false))
        XCTAssertEqual(shot.boxes.map(\.label), ["Active speaker", "Second speaker", nil])
        XCTAssertEqual(shot.boxes.map(\.sources.isEmpty), [true, true, false], "only Me is somebody")
    }

    func testTheWebNamesThem() {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.phase = .live
        m.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true),
                    RoomPerson(id: "zoom:1", name: "Maya", tint: .oat, place: "Participant", isRemote: true)]
        var setup = RoomSetup()
        setup.ownLayouts = [layout([part(.me)], id: UUID().uuidString)]
        m.room.setup = setup
        let made = RoomWebControls.make(m, hostName: "Asha", share: nil)
        let id = setup.ownLayouts[0].mode.kept
        XCTAssertEqual(made.layouts?.first { $0.id == id }?.title, "Demo")
        XCTAssertEqual(RoomWebControls.wire(id), id)
    }

    // MARK: Through the real program

    private class Catch: StageFrameSink {
        private let lock = NSLock()
        private var count = 0
        var frames: Int { lock.lock(); defer { lock.unlock() }; return count }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.lock(); count += 1; lock.unlock() }
    }

    private final class Recording: Catch, StageOverlayFreeSink {}

    private final class Said {
        private let lock = NSLock()
        private var last = RoomViewReport()
        var report: RoomViewReport {
            get { lock.lock(); defer { lock.unlock() }; return last }
            set { lock.lock(); last = newValue; lock.unlock() }
        }
    }

    /// No camera is opened and no screen is captured: a plain Stage with nothing in it.
    func testTheProgramRecordsItDrawsTheDraftAndSaysWhatToCutOut() throws {
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var facts = RoomFacts()
        facts.mode = .stage
        facts.ownerCameraOn = true
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        var configuration = ProgramConfiguration()
        configuration.room = room
        let off = StageLayout(showsContent: false, showsCamera: false)
        var state = StageLayoutRules.State()
        state.screenOn = false
        configuration.shot = Shot(StageLayoutRules.design(state.layout(cameras: ["room.you"])))
        program.apply(configuration, shotFade: nil)

        var view = RoomViewChoice()
        view.separate = true
        view.layouts = [layout([part(.me, .cutout)])]
        view.mode = view.layouts[0].mode
        let said = Said()
        program.setRoomView(view) { said.report = $0 }
        let recording = Recording(), editor = Catch()
        program.addSink(recording)
        addTeardownBlock {
            program.stop()
            stage.stop()
        }
        stage.start(StageConfiguration(layout: off, share: ShareTarget()))
        func wait(until done: () -> Bool) {
            let end = Date().addingTimeInterval(10)
            while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        wait { said.report.cutouts.me }
        XCTAssertEqual(said.report.cutouts, RoomCutouts(me: true, second: false))
        XCTAssertEqual(said.report.sentence, "Your layout \u{201C}Demo\u{201D}")
        XCTAssertEqual(editor.frames, 0)

        // The layout goes from the list: Auto again, and nothing to cut out.
        view.layouts = []
        program.setRoomView(view) { said.report = $0 }
        wait { !said.report.cutouts.me }
        XCTAssertEqual(said.report.cutouts, RoomCutouts())

        view.mode = .auto
        view.draft = layout([part(.me, .cutout), part(.screen)], id: "draft")
        program.setRoomView(view) { said.report = $0 }
        program.addRoomDraftSink(editor)
        wait { editor.frames > 2 && said.report.cutouts.me }
        XCTAssertGreaterThan(editor.frames, 2)
        XCTAssertTrue(said.report.cutouts.me, "the editor\u{2019}s canvas shows the cutout")

        program.removeRoomDraftSink(editor)
        wait { !said.report.cutouts.me }
        XCTAssertFalse(said.report.cutouts.me)
    }

    // MARK: Pictures

    /// Drawn stand-ins: a slide, a head and shoulders on a wall, and the head and shoulders as its person mask.
    private let size = CGRect(x: 0, y: 0, width: 1280, height: 720)

    private func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ rect: CGRect) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!).cropped(to: rect)
    }

    private func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ fill: CIColor) -> CIImage {
        CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: x, y: y), "inputRadius0": radius - 2, "inputRadius1": radius + 2,
            "inputColor0": fill, "inputColor1": CIColor.clear])!.outputImage!
    }

    private func camera(_ wall: (CGFloat, CGFloat, CGFloat)) -> CIImage {
        disc(640, 430, 130, CIColor(red: 0.86, green: 0.68, blue: 0.54))
            .composited(over: disc(640, -40, 320, CIColor(red: 0.16, green: 0.22, blue: 0.2)))
            .composited(over: colour(wall.0, wall.1, wall.2, size)).cropped(to: size)
    }

    private func mask() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_OneComponent8,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]] as CFDictionary, &buffer)
        let made = try XCTUnwrap(buffer)
        let white = CIColor(red: 1, green: 1, blue: 1)
        let person = disc(640, 430, 130, white).composited(over: disc(640, -40, 320, white))
            .composited(over: colour(0, 0, 0, size)).cropped(to: size)
        CIContext().render(person, to: made)
        return made
    }

    func testPictures() throws {
        guard let out = ProcessInfo.processInfo.environment["ROOM_OWN_OUT"] else { return }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CIContext(options: [.workingColorSpace: srgb, .cacheIntermediates: false])
        var slide = colour(0.98, 0.98, 0.96, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        for (row, width) in [900.0, 1300, 1100, 1250].enumerated() {
            slide = colour(0.2, 0.25, 0.3, CGRect(x: 140, y: 820 - CGFloat(row) * 150, width: width, height: row == 0 ? 90 : 46))
                .composited(over: slide)
        }
        ShotDrawing.roomPicture = { _ in
            self.disc(200, 200, 150, CIColor(red: 0.3, green: 0.55, blue: 0.2))
                .composited(over: self.colour(0.93, 0.88, 0.7, CGRect(x: 0, y: 0, width: 400, height: 400)))
                .cropped(to: CGRect(x: 0, y: 0, width: 400, height: 400))
        }
        defer { ShotDrawing.roomPicture = nil }
        let scene = LayerScene(shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0,
                               bottomInset: 0, cutoutHeightFraction: 0, cutoutRightInset: 0), showsContent: true,
                               showsCamera: true, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                               background: "Normal", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil,
                               cameraRect: nil, plateRect: nil, screenSourceSize: nil, cameraSourceSize: nil,
                               cameraSourceRect: nil, whiteboardMode: false, marksPresent: false, alpha: "none")
        let mine = camera((0.55, 0.42, 0.30))
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]] as CFDictionary, &buffer)
        context.render(mine, to: try XCTUnwrap(buffer), bounds: size, colorSpace: srgb)
        var second: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]] as CFDictionary, &second)
        context.render(camera((0.30, 0.42, 0.46)), to: try XCTUnwrap(second), bounds: size, colorSpace: srgb)
        let layers = StageLayerFrame(time: .zero, screen: slide, screenSeq: 0, marks: nil, camera: buffer.map(CameraRaw.init), cameraPTS: nil,
                                     mask: nil, scene: scene, picture: .plain(mine), personMask: try mask())
        func drawn(_ made: RoomOwnLayout, screen: Bool, second two: Bool, cameraOff: Bool = false, editing: Bool = false) -> CIImage {
            let room = sources(guests: 2, screen: screen, cameraOff: cameraOff, second: two)
            var auto = RoomAuto()
            var i = inputs(made, others: two ? [1, 2, RoomSecondTile.id] : [1, 2], screen: screen)
            i.editing = editing
            var inputs = ShotDrawing.Inputs(sources: room, camera2: two ? second : nil, layers: layers)
            inputs.camera2Mask = try? mask()
            inputs.names = [1: "Noor", 2: "Ravi", RoomSecondTile.id: "Desk camera"]
            for id in [UInt32(1), 2] { inputs.pictures[.person(id)] = camera(id == 1 ? (0.42, 0.36, 0.48) : (0.25, 0.4, 0.3)) }
            return ShotDrawing().picture(of: place(auto.step(i, now: 0).picture, room), inputs)
        }
        var picture = part(.picture, .rounded, rect: UnitRect(x: 0.03, y: 0.04, w: 0.14, h: 0.25))
        picture.picture = "roompic-abc"
        let cutout = layout([part(.screen, .rectangle, rect: .full), picture,
                             part(.me, .cutout, rect: UnitRect(x: 0.62, y: 0.45, w: 0.36, h: 0.55))])
        let mixed = layout([part(.screen, .rounded, rect: UnitRect(x: 0.02, y: 0.04, w: 0.68, h: 0.68)),
                            part(.talking, .rounded, rect: UnitRect(x: 0.72, y: 0.04, w: 0.26, h: 0.26)),
                            part(.next, .circle, rect: UnitRect(x: 0.72, y: 0.34, w: 0.26, h: 0.3)),
                            part(.second, .rounded, rect: UnitRect(x: 0.72, y: 0.68, w: 0.26, h: 0.28)),
                            part(.me, .cutout, rect: UnitRect(x: 0.02, y: 0.55, w: 0.3, h: 0.45))])
        let many = layout([part(.me, .circle, rect: UnitRect(x: 0.02, y: 0.1, w: 0.3, h: 0.8)),
                           part(.everyone, .rounded, rect: UnitRect(x: 0.35, y: 0.1, w: 0.63, h: 0.8))])
        let sheets: [(String, CIImage)] = [
            ("cutout-over-screen", drawn(cutout, screen: true, second: false)),
            ("five-parts", drawn(mixed, screen: true, second: true)),
            ("circle-and-everyone", drawn(many, screen: false, second: false)),
            ("camera-off", drawn(many, screen: false, second: false, cameraOff: true)),
            ("editor-nothing-shared", drawn(mixed, screen: false, second: false, editing: true)),
        ]
        for (name, image) in sheets {
            try context.writePNGRepresentation(of: image.transformed(by: .init(scaleX: 0.5, y: 0.5)),
                                               to: URL(fileURLWithPath: out).appendingPathComponent("own-\(name).png"),
                                               format: .RGBA8, colorSpace: srgb)
        }
    }
}

/// The presses, against a stand-in engine.
@MainActor final class RoomOwnLayoutPressTests: XCTestCase {
    private var folder: URL!
    private var mac: OwnMac!
    private var visit: RoomVisit!
    private var list: RoomListPresses!
    private var setup: RoomSetupPresses!
    private var actions = RoomActions()
    private var page = RoomsPage.rooms
    private var questions: [(RoomDeleteQuestion, () -> Void)] = []
    private var room: UUID { visit.library.rooms[0].id }
    private var kept: RoomSetup { visit.library.room(room)?.setup ?? RoomSetup() }

    override func setUp() async throws {
        folder = try DrawnPictures.folder()
        mac = OwnMac()
        visit = RoomVisit(engine: mac, library: RoomLibrary(folder: folder, firstName: "Room"))
        list = RoomListPresses(engine: mac, visit: visit)
        setup = RoomSetupPresses(engine: mac, visit: visit, list: list)
        setup.page = { [unowned self] in page }
        setup.ask = { [unowned self] in questions.append(($0, $1)) }
        setup.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testSaveDuplicateAndDeleteAsksFirst() {
        XCTAssertTrue(visit.open(room))
        XCTAssertTrue(visit.start(visit.library.room(room)!))
        page = .room
        let made = RoomOwnLayout(id: "one", name: "Demo", parts: [RoomLayoutPart(role: .me, rect: .full)])
        actions.own.save(made)
        XCTAssertEqual(kept.ownLayouts, [made])
        XCTAssertEqual(mac.layouts, [made], "the open room has it at once")
        actions.own.duplicate("one")
        actions.own.rename("one", "Talk")
        XCTAssertEqual(kept.ownLayouts.map(\.name), ["Talk", "Demo copy"])
        actions.own.delete("one")
        XCTAssertEqual(kept.ownLayouts.count, 2, "asked first")
        XCTAssertEqual(questions.first?.0.button, "Delete")
        questions.first?.1()
        XCTAssertEqual(kept.ownLayouts.map(\.name), ["Demo copy"])
        XCTAssertEqual(mac.layouts.map(\.name), ["Demo copy"])
        actions.own.draft(made)
        XCTAssertEqual(mac.draft, made)

        page = .rooms
        setup.listSettingsID = room
        actions.setup.own.save(made)
        XCTAssertEqual(kept.ownLayouts.map(\.name), ["Demo copy", "Demo"])
    }
}

@MainActor private final class OwnMac: FakeRoom, RoomSetupEngine, RoomListEngine {
    func chooseRoomSpeaker(_ uid: String) {}
    func useSettingsSpeaker() {}
    var layouts: [RoomOwnLayout] = []
    var draft: RoomOwnLayout?
    var extraMicUIDs: [String] = []
    var ownBackgroundPicture: String? { nil }
    func takeRoomLayouts(_ layouts: [RoomOwnLayout]) { self.layouts = layouts }
    func setRoomLayoutDraft(_ draft: RoomOwnLayout?) { self.draft = draft }
    func chooseRoomBackground(_ background: RoomBackground) {}
    func chooseRoomCamera(_ uid: String) {}
    func useSettingsCamera() {}
    func chooseRoomMic(_ uid: String) {}
    func useSettingsMic() {}
    func chooseRoomExtraMics(_ uids: [String]) {}
    func nameRoomSession(_ name: String) {}
    func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool { false }
}
