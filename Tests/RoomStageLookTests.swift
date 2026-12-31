import AVFoundation
import CoreImage
import XCTest

/// Greenroom Rooms: the room\u{2019}s own picture has the approved look (`RoomStageLook`), live, recorded and edited again.
/// With `TEST_RUNNER_ROOM_STAGE_OUT` set to a folder, `testSheet` writes the engine\u{2019}s pictures there.
final class RoomStageLookTests: XCTestCase {
    private let program = CGRect(origin: .zero, size: DirectorRules.programSize)
    private static let names = ["Maya Rao", "Omar Haddad", "Li Wen", "Ravi", "Noor Ali", "Lena Fischer-Oyelaran", "Arun", "Priya Shah"]
        + (9...24).map { "Guest \($0)" }
    private static func colour(_ tint: Int) -> FaceTile.Colour {
        // Honey, terracotta, oat, wheat, sage.
        let all: [(Double, Double, Double)] = [(235, 193, 131), (233, 169, 139), (220, 201, 167), (241, 219, 171), (207, 218, 174)]
        let c = all[tint % all.count]
        return .init(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255)
    }

    private func room(_ people: Int, cameraOn: (Int) -> Bool) -> Room {
        var facts = RoomFacts()
        facts.mode = .stage
        facts.ownerCameraOn = cameraOn(0)
        facts.faces = RoomFaces(ownerName: "Asha Iyer", you: Self.colour(4), guest: Self.colour(3),
                                ink: .init(red: 14 / 255, green: 36 / 255, blue: 22 / 255),
                                named: Dictionary(uniqueKeysWithValues: Self.names.enumerated().map { ($1, Self.colour($0)) }))
        facts.directGuests = Self.names.prefix(people - 1).enumerated().map {
            RoomMember(id: UInt32($0.offset + 1), name: $0.element, videoOn: cameraOn($0.offset + 1), isMyself: false)
        }
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = people > 1
        return room
    }

    private func sources(_ room: Room, screen: Bool = false, speaker: UInt32? = nil) -> DirectorSources {
        var seats = EveryoneSeats()
        return ProgramFreshnessRules.sources(room: room, live: .init(ownerScreenOn: screen, speaker: speaker), seats: &seats)
    }

    private func design(_ people: Int, screen: Bool) throws -> ShotDesign {
        if people > 1 {
            return try XCTUnwrap(RoomPeopleRules.directScene(guests: people - 1, screen: screen))
        }
        var state = StageLayoutRules.State()
        state.screenOn = screen
        return StageLayoutRules.design(state.layout(cameras: ["room.you"]))
    }

    private func tiles(_ people: Int, screen: Bool = false, cameras: Bool = false, speaker: UInt32? = nil) throws -> [ResolvedBox] {
        let room = room(people) { _ in cameras }
        return ShotDesignRules.resolve(Shot(try design(people, screen: screen)), sources(room, screen: screen, speaker: speaker)).boxes
    }

    // MARK: Places

    func testTilesAreSixteenByNineInsideTheMarginAndNeverOverlap() {
        for count in 1...9 {
            let rects = RoomStageLook.grid(count)
            XCTAssertEqual(rects.count, count)
            for (index, rect) in rects.enumerated() {
                XCTAssertEqual(rect.width / rect.height, 16.0 / 9, accuracy: 0.001)
                XCTAssertTrue(program.insetBy(dx: 39.9, dy: 39.9).contains(rect), "\(count): \(rect)")
                for other in rects[(index + 1)...] { XCTAssertFalse(rect.insetBy(dx: -11, dy: -11).intersects(other.insetBy(dx: -11, dy: -11))) }
            }
            let last = rects.filter { $0.minY == rects.last!.minY }
            XCTAssertEqual(last.first!.minX - 0, program.width - last.last!.maxX, accuracy: 0.001, "\(count): last row centred")
        }
        XCTAssertEqual(RoomStageLook.grid(2)[1].minX - RoomStageLook.grid(2)[0].maxX, RoomStageLook.gap, accuracy: 0.001)
    }

    func testAloneTheCameraFillsAndWithoutOneItIsATile() throws {
        let on = try tiles(1, cameras: true)
        XCTAssertEqual(on.map(\.rect), [program])
        XCTAssertEqual(on.map(\.nameChip), [false])
        let off = try tiles(1)
        XCTAssertTrue(program.insetBy(dx: 39, dy: 39).contains(off[0].rect))
        XCTAssertFalse(off[0].nameChip)
        XCTAssertTrue(try tiles(2).allSatisfy(\.nameChip))
    }

