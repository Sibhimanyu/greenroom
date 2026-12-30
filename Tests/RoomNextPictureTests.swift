import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// The picture of Next is drawn beside the recording and never changes it.
final class RoomNextPictureTests: XCTestCase {
    private final class Frames: StageFrameSink, StageOverlayFreeSink {
        private let lock = NSLock()
        private var bytes = Data()
        private var times: [Double] = []
        private var size = 0
        var picture: Data { lock.lock(); defer { lock.unlock() }; return bytes }
        var seen: [Double] { lock.lock(); defer { lock.unlock() }; return times }
        var width: Int { lock.lock(); defer { lock.unlock() }; return size }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
            CVPixelBufferLockBaseAddress(frame, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            let row = CVPixelBufferGetBytesPerRow(frame)
            var data = Data()
            if let base = CVPixelBufferGetBaseAddress(frame) {
                data = Data(bytes: base, count: row * CVPixelBufferGetHeight(frame))
            }
            lock.lock(); bytes = data; times.append(time.seconds); size = CVPixelBufferGetWidth(frame); lock.unlock()
        }
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    func testTheRecordedPictureAndItsPaceAreUntouched() throws {
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        var configuration = ProgramConfiguration()
        configuration.room = room
        program.apply(configuration, shotFade: nil)
        var view = RoomViewChoice()
        view.separate = true
        view.mode = .justMe
        program.setRoomView(view) { _ in }
        let recorder = Frames()
        program.addSink(recorder)
        addTeardownBlock {
            program.stop()
            stage.stop()
        }
        stage.start(StageConfiguration(layout: StageLayout(showsContent: false, showsCamera: false), share: ShareTarget()))
        let end = Date().addingTimeInterval(10)
        while Date() < end, recorder.seen.isEmpty { wait(0.05) }
        wait(1)
        let before = recorder.picture
        XCTAssertFalse(before.isEmpty)
        func pace() -> Double {
            let from = recorder.seen.count, start = Date()
            wait(1)
            return Double(recorder.seen.count - from) / Date().timeIntervalSince(start)
        }
        let plain = pace()
        XCTAssertEqual(program.nextDrawn, 0)

        // Next holds a layout with nobody looking at it: nothing is drawn.
        view.next = .own("two")
        view.layouts = [RoomOwnLayout(id: "two", name: "Two", parts: [
            RoomLayoutPart(id: "me", role: .me, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5), shape: .rectangle),
        ])]
        program.setRoomView(view) { _ in }
        wait(0.3)
        XCTAssertEqual(program.nextDrawn, 0)

        let shown = Frames()
        program.addRoomNextSink(shown)
        wait(0.5)
        let from = program.nextDrawn, start = Date()
        let watched = pace()
        let perSecond = Double(program.nextDrawn - from) / Date().timeIntervalSince(start)
        XCTAssertGreaterThan(perSecond, 3)
        XCTAssertLessThan(perSecond, 12)
        XCTAssertEqual(shown.width, Int(ProgramCompositor.nextSize.width))
        XCTAssertEqual(recorder.picture, before, "the recorded picture, byte for byte")
        XCTAssertEqual(watched, plain, accuracy: plain * 0.2, "and as often")
        XCTAssertEqual(recorder.seen, recorder.seen.sorted())

        // Next emptied: nothing more is drawn.
        view.next = nil
        program.setRoomView(view) { _ in }
        wait(0.3)
        let stopped = program.nextDrawn
        wait(0.5)
        XCTAssertEqual(program.nextDrawn, stopped)
        program.removeRoomNextSink(shown)
    }

    private final class Upstream: StageFrameSource, StageLayerSource, StageScreenFeed {
        let outputSize = CGSize(width: 1920, height: 1080)
        let frameRate = 30
        func addSink(_ sink: StageFrameSink) {}
        func removeSink(_ sink: StageFrameSink) {}
        func addLayerSink(_ sink: StageLayerSink) {}
        func removeLayerSink(_ sink: StageLayerSink) {}
        func currentScreen() -> (image: CIImage, seq: UInt64)? { nil }
        func setScreenArrival(_ arrival: (() -> Void)?) {}
        func setScreenFastCapture(_ on: Bool) {}
    }

