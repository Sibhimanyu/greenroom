import CoreImage
import CoreMedia
import CoreText
import CoreVideo
import XCTest

/// Day 29 (plans/rooms/briefs/day-29-own-view-one-picture.md): with One picture on, your own view has what
/// participants get as one large tile. The rules, and the pictures through the real program with made-up people
/// and a made-up screen. No window, camera, capture or call.
@MainActor final class RoomOwnViewRulesTests: XCTestCase {
    func testYouAreNotBesideTheTileAndTheFreePlaceIsFilled() {
        let me = SpeakerDwell.owner
        let mine = RoomShowing(kind: .screen, side: [3, me, 1, 2], more: 1)
        let out = RoomPictureTile.showing(mine, others: [1, 2, 3, 4, 5], inIt: [])
        XCTAssertEqual(out.kind, .screen)
        XCTAssertEqual(out.side, [3, 1, 2, 4], "the same order, you gone, the next one in your place")
        XCTAssertEqual(out.more, 1)
        XCTAssertTrue(RoomPictureTile.showing(mine, others: [], inIt: []).side.isEmpty)
    }

    func testTheLabelAsksForThePageTheShareMenuHas() throws {
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        model.peopleSee = RoomPeopleSeeShown()
        let entries = RoomBarMenus.entries(.share, model: model, actions: RoomActions())
        let row = try XCTUnwrap(entries.first { $0.id == RoomBarMenus.peopleSeePage })
        XCTAssertNotNil(row.choices, "a page of its own")
    }

    func testTheSecondCameraStaysUnlessThePictureHasIt() {
        let second = RoomSecondTile.id
        let mine = RoomShowing(kind: .screen, side: [SpeakerDwell.owner, 1, second])
        XCTAssertEqual(RoomPictureTile.showing(mine, others: [1, second], inIt: []).side, [1, second])
        XCTAssertEqual(RoomPictureTile.showing(mine, others: [1, second], inIt: [second]).side, [1])
    }

    func testTheTileIsWholeSixteenByNineAndYourScreenIsFoundInIt() throws {
        for side in [[], [UInt32(1)]] {
            var sources = DirectorSources()
            sources.ownerScreenOn = true
            let empty = ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false)
            let shot = RoomPictureTile.shot(RoomStageLook.place(RoomShowing(kind: .screen, side: side), sources, over: empty))
            let box = try XCTUnwrap(shot.boxes.first)
            XCTAssertEqual(box.rect.width / box.rect.height, 16.0 / 9, accuracy: 0.01)
            XCTAssertEqual(box.sources, [.share])
            XCTAssertGreaterThan(box.rect.width, 1400, "large")
        }
        let tile = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.5)
        XCTAssertEqual(RoomPictureTile.screen(of: nil, in: tile), tile)
        let sent = ResolvedShot(background: ShotStandard.background, boxes: [ResolvedBox(
            id: "s", role: .share, sources: [.ownerScreen], rect: CGRect(x: 960, y: 0, width: 960, height: 540), radius: 0,
            border: false, fit: .fit, nameChip: false)], fellBackToStage: false)
        XCTAssertEqual(RoomPictureTile.screen(of: sent, in: tile), CGRect(x: 0.35, y: 0.2, width: 0.25, height: 0.25))
    }
}

/// Where the screen and your made-up camera come from, one tick at a time.
private final class Feed: StageFrameSource, StageLayerSource, StageScreenFeed {
    let outputSize = CGSize(width: 1920, height: 1080)
    let frameRate = 30
    var screen: CIImage?
    func addSink(_ sink: StageFrameSink) {}
    func removeSink(_ sink: StageFrameSink) {}
    func addLayerSink(_ sink: StageLayerSink) {}
    func removeLayerSink(_ sink: StageLayerSink) {}
    func currentScreen() -> (image: CIImage, seq: UInt64)? { screen.map { ($0, 1) } }
    func setScreenArrival(_ arrival: (() -> Void)?) {}
    func setScreenFastCapture(_ on: Bool) {}
}

private class Taken: StageFrameSink {
    private let lock = NSLock()
    private var held: CVPixelBuffer?
    private var count = 0, bare = 0
    var check: ((CVPixelBuffer) -> Bool)?
    var newest: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return held }
    var frames: Int { lock.lock(); defer { lock.unlock() }; return count }
    /// Frames the check found nothing in.
    var empty: Int { lock.lock(); defer { lock.unlock() }; return bare }
    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        let nothing = check.map { !$0(frame) } ?? false
        lock.lock(); held = frame; count += 1; if nothing { bare += 1 }; lock.unlock()
    }
}
private final class Recorder: Taken, StageOverlayFreeSink {}
private final class People: Taken, StagePictureSink {}

