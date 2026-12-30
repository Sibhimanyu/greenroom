import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Day 18: a separate recording layout reaches the recording only. What guests and helpers get, and what is recorded,
/// through the real Stage, program and meeting video switch. No window is opened, no camera and no screen is captured.
final class RoomGuestsPictureTests: XCTestCase {
    /// Keeps the frames it is given by their time.
    private class Taken: StageFrameSink {
        private let lock = NSLock()
        private var held: [Int64: CVPixelBuffer] = [:]
        private var order: [Int64] = []
        var newest: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return order.last.flatMap { held[$0] } }
        var frames: [Int64: CVPixelBuffer] { lock.lock(); defer { lock.unlock() }; return held }
        func drop() { lock.lock(); held = [:]; order = []; lock.unlock() }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
            let tick = CMTimeConvertScale(time, timescale: 1_000_000, method: .default).value
            lock.lock()
            if held[tick] == nil { order.append(tick) }
            held[tick] = frame
            if order.count > 4 { held[order.removeFirst()] = nil }
            lock.unlock()
        }
    }
    private final class Recorder: Taken, StageOverlayFreeSink {}
    /// What the direct line\u{2019}s sink and the meeting\u{2019}s program tap are.
    private final class Guest: Taken, StageViewerSink {}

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

    /// A grid of pixels, to tell two pictures apart.
    private func look(_ buffer: CVPixelBuffer?) -> [UInt8] {
        (0..<16).flatMap { x in (0..<9).flatMap { y in pixel(buffer, x: (CGFloat(x) + 0.5) / 16, y: (CGFloat(y) + 0.5) / 9) } }
    }

    private func differ(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).filter { abs(Int($0) - Int($1)) > 12 }.count }

    private func magenta(_ buffer: CVPixelBuffer?) -> Bool {
        let p = pixel(buffer, x: 0.4, y: 0.5)
        return p[0] > 200 && p[1] < 60 && p[2] > 200
    }

    private func wait(_ seconds: TimeInterval = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    private func settle() { RunLoop.current.run(until: Date().addingTimeInterval(1.2)) }

    private func room() -> Room {
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = false
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(members: [RoomMember(id: 7, name: "Noor", videoOn: false, isMyself: false)]),
                                  facts)
        room.showsCameraOff = true
        return room
    }

    private func started(screen: Bool) throws -> (StageCompositor, ProgramCompositor) {
        let feed = PresentationFeed.shared
        feed.reset()
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var configuration = ProgramConfiguration()
        configuration.room = room()
        var layout = StageLayoutRules.State()
        layout.screenOn = screen
        configuration.shot = Shot(StageLayoutRules.design(layout.layout(cameras: ["room.you"])))
        program.apply(configuration, shotFade: nil)
        program.setRoomView(RoomViewChoice()) { _ in }
        // `screen`: a laptop\u{2019}s picture is shared. Without it nothing is, and nothing of this Mac\u{2019}s is captured.
        var share = ShareTarget()
        share.kind = .nothing
        if screen {
            feed.presenterHello()
            feed.offerFrame(CIImage(color: CIColor(red: 1, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 1496, height: 966)))
            share.kind = .presentation
        }
        addTeardownBlock {
            program.stop()
            stage.stop()
            PresentationFeed.shared.setCards(StageCards())
            PresentationFeed.shared.reset()
        }
        stage.start(StageConfiguration(layout: StageLayout(showsContent: screen, showsCamera: false), share: share))
        return (stage, program)
    }

    private func separate(_ program: ProgramCompositor, _ on: Bool) {
        program.setRoomView(RoomViewChoice(mode: on ? .justMe : .auto, separate: on)) { _ in }
    }

    /// Without a layout of its own one buffer serves everyone; with one, guests keep my view; and back again.
    func testGuestsAndHelpersKeepMyViewWhileTheRecordingHasItsOwn() throws {
        let (_, program) = try started(screen: true)
        let recorder = Recorder(), guest = Guest(), helper = Taken(), tap = RoomRecordingTap()
        program.addSink(recorder)
        program.addSink(guest)
        program.addSink(tap)
        program.addMyViewSink(helper)

        func oneBuffer(_ when: String) {
            settle()
            let recorded = recorder.frames, sent = guest.frames
            let both = Set(recorded.keys).intersection(sent.keys)
            XCTAssertFalse(both.isEmpty, when)
            for tick in both { XCTAssertTrue(recorded[tick] === sent[tick], "\(when): the recorder\u{2019}s own buffer") }
            XCTAssertTrue(magenta(guest.newest), when)
        }
        wait { magenta(guest.newest) && magenta(recorder.newest) && magenta(helper.newest) }
        oneBuffer("before")
        let plain = look(guest.newest)

        separate(program, true)
        wait { !magenta(recorder.newest) }
        settle()
        XCTAssertFalse(magenta(recorder.newest), "the recording has its own layout")
        XCTAssertFalse(magenta(tap.newest), "and Same as recording shows it")
        XCTAssertTrue(magenta(guest.newest), "guests keep my view")
        XCTAssertTrue(magenta(helper.newest), "and so do helpers")
        XCTAssertLessThan(differ(plain, look(guest.newest)), 12, "which has not moved")

        separate(program, false)
        wait { magenta(recorder.newest) }
        oneBuffer("after")
    }

    /// The meeting\u{2019}s video carries the picture: with a shared screen in my video, and with a question up and nothing
    /// shared.
    func testTheCallIsSentMyViewInItsVideo() throws {
        for screen in [true, false] {
            let (_, program) = try started(screen: screen)
            let recorder = Recorder(), call = Taken(), direct = Guest()
            program.addSink(recorder)
            program.addSink(direct)
            let video = MeetingVideoSwitch(plain: StageTestPattern())
            video.addSink(call)
            var state = ShareDeliveryRules.State()
            state.inMeeting = true
            if screen {
                state.delivery = .inMyVideo
                state.sharesNothing = false
            } else {
                state.showsScene = true
            }
            video.configure(state: state, program: program)
            addTeardownBlock { video.stop() }

            // The program\u{2019}s frames, not the plain camera\u{2019}s.
            wait { video.carriesProgram && direct.newest != nil && call.newest != nil }
            settle()
            XCTAssertLessThan(differ(look(recorder.newest), look(call.newest)), 12, "screen \(screen): one layout")
            XCTAssertEqual(magenta(call.newest), screen, "the screen is in the picture only when shared")
            let before = look(call.newest)

            separate(program, true)
            wait { differ(look(recorder.newest), before) > 40 }
            settle()
            XCTAssertGreaterThan(differ(look(recorder.newest), before), 40, "screen \(screen): the recording moved")
            XCTAssertLessThan(differ(before, look(call.newest)), 12, "screen \(screen): the call did not")
            XCTAssertLessThan(differ(before, look(direct.newest)), 12, "screen \(screen): nor the direct guests")

            // A question goes up over both, each with its own layout under it.
            let recorded = look(recorder.newest), sent = look(call.newest)
            let cards = RoomOverlay()
            program.cards = cards
            cards.set(RoomOverlayRules.Show(question: .init(text: "When does the next one start?", name: "Ravi")),
                      reduced: true, at: ProcessInfo.processInfo.systemUptime)
            wait { differ(look(recorder.newest), recorded) > 20 && differ(look(call.newest), sent) > 20 }
            settle()
            XCTAssertGreaterThan(differ(look(recorder.newest), recorded), 20, "screen \(screen): the card is recorded")
            XCTAssertGreaterThan(differ(look(call.newest), sent), 20, "screen \(screen): and sent")
            XCTAssertGreaterThan(differ(look(call.newest), look(recorder.newest)), 40, "screen \(screen): over my view")
            XCTAssertLessThan(differ(look(call.newest), look(direct.newest)), 12, "screen \(screen)")

            video.stop()
            program.stop()
        }
    }
}
