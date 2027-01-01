import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// The audience screen is drawn only when its picture can differ, and a page that is the recorder's picture alone is
/// copied: byte for byte what drawing it gave. Real projector renderer and program; no window, camera or capture.
final class RoomAudienceRedrawTests: XCTestCase {
    private final class Upstream: StageFrameSource, StageLayerSource, StageScreenFeed {
        let outputSize = CGSize(width: 1920, height: 1080)
        let frameRate = 30
        var arrival: (() -> Void)?
        func addSink(_ sink: StageFrameSink) {}
        func removeSink(_ sink: StageFrameSink) {}
        func addLayerSink(_ sink: StageLayerSink) {}
        func removeLayerSink(_ sink: StageLayerSink) {}
        func currentScreen() -> (image: CIImage, seq: UInt64)? { nil }
        func setScreenArrival(_ arrival: (() -> Void)?) { self.arrival = arrival }
        func setScreenFastCapture(_ on: Bool) {}
    }

    private final class Sink: StageOverlayFreeSink { func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {} }

    private final class Shown {
        private let lock = NSLock()
        private var last: CVPixelBuffer?
        private var drawn = 0
        var frame: CVPixelBuffer? { lock.withLock { last } }
        var count: Int { lock.withLock { drawn } }
        func drew(_ buffer: CVPixelBuffer) { lock.withLock { last = buffer; drawn += 1 } }
    }