/// One room, one program and its takers.
@MainActor private final class World {
    static let context = CIContext()
    let feed = Feed()
    let program: ProgramCompositor
    let recorder = Recorder(), people = People(), window = Taken(), audience = Taken()
    private let clock: CVPixelBuffer
    private let camera: CVPixelBuffer
    private let person: CVPixelBuffer
    private let cameraOn: Bool

    init(others: Int, cameraOn: Bool = true, recording: RoomViewChoice = RoomViewChoice()) throws {
        self.cameraOn = cameraOn
        PresentationFeed.shared.reset()
        feed.screen = CIImage(cgImage: World.slide())
        program = try XCTUnwrap(ProgramCompositor(upstream: feed))
        let pool = try XCTUnwrap(StageBufferPool(size: CGSize(width: 1920, height: 1080), minimumBuffers: 1))
        clock = try XCTUnwrap(pool.make())
        camera = try XCTUnwrap(World.buffer(1280, 720, kCVPixelFormatType_32BGRA) { World.host($0, mask: false) })
        person = try XCTUnwrap(World.buffer(512, 288, kCVPixelFormatType_OneComponent8) { World.host($0, mask: true) })
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = cameraOn
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        let names = ["Noor", "Maya", "Omar", "Nila", "Ravi"]
        var room = RoomRules.make(RoomReading(members: names.prefix(others).enumerated().map {
            RoomMember(id: UInt32($0.offset + 1), name: $0.element, videoOn: false, isMyself: false)
        }), facts)
        room.showsCameraOff = true
        var configuration = ProgramConfiguration()
        configuration.room = room
        program.apply(configuration, shotFade: nil)
        program.setRoomView(recording) { _ in }
        program.addSink(recorder)
        program.addRoomWindowSink(window)
        program.addMyViewSink(audience)
    }

    func stop() { program.stop(); PresentationFeed.shared.reset() }

