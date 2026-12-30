import XCTest
import CoreVideo

// Spec: studio-recording R66.1 to R66.5 (the runtime owner of the second camera, with a fake capture behind the seam).
final class SecondCameraTests: XCTestCase {

    final class FakeCapture: SecondCameraCapture {
        var onFrame: ((CVPixelBuffer, CVPixelBuffer?) -> Void)?
        var mask = false
        var started = false, stopped = false
        func setWantsPersonMask(_ on: Bool) { mask = on }
        func start() { started = true }
        func stop() { stopped = true }
    }

    final class FakeOpener: SecondCameraOpener {
        var opened: [(uid: String, capture: FakeCapture)] = []
        var failure: String?
        var phoneKey: SecondCameraPhoneKey?
        func makePhoneKey() -> SecondCameraPhoneKey? { phoneKey }
        func open(uid: String, wantsPersonMask: Bool) -> SecondCameraOpening {
            if let failure { return .failed(failure) }
            let c = FakeCapture(); c.mask = wantsPersonMask
            opened.append((uid, c))
            return .opened(c)
        }
    }

    /// A phone key that says "green screen" by returning a mask, and counts its resets.
    final class FakePhoneKey: SecondCameraPhoneKey {
        var screen = true, resets = 0
        var made: CVPixelBuffer
        init(_ mask: CVPixelBuffer) { made = mask }
        func key(_ buffer: CVPixelBuffer) -> (picture: CVPixelBuffer, mask: CVPixelBuffer?) { (buffer, screen ? made : nil) }
        func reset() { resets += 1 }
    }

    final class Target: SecondCameraTarget {
        var frames = 0, clears = 0
        var masks: [Bool] = []
        var takesSecondCameraMask = true
        func offerSecondCamera(_ buffer: CVPixelBuffer, mask: CVPixelBuffer?) { frames += 1; masks.append(mask != nil) }
        func clearSecondCamera() { clears += 1 }
    }

    private let two = CameraPictureRules.Plan.two(.sideBySide)
    private var opener = FakeOpener()
    private var lines: [String] = []
    private var changes = 0
    private lazy var camera: SecondCamera = {
        let c = SecondCamera(opener: opener, log: { [unowned self] in lines.append($0) })
        c.onChange = { [unowned self] in changes += 1 }
        return c
    }()

    /// Targets are held weakly by the camera, so the test keeps the ones it does not name.
    private var keep: [Target] = []
    private func kept() -> Target { let t = Target(); keep.append(t); return t }

