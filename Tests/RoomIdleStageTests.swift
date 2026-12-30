import CoreImage
import CoreMedia
import CoreVideo
import Vision
import XCTest

/// Night 3: nothing is drawn or worked out for a picture nobody takes, and it is all back at once when somebody does.
/// A phone-backed camera fed with made-up pictures: no camera is opened and no screen is captured.
final class RoomIdleStageTests: XCTestCase {
    private final class Pixels: StageFrameSink {
        private let lock = NSLock()
        private var kept: CVPixelBuffer?
        var frame: CVPixelBuffer? { lock.withLock { kept } }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.withLock { kept = frame } }
    }

    private final class Layers: StageLayerSink {
        private let lock = NSLock()
        private var seen: [(camera: Bool, look: Bool, mask: Bool)] = []
        /// Ticks that had the camera in them.
        var withCamera: [(camera: Bool, look: Bool, mask: Bool)] { lock.withLock { seen.filter(\.camera) } }
        var all: Int { lock.withLock { seen.count } }
        func stageDidCompose(_ frame: StageLayerFrame) {
            lock.withLock { seen.append((frame.camera != nil, frame.picture?.hasLook == true, frame.personMask != nil)) }
        }
    }

    private var feeding: Timer?

    override func tearDown() {
        feeding?.invalidate()
        PhoneCameraFeed.shared.setRoute(.nobody)
        super.tearDown()
    }

    private static func picture(width: Int = 640, height: Int = 360) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!, row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width { line[x] = 0xFF00_0000 | UInt32((x / 3) & 0xFF) << 16 | UInt32((y / 2) & 0xFF) << 8 | 0x60 }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func wait(_ seconds: TimeInterval = 15, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func run(_ seconds: TimeInterval) { wait(seconds) { false } }

    private func feed() {
        let frame = Self.picture()
        PhoneCameraFeed.shared.setRoute(.stage)
        feeding = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in PhoneCameraFeed.shared.send(frame) }
    }

    private func configuration(_ uid: String = Camera2Rules.wifiPhoneUID, look: CameraBackground = .blur,
                               cutout: Bool = false) -> StageConfiguration {
        var share = ShareTarget()
        share.kind = .nothing
        var out = StageConfiguration(layout: StageLayout(showsContent: false, showsCamera: true), share: share,
                                     cameraBackground: look, cameraUIDs: [uid])
        out.wantsPersonMask = cutout
        return out
    }

    private func stage(_ configuration: StageConfiguration, idles: Bool = true) throws -> StageCompositor {
        let stage = try XCTUnwrap(StageCompositor(size: CGSize(width: 640, height: 360)))
        stage.idlesWhenUnseen = idles
        stage.start(configuration)
        addTeardownBlock { stage.stop() }
        return stage
    }

    private func age(_ stage: StageCompositor) -> TimeInterval { stage.cameraFreshness.freshestAge ?? .infinity }

    func testOnlySinksThatReadThePictureHaveItDrawn() throws {
        XCTAssertFalse(StageSinkList.readsPictures([StageFrameProbe()]))
        let stage = try XCTUnwrap(StageCompositor())
        let program: StageFrameSink = try XCTUnwrap(ProgramCompositor(upstream: stage))
        XCTAssertFalse(StageSinkList.readsPictures([program, StageFrameProbe()]))
        XCTAssertTrue(StageSinkList.readsPictures([program, Pixels()]))
        XCTAssertTrue(StageSinkList.readsPictures([StagePreviewSink()]))
    }

    /// A call starting, a recording starting, the window shown again: each adds a layer sink (the call's picture, the
    /// recorder, the program). The first tick with a camera in it already has the look and the mask.
    func testComingBackTheFirstPictureHasItsLook() throws {
        let stage = try stage(configuration(cutout: true))
        let probe = StageFrameProbe()
        stage.addSink(probe)
        feed()
        wait { probe.hasFrame && self.age(stage) < 0.5 }
        XCTAssertTrue(probe.hasFrame, "the clock still ticks")
        XCTAssertFalse(stage.camerasAreSeen(), "a clock sink takes no picture")
        run(0.4)
        XCTAssertLessThan(age(stage), 0.5, "the camera still counts as sending")

        let layers = Layers()
        stage.addLayerSink(layers)
        XCTAssertTrue(stage.camerasAreSeen())
        wait { layers.withCamera.count >= 3 }
        let first = try XCTUnwrap(layers.withCamera.first)
        XCTAssertTrue(first.look, "never a picture without its blur")
        XCTAssertEqual(layers.withCamera.count, layers.all, "no tick went out without the camera")
    }

    /// Chosen while nobody looked: the cutout and the look are on the first picture seen, and so is a new camera's.
    func testChosenWhileUnseenIsThereOnReturn() throws {
        let stage = try stage(configuration(look: .normal))
        feed()
        wait { self.age(stage) < 0.5 }
        stage.update(configuration(Camera2Rules.wifiDeviceUID("other"), look: .blur, cutout: true))
        run(0.5)
        XCTAssertFalse(stage.camerasAreSeen())
        let layers = Layers()
        stage.addLayerSink(layers)
        wait { !layers.withCamera.isEmpty }
        let first = try XCTUnwrap(layers.withCamera.first)
        XCTAssertTrue(first.look)
    }

    /// The people windows, the audience screen and the camera director ask for the frame itself: they are never given
    /// nothing, and asking keeps the person finding on.
    func testAskingForTheFrameKeepsItWorkedOn() throws {
        let stage = try stage(configuration())
        feed()
        wait { self.age(stage) < 0.5 }
        XCTAssertFalse(stage.camerasAreSeen())
        XCTAssertNotNil(stage.latestCameraRaw(slot: 0))
        XCTAssertTrue(stage.camerasAreSeen())
        run(0.3)
        XCTAssertNotNil(stage.latestCameraRaw(slot: 0))
        run(StageCompositor.rawReaderSeconds + 0.3)
        XCTAssertFalse(stage.camerasAreSeen(), "nobody asked any more")
        XCTAssertNotNil(stage.latestCameraRaw(slot: 0), "and the next one to ask still gets the camera")
    }

    /// The Gallery, My screen and the audience screen: with a background chosen, never the camera as it is.
    func testThePictureHandedOutHasItsBackgroundOrThereIsNone() throws {
        let plain = try stage(configuration(look: .normal))
        feed()
        wait { plain.latestCameraPicture(slot: 0) != nil }
        let raw = try XCTUnwrap(plain.latestCameraRaw(slot: 0)).forDirectorMeasuring()
        XCTAssertTrue(plain.latestCameraPicture(slot: 0) === raw, "no background: the frame itself, nothing drawn")

        plain.update(configuration(look: .blur))
        run(0.1)
        wait { plain.latestCameraPicture(slot: 0) != nil }
        let picture = try XCTUnwrap(plain.latestCameraPicture(slot: 0))
        XCTAssertFalse(picture === plain.latestCameraRaw(slot: 0)?.forDirectorMeasuring())
        XCTAssertEqual(CVPixelBufferGetWidth(picture), CVPixelBufferGetWidth(raw))
        XCTAssertNotEqual(Self.row(picture), Self.row(raw), "it is blurred")
    }

    private static func row(_ buffer: CVPixelBuffer) -> [UInt32] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let line = CVPixelBufferGetBaseAddress(buffer)!.advanced(by: 180 * CVPixelBufferGetBytesPerRow(buffer))
        return (0..<600).map { line.assumingMemoryBound(to: UInt32.self)[$0] }
    }

    /// A publisher nobody gave a question (the second camera\u{2019}s outside Greenroom Rooms) is always worked on.
    func testACameraNobodyToldOtherwiseIsAlwaysWorkedOn() {
        let publisher = CutoutPublisher(phoneSlot: 0, uid: Camera2Rules.wifiPhoneUID)
        publisher.setWantsPersonMask(true)
        let got = expectation(description: "a worked frame")
        got.assertForOverFulfill = false
        publisher.onFrame = { _ in got.fulfill() }
        publisher.submit(Self.picture())
        wait(for: [got], timeout: 15)
    }

    // MARK: The call\u{2019}s camera picture rests while nothing is sent

    /// Blur\u{2019}s model is loaded once a process, which can take seconds on a busy Mac. A room has it loaded as it opens;
    /// here it is loaded first, so the times below are the picture\u{2019}s own.
    override class func setUp() {
        super.setUp()
        try? VNSequenceRequestHandler().perform([VNGeneratePersonSegmentationRequest()], on: picture())
    }

    private static func solid(_ bgra: UInt32) -> CVPixelBuffer {
        let buffer = picture()
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!, row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<360 {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt32.self)
            for x in 0..<640 { line[x] = bgra }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private final class Sent: StageFrameSink {
        private let lock = NSLock()
        private var all: [CVPixelBuffer] = []
        var frames: [CVPixelBuffer] { lock.withLock { all } }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.withLock { all.append(frame) } }
    }

    /// Red, green and blue at a point (in 0...1 from the top left).
    private func colour(_ buffer: CVPixelBuffer, _ x: Double = 0.5, _ y: Double = 0.5) -> (r: Int, g: Int, b: Int) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let p = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            + Int(y * Double(CVPixelBufferGetHeight(buffer))) * row + Int(x * Double(CVPixelBufferGetWidth(buffer))) * 4
        return (Int(p[2]), Int(p[1]), Int(p[0]))
    }

    private var sending = solid(0xFFC0_2020)   // red

    private func feedSending() {
        PhoneCameraFeed.shared.setRoute(.stage)
        feeding = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            if let frame = self?.sending { PhoneCameraFeed.shared.send(frame) }
        }
    }

    /// As the sender\u{2019}s timer asks: every 30th of a second until there is a picture. The picture, and how long it took.
    private func firstSent(_ call: ChannelCompositor, _ out: Sent, file: StaticString = #filePath, line: UInt = #line) throws -> CVPixelBuffer {
        let before = out.frames.count, began = Date()
        var asked = 0
        while asked < 60 {
            asked += 1
            if call.drawNow(fitting: CGSize(width: 640, height: 360), again: false) { break }
            XCTAssertEqual(out.frames.count, before, "nothing goes out before the new picture", file: file, line: line)
            run(1.0 / 30)
        }
        print(String(format: "first picture after %d asks, %.0f ms", asked, -began.timeIntervalSinceNow * 1000))
        XCTAssertLessThan(-began.timeIntervalSinceNow, ChannelCompositor.wakeSeconds, "not late", file: file, line: line)
        return try XCTUnwrap(out.frames.count > before ? out.frames[before] : nil, "no picture", file: file, line: line)
    }

    private func call(_ stage: StageCompositor) -> (ChannelCompositor, Sent) {
        let call = ChannelCompositor(kind: .cameraOnly, upstream: stage)
        let out = Sent()
        call.setPaced(true)
        call.addSink(out)
        addTeardownBlock { call.stop() }
        return (call, out)
    }

    /// Video off or a call just joined, then video on: the camera is left alone until Zoom asks, and the first picture
    /// sent is the camera as it is now, never black, never the one from before.
    func testTheCallsCameraRestsWhileNothingIsSentAndComesBackFresh() throws {
        let stage = try stage(configuration(look: .blur))
        stage.addSink(StageFrameProbe())
        feedSending()
        wait { self.age(stage) < 0.5 }
        let (call, out) = call(stage)
        run(0.3)
        XCTAssertFalse(stage.camerasAreSeen(), "joined, nothing sent yet")
        let first = colour(try firstSent(call, out))
        XCTAssertTrue(first.r > 150 && first.g < 80, "the camera: \(first)")

        call.rest()   // video off
        XCTAssertFalse(stage.camerasAreSeen())
        sending = Self.solid(0xFF20_C020)   // green
        run(0.5)
        let again = colour(try firstSent(call, out))
        XCTAssertTrue(again.g > 150 && again.r < 80, "as it is now: \(again)")
    }

    func testACameraChangedWhileResting() throws {
        let stage = try stage(configuration(look: .normal))
        stage.addSink(StageFrameProbe())
        feedSending()
        let (call, out) = call(stage)
        _ = try firstSent(call, out)
        call.rest()
        sending = Self.solid(0xFF20_20C0)   // blue
        stage.update(configuration(Camera2Rules.wifiDeviceUID("other"), look: .blur))
        run(0.6)
        XCTAssertFalse(stage.camerasAreSeen())
        let first = colour(try firstSent(call, out))
        XCTAssertTrue(first.b > 150 && first.r < 80, "the new camera: \(first)")
    }

    func testASecondCameraAddedWhileRestingIsInTheFirstPicture() throws {
        let stage = try stage(configuration(look: .normal))
        stage.addSink(StageFrameProbe())
        feedSending()
        wait { self.age(stage) < 0.5 }
        let (call, out) = call(stage)
        call.setArrangement(.sideBySide)
        run(0.3)
        call.offerCamera2(Self.solid(0xFF20_C020))
        let first = try firstSent(call, out)
        let left = colour(first, 0.25), right = colour(first, 0.75)
        XCTAssertTrue(left.r > 150 && right.g > 150, "both cameras: \(left) \(right)")
    }

    // MARK: The second camera rests too

    /// The real adapter and publisher, fed by hand: no camera is opened.
    private final class HandFedSecond: SecondCameraOpener {
        let publisher = CutoutPublisher(phoneSlot: 0, uid: "second")
        func open(uid: String, wantsPersonMask: Bool) -> SecondCameraOpening {
            publisher.setWantsPersonMask(wantsPersonMask)
            return .opened(DeviceSecondCameraCapture(publisher))
        }
    }

    /// The call\u{2019}s camera picture: it takes the picture alone. What it is handed says whether the second was worked on.
    private final class Handed: SecondCameraTarget {
        private let lock = NSLock()
        private var all: [Bool] = []   // true: worked on
        var worked: Int { lock.withLock { all.filter { $0 }.count } }
        var rested: Int { lock.withLock { all.filter { !$0 }.count } }
        func offerSecondCamera(_ buffer: CVPixelBuffer, mask: CVPixelBuffer?) { lock.withLock { all.append(true) } }
        func offerRestingSecondCamera(_ buffer: CVPixelBuffer) { lock.withLock { all.append(false) } }
        func clearSecondCamera() {}
    }

    /// As the recorder reads the program: each frame\u{2019}s second camera and its mask.
    private final class Recorded: StageLayerSink {
        private let lock = NSLock()
        private var all: [(second: Bool, mask: Bool)] = []
        var frames: [(second: Bool, mask: Bool)] { lock.withLock { all } }
        func stageDidCompose(_ frame: StageLayerFrame) {
            lock.withLock { all.append((frame.camera2 != nil, frame.camera2Mask != nil)) }
        }
    }

    private struct SecondRig {
        let stage: StageCompositor, program: ProgramCompositor, camera: SecondCamera, handed: Handed
    }

    /// Two cameras in a room with a cutout drawn, nobody looking: the program is on no screen and records nothing.
    private func secondRig() throws -> SecondRig {
        let stage = try stage(configuration(look: .normal))
        stage.addSink(StageFrameProbe())
        feed()
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var settings = ProgramConfiguration()
        settings.arrangement = .sideBySide
        program.apply(settings, shotFade: nil)
        let opener = HandFedSecond(), handed = Handed()
        let camera = SecondCamera(opener: opener, log: { _ in })
        camera.restsWhenUnseen = true
        camera.setWantsPersonMask(true)
        camera.update(plan: .two(.sideBySide), source: .device("second"))
        camera.want(.program, target: program)
        camera.want(.meeting, target: handed)
        let picture = Self.picture()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in opener.publisher.submit(picture) }
        addTeardownBlock { timer.invalidate(); camera.letGo(.program); camera.letGo(.meeting); program.stop() }
        wait { self.age(stage) < 0.5 }
        return SecondRig(stage: stage, program: program, camera: camera, handed: handed)
    }

    func testTheSecondCameraRestsWhileNobodyLooks() throws {
        let rig = try secondRig()
        wait { rig.handed.rested >= 10 }
        XCTAssertGreaterThanOrEqual(rig.handed.rested, 10, "the picture still arrives")
        XCTAssertEqual(rig.handed.worked, 0, "and nobody is looked for in it")

        // A call takes the first camera\u{2019}s layers: seen again, worked on again.
        let layers = Layers()
        let began = Date()
        rig.stage.addLayerSink(layers)
        wait { rig.handed.worked >= 3 }
        XCTAssertGreaterThanOrEqual(rig.handed.worked, 3)
        XCTAssertLessThan(-began.timeIntervalSinceNow, 1)
        rig.stage.removeLayerSink(layers)
        let rested = rig.handed.rested
        wait { rig.handed.rested > rested + 3 }
        XCTAssertGreaterThan(rig.handed.rested, rested + 3, "and it rests again")
    }

    /// A recording started from rest: the second camera is never in it without its mask, and is there within a second.
    /// While it records, nothing rests, whatever else comes and goes.
    func testARecordingNeverGetsTheSecondCameraUnworked() throws {
        let rig = try secondRig()
        wait { rig.handed.rested >= 5 }
        // While the person finding\u{2019}s model loads (another test may have just started it, one process to all of them)
        // a picture comes back worked with no mask, as it should: not what this is about.
        wait { PersonFindingTurn.shared.live { true } == true }
        let recorded = Recorded(), pixels = Pixels()
        let began = Date()
        rig.program.addSink(pixels)
        rig.program.addLayerSink(recorded)
        wait { recorded.frames.contains { $0.second } }
        XCTAssertTrue(recorded.frames.contains { $0.second }, "back")
        print(String(format: "second camera back in the recording after %.0f ms", -began.timeIntervalSinceNow * 1000))
        XCTAssertLessThan(-began.timeIntervalSinceNow, 1)
        // A window that came and went changes nothing while the recording runs.
        let window = Pixels(), rested = rig.handed.rested
        rig.program.addRoomWindowSink(window)
        run(0.3)
        rig.program.removeMyViewSink(window)
        run(0.5)
        let withSecond = recorded.frames.filter(\.second)
        XCTAssertGreaterThan(withSecond.count, 10)
        XCTAssertTrue(withSecond.allSatisfy(\.mask), "never without its mask")
        XCTAssertLessThanOrEqual(rig.handed.rested - rested, 1, "nothing rests while it records (one may be on its way)")
        rig.program.removeSink(pixels)
        rig.program.removeLayerSink(recorded)
    }

    /// One that was on its way as the program began to look is not drawn, and one held from the rest is let go.
    func testARestedPictureIsNotDrawnAfterward() throws {
        let program = try XCTUnwrap(ProgramCompositor(upstream: try stage(configuration(look: .normal))))
        var settings = ProgramConfiguration()
        settings.secondTile = true
        settings.room.owner.cameraOn = true
        program.apply(settings, shotFade: nil)
        program.offerCamera2(Self.picture(), resting: true)
        XCTAssertNotNil(program.newestSecondCamera(), "kept while nobody looks, so it is not taken for lost")
        let pixels = Pixels()
        program.addSink(pixels)
        addTeardownBlock { program.stop() }
        XCTAssertNil(program.newestSecondCamera(), "let go as it is looked at")
        program.offerCamera2(Self.picture(), resting: true)
        XCTAssertNil(program.newestSecondCamera())
        program.offerCamera2(Self.picture())
        XCTAssertNotNil(program.newestSecondCamera())
    }

    /// Outside Greenroom Rooms the second camera is worked on as it always was.
    func testTheEverydaySecondCameraNeverRests() throws {
        let rig = try secondRig()
        rig.camera.restsWhenUnseen = false
        let worked = rig.handed.worked
        wait { rig.handed.worked >= worked + 5 }
        XCTAssertGreaterThanOrEqual(rig.handed.worked, worked + 5)
    }

    // MARK: The same pictures as before

    private func bytes(_ buffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer) * 4, row = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        return (0..<CVPixelBufferGetHeight(buffer)).flatMap { y in Array(UnsafeBufferPointer(start: base + y * row, count: width)) }
    }

    private func pictures(idles: Bool) throws -> (stage: [UInt8], program: [UInt8]) {
        let stage = try stage(configuration(look: .normal), idles: idles)
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        let drawn = Pixels(), seen = Pixels()
        program.addPreviewSink(seen)
        addTeardownBlock { program.stop() }
        feed()
        wait { self.age(stage) < 0.5 && seen.frame != nil }
        run(1.2)
        // With the program alone the Stage draws nothing when it idles; a reader of the Stage's picture gets it drawn.
        let program1 = bytes(try XCTUnwrap(seen.frame))
        stage.addSink(drawn)
        wait { drawn.frame != nil }
        let stage1 = bytes(try XCTUnwrap(drawn.frame))
        feeding?.invalidate()
        program.stop()
        stage.stop()
        return (stage1, program1)
    }

    func testTheSamePicturesWithAndWithoutIdling() throws {
        let before = try pictures(idles: false)
        let after = try pictures(idles: true)
        XCTAssertTrue(before.stage == after.stage, "the Stage's picture, for whoever reads it")
        XCTAssertTrue(before.program == after.program, "the program's")
    }

    // MARK: One preview

    func testOnlyThePictureOnScreenIsAskedFor() {
        var demand = RoomFeedDemand()
        let room = UUID(), settings = UUID()
        demand.show(room, mine: false)
        XCTAssertTrue(demand.feeds == (true, false))
        demand.show(room, mine: true)   // the same picture, now your own view
        XCTAssertTrue(demand.feeds == (false, true))
        demand.barUp = true
        XCTAssertTrue(demand.feeds == (true, true), "the bar shows the recorded one")
        demand.saw(room, false)
        XCTAssertTrue(demand.feeds == (true, false), "the window is out of sight")
        demand.barUp = false
        XCTAssertFalse(demand.wanted)
        demand.saw(room, true)
        XCTAssertTrue(demand.feeds == (false, true), "shown again")
        demand.show(settings, mine: false)
        demand.gone(room)
        XCTAssertTrue(demand.feeds == (true, false))
        demand.gone(settings)
        XCTAssertFalse(demand.wanted)
        XCTAssertTrue(demand.feeds == (true, true), "watched with no picture known: both, as before")
    }
}
