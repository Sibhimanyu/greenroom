import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Day 12: a laptop's screen is really drawn, with and without a call. The presenter's frame goes in where the link
/// puts it (`PresentationFeed.offerFrame`) and comes out of the real Stage and program: your view, the recording and
/// the screen the audience is shown. No camera is opened and no screen is captured.
final class RoomLaptopPictureTests: XCTestCase {
    private class Catch: StageFrameSink {
        private let lock = NSLock()
        private var last: CVPixelBuffer?
        var frame: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return last }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.lock(); last = frame; lock.unlock() }
    }

    /// What the recorder is: a sink that takes the picture without chat.
    private final class Recording: Catch, StageOverlayFreeSink {}

    private final class Words {
        private let lock = NSLock()
        private var said = ""
        var sentence: String {
            get { lock.lock(); defer { lock.unlock() }; return said }
            set { lock.lock(); said = newValue; lock.unlock() }
        }
    }

    private let context = CIContext()

    /// The laptop's screen is plain magenta: nothing else in a room is.
    private func isMagenta(_ image: CIImage?) -> Bool {
        guard let image, !image.extent.isEmpty else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        // The middle of the picture: the screen's place in every layout with a screen.
        context.render(image, toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: image.extent.width * 0.4, y: image.extent.midY, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixel[0] > 200 && pixel[1] < 60 && pixel[2] > 200
    }

    private func isMagenta(_ buffer: CVPixelBuffer?) -> Bool { isMagenta(buffer.map { CIImage(cvPixelBuffer: $0) }) }

    private func wait(_ seconds: TimeInterval = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    private func room(call: Bool) -> Room {
        var facts = RoomFacts()
        facts.mode = call ? .meeting : .stage
        facts.ownerCameraOn = false
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        let reading = call ? RoomReading(members: [RoomMember(id: 7, name: "Noor", videoOn: false, isMyself: false)]) : RoomReading()
        var room = RoomRules.make(reading, facts)
        room.showsCameraOff = true
        return room
    }

    /// What the coordinator tells the Stage (`stageLayout`, `makeStageConfiguration`): content whenever something is shared.
    private func configuration(_ kind: ShareTarget.Kind) -> StageConfiguration {
        var share = ShareTarget()
        share.kind = kind
        return StageConfiguration(layout: StageLayout(showsContent: !share.sharesNothing, showsCamera: false), share: share)
    }

    private func check(call: Bool) throws {
        let feed = PresentationFeed.shared
        feed.reset()
        addTeardownBlock { PresentationFeed.shared.reset() }
        feed.presenterHello()
        feed.offerFrame(CIImage(color: CIColor(red: 1, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 1496, height: 966)))

        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var configuration = ProgramConfiguration()
        configuration.room = room(call: call)
        // In a call the call's own scene is the shot; alone it is the Stage's layout.
        var layout = StageLayoutRules.State()
        layout.screenOn = false
        configuration.shot = call ? .activeSpeaker : Shot(StageLayoutRules.design(layout.layout(cameras: ["room.you"])))
        program.apply(configuration, shotFade: nil)

        let words = Words()
        var view = RoomViewChoice()
        view.laptop = "Maya"
        program.setRoomView(view) { words.sentence = $0.sentence }

        let recording = Recording(), mine = Catch()
        program.addSink(recording)
        program.addMyViewSink(mine)
        addTeardownBlock {
            program.stop()
            stage.stop()
        }

        // Nothing shared, as in the report: the picture has arrived and no one draws it.
        stage.start(self.configuration(.nothing))
        wait { recording.frame != nil && mine.frame != nil }
        XCTAssertNotNil(recording.frame)
        XCTAssertFalse(isMagenta(recording.frame), "not shared: not drawn")
        XCTAssertNil(program.projectorScreen())

        stage.update(self.configuration(.presentation))
        wait { isMagenta(recording.frame) && isMagenta(mine.frame) && words.sentence.contains("Maya") }
        XCTAssertTrue(isMagenta(mine.frame), "your view")
        XCTAssertTrue(isMagenta(recording.frame), "the recording")
        XCTAssertTrue(isMagenta(program.projectorScreen()), "the audience screen")
        XCTAssertEqual(words.sentence, "Showing Maya\u{2019}s screen")
    }

    func testDrawnAndNamedWithoutACall() throws { try check(call: false) }

    func testDrawnAndNamedInACall() throws { try check(call: true) }
}