    func testBesideAScreenPeopleStandInAColumnAndTheRestAreCounted() throws {
        XCTAssertEqual(RoomStageLook.columnSlots, 4)
        let four = try tiles(4, screen: true)
        XCTAssertEqual(four.count, 5)
        XCTAssertTrue(four.dropFirst().allSatisfy { $0.rect.minX > four[0].rect.maxX && $0.more == 0 })
        let six = try tiles(6, screen: true)
        XCTAssertEqual(six.filter { !$0.sources.isEmpty }.count, 4, "the screen and three people")
        XCTAssertEqual(six.last?.more, 3)
        XCTAssertEqual(six.last?.sources, [])
    }

    func testMoreThanTheGridHoldsAreCountedOnTheLastTile() throws {
        let all = try tiles(25)
        XCTAssertEqual(all.count, DirectorRules.maxGridCells)
        XCTAssertEqual(all.last?.more, 25 - DirectorRules.maxGridCells)
    }

    func testWhoeverSpeaksIsNeverOnlyCounted() throws {
        for screen in [false, true] {
            let shown = try tiles(25, screen: screen, speaker: 20).flatMap(\.sources)
            XCTAssertTrue(shown.contains(.person(20)), screen ? "column" : "grid")
        }
    }

    // MARK: Changes

    func testAChangeTakesSixTenthsAndWhoComesWaitsForThePlace() throws {
        let one = ShotDesignRules.resolve(Shot(try design(1, screen: false)), sources(room(1) { _ in true }))
        let two = ShotDesignRules.resolve(Shot(try design(2, screen: false)), sources(room(2) { _ in true }))
        var motion = RoomStageLook.Motion()
        XCTAssertEqual(motion.step(one, now: 10), one, "the first picture does not move")
        let start = motion.step(two, now: 11)
        XCTAssertEqual(start.boxes[0].rect, program, "no jump")
        XCTAssertEqual(start.boxes[1].opacity, 0, accuracy: 0.001)
        let middle = motion.step(two, now: 11.2)
        XCTAssertLessThan(middle.boxes[0].rect.width, program.width)
        XCTAssertGreaterThan(middle.boxes[0].rect.width, two.boxes[0].rect.width)
        XCTAssertEqual(motion.step(two, now: 11.61), two)
        let back = motion.step(one, now: 12)
        XCTAssertEqual(back.boxes.count, 2, "the one leaving is still there")
        XCTAssertEqual(motion.step(one, now: 13), one)
        XCTAssertEqual(RoomStageLook.ease(0), 0, accuracy: 0.001)
        XCTAssertEqual(RoomStageLook.ease(1), 1, accuracy: 0.001)
    }

    // MARK: Auto's moves