    private let size = CGSize(width: 1920, height: 1080)
    private var page: CGRect { CGRect(origin: .zero, size: size) }
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private lazy var context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB])

    /// A made-up picture as the program hands one over: drawn by Core Image, saying its colours.
    private func programPicture(_ pool: StageBufferPool, tagged: Bool = true) throws -> CVPixelBuffer {
        let buffer = try XCTUnwrap(pool.make())
        let stripes = try XCTUnwrap(CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputColor0": CIColor(red: 0.9, green: 0.2, blue: 0.1), "inputColor1": CIColor(red: 0.05, green: 0.6, blue: 0.95),
            "inputWidth": 7, "inputSharpness": 0.4])?.outputImage).cropped(to: page)
        context.render(stripes, to: buffer, bounds: page, colorSpace: sRGB)
        PictureKit.saysItsColours(buffer, tagged)
        return buffer
    }

    private func content(_ picture: CVPixelBuffer) -> RoomAudienceFeed.Content {
        var out = RoomAudienceFeed.Content(key: "room", under: CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: page))
        out.slots = [RoomAudienceFeed.Slot(rect: page, source: .recording, square: true)]
        out.recording = { picture }
        return out
    }

    private func bytes(_ buffer: CVPixelBuffer) -> Data {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        var out = Data()
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            out.append(Data(bytes: CVPixelBufferGetBaseAddress(buffer)! + y * row, count: CVPixelBufferGetWidth(buffer) * 4))
        }
        return out
    }

    private func wait(_ seconds: TimeInterval = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testTheCopiedPictureIsTheDrawnOneByteForByte() throws {
        let pool = try XCTUnwrap(StageBufferPool(size: size))
        let picture = try programPicture(pool)
        let held = content(picture)
        XCTAssertTrue(held.wholeRecording() === picture)
        let drawn = try XCTUnwrap(pool.make()), copied = try XCTUnwrap(pool.make())
        context.render(RoomAudienceFeed.compose(held, screen: nil, me: nil), to: drawn, bounds: page, colorSpace: sRGB)
        XCTAssertTrue(RoomAudienceFeed.copy(picture, into: copied))
        XCTAssertTrue(bytes(drawn) == bytes(copied), "not one byte differs")
        XCTAssertNil(CVBufferCopyAttachment(copied, kCVImageBufferTransferFunctionKey, nil), "shown as the drawn one is")
    }

    func testAnyOtherPageIsDrawn() throws {
        let pool = try XCTUnwrap(StageBufferPool(size: size))
        let picture = try programPicture(pool)
        var over = content(picture); over.over = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 40, height: 40))
        var smaller = content(picture); smaller.slots[0].rect = page.insetBy(dx: 40, dy: 40)
        var fading = content(picture); fading.slots[0].alpha = 0.5
        var two = content(picture); two.slots.append(RoomAudienceFeed.Slot(rect: page, source: .me))
        var screen = content(picture); screen.slots = [RoomAudienceFeed.Slot(rect: page, source: .screen)]
        var wide = content(picture); wide.size = CGSize(width: 1920, height: 1200)
        wide.slots[0].rect = CGRect(origin: .zero, size: wide.size)
        for (name, held) in [("words over it", over), ("a margin", smaller), ("fading in", fading), ("a camera too", two),
                             ("the shared screen", screen), ("another shape", wide),
                             ("colours unsaid", content(try programPicture(pool, tagged: false)))] {
            XCTAssertNil(held.wholeRecording(), name)
        }
    }

    func testAStillPageIsNotDrawnAgainForAMovingScreen() throws {
        let upstream = Upstream()
        let program = try XCTUnwrap(ProgramCompositor(upstream: upstream))
        let sink = Sink()
        program.addSink(sink)
        let pool = try XCTUnwrap(StageBufferPool(size: size))
        program.stageDidRender(try XCTUnwrap(pool.make()), at: CMClockGetTime(CMClockGetHostTimeClock()))
        let picture = try programPicture(pool)
        let renderer = ProjectorRenderer(program: program)
        renderer.report = { _ in }
        let shown = Shown()
        renderer.onFrame = { buffer, _ in shown.drew(buffer) }
        addTeardownBlock {
            renderer.stop()
            RoomAudienceFeed.shared.content = nil
            program.stop()
        }
        RoomAudienceFeed.shared.content = content(picture)
        renderer.start()

        /// Draws in a second of the screen changing 60 times.
        func drawsWhileTheScreenMoves() -> Int {
            wait(0.5) { false }
            let before = shown.count
            let screen = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in upstream.arrival?() }
            wait(1) { false }
            screen.invalidate()
            return shown.count - before
        }
        // Only the slow 2 a second.
        XCTAssertLessThanOrEqual(drawsWhileTheScreenMoves(), 4)
        XCTAssertTrue(bytes(try XCTUnwrap(shown.frame)) == bytes(picture), "and it is the recorder\u{2019}s picture")

        // The next recorded picture still goes up at once.
        let before = shown.count
        RoomAudienceFeed.shared.pictureArrived()
        wait(0.2) { shown.count > before }
        XCTAssertGreaterThan(shown.count, before)

        var withScreen = content(picture)
        withScreen.key = "screen"
        withScreen.slots = [RoomAudienceFeed.Slot(rect: page, source: .screen)]
        RoomAudienceFeed.shared.content = withScreen
        XCTAssertGreaterThan(drawsWhileTheScreenMoves(), 20, "the shared screen is followed as before")
    }

    // MARK: An own layout is composed only when something in it changed

    private func box(_ id: String, _ sources: [ProgramSource], picture: String? = nil) -> ResolvedBox {
        ResolvedBox(id: id, role: .share, sources: sources, rect: page, radius: 0, border: false, fit: .fit,
                    nameChip: false, picture: picture)
    }

    func testOnlyWhatMovedAsksForAnotherPicture() throws {
        let panels = RoomPanelFeed()
        func still(_ boxes: [ResolvedBox], _ inputs: ShotDrawing.Inputs) -> RoomAudienceStill? {
            RoomAudienceStill(ResolvedShot(background: ShotStandard.background, boxes: boxes, fellBackToStage: false),
                              inputs, page: size, panels: panels)
        }
        var inputs = ShotDrawing.Inputs(sources: DirectorSources())
        let picture = CIImage(color: .red).cropped(to: page)
        inputs.pictures[.ownerScreen] = picture
        let screen = [box("a", [.ownerScreen])]
        let first = try XCTUnwrap(still(screen, inputs))
        XCTAssertTrue(first == still(screen, inputs), "the same screen picture")
        inputs.pictures[.ownerScreen] = CIImage(color: .red).cropped(to: page)
        XCTAssertFalse(first == still(screen, inputs), "a new one, even if it looks the same")

        var share = ShotDrawing.Inputs(sources: DirectorSources())
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_420YpCbCr8Planar, nil, &made)
        share.share = PeopleFrame(userID: 3, isShare: true, pixelBuffer: try XCTUnwrap(made),
                                  hostTime: CMTime(value: 1, timescale: 30), width: 16, height: 16)
        let shared = try XCTUnwrap(still([box("s", [.share])], share))
        share.share?.hostTime = CMTime(value: 2, timescale: 30)
        XCTAssertFalse(shared == still([box("s", [.share])], share))

        let chat = [box("c", [], picture: "panel:chat")]
        let empty = try XCTUnwrap(still(chat, inputs))
        panels.set(chat: [RoomChatLine(id: "1", name: "Maya", text: "Hello", toEveryone: true)], question: nil, colours: .init())
        _ = still(chat, inputs)
        panels.settle()
        XCTAssertFalse(empty == still(chat, inputs), "a message")

        // Anything that moves by itself is never taken for still.
        for source: ProgramSource in [.camera1, .ownerCamera, .camera2, .person(4), .person(RoomSecondTile.id)] {
            XCTAssertNil(still([box("p", [source])], inputs), "\(source)")
        }
        var off = inputs
        off.sources.faces[4] = FaceTile(initials: "MA", colour: .init(red: 1, green: 1, blue: 1), ink: .init(red: 0, green: 0, blue: 0))
        XCTAssertNotNil(still([box("p", [.person(4)])], off), "their camera is off: a tile of initials")
    }

    func testTheProgramLeavesAStillLayoutAlone() throws {
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var configuration = ProgramConfiguration()
        configuration.room = RoomRules.make(RoomReading(), facts)
        program.apply(configuration, shotFade: nil)
        program.setRoomView(RoomViewChoice()) { _ in }
        let sink = Sink()
        program.addSink(sink)
        addTeardownBlock {
            RoomAudienceFeed.shared.content = nil
            program.stop()
            stage.stop()
        }
        stage.start(StageConfiguration(layout: StageLayout(showsContent: false, showsCamera: false), share: ShareTarget()))
        func part(_ role: RoomLayoutRole, _ x: Double) -> RoomLayoutPart {
            RoomLayoutPart(id: role.rawValue, role: role, rect: UnitRect(x: x, y: 0, w: 0.5, h: 1), shape: .rectangle)
        }
        program.setRoomPanels(chat: [], question: nil, colours: .init())
        program.setRoomAudience(RoomOwnLayout(id: "still", name: "S", parts: [part(.screen, 0), part(.chat, 0.5)]),
                                chat: nil, join: nil)
        var content = RoomAudienceFeed.Content(key: "own:still", under: CIImage(color: .black).cropped(to: page))
        content.slots = [.init(rect: page, source: .own, square: true)]
        RoomAudienceFeed.shared.content = content
        wait { program.audienceDrawn > 0 }
        XCTAssertNotNil(RoomAudienceFeed.shared.newestOwn)

        wait(1) { false }
        let before = program.audienceDrawn, ticks = program.recordingDrawn
        wait(2) { false }
        XCTAssertGreaterThan(program.recordingDrawn - ticks, 20, "the program ran all along")
        XCTAssertLessThanOrEqual(program.audienceDrawn - before, 4, "once a second at rest")

        var count = program.audienceDrawn
        program.setRoomPanels(chat: [RoomChatLine(id: "1", name: "Maya", text: "Hello", toEveryone: true)], question: nil,
                              colours: .init())
        wait(3) { program.audienceDrawn >= count + 5 }
        XCTAssertGreaterThanOrEqual(program.audienceDrawn, count + 5, "the message arrives, moving")

        // The screen\u{2019}s picture dropped (a window made again): composed at once.
        wait(1.5) { false }
        RoomAudienceFeed.shared.dropOwn()
        count = program.audienceDrawn
        wait(0.4) { RoomAudienceFeed.shared.newestOwn != nil }
        XCTAssertNotNil(RoomAudienceFeed.shared.newestOwn)
        XCTAssertGreaterThan(program.audienceDrawn, count)
    }
}