    private func buffer() -> CVPixelBuffer {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, 4, 4, kCVPixelFormatType_32BGRA, nil, &b)
        return b!
    }

    // Greenroom Rooms tries a busy camera again every few seconds: those tries say nothing. Otherwise each failure is said.
    func testAQuietTryOfACameraThatWillNotOpenSaysNothing() {
        opener.failure = "busy"
        let t = Target()
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.program, target: t)
        XCTAssertEqual(lines, ["busy"])
        camera.quietFailures = true
        camera.update(plan: two, source: .device("cam-2"))
        XCTAssertEqual(lines, ["busy"])
        camera.quietFailures = false
        camera.update(plan: two, source: .device("cam-2"))
        XCTAssertEqual(lines, ["busy", "busy"])
    }

    // Greenroom Rooms: a phone in front of a green screen is not keyed while nobody would draw the mask.
    func testAPhoneIsNotKeyedWhileNobodyWouldDrawTheMask() {
        let key = FakePhoneKey(buffer())
        opener.phoneKey = key
        let t = Target()
        camera.restsWhenUnseen = true
        camera.setWantsPersonMask(true)
        camera.update(plan: two, source: .phone)
        camera.want(.program, target: t)
        t.takesSecondCameraMask = false
        camera.sendPhoneFrame(buffer())
        t.takesSecondCameraMask = true
        camera.sendPhoneFrame(buffer())
        XCTAssertEqual(t.masks, [false, true])
        XCTAssertEqual(key.resets, 0, "what it knows of the screen is kept")
    }

    // R66.1: opens while any consumer wants it and the plan needs it; closes when none does.
    func testOpensForAConsumerAndClosesWhenItLetsGo() {
        let t = Target()
        camera.update(plan: two, source: .device("cam-2"))
        XCTAssertFalse(camera.isOpen, "nobody wants it yet")
        camera.want(.program, target: t)
        XCTAssertTrue(camera.isOpen)
        XCTAssertEqual(opener.opened.map(\.uid), ["cam-2"])
        XCTAssertTrue(opener.opened[0].capture.started)
        camera.letGo(.program)
        XCTAssertFalse(camera.isOpen)
        XCTAssertTrue(opener.opened[0].capture.stopped)
        XCTAssertEqual(lines, ["The second camera opened for the recording.", "The second camera closed: nothing draws it now."])
        XCTAssertGreaterThanOrEqual(t.clears, 1, "its last picture is let go")
    }

    // R66.1: wanting before the facts arrive opens as soon as they do.
    func testWantBeforeThePlanOpensWhenThePlanArrives() {
        camera.want(.preview, target: kept())
        XCTAssertFalse(camera.isOpen)
        camera.update(plan: two, source: .device("cam-2"))
        XCTAssertTrue(camera.isOpen)
        XCTAssertEqual(lines, ["The second camera opened for Home\u{2019}s preview."])
    }

    // R66.5: overlapping consumers share one capture; it closes with the last.
    func testOverlappingConsumersShareOneCapture() {
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.meeting, target: kept())
        camera.want(.program, target: kept())
        XCTAssertEqual(opener.opened.count, 1)
        camera.letGo(.meeting)
        XCTAssertTrue(camera.isOpen)
        XCTAssertFalse(opener.opened[0].capture.stopped)
        camera.letGo(.program)
        XCTAssertFalse(camera.isOpen)
        XCTAssertTrue(opener.opened[0].capture.stopped)
        XCTAssertEqual(lines.count, 2, "one line each way")
    }

    // R66.5: the plan going to One while wanted closes it; Two again reopens.
    func testThePlanChangingClosesAndReopens() {
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.program, target: kept())
        camera.update(plan: .one, source: .device("cam-2"))
        XCTAssertFalse(camera.isOpen)
        camera.update(plan: two, source: .device("cam-2"))
        XCTAssertTrue(camera.isOpen)
        XCTAssertEqual(opener.opened.count, 2)
        camera.update(plan: .auto, source: .device("cam-2"))
        XCTAssertFalse(camera.isOpen)
    }

    // R66.5: Camera 2 becoming None closes it.
    func testNoSourceCloses() {
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.program, target: kept())
        camera.update(plan: two, source: nil)
        XCTAssertFalse(camera.isOpen)
    }

    // R66.5: the phone has no capture; its pictures come in by `sendPhoneFrame` and only while open.
    func testPhoneSourceOpensNoCaptureAndRoutesItsFrames() {
        let t = Target()
        camera.update(plan: two, source: .phone)
        camera.sendPhoneFrame(buffer())
        XCTAssertEqual(t.frames, 0)
        camera.want(.program, target: t)
        XCTAssertTrue(camera.isOpen)
        XCTAssertTrue(opener.opened.isEmpty)
        camera.sendPhoneFrame(buffer())
        XCTAssertEqual(t.frames, 1)
        camera.letGo(.program)
        camera.sendPhoneFrame(buffer())
        XCTAssertEqual(t.frames, 1)
    }

    func testADeviceIgnoresPhoneFrames() {
        let t = Target()
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.program, target: t)
        camera.sendPhoneFrame(buffer())
        XCTAssertEqual(t.frames, 0)
    }

    // R66.5: a source change while open restarts: the old capture stops, a new one opens.
    func testSourceChangeWhileOpenRestarts() {
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.program, target: kept())
        camera.update(plan: two, source: .device("cam-3"))
        XCTAssertEqual(opener.opened.map(\.uid), ["cam-2", "cam-3"])
        XCTAssertTrue(opener.opened[0].capture.stopped)
        XCTAssertTrue(camera.isOpen)
        camera.update(plan: two, source: .phone)
        XCTAssertTrue(opener.opened[1].capture.stopped)
        XCTAssertTrue(camera.isOpen)
        camera.update(plan: two, source: .phone)
        XCTAssertEqual(opener.opened.count, 2, "the same facts again change nothing")
    }

    // R66.5: frames go to the wanting consumers' targets only.
    func testFramesReachOnlyTheWantingTargets() {
        let meeting = Target(), program = Target(), preview = Target()
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.program, target: program)
        camera.want(.meeting, target: meeting)
        let capture = opener.opened[0].capture
        capture.onFrame?(buffer(), nil)
        XCTAssertEqual([meeting.frames, program.frames, preview.frames], [1, 1, 0])
        camera.want(.preview, target: preview)
        camera.letGo(.meeting)
        capture.onFrame?(buffer(), buffer())
        XCTAssertEqual([meeting.frames, program.frames, preview.frames], [1, 2, 1])
        XCTAssertEqual(program.masks, [false, true])
    }

    func testReplacingAConsumersTargetClearsTheOldOne() {
        let old = Target(), new = Target()
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.preview, target: old)
        camera.want(.preview, target: new)
        XCTAssertEqual(old.clears, 1)
        opener.opened[0].capture.onFrame?(buffer(), nil)
        XCTAssertEqual([old.frames, new.frames], [0, 1])
        XCTAssertEqual(opener.opened.count, 1, "a new target is not a new camera")
    }

    // R66.2: a target that is gone counts as no consumer.
    func testADeadTargetIsNoConsumer() {
        camera.update(plan: two, source: .device("cam-2"))
        var t: Target? = Target()
        camera.want(.preview, target: t!)
        XCTAssertTrue(camera.isOpen)
        t = nil
        camera.update(plan: two, source: .device("cam-2"))
        XCTAssertFalse(camera.isOpen)
    }

    // R66.2: the person mask is asked for at open and follows changes.
    func testThePersonMaskFollowsTheShape() {
        camera.setWantsPersonMask(true)
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.program, target: kept())
        XCTAssertTrue(opener.opened[0].capture.mask)
        camera.setWantsPersonMask(false)
        XCTAssertFalse(opener.opened[0].capture.mask)
    }

    // R66.2: an open that fails says why, stays closed, and tries again when asked again.
    func testAFailedOpenSaysWhyAndRetries() {
        opener.failure = "Couldn\u{2019}t open it."
        camera.update(plan: two, source: .device("cam-2"))
        camera.want(.program, target: kept())
        XCTAssertFalse(camera.isOpen)
        XCTAssertEqual(lines, ["Couldn\u{2019}t open it."])
        opener.failure = nil
        camera.update(plan: two, source: .device("cam-2"))
        XCTAssertTrue(camera.isOpen)
    }

    // R66.3: whoever reports "in use" to the phone is told when it opens and closes.
    func testOnChangeFiresWhenOpenStateChanges() {
        camera.update(plan: two, source: .device("cam-2"))
        let base = changes
        camera.want(.program, target: kept())
        XCTAssertEqual(changes, base + 1)
        camera.update(plan: two, source: .device("cam-2"))
        XCTAssertEqual(changes, base + 1)
        camera.letGo(.program)
        XCTAssertEqual(changes, base + 2)
    }

    func testClearPicturesLetsGoOfEveryTargetsPicture() {
        let a = Target(), b = Target()
        camera.update(plan: two, source: .phone)
        camera.want(.program, target: a)
        camera.want(.meeting, target: b)
        camera.clearPictures()
        XCTAssertEqual([a.clears, b.clears], [1, 1])
        XCTAssertTrue(camera.isOpen)
    }

    // Spec: studio-recording R67.6: a phone over wifi gets a mask only when a Cutout is asked for AND a green screen is found.
    func testPhoneGetsAMaskOnlyInFrontOfAGreenScreenWhenCutoutIsAsked() {
        let key = FakePhoneKey(buffer()); opener.phoneKey = key
        let t = Target()
        camera.update(plan: two, source: .phone)
        camera.want(.program, target: t)
        camera.sendPhoneFrame(buffer())
        XCTAssertEqual(t.masks, [false], "no Cutout asked: mask-less as today")
        camera.setWantsPersonMask(true)
        camera.sendPhoneFrame(buffer())
        XCTAssertEqual(t.masks, [false, true], "Cutout and a green screen: a mask")
        key.screen = false
        camera.sendPhoneFrame(buffer())
        XCTAssertEqual(t.masks, [false, true, false], "no green screen: mask-less")
        XCTAssertGreaterThanOrEqual(key.resets, 1)
    }

    // R83.1: a camera that is open but sends only black frames has no picture: the targets let go, nothing is offered.
    func testBlackFramesAreNotOfferedAndClearTheTarget() {
        var black = true
        let c = SecondCamera(opener: opener, isBlack: { _ in black }, log: { [unowned self] in lines.append($0) })
        let t = kept()
        c.update(plan: two, source: .device("cam-2"))
        c.want(.program, target: t)
        let capture = opener.opened[0].capture
        capture.onFrame?(buffer(), nil)
        capture.onFrame?(buffer(), nil)
        XCTAssertEqual(t.frames, 0)
        XCTAssertEqual(t.clears, 2)
        XCTAssertEqual(lines.filter { $0.contains("sending only black") }.count, 1, "said once, not per frame")
        black = false
        capture.onFrame?(buffer(), nil)
        XCTAssertEqual(t.frames, 1)
        XCTAssertTrue(lines.contains { $0.contains("is sending a picture") })
    }
}