    private func autoShot(_ kind: RoomShowing.Kind, _ main: [UInt32] = [], _ side: [UInt32] = []) -> ResolvedShot {
        var sources = DirectorSources(ownerCameraOn: true, ownerScreenOn: true)
        sources.look = RoomLook(ground: Self.colour(0), deep: Self.colour(1), ink: Self.colour(2), owner: "Asha")
        let empty = ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false)
        return RoomStageLook.place(RoomShowing(kind: kind, main: main, side: side), sources, over: empty)
    }

    private func key(_ box: ResolvedBox) -> String { "\(box.sources)" }

    private func check(_ moved: ResolvedShot, from: ResolvedShot, to: ResolvedShot, _ name: String, _ t: Double) {
        for (index, a) in moved.boxes.enumerated() {
            if a.sources.first.map(RoomStageLook.isScreen) != true {
                XCTAssertEqual(a.rect.width / a.rect.height, 16.0 / 9, accuracy: 0.001, "\(name) \(t): shape")
            }
            for b in moved.boxes[(index + 1)...] where a.opacity >= 0.999 && b.opacity >= 0.999 {
                XCTAssertFalse(a.rect.insetBy(dx: 0.5, dy: 0.5).intersects(b.rect), "\(name) \(t): \(key(a)) on \(key(b))")
            }
        }
        let old = Set(from.boxes.map(key))
        for come in moved.boxes where !old.contains(key(come)) && come.opacity > 0.01 {
            for other in moved.boxes where old.contains(key(other)) && other.opacity > 0.01 {
                let still = from.boxes.first { key($0) == key(other) }?.rect
                let wanted = to.boxes.first { key($0) == key(other) }?.rect
                if wanted != nil && still != wanted {
                    XCTAssertFalse(come.rect.insetBy(dx: 0.5, dy: 0.5).intersects(other.rect), "\(name) \(t): \(key(come)) under \(key(other))")
                }
            }
        }
    }

    private var moves: [(String, ResolvedShot, ResolvedShot)] {
        let me = SpeakerDwell.owner
        return [("screen to screen and two", autoShot(.screen), autoShot(.screen, [], [1, 2])),
                ("one comes", autoShot(.full, [me]), autoShot(.grid, [me, 1])),
                ("two go", autoShot(.large, [1], [2, 3]), autoShot(.full, [1])),
                ("one for another", autoShot(.large, [1], [2, 3]), autoShot(.large, [1], [2, 4])),
                ("small to large", autoShot(.large, [1], [2, 3]), autoShot(.large, [2], [1, 3])),
                ("grid to pair", autoShot(.grid, [1, 2, 3, 4]), autoShot(.pair, [2, 3], [4])),
                ("pair to large", autoShot(.pair, [1, 2], [3, 4, me]), autoShot(.large, [3], [1, 2, 4, me])),
                ("people to screen", autoShot(.grid, [1, 2, 3]), autoShot(.screen, [], [3, 1]))]
    }

    func testEveryStepOfAMoveKeepsTilesApartAndNewcomersWait() {
        for (name, a, b) in moves {
            var motion = RoomStageLook.Motion()
            _ = motion.step(a, now: 1)
            for step in 0...72 {
                let t = Double(step) / 120
                check(motion.step(b, now: 2 + t), from: a, to: b, name, t)
            }
            XCTAssertEqual(motion.step(b, now: 3), b, name)
        }
    }

    func testOneForAnotherInTheSamePlaceIsACrossfade() {
        let (_, a, b) = moves[3]
        var motion = RoomStageLook.Motion()
        _ = motion.step(a, now: 1)
        _ = motion.step(b, now: 2)
        let middle = motion.step(b, now: 2.3)
        XCTAssertEqual(middle.boxes.count, 4)
        for box in middle.boxes where box.sources != [.person(3)] && box.sources != [.person(4)] {
            XCTAssertEqual(box.rect, a.boxes.first { $0.sources == box.sources }?.rect)
            XCTAssertEqual(box.opacity, 1, accuracy: 0.001)
        }
    }

    func testAChangeInTheMiddleOfAMoveGoesOnFromThere() {
        for (name, a, b) in moves {
            var motion = RoomStageLook.Motion()
            _ = motion.step(a, now: 1)
            _ = motion.step(b, now: 2)
            let before = motion.step(b, now: 2.25)
            let after = motion.step(a, now: 2.25)
            for box in after.boxes {
                guard let was = before.boxes.first(where: { $0.sources == box.sources }), was.opacity > 0.01 else {
                    continue
                }
                XCTAssertEqual(box.rect.minX, was.rect.minX, accuracy: 1, name)
                XCTAssertEqual(box.rect.width, was.rect.width, accuracy: 1, name)
                XCTAssertEqual(box.opacity, was.opacity, accuracy: 0.65, name)
            }
            XCTAssertEqual(motion.step(a, now: 3), a, name)
        }
    }

    /// Set `ROOM_MOVE_OUT` to a file: screen alone to screen and two, six steps in a strip.
    func testMoveStrip() throws {
        guard let out = ProcessInfo.processInfo.environment["ROOM_MOVE_OUT"] else { return }
        let (_, a, b) = moves[0]
        let room = room(3) { _ in true }
        var shown = inputs(room, sources(room, screen: true), screen: true)
        var motion = RoomStageLook.Motion()
        _ = motion.step(a, now: 1)
        _ = motion.step(b, now: 2)
        let drawing = ShotDrawing()
        var strip = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1936, height: 1640))
        for (index, t) in [0.0, 0.12, 0.24, 0.36, 0.48, 0.6].enumerated() {
            let picture = drawing.picture(of: motion.step(b, now: 2 + t), shown).transformed(by: .init(scaleX: 0.5, y: 0.5))
            strip = picture.transformed(by: .init(translationX: CGFloat(index % 2) * 976, y: CGFloat(2 - index / 2) * 550))
                .composited(over: strip)
        }
        try context.writePNGRepresentation(of: strip, to: URL(fileURLWithPath: out), format: .RGBA8, colorSpace: sRGB)
    }

    // MARK: Pictures

    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private func flat(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ width: Int = 1280, _ height: Int = 720) -> CIImage {
        CIImage(color: CIColor(red: red, green: green, blue: blue, colorSpace: sRGB)!).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Stand-ins for cameras (a head and shoulders on a wall) and a slide: nobody\u{2019}s face.
    private func camera(_ n: Int) -> CIImage {
        let walls: [(CGFloat, CGFloat, CGFloat)] = [(0.55, 0.42, 0.30), (0.30, 0.42, 0.46), (0.42, 0.36, 0.48), (0.36, 0.46, 0.32)]
        let w = walls[n % walls.count]
        let head = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 640, y: 430), "inputRadius0": 128, "inputRadius1": 132,
            "inputColor0": CIColor(red: 0.86, green: 0.68, blue: 0.54), "inputColor1": CIColor.clear])!.outputImage!
        let body = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 640, y: -40), "inputRadius0": 318, "inputRadius1": 322,
            "inputColor0": CIColor(red: 0.16, green: 0.22, blue: 0.20), "inputColor1": CIColor.clear])!.outputImage!
        return head.composited(over: body).composited(over: flat(w.0, w.1, w.2)).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720))
    }

    private var slide: CIImage {
        var page = flat(1, 1, 1, 1920, 1200)
        for (y, width) in [(900, 1100), (740, 800), (660, 950), (580, 700)] {
            page = flat(0.1, 0.18, 0.13, width, y == 900 ? 90 : 34).transformed(by: .init(translationX: 180, y: CGFloat(y))).composited(over: page)
        }
        return page.cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1200))
    }

    private func inputs(_ room: Room, _ sources: DirectorSources, screen: Bool) -> ShotDrawing.Inputs {
        var inputs = ShotDrawing.Inputs(sources: sources)
        inputs.ownerName = "You"
        inputs.names = Dictionary(uniqueKeysWithValues: room.others.map { ($0.id, $0.name) })
        for (index, person) in room.others.enumerated() where person.cameraOn { inputs.pictures[.person(person.id)] = camera(index + 1) }
        var layers = StageLayerFrame.plain
        if room.owner.cameraOn { layers.picture = .plain(camera(0)) }
        if screen { layers.screen = slide }
        inputs.layers = layers
        return inputs
    }

    private func made(_ image: CIImage) -> CGImage { context.createCGImage(image, from: program, format: .RGBA8, colorSpace: sRGB)! }

    /// The colour at a point of the program picture (top left origin).
    private func pixel(_ image: CGImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        var out = [UInt8](repeating: 0, count: 4)
        let one = CGContext(data: &out, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: sRGB,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        one.draw(image, in: CGRect(x: -Int(x), y: Int(y) - image.height + 1, width: image.width, height: image.height))
        return out.prefix(3).map(Int.init)
    }

    private let sand = [245, 242, 236]

    private func assertColour(_ seen: [Int], _ wanted: [Int], within: Int = 3, _ message: String = "",
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(zip(seen, wanted).allSatisfy { abs($0 - $1) <= within }, "\(message) \(seen) not \(wanted)", file: file, line: line)
    }

    func testTheGroundIsSandAndATileWithoutACameraIsItsColourWithRoundCorners() throws {
        let room = room(2) { _ in false }
        let sources = sources(room)
        let design = try design(2, screen: false)
        let boxes = ShotDesignRules.resolve(Shot(design), sources).boxes
        let image = made(ShotDrawing().picture(for: Shot(design), inputs(room, sources, screen: false)))
        assertColour(pixel(image, 2, 2), sand)
        assertColour(pixel(image, 960, 100), sand)
        for box in boxes {
            assertColour(pixel(image, box.rect.minX + 2, box.rect.minY + 2), sand, "the corner is round")
            let wanted = box.sources == [.ownerCamera] ? [207, 218, 174] : [235, 193, 131]
            assertColour(pixel(image, box.rect.midX, box.rect.minY + 20), wanted, "the whole tile")
            assertColour(pixel(image, box.rect.maxX - 20, box.rect.maxY - 20), wanted)
        }
    }

    func testASharedScreenKeepsItsShapeOnTheSand() throws {
        let room = room(2) { _ in false }
        let sources = sources(room, screen: true)
        let design = try design(2, screen: true)
        let area = ShotDesignRules.resolve(Shot(design), sources).boxes[0].rect
        let image = made(ShotDrawing().picture(for: Shot(design), inputs(room, sources, screen: true)))
        // 16 by 10 in a wider place: sand beside it, not bars or a blur.
        assertColour(pixel(image, area.midX, area.minY + 4), sand)
        assertColour(pixel(image, area.minX + 40, area.midY), [255, 255, 255])
    }

    /// Live, the program draws the resolved shot; edited again, the composer draws the recorded layout. The same picture.
    func testARecordedLayoutEditedAgainDrawsTheSamePicture() throws {
        for (people, screen) in [(1, false), (3, false), (6, true), (12, false)] {
            let room = room(people) { $0 % 2 == 1 }
            let sources = sources(room, screen: screen)
            let shot = Shot(try design(people, screen: screen))
            let live = made(ShotDrawing().picture(for: shot, inputs(room, sources, screen: screen)))
            let written = ProgramLayoutSnapshot.make(shot: shot, sources: sources, settings: OverlaySettings(), cameraShape: .rounded)
            let layout = try JSONDecoder().decode(ProgramLayoutSnapshot.self, from: JSONEncoder().encode(written))
            var again = inputs(room, sources, screen: screen)
            var recorded = DirectorSources()
            recorded.faces = layout.faceTiles
            recorded.look = layout.lookTaken
            again.sources = recorded
            let drawn = TakeComposer.boxes(from: layout, camera: room.owner.cameraOn, screen: screen)
            let edited = made(ShotDrawing().picture(of: drawn, again))
            var worst = 0
            for x in stride(from: CGFloat(3), to: 1920, by: 37) {
                for y in stride(from: CGFloat(3), to: 1080, by: 31) {
                    worst = max(worst, zip(pixel(live, x, y), pixel(edited, x, y)).map { abs($0 - $1) }.max()!)
                }
            }
            XCTAssertLessThanOrEqual(worst, 3, "\(people) \(screen)")
        }
    }

    func testAnOldTakeHasNoRoomLook() throws {
        let old = #"{"shot":"Me","cameraShape":"rounded","chatOn":false,"reactionsOn":false,"boxes":[]}"#
        let layout = try JSONDecoder().decode(ProgramLayoutSnapshot.self, from: Data(old.utf8))
        XCTAssertNil(layout.lookTaken)
        XCTAssertTrue(layout.faceTiles.isEmpty)
        var outside = room(2) { _ in false }
        outside.faces = nil
        XCTAssertNil(sources(outside).look)
    }

    /// Sand and the greens come out of the recording\u{2019}s video as they went in.
    func testTheColoursSurviveTheVideo() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("room-colour-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let colours = [sand, [207, 218, 174], [14, 36, 22]]
        var picture = flat(0, 0, 0, 1920, 1080)
        for (index, c) in colours.enumerated() {
            picture = flat(CGFloat(c[0]) / 255, CGFloat(c[1]) / 255, CGFloat(c[2]) / 255, 640, 1080)
                .transformed(by: .init(translationX: CGFloat(index) * 640, y: 0)).composited(over: picture)
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 1920, kCVPixelBufferHeightKey as String: 1080])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        context.render(picture, to: buffer!, bounds: program, colorSpace: sRGB)
        PictureKit.saysItsColours(buffer!, true)
        for frame in 0..<10 {
            while !input.isReadyForMoreMediaData { usleep(1000) }
            XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)))
        }
        input.markAsFinished()
        let done = expectation(description: "written")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 20)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        let frame = try generator.copyCGImage(at: .zero, actualTime: nil)
        for (index, wanted) in colours.enumerated() {
            assertColour(pixel(frame, CGFloat(index) * 640 + 320, 540), wanted, within: 5, "video")
        }
    }

    // MARK: Cards

    private var question: StageCards {
        StageCards(question: .init(text: "How do you keep a class awake after lunch, when the room is warm, the slides are long and everyone has already heard the story about the coffee?", name: "Ravi"),
                   join: .init(address: "greenroom.app/ask", code: "482 916", qrPNG: Self.qr))
    }

    private static let qr: Data? = {
        let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data("made up".utf8)])!
        let image = filter.outputImage!.transformed(by: .init(scaleX: 8, y: 8))
        return CIContext().pngRepresentation(of: image, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }()

    /// The picture as the program makes it in a room: the tiles, then the cards over them (`RoomOverlay`).
    private func carded(_ people: Int, screen: Bool, cards: RoomOverlay, now: TimeInterval) throws -> CGImage {
        let room = room(people) { $0 % 2 == 1 }
        let sources = sources(room, screen: screen)
        let shot = ShotDesignRules.resolve(Shot(try design(people, screen: screen)), sources)
        let picture = ShotDrawing().picture(of: shot, inputs(room, sources, screen: screen))
        return made(cards.over(picture, at: now) ?? picture)
    }

    private func show(_ cards: RoomOverlay, _ asked: StageCards.Question?, at now: TimeInterval) {
        cards.set(RoomOverlayRules.Show(question: asked), reduced: true, at: now)
    }

    func testAShownQuestionIsInTheRecordingAndGoneAfterDone() throws {
        let cards = RoomOverlay()
        let without = try carded(3, screen: true, cards: cards, now: 1)
        show(cards, question.question, at: 10)
        let shown = try carded(3, screen: true, cards: cards, now: 11)
        let card = try XCTUnwrap(cards.placed.question)
        show(cards, nil, at: 20)   // Done
        let after = try carded(3, screen: true, cards: cards, now: 21)
        let take = try video([shown, after])
        let inCard: (CGFloat, CGFloat) = (card.minX + 12, 1080 - card.midY)
        assertColour(pixel(take[0], inCard.0, inCard.1), [255, 255, 255], within: 5, "the card is in the take, at the top")
        XCTAssertLessThan(1080 - card.maxY, 60)
        assertColour(pixel(take[1], inCard.0, inCard.1), pixel(without, inCard.0, inCard.1), within: 6, "gone after Done")
    }

    /// Writes the pictures as half a second each of video, and reads one frame of each back.
    private func video(_ pictures: [CGImage]) throws -> [CGImage] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("room-take-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 1920, kCVPixelBufferHeightKey as String: 1080])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for (index, picture) in pictures.enumerated() {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
            context.render(CIImage(cgImage: picture), to: buffer!, bounds: program, colorSpace: sRGB)
            PictureKit.saysItsColours(buffer!, true)
            for frame in 0..<15 {
                while !input.isReadyForMoreMediaData { usleep(1000) }
                XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(index * 15 + frame), timescale: 30)))
            }
        }
        input.markAsFinished()
        let done = expectation(description: "written")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 20)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try pictures.indices.map { try generator.copyCGImage(at: CMTime(value: CMTimeValue($0 * 15 + 7), timescale: 30), actualTime: nil) }
    }

    func testSheet() throws {
        guard let out = ProcessInfo.processInfo.environment["ROOM_STAGE_OUT"] else { return }
        let folder = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let asked = folder.appendingPathComponent("cards")
        try FileManager.default.createDirectory(at: asked, withIntermediateDirectories: true)
        for (people, screen) in [(1, false), (1, true), (3, false), (3, true), (5, false), (9, false)] {
            let cards = RoomOverlay()
            show(cards, question.question, at: 0)
            let image = try carded(people, screen: screen, cards: cards, now: 5)
            try context.writePNGRepresentation(of: CIImage(cgImage: image),
                                               to: asked.appendingPathComponent(String(format: "%02d%@.png", people, screen ? "-screen" : "")),
                                               format: .RGBA8, colorSpace: sRGB)
        }
        for people in [1, 2, 3, 5, 9, 25] {
            for (word, cameras) in [("on", { (_: Int) in true }), ("off", { _ in false }), ("mixed", { $0 % 2 == 1 })] {
                for screen in [false, true] {
                    let room = room(people, cameraOn: cameras)
                    let sources = sources(room, screen: screen)
                    let shot = Shot(try design(people, screen: screen))
                    let image = made(ShotDrawing().picture(for: shot, inputs(room, sources, screen: screen)))
                    let name = String(format: "%02d-%@%@.png", people, word, screen ? "-screen" : "")
                    try context.writePNGRepresentation(of: CIImage(cgImage: image), to: folder.appendingPathComponent(name),
                                                       format: .RGBA8, colorSpace: sRGB)
                }
            }
        }
    }
}

extension StageLayerFrame {
    static var plain: StageLayerFrame {
        let scene = LayerScene(shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0, bottomInset: 0,
                                                                                       cutoutHeightFraction: 0, cutoutRightInset: 0),
                               showsContent: false, showsCamera: false, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                               background: "Normal", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil, cameraRect: nil,
                               plateRect: nil, screenSourceSize: nil, cameraSourceSize: nil, cameraSourceRect: nil,
                               whiteboardMode: false, marksPresent: false, alpha: "none")
        return StageLayerFrame(time: .zero, screen: nil, screenSeq: 0, marks: nil, camera: nil, cameraPTS: nil, mask: nil, scene: scene)
    }
}
