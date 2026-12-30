import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Day 16, "Same as recording": what the recorder is given really comes out on the audience screen, through the real
/// Stage, program and projector renderer. No window is opened, no camera and no screen is captured.
final class RoomSameAsRecordingTests: XCTestCase {
    /// The recorder, noting when each picture came and how long after its Stage tick.
    private final class Recorder: StageOverlayFreeSink {
        private let lock = NSLock()
        private var last: CVPixelBuffer?
        private var came: TimeInterval = 0
        private var ages: [Double] = []
        var frame: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return last }
        var cameAt: TimeInterval { lock.lock(); defer { lock.unlock() }; return came }
        var sinceTick: [Double] { lock.lock(); defer { lock.unlock() }; return ages }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
            let age = CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), time))
            lock.lock(); last = frame; came = ProcessInfo.processInfo.systemUptime; ages.append(age); lock.unlock()
        }
    }

    private final class Shown {
        private let lock = NSLock()
        private var last: CVPixelBuffer?
        private var waits: [Double] = []
        var frame: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return last }
        var afterRecorder: [Double] { lock.lock(); defer { lock.unlock() }; return waits }
        func drew(_ buffer: CVPixelBuffer, after: Double) { lock.lock(); last = buffer; waits.append(after); lock.unlock() }
    }

    private let context = CIContext()

    private func pixel(_ buffer: CVPixelBuffer?, x: CGFloat, y: CGFloat) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 4)
        guard let buffer else { return out }
        let image = CIImage(cvPixelBuffer: buffer)
        context.render(image, toBitmap: &out, rowBytes: 4,
                       bounds: CGRect(x: image.extent.width * x, y: image.extent.height * y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return out
    }

    private func wait(_ seconds: TimeInterval = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    private func median(_ values: [Double]) -> Double { values.isEmpty ? .infinity : values.sorted()[values.count / 2] }

    private func room() -> Room {
        var facts = RoomFacts()
        facts.mode = .stage
        facts.ownerCameraOn = false
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        return room
    }

    func testTheAudienceSeesTheRecordingPictureWithoutDelayOfItsOwn() throws {
        let feed = PresentationFeed.shared
        feed.reset()
        feed.presenterHello()
        feed.offerFrame(CIImage(color: CIColor(red: 1, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 1496, height: 966)))

        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var configuration = ProgramConfiguration()
        configuration.room = room()
        var layout = StageLayoutRules.State()
        layout.screenOn = false
        configuration.shot = Shot(StageLayoutRules.design(layout.layout(cameras: ["room.you"])))
        program.apply(configuration, shotFade: nil)
        program.setRoomView(RoomViewChoice()) { _ in }

        // Before Record: nothing but the audience screen's tap asks the program for pictures.
        let tap = RoomRecordingTap()
        program.addSink(tap)
        let recorder = Recorder()
        program.addSink(recorder)
        let page = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        var content = RoomAudienceFeed.Content(key: "recording",
                                               under: CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: page))
        content.slots = [RoomAudienceFeed.Slot(rect: page, source: .recording, square: true)]
        content.recording = { tap.newest }
        let shown = Shown()
        let renderer = ProjectorRenderer(program: program)
        renderer.report = { _ in }
        renderer.onFrame = { buffer, _ in shown.drew(buffer, after: ProcessInfo.processInfo.systemUptime - recorder.cameAt) }
        addTeardownBlock {
            renderer.stop()
            RoomAudienceFeed.shared.content = nil
            program.stop()
            stage.stop()
            PresentationFeed.shared.reset()
        }
        RoomAudienceFeed.shared.content = content
        renderer.start()

        var share = ShareTarget()
        share.kind = .presentation
        stage.start(StageConfiguration(layout: StageLayout(showsContent: true, showsCamera: false), share: share))
        func magenta(_ p: [UInt8]) -> Bool { p[0] > 200 && p[1] < 60 && p[2] > 200 }
        self.wait { shown.afterRecorder.count > 45 && magenta(pixel(shown.frame, x: 0.4, y: 0.5)) }
        XCTAssertTrue(magenta(pixel(recorder.frame, x: 0.4, y: 0.5)), "the shared screen is in the recording")
        XCTAssertTrue(magenta(pixel(shown.frame, x: 0.4, y: 0.5)), "and on the audience screen")

        for place in [(0.4, 0.5), (0.002, 0.002), (0.997, 0.997)] {
            let out = pixel(shown.frame, x: place.0, y: place.1), was = pixel(recorder.frame, x: place.0, y: place.1)
            for channel in 0..<3 {
                XCTAssertEqual(Double(out[channel]), Double(was[channel]), accuracy: 6,
                               "the recording, to the corners, at \(place): \(out) \(was)")
            }
        }
        let tick = median(recorder.sinceTick), after = median(shown.afterRecorder)
        print(String(format: "Same as recording: %.1f ms from the Stage's tick to the recorder's picture, "
                     + "%.1f ms more to the audience screen's (medians of %d)", tick * 1000, after * 1000, shown.afterRecorder.count))
        XCTAssertLessThan(after, 0.1)
        XCTAssertTrue(tap.newest != nil)
    }

}
