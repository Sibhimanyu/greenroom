import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Your camera with a background chosen and not yet made: no reader draws one pixel of it. The camera here is one flat
/// magenta, so any magenta anywhere is the plain room. And the house rules that keep it that way.
final class RoomCameraPictureTests: XCTestCase {
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private func buffer(_ color: CIColor, _ width: Int = 640, _ height: Int = 360) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        context.render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: width, height: height)), to: made!,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: sRGB)
        return made!
    }

    private var room: CVPixelBuffer { buffer(CIColor(red: 1, green: 0, blue: 1, colorSpace: sRGB)!) }

    private func mask() -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_OneComponent8,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        CVPixelBufferLockBaseAddress(made!, [])
        memset(CVPixelBufferGetBaseAddress(made!)!, 255, CVPixelBufferGetBytesPerRow(made!) * 360)
        CVPixelBufferUnlockBaseAddress(made!, [])
        return made!
    }

    /// How many magenta pixels a drawn picture has (looked at small).
    private func magenta(_ image: CIImage) -> Int {
        let small = image.transformed(by: CGAffineTransform(scaleX: 320 / image.extent.width, y: 320 / image.extent.width))
        let width = Int(small.extent.width), height = Int(small.extent.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        context.render(small, toBitmap: &bytes, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBA8, colorSpace: sRGB)
        return stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] > 200 && bytes[$0 + 1] < 60 && bytes[$0 + 2] > 200 }.count
    }

    private var scene: LayerScene {
        LayerScene(scene: StageScene(), contentRect: nil, cameraRect: nil, screenSize: nil, cameraSize: CGSize(width: 640, height: 360),
                   whiteboardMode: false, marksPresent: false, canvas: CGSize(width: 1920, height: 1080))
    }

    /// The camera is on and delivering; `ready` says whether its look has come.
    private func layers(ready: Bool) -> StageLayerFrame {
        let pixels = room
        return StageLayerFrame(time: .zero, screen: nil, screenSeq: 0, marks: nil, camera: CameraRaw(pixels), cameraPTS: .zero,
                               mask: nil, scene: scene, picture: ready ? .plain(pixels) : nil, personMask: mask())
    }

    // MARK: The one drawing: the program, Next, the previews, takes and thumbnails

    private func shots(ready: Bool, shape: RecordingCameraShape, two: Bool, look: RoomLook?) -> [CIImage] {
        let drawing = ShotDrawing()
        var sources = DirectorSources()
        sources.ownerCameraOn = true
        sources.look = look
        var inputs = ShotDrawing.Inputs(sources: sources)
        inputs.layers = layers(ready: ready)
        inputs.cameraShape = shape
        if two {
            inputs.camera2 = buffer(CIColor(red: 0, green: 0, blue: 1, colorSpace: sRGB)!)
            inputs.arrangement = .sideBySide
        }
        inputs.ownerName = "Asha"
        return [ProgramSource.ownerCamera, .camera1, .stage].map { source in
            let under = ShotBox(id: "u", role: .myScreen, rect: .full)
            let over = ShotBox(id: "o", role: .myCamera, rect: UnitRect(x: 0.5, y: 0.5, w: 0.4, h: 0.4))
            let shot = ResolvedShot(background: ShotStandard.background,
                                    boxes: [ShotDesignRules.resolved(under, showing: [source]),
                                            ShotDesignRules.resolved(over, showing: [source])], fellBackToStage: false)
            return drawing.picture(of: shot, inputs)
        }
    }

    func testTheOneDrawingNeverDrawsThePlainCamera() {
        let look = RoomLook(ground: .init(red: 0.9, green: 0.9, blue: 0.9), deep: .init(red: 0.2, green: 0.2, blue: 0.2),
                            ink: .init(red: 0, green: 0, blue: 0), owner: "Asha")
        for shape in [RecordingCameraShape.rounded, .circle, .cutout] {
            for two in [false, true] {
                for room in [nil, look] {
                    XCTAssertEqual(shots(ready: false, shape: shape, two: two, look: room).map(magenta), [0, 0, 0],
                                   "\(shape) two=\(two) room=\(room != nil)")
                }
            }
        }
        // The same boxes do draw the camera once it may be shown, so the zeroes above mean something.
        XCTAssertGreaterThan(shots(ready: true, shape: .rounded, two: false, look: nil).map(magenta).min() ?? 0, 1000)
    }

    // MARK: The program\u{2019}s own outputs: recording, what people are sent, Next, My screen

    private final class Frames: StageOverlayFreeSink {
        private let lock = NSLock()
        private var all: [CVPixelBuffer] = []
        var frames: [CVPixelBuffer] { lock.withLock { all } }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.withLock { all.append(frame) } }
    }

    private final class Upstream: StageFrameSource, StageLayerSource, StageScreenFeed {
        func currentScreen() -> (image: CIImage, seq: UInt64)? { nil }
        func setScreenArrival(_ arrival: (() -> Void)?) {}
        func setScreenFastCapture(_ on: Bool) {}
        let outputSize = CGSize(width: 1920, height: 1080)
        let frameRate = 30
        func addSink(_ sink: StageFrameSink) {}
        func removeSink(_ sink: StageFrameSink) {}
        func addLayerSink(_ sink: StageLayerSink) {}
        func removeLayerSink(_ sink: StageLayerSink) {}
    }

    func testTheProgramsOutputsNeverHaveThePlainCamera() throws {
        let upstream = Upstream()
        let program = try XCTUnwrap(ProgramCompositor(upstream: upstream))
        defer { program.stop() }
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = true
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var configuration = ProgramConfiguration()
        configuration.room = RoomRules.make(RoomReading(), facts)
        program.apply(configuration, shotFade: nil)
        var view = RoomViewChoice()
        view.separate = true
        view.mode = .justMe
        view.next = .auto
        program.setRoomView(view) { _ in }
        let recorded = Frames(), next = Frames(), mine = Frames()
        program.addSink(recorded)
        program.addRoomNextSink(next)
        program.addMyViewSink(mine)
        let stage = buffer(.black, 1920, 1080)
        let frame = layers(ready: false)
        for tick in 0..<30 {
            let time = CMTime(value: CMTimeValue(tick), timescale: 30)
            program.stageDidRender(stage, at: time)
            program.stageDidCompose(frame)
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
        for (name, sink) in [("recording", recorded), ("Next", next), ("My screen", mine)] {
            let last = try XCTUnwrap(sink.frames.last, name)
            XCTAssertEqual(magenta(CIImage(cvPixelBuffer: last)), 0, name)
        }
    }

    // MARK: The Stage: the call\u{2019}s picture, the Gallery, My screen, the audience screen

    private func board(picture: CameraPicture?, raw: CVPixelBuffer, wantsLook: Bool) -> StageInputBoard {
        let board = StageInputBoard()
        board.setSlots(["cam"])
        board.setWantsLook(wantsLook)
        board.setCamera("cam", CutoutPublisher.Frame(raw: CameraRaw(raw), picture: picture))
        return board
    }

    /// Not worked yet, and worked before the look was chosen: neither is a picture of you.
    func testTheStageHandsOutNoPictureUntilItHasItsLook() throws {
        let pixels = room
        for stale in [nil, CameraPicture.plain(pixels)] {
            let board = board(picture: stale, raw: pixels, wantsLook: true)
            XCTAssertNil(board.picture(slot: 0))
            let frame = try XCTUnwrap(board.snapshot().cameras["cam"])
            XCTAssertNil(frame.picture)
            var scene = StageScene()
            scene.layout = StageLayout(showsContent: false, showsCamera: true)
            let renderer = StageRenderer(canvas: CGSize(width: 1920, height: 1080))
            let input = StageCameraInput(raw: frame.raw, cutout: nil, picture: frame.picture)
            XCTAssertEqual(magenta(renderer.compose(scene: scene, screen: nil, cameras: [0: input])), 0)
        }
        XCTAssertNotNil(board(picture: .plain(pixels), raw: pixels, wantsLook: false).picture(slot: 0))
        let unseen = StageInputBoard()
        unseen.setSlots(["cam"])
        unseen.setWantsLook(true)
        unseen.setUnseenCamera("cam", raw: CameraRaw(pixels))
        XCTAssertNil(unseen.picture(slot: 0))
    }

    func testTheAudiencePageDrawsNoPlainCamera() {
        let page = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        var content = RoomAudienceFeed.Content(key: "k", under: CIImage(color: .white).cropped(to: page),
                                               slots: [.init(rect: page, source: .me)], over: nil)
        content.ownCamera = { nil }
        XCTAssertEqual(magenta(RoomAudienceFeed.compose(content, screen: nil, me: nil)), 0)
        XCTAssertGreaterThan(magenta(RoomAudienceFeed.compose(content, screen: nil, me: .plain(room))), 1000)
    }

    // MARK: The camera picture that is sent, and the separate camera file

    func testTheCameraChannelDrawsNoPlainCamera() {
        for two in [false, true] {
            let upstream = Upstream()
            let channel = ChannelCompositor(kind: .cameraOnly, upstream: upstream)
            let out = Frames()
            channel.addSink(out)
            if two {
                channel.setArrangement(.sideBySide)
                channel.offerCamera2(buffer(CIColor(red: 0, green: 0, blue: 1, colorSpace: sRGB)!))
            }
            channel.stageDidCompose(layers(ready: false))
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            XCTAssertEqual(out.frames.map { magenta(CIImage(cvPixelBuffer: $0)) }.filter { $0 > 0 }, [], "two=\(two)")
            channel.stageDidCompose(layers(ready: true))
            let end = Date().addingTimeInterval(3)
            while Date() < end, !out.frames.contains(where: { magenta(CIImage(cvPixelBuffer: $0)) > 100 }) {
                if two { channel.offerCamera2(buffer(.blue)) }
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            XCTAssertTrue(out.frames.contains { magenta(CIImage(cvPixelBuffer: $0)) > 100 }, "two=\(two)")
            channel.removeSink(out)
        }
    }

    // MARK: Which look is wanted

    func testTheRoomsOwnLookStandsOverTheMacs() {
        var mac = CameraLook()
        mac.background = .blur
        mac.mirror = false
        XCTAssertEqual(mac.wanted(room: nil), mac)
        let wanted = mac.wanted(room: .init(background: .image, picture: "brick"))
        XCTAssertEqual([wanted.background.rawValue, wanted.backgroundImage], ["Image", "brick"])
        XCTAssertFalse(wanted.mirror)
    }

    // MARK: A take\u{2019}s own picture

    func testATakeKeepsThePictureItWasMadeWith() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString)")
        let source = folder.appendingPathComponent("mine.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ color: CIColor) throws {
            try context.writePNGRepresentation(of: CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 18)),
                                               to: source, format: .RGBA8, colorSpace: sRGB)
        }
        let take = folder.appendingPathComponent("take layers")
        XCTAssertNil(TakeLookCopy.image("custom-1", in: take), "an older take has none")
        try write(CIColor(red: 1, green: 0, blue: 1, colorSpace: sRGB)!)
        TakeLookCopy.keep("custom-1", from: source, in: take)
        try write(.blue)
        TakeLookCopy.keep("custom-1", from: source, in: take)
        XCTAssertGreaterThan(magenta(try XCTUnwrap(TakeLookCopy.image("custom-1", in: take))), 1000, "still the first one")
    }

    // MARK: The house rules

    private static let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App")

    /// Every file under App/ with its comments taken out.
    private static let sources: [(path: String, code: String)] = (FileManager.default.enumerator(atPath: app.path)?
        .compactMap { $0 as? String } ?? []).filter { $0.hasSuffix(".swift") }.map { path in
            let text = (try? String(contentsOf: app.appendingPathComponent(path), encoding: .utf8)) ?? ""
            return (path, text.replacingOccurrences(of: "//[^\n]*", with: "", options: .regularExpression))
        }

    private func naming(_ pattern: String) -> [String] {
        Self.sources.filter { $0.code.range(of: pattern, options: .regularExpression) != nil }
            .map { URL(fileURLWithPath: $0.path).lastPathComponent }.sorted()
    }

    func testOnlyTheListedFilesTouchTheUntouchedCamera() {
        XCTAssertGreaterThan(Self.sources.count, 300)
        XCTAssertEqual(naming("\\bCameraRaw\\b"), ["CameraPicture.swift", "CutoutPublisher.swift", "StageCompositor.swift",
                                                  "StageFrames.swift", "StageRenderer.swift", "TakeComposer.swift"],
                       "the untouched camera is not a picture to show: take a CameraPicture")
        let ways = ["forGreenScreenKey": "StageRenderer.swift", "forCutoutShape": "ShotDrawing.swift",
                    "forDirectorMeasuring": "CameraDirector.swift", "forEditorRawLayer": "TakeLayers.swift",
                    "forSecondCamera": "SecondCameraCapture.swift", "pictureWhenNoLookIsWanted": "StageCompositor.swift"]
        for (way, file) in ways {
            XCTAssertEqual(naming("\\.\(way)\\("), [file], "\(way) is for \(file) alone")
        }
        XCTAssertEqual(naming("CameraEffects\\.apply\\("), ["CameraPicture.swift"], "the look is applied in one place")
    }

    func testRoomsHasNoPreviewLayerOfItsOwn() {
        let found = Self.sources.filter { $0.path.hasPrefix("UI/Rooms/") || $0.path.hasPrefix("CoordinatorController+Room") }
            .filter { $0.code.contains("AVCaptureVideoPreviewLayer") }.map(\.path)
        XCTAssertEqual(found, [], "a preview layer shows the plain camera: show a CameraPicture (CameraLookPreview)")
    }
}

/// Pictures for tests: the camera with no look wanted.
extension CameraPicture {
    static func plain(_ pixels: CVPixelBuffer) -> CameraPicture {
        .finished(pixels, mask: nil, mode: .normal, background: nil)
    }
    static func plain(_ image: CIImage) -> CameraPicture {
        .finished(image, maskImage: nil, mode: .normal, background: nil)
    }
}