    func send(_ ticks: Int) {
        for _ in 0..<ticks {
            autoreleasepool {
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                program.stageDidRender(clock, at: now)
                let layer = LayerScene(scene: StageScene(), contentRect: nil, cameraRect: nil,
                                       screenSize: CGSize(width: 1920, height: 1080), cameraSize: CGSize(width: 1280, height: 720),
                                       whiteboardMode: false, marksPresent: false, canvas: CGSize(width: 1920, height: 1080))
                program.stageDidCompose(StageLayerFrame(
                    time: now, screen: feed.screen, screenSeq: 1, marks: nil, camera: cameraOn ? CameraRaw(camera) : nil,
                    cameraPTS: now, mask: nil, scene: layer, picture: cameraOn ? .plain(camera) : nil,
                    personMask: cameraOn ? person : nil))
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1.0 / 30))
        }
    }

    /// Longer than a tile\u{2019}s move.
    func settle() { send(36) }

    // MARK: Made-up pictures

    static let screenBlue: [CGFloat] = [0.09, 0.2, 0.46]

    private static func slide() -> CGImage {
        let c = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: screenBlue[0], green: screenBlue[1], blue: screenBlue[2], alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        func words(_ text: String, _ size: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)]))
            c.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, c)
        }
        words("Seeds that travel", 110, 110, 860)
        for (index, text) in ["Wind: wings and parachutes", "Water: husks that float", "Animals: hooks and fruit"].enumerated() {
            words("\u{2022}  " + text, 54, 120, 690 - CGFloat(index) * 110)
        }
        c.setFillColor(CGColor(srgbRed: 0.96, green: 0.78, blue: 0.3, alpha: 1))
        c.fill(CGRect(x: 110, y: 120, width: 900, height: 18))
        return c.makeImage()!
    }

    /// A made-up person, head and shoulders, in a plain room; as a mask, only the person.
    private static func host(_ c: CGContext, mask: Bool) {
        let w = CGFloat(c.width), h = CGFloat(c.height)
        func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
            c.setFillColor(mask ? CGColor(gray: 1, alpha: 1) : CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        }
        c.setFillColor(mask ? CGColor(gray: 0, alpha: 1) : CGColor(srgbRed: 0.86, green: 0.82, blue: 0.74, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        colour(0.75, 0.25, 0.3)
        c.fillEllipse(in: CGRect(x: w * 0.24, y: -h * 0.5, width: w * 0.52, height: h * 0.95))
        colour(0.72, 0.52, 0.38)
        c.fillEllipse(in: CGRect(x: w * 0.38, y: h * 0.4, width: w * 0.24, height: h * 0.45))
        colour(0.2, 0.14, 0.1)
        c.fillEllipse(in: CGRect(x: w * 0.37, y: h * 0.66, width: w * 0.26, height: h * 0.24))
    }

    private static func buffer(_ w: Int, _ h: Int, _ format: OSType, draw: (CGContext) -> Void) -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, format, [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as CFDictionary,
                                                 kCVPixelBufferMetalCompatibilityKey as String: true] as CFDictionary, &out)
        guard let out else { return nil }
        CVPixelBufferLockBaseAddress(out, [])
        defer { CVPixelBufferUnlockBaseAddress(out, []) }
        let grey = format == kCVPixelFormatType_OneComponent8
        guard let c = CGContext(
            data: CVPixelBufferGetBaseAddress(out), width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(out),
            space: grey ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: grey ? CGImageAlphaInfo.none.rawValue
                : CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        draw(c)
        return out
    }

    // MARK: Looking

    static func pixel(_ buffer: CVPixelBuffer?, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        var out = [UInt8](repeating: 0, count: 4)
        guard let buffer else { return [0, 0, 0] }
        let image = CIImage(cvPixelBuffer: buffer)
        // `y` from the top, as layouts are.
        context.render(image, toBitmap: &out, rowBytes: 4,
                       bounds: CGRect(x: image.extent.width * x, y: image.extent.height * (1 - y), width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return out.prefix(3).map(Int.init)
    }
    /// A grid over `place` (the whole picture by default).
    static func look(_ buffer: CVPixelBuffer?, _ place: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> [[Int]] {
        (0..<24).flatMap { x in (0..<14).map { y in
            pixel(buffer, place.minX + (CGFloat(x) + 0.5) / 24 * place.width, place.minY + (CGFloat(y) + 0.5) / 14 * place.height)
        } }
    }
    static func differ(_ a: [[Int]], _ b: [[Int]], by: Int = 24) -> Int {
        zip(a, b).filter { one, two in zip(one, two).contains { abs($0 - $1) > by } }.count
    }
    static func near(_ p: [Int], _ c: [CGFloat], by: Int = 30) -> Bool { zip(p, c).allSatisfy { abs($0 - Int($1 * 255)) <= by } }
    /// The host\u{2019}s shirt.
    static func hasHost(_ look: [[Int]]) -> Bool { look.contains { near($0, [0.75, 0.25, 0.3], by: 20) } }
    static func bytes(_ buffer: CVPixelBuffer?) throws -> Data {
        let buffer = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let row = CVPixelBufferGetBytesPerRow(buffer), width = CVPixelBufferGetWidth(buffer) * 4
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
        var out = Data()
        for y in 0..<CVPixelBufferGetHeight(buffer) { out.append(Data(bytes: base + y * row, count: width)) }
        return out
    }
}

@MainActor final class RoomOwnViewPictureTests: XCTestCase {
    private func world(others: Int, cameraOn: Bool = true, recording: RoomViewChoice = RoomViewChoice()) throws -> World {
        let world = try World(others: others, cameraOn: cameraOn, recording: recording)
        addTeardownBlock { @MainActor in world.stop() }
        return world
    }
    private func on(_ world: World, _ preset: RoomPictureLayout.Preset?) {
        world.program.addSink(world.people)
        world.program.setOnePicture(RoomOnePictureChoice(layout: preset?.layout))
        world.settle()
    }
    private func tile() throws -> CGRect {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        return try XCTUnwrap(RoomScreenBox.shared.tile)
    }
    /// The window outside the tile, on a grid of the whole picture.
    private func outside(_ buffer: CVPixelBuffer?, _ tile: CGRect) -> [[Int]] {
        (0..<48).flatMap { x in (0..<27).compactMap { y -> [Int]? in
            let at = CGPoint(x: (CGFloat(x) + 0.5) / 48, y: (CGFloat(y) + 0.5) / 27)
            return tile.insetBy(dx: -0.004, dy: -0.004).contains(at) ? nil : World.pixel(buffer, at.x, at.y)
        } }
    }
    private func inside(_ tile: CGRect) -> CGRect { tile.insetBy(dx: tile.width * 0.03, dy: tile.height * 0.03) }

    /// What is sent is the tile, you are only in it, and it is named where the program says.
    func testTheTileIsWhatIsSentAndYouAreOnlyInIt() throws {
        let world = try world(others: 1)
        world.settle()
        XCTAssertNil(RoomScreenBox.shared.tile)
        XCTAssertTrue(World.hasHost(World.look(world.window.newest)), "your own tile, before")
        on(world, .beside)
        let place = try tile()
        XCTAssertLessThan(World.differ(World.look(world.window.newest, inside(place)),
                                       World.look(world.people.newest, inside(CGRect(x: 0, y: 0, width: 1, height: 1)))), 12,
                          "the very picture")
        XCTAssertFalse(World.hasHost(outside(world.window.newest, place)), "no tile of you elsewhere")
        XCTAssertTrue(World.hasHost(World.look(world.recorder.newest)), "the recording is as it was")
        let screen = try XCTUnwrap(RoomScreenBox.shared.box)
        XCTAssertTrue(place.insetBy(dx: -0.001, dy: -0.001).contains(screen), "your screen is found inside the tile")
        XCTAssertLessThan(screen.width, place.width)
    }

    /// Screen only, and the camera off: your own tile is still left out.
    func testALayoutWithoutYouStillLeavesYourTileOut() throws {
        for (camera, preset) in [(true, RoomPictureLayout.Preset.screenOnly), (false, .beside)] {
            let world = try world(others: 1, cameraOn: camera)
            on(world, preset)
            let place = try tile()
            XCTAssertFalse(World.hasHost(World.look(world.window.newest)), "\(preset)")
            let you: [CGFloat] = [0.8, 0.85, 0.7]
            XCTAssertFalse(outside(world.window.newest, place).contains { World.near($0, you, by: 6) }, "no initials of yours")
            world.stop()
        }
    }

    /// The recording and the call\u{2019}s picture are the same pixel for pixel whether your window has the tile or not.
    func testTheRecordingAndTheCallAreUntouched() throws {
        let separate = RoomViewChoice(mode: .justMe, separate: true)
        for (recording, preset) in [(RoomViewChoice(), nil), (RoomViewChoice(), RoomPictureLayout.Preset.beside),
                                    (separate, nil), (separate, .corner)] {
            func taken(window: Bool) throws -> (Data, Data, Data) {
                let world = try world(others: 1, recording: recording)
                if !window { world.program.removeMyViewSink(world.window) }
                on(world, preset)
                world.settle()
                let out = (try World.bytes(world.recorder.newest), try World.bytes(world.people.newest),
                           try World.bytes(world.audience.newest))
                world.stop()
                return out
            }
            let without = try taken(window: false), with = try taken(window: true)
            let name = "\(recording.separate ? "own recording" : "same as my view"), \(preset?.rawValue ?? "same")"
            XCTAssertTrue(without.0 == with.0, "recording: \(name)")
            XCTAssertTrue(without.1 == with.1, "the call: \(name)")
            XCTAssertTrue(without.2 == with.2, "the audience screen that follows your view: \(name)")
        }
    }

    /// Recording "Same as my view" while One picture is "Same as recording": no picture inside itself.
    func testNoPictureInItself() throws {
        let world = try world(others: 1)
        world.settle()
        let before = World.look(world.recorder.newest)
        on(world, nil)
        world.send(30)
        XCTAssertLessThan(World.differ(before, World.look(world.recorder.newest)), 4, "the recording shows what it did")
        XCTAssertLessThan(World.differ(before, World.look(world.people.newest)), 4)
        let place = try tile()
        XCTAssertLessThan(World.differ(World.look(world.window.newest, inside(place)),
                                       World.look(world.people.newest, inside(CGRect(x: 0, y: 0, width: 1, height: 1)))), 12)
    }

    /// Nobody takes the picture (alone, no call): your view stays as it is.
    func testWithNobodyToSendItToNothingChanges() throws {
        let world = try world(others: 0)
        world.settle()
        let before = try World.bytes(world.window.newest)
        world.program.setOnePicture(RoomOnePictureChoice(layout: RoomPictureLayout.Preset.beside.layout))
        world.settle()
        XCTAssertNil(RoomScreenBox.shared.tile)
        XCTAssertTrue(try World.bytes(world.window.newest) == before)
    }

    /// On, another layout, another, off: the screen is in every frame of your view, and the tile goes with the choice.
    func testOnChangesAndOffWithNoEmptyFrame() throws {
        let world = try world(others: 1)
        world.settle()
        world.window.check = { frame in
            World.look(frame).contains { World.near($0, World.screenBlue) }
        }
        on(world, .beside)
        let drawn = world.window.frames
        world.program.setOnePicture(RoomOnePictureChoice(layout: RoomPictureLayout.Preset.corner.layout))
        // At once on a free Mac; a busy one draws later, and is given two seconds.
        for _ in 0..<60 where world.window.frames <= drawn { world.send(1) }
        XCTAssertGreaterThan(world.window.frames, drawn, "a new picture came")
        world.send(6)
        XCTAssertNotNil(RoomScreenBox.shared.tile)
        world.program.setOnePicture(RoomOnePictureChoice(layout: nil))
        world.settle()
        world.program.setOnePicture(nil)
        world.program.removeSink(world.people)
        world.settle()
        XCTAssertNil(RoomScreenBox.shared.tile)
        for _ in 0..<60 where !World.hasHost(World.look(world.window.newest)) { world.send(1) }
        XCTAssertTrue(World.hasHost(World.look(world.window.newest)), "your own tile is back")
        XCTAssertEqual(world.window.empty, 0, "no empty moment")
    }

    /// What a room\u{2019}s operators are sent is a preview of the recording (`cohostRecordingPreview`), never your view.
    func testTheCrewsRecordingPictureIsTheRecordingsOwnLayoutNotYourView() throws {
        var choice = RoomViewChoice()
        choice.separate = true
        choice.mode = .screenOnly
        let world = try World(others: 1, recording: choice)
        defer { world.stop() }
        let crew = Taken()
        world.program.addPreviewSink(crew)
        world.settle()
        func bytes(_ buffer: CVPixelBuffer?) throws -> Data {
            let image = CIImage(cvPixelBuffer: try XCTUnwrap(buffer))
            var data = Data(count: 1920 * 1080 * 4)
            data.withUnsafeMutableBytes {
                World.context.render(image, toBitmap: $0.baseAddress!, rowBytes: 1920 * 4, bounds: image.extent,
                                     format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            }
            return data
        }
        let sent = try bytes(crew.newest)
        XCTAssertEqual(sent, try bytes(world.recorder.newest), "the recording\u{2019}s picture")
        XCTAssertNotEqual(sent, try bytes(world.audience.newest), "not your view")
    }

    /// Kept for the report where its folder is there: your view before and after, made-up people and screen.
    func testPicturesForTheReport() throws {
        let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".context/d29-own-view")
        guard FileManager.default.fileExists(atPath: out.path) else { throw XCTSkip("no folder for them") }
        var places: [String] = []
        func save(_ name: String, _ buffer: CVPixelBuffer?) throws {
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            try World.context.writePNGRepresentation(of: CIImage(cvPixelBuffer: try XCTUnwrap(buffer)),
                                                     to: out.appendingPathComponent(name + ".png"), format: .RGBA8, colorSpace: space)
        }
        let own = RoomOwnLayout(id: "mine", name: "Mine", parts: [
            RoomLayoutPart(id: "s", role: .screen, rect: UnitRect(x: 0.3, y: 0.05, w: 0.68, h: 0.9), shape: .rounded),
            RoomLayoutPart(id: "me", role: .me, rect: UnitRect(x: 0.02, y: 0.3, w: 0.26, h: 0.4), shape: .rounded)])
        let layouts: [(String, RoomOwnLayout?, Bool)] = [
            ("cutout", RoomPictureLayout.Preset.cutout.layout, true), ("corner", RoomPictureLayout.Preset.corner.layout, true),
            ("beside", RoomPictureLayout.Preset.beside.layout, true), ("own", own, true),
            ("camera-off", RoomPictureLayout.Preset.beside.layout, false)]
        for others in [0, 1, 5] {
            for (name, layout, camera) in layouts {
                let world = try World(others: others, cameraOn: camera)
                world.settle()
                try save("\(name)-\(others)-before", world.window.newest)
                world.program.addSink(world.people)
                world.program.setOnePicture(RoomOnePictureChoice(layout: layout))
                world.settle()
                let place = try tile()
                try save("\(name)-\(others)-after", world.window.newest)
                places.append("\(name)-\(others) \(place.minX) \(place.minY) \(place.width) \(place.height)")
                world.stop()
            }
        }
        try places.joined(separator: "\n").write(to: out.appendingPathComponent("tiles.txt"), atomically: true, encoding: .utf8)
    }
}