    private func buffer(_ colour: CIColor, leftOnly: Bool = false, format: OSType = kCVPixelFormatType_32BGRA) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, format, [kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]] as CFDictionary, &made)
        let out = try XCTUnwrap(made)
        let all = CGRect(x: 0, y: 0, width: 640, height: 360)
        let part = CGRect(x: 0, y: 0, width: leftOnly ? 320 : 640, height: 360)
        let image = CIImage(color: colour).cropped(to: part).composited(over: CIImage(color: .black).cropped(to: all))
        CIContext().render(image, to: out, bounds: all,
                           colorSpace: format == kCVPixelFormatType_32BGRA ? CGColorSpace(name: CGColorSpace.sRGB) : nil)
        return out
    }

    /// How much of the picture is the made-up camera\u{2019}s red.
    private func red(_ picture: Data) -> Int {
        var count = 0
        for i in stride(from: 0, to: picture.count - 3, by: 4) where picture[i + 2] > 200 && picture[i + 1] < 40 && picture[i] < 40 {
            count += 1
        }
        return count
    }

    /// Next\u{2019}s cutout is drawn with the mask the recording made; with none there, the camera is framed.
    func testNextDrawsTheCutoutTheRecordingHasAMaskFor() throws {
        func next(mask: CVPixelBuffer?) throws -> Int {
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
            func layout(_ id: String, _ rect: UnitRect) -> RoomOwnLayout {
                RoomOwnLayout(id: id, name: id, parts: [RoomLayoutPart(id: "me", role: .me, rect: rect, shape: .cutout)])
            }
            var view = RoomViewChoice()
            view.separate = true
            view.layouts = [layout("on", .full), layout("next", UnitRect(x: 0, y: 0, w: 0.9, h: 0.9))]
            view.mode = .own("on")
            view.next = .own("next")
            program.setRoomView(view) { _ in }
            let shown = Frames()
            program.addRoomNextSink(shown)
            let scene = LayerScene(shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0,
                                   bottomInset: 0, cutoutHeightFraction: 0, cutoutRightInset: 0), showsContent: false,
                                   showsCamera: true, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                                   background: "Normal", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil,
                                   cameraRect: nil, plateRect: nil, screenSourceSize: nil, cameraSourceSize: nil,
                                   cameraSourceRect: nil, whiteboardMode: false, marksPresent: false, alpha: "none")
            let camera = try buffer(CIColor(red: 1, green: 0, blue: 0))
            let stage = try buffer(.black)
            for tick in 0..<40 {
                let time = CMTime(value: CMTimeValue(tick), timescale: 30)
                program.stageDidRender(stage, at: time)
                program.stageDidCompose(StageLayerFrame(time: time, screen: nil, screenSeq: 0, marks: nil, camera: CameraRaw(camera),
                                                        cameraPTS: time, mask: nil, scene: scene, picture: .plain(camera), personMask: mask))
                wait(0.03)
            }
            XCTAssertGreaterThan(shown.width, 0)
            return red(shown.picture)
        }
        let framed = try next(mask: nil)
        let cut = try next(mask: try buffer(.white, leftOnly: true, format: kCVPixelFormatType_OneComponent8))
        XCTAssertGreaterThan(framed, 100_000)
        XCTAssertGreaterThan(cut, 20_000, "the person is there")
        XCTAssertLessThan(cut, framed * 3 / 4, "and only the person")
    }

    func testThePeopleOnAirAreNeverAskedForLess() {
        var demand = PeopleFeedRules.Demand()
        demand.onCamera = Array(1...40)
        demand.present = Set(demand.onCamera)
        demand.onAir = (1...9).map { .init(id: UInt32($0), height: 360) }
        demand.speakers = [1, 2]
        let extra = (10...30).map { PeopleFeedRules.Drawn(id: UInt32($0), height: 360) }
        let made = PeopleFeedRules.adding(extra, to: demand)
        let base = PeopleFeedRules.target(demand)
        let after = PeopleFeedRules.target(made)
        for wish in base {
            XCTAssertGreaterThanOrEqual(after.first { $0.id == wish.id }?.tier ?? .p90, wish.tier)
        }
        XCTAssertEqual(made.onAir, demand.onAir)
        XCTAssertFalse(made.previews.isEmpty)
    }
}
