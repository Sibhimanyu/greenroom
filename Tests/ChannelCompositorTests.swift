import CoreImage
import CoreMedia
import CoreVideo
import XCTest

// Spec: studio-recording R96 (a share plate that was let go does not draw its old picture when it is picked up again)
final class ChannelCompositorTests: XCTestCase {
    private final class FakeStage: StageLayerSource {
        var sinks: [StageLayerSink] = []
        func addLayerSink(_ sink: StageLayerSink) { sinks.append(sink) }
        func removeLayerSink(_ sink: StageLayerSink) { sinks.removeAll { $0 === sink } }
    }

    private final class Catch: StageFrameSink {
        let lock = NSLock()
        private var n = 0
        var count: Int { lock.lock(); defer { lock.unlock() }; return n }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.lock(); n += 1; lock.unlock() }
    }

    private func layerFrame(screen: CIImage?) -> StageLayerFrame {
        let scene = LayerScene(scene: StageScene(), contentRect: nil, cameraRect: nil, screenSize: screen?.extent.size,
                               cameraSize: nil, whiteboardMode: false, marksPresent: false, canvas: CGSize(width: 1920, height: 1080))
        return StageLayerFrame(time: CMClockGetTime(CMClockGetHostTimeClock()), screen: screen, screenSeq: 1, marks: nil,
                               camera: nil, cameraPTS: nil, mask: nil, scene: scene)
    }

    private func wait(_ seconds: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    // MARK: Paced by the sender (Greenroom Rooms)

    private final class Keep: StageFrameSink {
        let lock = NSLock()
        private var all: [CVPixelBuffer] = []
        var frames: [CVPixelBuffer] { lock.lock(); defer { lock.unlock() }; return all }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.lock(); all.append(frame); lock.unlock() }
    }

    /// A made-up camera picture: a checker of fine squares, so a soft or jagged scale shows up.
    private func camera(_ width: Int = 1280, _ height: Int = 720, stamp: Int64 = 1, on frame: inout StageLayerFrame) {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let v: UInt8 = (x / 5 + y / 7) % 2 == 0 ? 220 : 40
                for c in 0..<3 { base[y * row + x * 4 + c] = y < height / 2 ? v : 230 - v / 2 }
                base[y * row + x * 4 + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        frame.camera = CameraRaw(buffer)
        frame.picture = .plain(buffer)
        frame.cameraPTS = CMTime(value: stamp, timescale: 30)
    }

    private func pacedCamera() -> (FakeStage, ChannelCompositor, Keep, StageLayerFrame) {
        let stage = FakeStage()
        let compositor = ChannelCompositor(kind: .cameraOnly, upstream: stage)
        let out = Keep()
        compositor.setPaced(true)
        compositor.addSink(out)
        compositor.drawNow(fitting: small, again: false)   // the sender\u{2019}s first ask picks the feed up
        var frame = layerFrame(screen: nil)
        camera(on: &frame)
        compositor.stageDidCompose(frame)
        return (stage, compositor, out, frame)
    }

    private let small = CGSize(width: 640, height: 480)
    private func size(_ b: CVPixelBuffer) -> CGSize { CGSize(width: CVPixelBufferGetWidth(b), height: CVPixelBufferGetHeight(b)) }

    func testPacedDrawsOnlyWhenAskedAndThePictureIsThereOnReturn() {
        let (_, compositor, out, frame) = pacedCamera()
        defer { compositor.stop() }
        wait(0.3) { !out.frames.isEmpty }
        XCTAssertEqual(out.frames.count, 0, "no timer of its own: nothing is drawn while nothing is sent")
        compositor.drawNow(fitting: small, again: false)
        XCTAssertEqual(out.frames.count, 1, "the first picture comes at once")
        XCTAssertEqual(out.frames.last.map(size), CGSize(width: 640, height: 360), "the size the picture has inside 640x480")
        compositor.drawNow(fitting: small, again: false)
        XCTAssertEqual(out.frames.count, 1, "nothing new, nothing drawn")
        var next = frame
        next.cameraPTS = CMTime(value: 2, timescale: 30)
        compositor.stageDidCompose(next)
        compositor.drawNow(fitting: small, again: false)
        XCTAssertEqual(out.frames.count, 2)
        compositor.drawNow(fitting: small, again: true)
        XCTAssertEqual(out.frames.count, 3)
    }

    func testABiggerRequestIsFollowedAtOnceAndNothingIsDrawnLargerThanItIsComposed() {
        let (_, compositor, out, _) = pacedCamera()
        defer { compositor.stop() }
        compositor.drawNow(fitting: small, again: false)
        compositor.drawNow(fitting: CGSize(width: 1280, height: 720), again: false)
        XCTAssertEqual(out.frames.last.map(size), CGSize(width: 1280, height: 720))
        compositor.drawNow(fitting: CGSize(width: 3840, height: 2160), again: false)
        XCTAssertEqual(out.frames.last.map(size), DirectorRules.programSize)
        XCTAssertEqual(out.frames.count, 3)
    }

    func testARestingPictureHoldsNoFeedAndSaysWhenItHasNothingNewYet() {
        let (stage, compositor, out, frame) = pacedCamera()
        defer { compositor.stop() }
        compositor.drawNow(fitting: small, again: false)
        compositor.rest()
        XCTAssertTrue(stage.sinks.isEmpty, "nothing is sent: the camera is nobody\u{2019}s here")
        compositor.stageDidCompose(frame)
        XCTAssertFalse(compositor.drawNow(fitting: small, again: false), "not the picture from before the rest")
        XCTAssertEqual(stage.sinks.count, 1, "picked up at the first ask")
        XCTAssertFalse(compositor.drawNow(fitting: small, again: true))
        XCTAssertEqual(out.frames.count, 1)
        compositor.stageDidCompose(frame)
        XCTAssertTrue(compositor.drawNow(fitting: small, again: false))
        XCTAssertEqual(out.frames.count, 2)
        compositor.rest()
        _ = compositor.drawNow(fitting: small, again: false)
        wait(ChannelCompositor.wakeAtMostSeconds + 0.1) { false }
        XCTAssertTrue(compositor.drawNow(fitting: small, again: false), "a Stage that says nothing holds no send back for ever")
    }

    /// Blur\u{2019}s first picture took longer than a second: "Camera off" is not sent for a camera that is on its way.
    func testACameraOnItsWayIsNotSentAsOff() {
        let (_, compositor, out, frame) = pacedCamera()
        defer { compositor.stop() }
        compositor.rest()
        _ = compositor.drawNow(fitting: small, again: false)
        let before = out.frames.count
        var coming = layerFrame(screen: nil)
        coming.cameraAwaited = true
        compositor.stageDidCompose(coming)
        wait(ChannelCompositor.wakeSeconds + 0.2) { false }
        XCTAssertFalse(compositor.drawNow(fitting: small, again: false))
        XCTAssertEqual(out.frames.count, before)
        compositor.stageDidCompose(frame)
        XCTAssertTrue(compositor.drawNow(fitting: small, again: false))
        XCTAssertEqual(out.frames.count, before + 1)
    }

    func testItsOwnClockComesBackWhenTheSenderLetsGo() {
        let (_, compositor, out, _) = pacedCamera()
        defer { compositor.stop() }
        compositor.setPaced(false)
        wait(2) { !out.frames.isEmpty }
        XCTAssertEqual(out.frames.last.map(size), DirectorRules.programSize)
    }

    /// The Y plane Zoom would be handed for `picture`.
    private func sent(_ picture: CVPixelBuffer, _ width: Int, _ height: Int) -> [UInt8] {
        let converter = I420Converter(sourceWidth: CVPixelBufferGetWidth(picture), sourceHeight: CVPixelBufferGetHeight(picture),
                                      width: width, height: height)
        let bytes = converter.convert(picture, sequence: 1)!.assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: bytes, count: width * height))
    }

    /// Drawn at the sender's size against drawn whole and scaled by the sender, for one camera picture, two side by
    /// side, a question card on it and a camera that is off.
    func testTheSmallDrawGivesZoomTheSamePicture() {
        let second: CVPixelBuffer = { var f = layerFrame(screen: nil); camera(640, 480, on: &f); return f.picture!.asMade! }()
        for (name, two, card, off) in [("one camera", false, false, false), ("two cameras", true, false, false),
                                       ("a question", false, true, false), ("camera off", false, false, true)] {
            var drawn: [CVPixelBuffer] = []
            for paced in [false, true] {
                let stage = FakeStage()
                let compositor = ChannelCompositor(kind: .cameraOnly, upstream: stage)
                if two { compositor.setArrangement(CameraArrangement.sideBySide); compositor.offerCamera2(second) }
                if card {
                    compositor.cardDrawing = RoomPlateCards(sequence: { 1 }, over: {
                        CIImage(color: .red).cropped(to: CGRect(x: 100, y: 60, width: 800, height: 200)).composited(over: $0) })
                }
                let out = Keep()
                compositor.setPaced(paced)
                compositor.addSink(out)
                var frame = layerFrame(screen: nil)
                if !off { camera(on: &frame) }
                if two { compositor.offerCamera2(second) }
                if paced { compositor.drawNow(fitting: small, again: false) }
                compositor.stageDidCompose(frame)
                if paced {
                    // A camera that is off is waited for first, in case it is only slow.
                    wait(ChannelCompositor.wakeSeconds * 2) { compositor.drawNow(fitting: small, again: false) }
                } else { wait(2) { !out.frames.isEmpty } }
                if let picture = out.frames.first { drawn.append(picture) }
                compositor.stop()
            }
            guard drawn.count == 2 else { XCTFail("\(name): not drawn"); continue }
            XCTAssertEqual(size(drawn[1]), CGSize(width: 640, height: 360), name)
            let whole = sent(drawn[0], 640, 480), direct = sent(drawn[1], 640, 480)
            let difference = zip(whole, direct).map { abs(Int($0) - Int($1)) }
            XCTAssertLessThan(Double(difference.reduce(0, +)) / Double(difference.count), 1.0, "\(name): mean difference")
            // The picture's first and last rows and columns (it sits 60 rows down): no dark line along an edge.
            for y in [60, 419] { XCTAssertLessThan(difference[(y * 640)..<((y + 1) * 640)].reduce(0, +) / 640, 8, "\(name): row \(y)") }
            for x in [0, 639] { XCTAssertLessThan((60..<420).reduce(0) { $0 + difference[$1 * 640 + x] } / 360, 8, "\(name): column \(x)") }
        }
    }

    func testTheSwitchPacesThePlainCameraAndDrawsItAfreshAfterTheProgram() {
        let (_, compositor, _, _) = pacedCamera()
        let feed = MeetingVideoSwitch(plain: compositor)
        let out = Keep()
        let program = StageTestSource()
        feed.addSink(out)
        defer { feed.stop(); feed.removeSink(out); compositor.stop() }
        feed.drawNow(fitting: small, again: false)
        let first = out.frames.count
        XCTAssertGreaterThan(first, 0, "the sender's ask reaches the plain camera")
        feed.configure(state: ShareDeliveryRules.State(delivery: .inMyVideo, session: .meeting, sharesNothing: false,
                                                       cameraOff: false, inMeeting: true), program: program)
        program.send()
        XCTAssertTrue(feed.carriesProgram)
        let carried = out.frames.count
        feed.drawNow(fitting: small, again: false)
        XCTAssertEqual(out.frames.count, carried, "the plain camera is not drawn while the program goes out")
        feed.configure(state: ShareDeliveryRules.State(), program: nil)
        feed.drawNow(fitting: small, again: false)
        XCTAssertEqual(out.frames.count, carried + 1, "back at once, though the camera has not moved")
    }

    private final class StageTestSource: StageFrameSource {
        private var sinks: [StageFrameSink] = []
        var outputSize: CGSize { DirectorRules.programSize }
        var frameRate: Int { 30 }
        func addSink(_ sink: StageFrameSink) { sinks.append(sink) }
        func removeSink(_ sink: StageFrameSink) { sinks.removeAll { $0 === sink } }
        func send() {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &made)
            sinks.forEach { $0.stageDidRender(made!, at: .zero) }
        }
    }

    func testAPlateLetGoDoesNotDrawItsOldScreenWhenPickedUpAgain() {
        let stage = FakeStage()
        let plate = ChannelCompositor(kind: .sharePlate, upstream: stage)
        let first = Catch()
        plate.addSink(first)
        plate.stageDidCompose(layerFrame(screen: CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600))))
        wait(2) { first.count > 0 }
        XCTAssertGreaterThan(first.count, 0, "the screen was drawn while it was shared")

        plate.removeSink(first)   // the share ended: nothing is attached any more
        let second = Catch()
        plate.addSink(second)     // the next share starts; the Stage has not said anything yet
        wait(0.6) { second.count > 0 }
        XCTAssertEqual(second.count, 0, "the old window's picture must not go out as the new share's first frame")
    }
}
