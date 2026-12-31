import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// The room owner\u{2019}s second camera: its own tile in the room, one picture on a call.
@MainActor final class RoomSecondCameraTests: XCTestCase {

    private let cameras = [RoomDeviceChoice(id: "mac", name: "MacBook"), RoomDeviceChoice(id: "desk", name: "Desk camera")]

    private func room(_ second: String?, call: String? = nil) -> SavedRoom {
        var room = SavedRoom(name: "Hall")
        var setup = RoomSetup()
        setup.secondCamera = second
        setup.callCameras = call
        room.setup = setup
        return room
    }

    private func facts(_ edit: (inout RoomScreenFacts) -> Void = { _ in }) -> RoomScreenFacts {
        var f = RoomScreenFacts()
        f.cameras = cameras
        f.mainCameraID = "mac"
        edit(&f)
        return f
    }

    private func model(_ room: SavedRoom, _ facts: RoomScreenFacts) -> RoomModel {
        var colours = RoomPersonColours()
        var m = RoomModel(room: room)
        m.people = RoomModel.people(facts, shownHold: RoomShownHold(), colours: &colours)
        m.writeBar(facts, visit: RoomVisitState())
        m.addSecondCamera(facts)
        return m
    }

    // MARK: The picture

    /// What the engine draws: two tiles of yours, each with its own camera. With `TEST_RUNNER_ROOM_STAGE_OUT` set, the
    /// picture is written there.
    func testBothCamerasAreDrawnInTheirOwnTiles() throws {
        var facts = RoomFacts()
        facts.mode = .stage
        facts.ownerCameraOn = true
        let colour = FaceTile.Colour(red: 0.8, green: 0.7, blue: 0.5)
        facts.faces = RoomFaces(ownerName: "Asha", you: colour, guest: colour,
                                ink: .init(red: 0.05, green: 0.14, blue: 0.09), named: [:])
        let room = RoomRules.make(RoomReading(), facts)
        var seats = EveryoneSeats()
        var sources = ProgramFreshnessRules.sources(room: room, live: .init(ownerScreenOn: false, speaker: nil), seats: &seats)
        sources.people.append(RoomSecondTile.id)
        sources.everyone?.append(RoomSecondTile.id)
        let design = try XCTUnwrap(RoomPeopleRules.directScene(guests: 1, screen: false))
        let boxes = ShotDesignRules.resolve(Shot(design), sources).boxes
        XCTAssertEqual(boxes.count, 2)

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CIContext(options: [.workingColorSpace: space])
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        let second = try XCTUnwrap(buffer)
        context.render(CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)),
                       to: second)
        var inputs = ShotDrawing.Inputs(sources: sources)
        inputs.ownerName = "You"
        inputs.names = [RoomSecondTile.id: "Desk camera"]
        var layers = StageLayerFrame.plain
        layers.picture = .plain(CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)))
        inputs.layers = layers
        inputs.camera2 = second
        let program = CGRect(origin: .zero, size: DirectorRules.programSize)
        let picture = ShotDrawing().picture(for: Shot(design), inputs)
        let drawn = try XCTUnwrap(context.createCGImage(picture, from: program, format: .RGBA8, colorSpace: space))
        if let out = ProcessInfo.processInfo.environment["ROOM_STAGE_OUT"] {
            let url = URL(fileURLWithPath: out).appendingPathComponent("second-camera-two-tiles.png")
            try context.pngRepresentation(of: CIImage(cgImage: drawn), format: .RGBA8, colorSpace: space)?.write(to: url)
        }
        func pixel(_ point: CGPoint) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: 4)
            let one = CGContext(data: &out, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            one.draw(drawn, in: CGRect(x: -Int(point.x), y: Int(point.y) - drawn.height + 1, width: drawn.width, height: drawn.height))
            return Array(out.prefix(3))
        }
        let seen = boxes.map { pixel(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
        XCTAssertTrue(seen[0][0] > 200 && seen[0][2] < 60, "yours is the red camera: \(seen)")
        XCTAssertTrue(seen[1][2] > 200 && seen[1][0] < 60, "the second is the blue one: \(seen)")
    }

    // MARK: The rules

    func testTheFirstCameraIsNeverOfferedAndAnAwayOneIsWaitedFor() {
        let here = RoomSecondCameraRules.state(kept: "desk", keptName: nil, callKept: nil, cameras: cameras, away: [], first: "mac")
        XCTAssertEqual(here.choices.map(\.id), ["desk"])
        XCTAssertTrue(here.isThere)
        XCTAssertNil(here.waiting)
        XCTAssertEqual(here.call, .sideBySide)
        let gone = RoomSecondCameraRules.state(kept: "hall", keptName: "Hall camera", callKept: "firstOnly",
                                               cameras: cameras, away: [], first: "mac")
        XCTAssertFalse(gone.isThere)
        XCTAssertEqual(gone.waiting, "Waiting for Hall camera")
        XCTAssertEqual(gone.call, .firstOnly)
        var setup: RoomSetup? = room("desk").setup
        RoomSecondCameraRules.chooseFirst("desk", &setup)
        XCTAssertNil(setup?.secondCamera, "one camera cannot be both")
    }

    func testTheRoomKeepsTheChoice() throws {
        var kept = room("desk", call: "corner")
        kept.setup?.secondCameraName = "Desk camera"
        let read = try JSONDecoder().decode(SavedRoom.self, from: JSONEncoder().encode(kept))
        XCTAssertEqual(read.setup?.secondCamera, "desk")
        XCTAssertEqual(read.setup?.secondCameraName, "Desk camera")
        XCTAssertEqual(read.setup?.callCameras, "corner")
    }

    // MARK: The screens

    func testItIsOneMorePersonAfterYouAndGoneWithoutItsPicture() {
        let list = model(room("desk"), facts()).people
        XCTAssertEqual(list.map(\.id), ["you", RoomSecondCameraRules.person])
        XCTAssertEqual(list[1].name, "Desk camera")
        XCTAssertEqual(list[1].menu, [.stopCamera])
        XCTAssertTrue(list[1].isSecondCamera)
        XCTAssertEqual(model(room("desk"), facts { $0.cameraIsOff = true }).people.map(\.id), ["you"], "off means both")
        XCTAssertEqual(model(room("desk"), facts { $0.cameras = [self.cameras[0]] }).people.map(\.id), ["you"], "unplugged")
        XCTAssertEqual(model(room(nil), facts()).people.map(\.id), ["you"])
    }

    func testAPhoneIsNeverListedTwice() {
        let f = facts {
            $0.cameras.append(RoomDeviceChoice(id: Camera2Rules.wifiDeviceUID("p"), name: "Phone"))
            $0.devicesAsked = true
            $0.phones = [.init(uid: Camera2Rules.wifiDeviceUID("p"), name: "Phone")]
        }
        let list = model(room(Camera2Rules.wifiDeviceUID("p")), f).people
        XCTAssertEqual(list.map(\.id), ["you", Camera2Rules.wifiDeviceUID("p")])
        XCTAssertTrue(list[1].isSecondCamera)
        XCTAssertTrue(list[1].cameraOn)
        XCTAssertEqual(list[1].menu?.first, .stopCamera)
    }

    func testNeitherTheGalleryNorTheGuestScreensHaveIt() {
        let m = model(room("desk"), facts())
        XCTAssertEqual(RoomPeopleWindowRules.people(m, talking: []).map(\.id), ["you"], "a camera, not a participant")
        XCTAssertEqual(m.team.map(\.id), [RoomSecondCameraRules.person])
        XCTAssertTrue(RoomPeopleScreenContent.from(m, talking: []).people.isEmpty, "guests only")
    }

    // MARK: Who is shown

    func testItNeverTakesTheSpeakersPlace() {
        var sources = DirectorSources(people: [RoomSecondTile.id])
        sources.ownerCameraOn = true
        XCTAssertEqual(ShotDesignRules.activeSource(sources), .ownerCamera)
        XCTAssertFalse(GuestLinkRules.isDirect(RoomSecondTile.id))

        var auto = RoomAuto()
        var inputs = RoomAuto.Inputs()
        inputs.others = [RoomSecondTile.id]
        inputs.mode = .activeSpeaker
        let result = auto.step(inputs, now: 0)
        XCTAssertEqual(result.picture.main, [SpeakerDwell.owner])
        XCTAssertEqual(result.picture.side, [])
        XCTAssertTrue(result.talking.isEmpty)
    }

    func testEveryoneAndOnlyThemHaveIt() {
        var auto = RoomAuto()
        var inputs = RoomAuto.Inputs()
        inputs.others = [RoomSecondTile.id]
        XCTAssertEqual(auto.step(inputs, now: 0).picture.shown, [SpeakerDwell.owner, RoomSecondTile.id])
        inputs.mode = .justMe
        XCTAssertEqual(auto.step(inputs, now: 1).picture.shown, [SpeakerDwell.owner])
        inputs.mode = .person(RoomSecondTile.id)
        XCTAssertEqual(auto.step(inputs, now: 2).picture.shown, [RoomSecondTile.id])
        inputs.others = []
        XCTAssertTrue(auto.step(inputs, now: 3).backToAuto, "unplugged")
    }

    // MARK: The take

    func testATakeWithItsTileIsStillEditedFromLayers() {
        let box = ProgramLayoutSnapshot.Box(role: "everyoneGrid", sources: ["\(ProgramSource.person(RoomSecondTile.id))"],
                                            rect: LayerRect(CGRect(x: 0, y: 0, width: 960, height: 540)), radius: 0,
                                            border: false, fit: "fill", nameChip: true)
        XCTAssertEqual(box.sources, [TakeComposeRules.secondTileWord])
        XCTAssertEqual(ShotBoxRules.source(box.sources[0]), .person(RoomSecondTile.id))
    }

    // MARK: The fresh read (V21)

    func testTheFirstCameraIsNeverWaitedForAsTheSecond() {
        // "Same as in Settings", or the first unplugged and the Mac falling back to the second: it is here, as the first.
        let state = RoomSecondCameraRules.state(kept: "mac", keptName: "MacBook", callKept: nil, cameras: cameras,
                                                away: [], first: "mac")
        XCTAssertNil(state.waiting)
        XCTAssertNil(state.chosen)
    }

    /// The bar\u{2019}s menu draws this same word (`RoomBarMenus`).
    func testTheMenuAndRoomSettingsSayTheSameForAPhone() {
        XCTAssertEqual(RoomSecondCameraRules.phone, "Use a phone")
    }

    func testTheEditorNamesTheSecondTileByItsCamera() {
        var layout = ProgramLayoutSnapshot(shot: "Auto", cameraShape: "rounded", chatOn: false, reactionsOn: false)
        layout.secondName = "Desk camera"
        let timeline = ProgramLayoutTimeline(entries: [ProgramLayoutEntry(t: 0, layout: layout)])
        let names = SceneBoxWords.names(people: [], presence: MeetingPresence(), timeline: timeline)
        let who = SceneWho.word(person: RoomSecondTile.id)
        XCTAssertEqual(SceneBoxWords.everyoneRows(recorded: ["person(\(RoomSecondTile.id))"], left: [], names: names).map(\.name),
                       ["Desk camera"])
        XCTAssertEqual(SceneBoxWords.name(who, names: names), "Desk camera")
        XCTAssertTrue(SceneBoxWords.names(people: [], presence: MeetingPresence(), timeline: ProgramLayoutTimeline()).isEmpty)
    }

    // MARK: The second tile\u{2019}s layer while the first camera is silent

    private final class Layers: StageLayerSink {
        private let lock = NSLock()
        private var all: [StageLayerFrame] = []
        var frames: [StageLayerFrame] { lock.lock(); defer { lock.unlock() }; return all }
        func stageDidCompose(_ frame: StageLayerFrame) { lock.lock(); all.append(frame); lock.unlock() }
    }

    private func buffer() throws -> CVPixelBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        return try XCTUnwrap(pixels)
    }

    /// What the recorder is given of the second camera on a tick with no picture from the first.
    private func secondLayer(tile: Bool, cameraOn: Bool, first: Bool = false) throws -> Bool {
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        defer { program.stop(); stage.stop() }
        var reading = RoomFacts()
        reading.mode = .stage
        reading.ownerCameraOn = cameraOn
        var configuration = ProgramConfiguration()
        configuration.room = RoomRules.make(RoomReading(), reading)
        configuration.secondTile = tile
        program.apply(configuration, shotFade: nil)
        let out = Layers()
        program.addLayerSink(out)
        program.offerCamera2(try buffer())
        var frame = StageLayerFrame.plain
        if first { frame.camera = CameraRaw(try buffer()) }
        program.stageDidCompose(frame)
        let end = Date().addingTimeInterval(3)
        while Date() < end, out.frames.isEmpty { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        return try XCTUnwrap(out.frames.first).camera2 != nil
    }

    func testTheSecondTilesLayerDoesNotNeedTheFirstCamerasPicture() throws {
        XCTAssertTrue(try secondLayer(tile: true, cameraOn: true), "its own tile: it needs no first picture")
        XCTAssertFalse(try secondLayer(tile: true, cameraOn: false), "your camera off stops both")
        // As before without a tile of its own: nothing without the first, and nothing with one camera drawn.
        XCTAssertFalse(try secondLayer(tile: false, cameraOn: true))
        XCTAssertFalse(try secondLayer(tile: false, cameraOn: true, first: true))
    }

    /// The take saves a second camera that never had a first one beside it, and does not wait for a picture it has.
    func testATakeKeepsTheSecondLayerWithNoFirstPicture() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("second-layer-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let layers = TakeLayers(folder: folder, takeName: "T.mp4", canvas: CGSize(width: 640, height: 360), frameRate: 30,
                                freeBytes: { nil }, log: { _ in })
        layers.setFirstFrame(.zero)
        let second = try buffer()
        for i in 0..<30 {
            var frame = StageLayerFrame.plain
            frame.camera2 = second
            frame.time = CMTime(value: CMTimeValue(i), timescale: 30)
            layers.offer(frame, mapped: frame.time)
            try await Task.sleep(nanoseconds: 33_000_000)
        }
        let summary = await layers.finish()
        XCTAssertGreaterThan(summary.camera2?.frames ?? 0, 0)
        XCTAssertNil(summary.camera2?.failure)
        XCTAssertNotNil(LayerStore.readFinal(in: folder)?.tracks.camera2)

        var gate = FirstFrameGate(expected: FirstFramePieces(camera2: true), startedAt: 0)
        gate.noteLayers(have: FirstFramePieces(camera2: true), at: 1)
        XCTAssertEqual(gate.admit(frameTime: 2, now: 1), .write)
    }

    // MARK: One that another app holds

    func testOneThatWillNotOpenIsTriedEveryFewSecondsAndSaidOnce() {
        var watch = RoomSecondWatch()
        var tries: [TimeInterval] = []
        var changes: [RoomSecondPicture] = []
        var last = watch.picture
        for tick in 0..<40 {
            let now = Double(tick) * 0.5
            if watch.step(uid: "desk", open: false, hasPicture: false, now: now) { tries.append(now) }
            if watch.picture != last { last = watch.picture; changes.append(last) }
        }
        XCTAssertEqual(tries, [4, 8, 12, 16])
        XCTAssertEqual(changes, [.unusable], "said once")
        XCTAssertFalse(watch.step(uid: "desk", open: true, hasPicture: false, now: 20))
        XCTAssertEqual(watch.picture, .unusable, "until its picture is here")
        _ = watch.step(uid: "desk", open: true, hasPicture: true, now: 21)
        XCTAssertEqual(watch.picture, .there)
    }

    func testAnOpenOneIsGivenTimeForItsPicture() {
        var watch = RoomSecondWatch()
        XCTAssertFalse(watch.step(uid: "desk", open: true, hasPicture: false, now: 0))
        XCTAssertEqual(watch.picture, .coming)
        _ = watch.step(uid: "desk", open: true, hasPicture: true, now: 1)
        _ = watch.step(uid: "desk", open: true, hasPicture: false, now: 2)
        XCTAssertEqual(watch.picture, .there, "a moment without one is nothing")
        _ = watch.step(uid: "desk", open: true, hasPicture: false, now: 5)
        XCTAssertEqual(watch.picture, .unusable)
        _ = watch.step(uid: "hall", open: true, hasPicture: false, now: 5.5)
        XCTAssertEqual(watch.picture, .coming, "another camera starts over")
        _ = watch.step(uid: nil, open: false, hasPicture: false, now: 6)
        XCTAssertEqual(watch.picture, .coming)
    }

    func testNoRowUntilItsPictureAndTheChoicesSayWhy() {
        let busy = model(room("desk"), facts { $0.secondPicture = .unusable })
        XCTAssertEqual(busy.people.map(\.id), ["you"])
        XCTAssertEqual(busy.secondCamera.chosen, "desk")
        XCTAssertEqual(busy.secondCamera.waiting, "Desk camera can\u{2019}t be used right now")
        let coming = model(room("desk"), facts { $0.secondPicture = .coming })
        XCTAssertEqual(coming.people.map(\.id), ["you"])
        XCTAssertNil(coming.secondCamera.waiting)
        var memory = RoomModelMemory()
        let page = RoomModel.make(room("desk"), facts: facts { $0.secondPicture = .unusable }, visit: RoomVisitState(),
                                  page: .roomSettings, hides: [], memory: &memory)
        XCTAssertEqual(page.setupPage?.secondCamera.waiting, "Desk camera can\u{2019}t be used right now")
    }

    // MARK: A question up, "First camera only"

    func testTheRoomsPictureIsNotSentWhileTheSecondIsKeptFromTheCall() {
        XCTAssertFalse(RoomSessionRules.sendsSceneToGuests(roomIsOpen: true, roomIsCall: true, cardUp: true,
                                                           sharesNothing: true, keepsSecondOut: true))
        XCTAssertTrue(RoomSessionRules.sendsSceneToGuests(roomIsOpen: true, roomIsCall: true, cardUp: true,
                                                          sharesNothing: true))
    }

    private final class FakeStage: StageLayerSource {
        func addLayerSink(_ sink: StageLayerSink) {}
        func removeLayerSink(_ sink: StageLayerSink) {}
    }

    private final class Catch: StageFrameSink {
        private let lock = NSLock()
        private var all: [CVPixelBuffer] = []
        var frames: [CVPixelBuffer] { lock.lock(); defer { lock.unlock() }; return all }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.lock(); all.append(frame); lock.unlock() }
    }

    /// So the question is drawn on the camera picture, and again when it changes though the camera has not.
    func testTheCameraPictureCanCarryTheQuestion() throws {
        let stage = FakeStage()
        let camera = ChannelCompositor(kind: .cameraOnly, upstream: stage)
        var sequence: UInt64 = 1
        var colour = CIColor(red: 1, green: 0, blue: 0)
        let lock = NSLock()
        camera.cardDrawing = RoomPlateCards(sequence: { lock.lock(); defer { lock.unlock() }; return sequence },
                                            over: { picture in
            lock.lock(); defer { lock.unlock() }
            return CIImage(color: colour).cropped(to: picture.extent)
        })
        let out = Catch()
        camera.addSink(out)
        defer { camera.stop() }
        var frame = StageLayerFrame.plain
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        frame.camera = CameraRaw(try XCTUnwrap(pixels))
        frame.picture = .plain(try XCTUnwrap(pixels))
        frame.cameraPTS = CMTime(value: 1, timescale: 30)   // the same picture every tick
        camera.stageDidCompose(frame)
        func red(_ buffer: CVPixelBuffer) -> Bool {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return false }
            return base[2] > 200 && base[0] < 60
        }
        func wait(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(3)
            while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        }
        wait { !out.frames.isEmpty }
        XCTAssertEqual(out.frames.first.map(red), true, "the card is on the camera picture")
        lock.lock(); colour = CIColor(red: 0, green: 0, blue: 1); sequence = 2; lock.unlock()
        wait { out.frames.count > 1 }
        XCTAssertEqual(out.frames.last.map(red), false, "a new card is drawn over the same camera picture")
    }

    // MARK: A phone asked for here

    func testAPhoneAskedForHereIsTheOneThatConnects() {
        var wait = RoomPhoneForSecond(room: UUID(), paired: ["old"], connected: [])
        XCTAssertEqual(wait.step(paired: ["old"], connected: [], sheetOpen: false), .wait, "the sheet is not up yet")
        XCTAssertEqual(wait.step(paired: ["old"], connected: [], sheetOpen: true), .wait)
        XCTAssertEqual(wait.step(paired: ["old", "new"], connected: [], sheetOpen: false), .wait, "added, not sending yet")
        XCTAssertEqual(wait.step(paired: ["old", "new"], connected: ["old"], sheetOpen: false), .wait, "added elsewhere")
        XCTAssertEqual(wait.step(paired: ["old", "new"], connected: ["old", "new"], sheetOpen: false), .take("new"))

        var closed = RoomPhoneForSecond(room: UUID(), paired: ["old"], connected: [])
        _ = closed.step(paired: ["old"], connected: [], sheetOpen: true)
        XCTAssertEqual(closed.step(paired: ["old"], connected: [], sheetOpen: false), .drop, "closed with nothing added")

        var again = RoomPhoneForSecond(room: UUID(), paired: ["old"], connected: [])
        XCTAssertEqual(again.step(paired: ["old"], connected: ["old"], sheetOpen: true), .take("old"), "scanned again")
    }

    func testAPhoneAskedForTakesTheSecondPlace() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("second-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = Engine()
        let library = RoomLibrary(folder: home, firstName: "Room A")
        let id = library.rooms[0].id
        let visit = RoomVisit(engine: engine, library: library)
        XCTAssertTrue(visit.open(id))
        let presses = RoomSetupPresses(engine: engine, visit: visit, list: RoomListPresses(engine: engine, visit: visit))
        var actions = RoomActions()
        var sheets = 0
        actions.addPhone = { sheets += 1 }
        presses.wireSecondCamera(&actions)
        let phone = Camera2Rules.wifiDeviceUID("p")
        func connect() {
            engine.roomPhonesNow = RoomPhonesNow(paired: [phone], connected: [phone], sheetOpen: true)
            visit.followPhoneForSecond(engine)
        }
        var kept: String? { visit.library.room(id)?.setup?.secondCamera }

        connect()
        XCTAssertNil(kept, "not asked for here")
        engine.roomPhonesNow = RoomPhonesNow()
        actions.addPhone()
        XCTAssertEqual(sheets, 1, "the sheet still comes up")
        connect()
        XCTAssertEqual(kept, phone)
        XCTAssertEqual(visit.library.room(id)?.setup?.secondCameraName, "name of \(phone)")

        engine.roomPhonesNow = RoomPhonesNow()
        visit.library.update(id) { $0.setup?.secondCamera = "desk" }
        actions.addPhone()
        connect()
        XCTAssertEqual(kept, phone, "asked for, so it takes the place")

        engine.roomPhonesNow = RoomPhonesNow()
        visit.library.update(id) { $0.setup?.secondCamera = nil }
        engine.mainCameraUID = phone   // no other camera: it is the first
        actions.addPhone()
        connect()
        XCTAssertNil(kept)
    }

    /// A phone by the code on this Mac is the second camera as soon as it is in; stopping it turns that off.
    func testAPhoneByTheCodeIsTheSecondCameraAtOnce() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("second-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = Engine()
        let library = RoomLibrary(folder: home, firstName: "Room A")
        let id = library.rooms[0].id
        let visit = RoomVisit(engine: engine, library: library)
        XCTAssertTrue(visit.open(id))
        var kept: String? { visit.library.room(id)?.setup?.secondCamera }
        func comes(_ uid: String, remembered: Bool = false) {
            engine.arrival = RoomPhoneArrival(uid: uid, name: "iPhone", remembered: remembered)
            visit.followPhoneForSecond(engine)
        }

        comes("guest:a")
        XCTAssertEqual(kept, "guest:a", "no card was open, and no press was needed")
        XCTAssertEqual(visit.library.room(id)?.setup?.secondCameraName, "iPhone")
        comes("guest:b")
        XCTAssertEqual(kept, "guest:b", "a newly scanned phone takes over")

        visit.library.update(id) { $0.setup?.secondCamera = "desk" }
        comes("guest:b", remembered: true)
        XCTAssertEqual(kept, "desk", "one back by itself takes no other camera\u{2019}s place")
        XCTAssertEqual(engine.stopped, ["guest:b"])
        visit.library.update(id) { $0.setup?.secondCamera = "guest:b" }
        comes("guest:b", remembered: true)
        XCTAssertEqual(engine.stopped, ["guest:b"], "back into its own place")

        let presses = RoomSetupPresses(engine: engine, visit: visit, list: RoomListPresses(engine: engine, visit: visit))
        var actions = RoomActions()
        var passed: [RoomPersonMenu] = []
        actions.personMenu = { passed.append($1) }
        presses.wireSecondCamera(&actions)
        engine.herePhone = ["direct:t": "guest:b"]
        actions.personMenu("direct:t", .stopCamera)
        XCTAssertNil(kept)
        XCTAssertEqual(passed, [.stopCamera], "and the press goes on, to let the phone go")
    }

    func testAPhoneThatLeftIsNoLongerTheRoomsCamera() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("second-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = Engine()
        let library = RoomLibrary(folder: home, firstName: "Room A")
        let id = library.rooms[0].id
        let visit = RoomVisit(engine: engine, library: library)
        XCTAssertTrue(visit.open(id))
        let phone = Camera2Rules.wifiDeviceUID("p"), other = Camera2Rules.wifiDeviceUID("q")
        var room: SavedRoom { visit.library.room(id)! }

        visit.library.update(id) { $0.setup = RoomSetup(); $0.setup?.secondCamera = phone }
        visit.followGonePhones(engine)
        XCTAssertEqual(room.setup?.secondCamera, phone, "still there")
        engine.left = [phone]
        visit.followGonePhones(engine)
        XCTAssertNil(room.setup?.secondCamera, "nothing waits for it")

        visit.library.update(id) { $0.cameraUID = phone; $0.setup?.secondCamera = other }
        engine.roomCameraBeforePhone = "desk"
        visit.followGonePhones(engine)
        XCTAssertEqual(room.cameraUID, "desk", "back to the camera from before")
        XCTAssertEqual(room.setup?.secondCamera, other, "the other phone keeps its place")

        visit.library.update(id) { $0.cameraUID = phone }
        engine.roomCameraBeforePhone = nil
        visit.followGonePhones(engine)
        XCTAssertNil(room.cameraUID, "or the Mac\u{2019}s own choice")
    }

    func testNothingIsSaidOfAPhoneThatIsWaitedFor() {
        var camera = RoomSecondCamera(chosen: "p", name: "iPhone")
        XCTAssertEqual(camera.waiting, "Waiting for iPhone")
        camera.isReturning = true
        XCTAssertNil(camera.waiting)
    }

    // MARK: The presses

    private final class Engine: RoomEngine, RoomListEngine, RoomSetupEngine {
        func chooseRoomSpeaker(_ uid: String) {}
        func useSettingsSpeaker() {}
        var roomFacts = RoomEngineFacts(isOpen: true, isLive: true, isSettled: true)
        var roomPeopleHere = RoomPeopleHere()
        var roomMeetingIsOpen = false
        var roomQuestionsLostIfOff = 0
        var asked: [String] = []
        var mainCameraUID: String? = "mac"
        var roomPhonesNow = RoomPhonesNow()
        var arrival: RoomPhoneArrival?
        var stopped: [String] = []
        var herePhone: [String: String] = [:]
        func takeRoomPhoneArrival() -> RoomPhoneArrival? { defer { arrival = nil }; return arrival }
        func stopRoomPhone(uid: String) { stopped.append(uid) }
        func roomHerePhoneUID(person: String) -> String? { herePhone[person] }
        var left: Set<String> = []
        var roomCameraBeforePhone: String?
        func roomPhoneHasLeft(_ uid: String) -> Bool { left.contains(uid) }
        var extraMicUIDs: [String] = []
        var appCountdown = 0
        var appBackground = RoomBackground()
        var ownBackgroundPicture: String?

        func openRoom(_ opening: RoomOpening) -> Bool { true }
        func closeRoom() {}
        func hushRoom() {}
        var isSavingRecording: Bool { false }
        func recordTake() {}
        func forgetTakeFailure() {}
        func takeStartFailure() -> String? { nil }
        func retireLink(_ room: UUID) {}
        func nameRoomSession(_ name: String) {}
        func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool { false }
        func chooseRoomCamera(_ uid: String) {}
        func useSettingsCamera() {}
        func chooseRoomMic(_ uid: String) {}
        func useSettingsMic() {}
        func chooseRoomExtraMics(_ uids: [String]) {}
        func chooseRoomCountdown(_ seconds: Int) {}
        func chooseRoomBackground(_ background: RoomBackground) {}
        func roomCameraName(_ uid: String) -> String? { "name of \(uid)" }
        func chooseRoomSecondCamera(_ uid: String?, call: RoomCallCameras) { asked.append("\(uid ?? "off") \(call.rawValue)") }
    }

    func testAChoiceIsKeptAndDoneAtOnceAndAPhoneMeansTheSameEverywhere() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("second-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = Engine()
        let library = RoomLibrary(folder: home, firstName: "Room A")
        let id = library.rooms[0].id
        let visit = RoomVisit(engine: engine, library: library)
        XCTAssertTrue(visit.open(id))
        let presses = RoomSetupPresses(engine: engine, visit: visit, list: RoomListPresses(engine: engine, visit: visit))
        var actions = RoomActions()
        var passed: [String] = []
        actions.personMenu = { passed.append("\($0) \($1)") }
        presses.wireSecondCamera(&actions)
        var setup: RoomSetup? { visit.library.room(id)?.setup }

        actions.chooseSecondCamera("desk")
        actions.chooseCallCameras(.corner)
        XCTAssertEqual(setup?.secondCamera, "desk")
        XCTAssertEqual(setup?.secondCameraName, "name of desk")
        XCTAssertEqual(engine.asked, ["desk sideBySide", "desk corner"])

        actions.personMenu(Camera2Rules.wifiDeviceUID("p"), .useCamera)
        XCTAssertEqual(setup?.secondCamera, Camera2Rules.wifiDeviceUID("p"))
        actions.personMenu(Camera2Rules.wifiDeviceUID("p"), .stopCamera)
        XCTAssertNil(setup?.secondCamera)
        XCTAssertTrue(passed.isEmpty, "never a third way")

        engine.mainCameraUID = Camera2Rules.wifiDeviceUID("p")   // the phone is the only camera: it is the first, as before
        actions.personMenu(Camera2Rules.wifiDeviceUID("p"), .useCamera)
        actions.personMenu("zoom:1", .mute)
        XCTAssertEqual(passed.count, 2)
    }
}
