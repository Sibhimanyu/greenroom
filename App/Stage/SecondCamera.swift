//
//  SecondCamera.swift
//  Greenroom
//
//  The ONE owner of the second camera (docs/specs/studio-recording.md, R66). Consumers say `want(_, target:)` when they
//  start drawing it and `letGo(_)` when they stop; `update(plan:source:)` hands over the two facts that are not a consumer's.
//  It is open while any consumer wants it and the plan needs a second camera (`SecondCameraRules.action`), sends each
//  frame to the wanting consumers' targets only, and closes when none does. The capture is behind a seam
//  (`SecondCameraOpener`): the app's adapter is in `SecondCameraCapture.swift`, the tests use a fake. CoreVideo and
//  Foundation only; the tests compile it as it is.
//
//  Threads: `want`, `letGo`, `update`, `setWantsPersonMask` are called on the main thread. Frames come in on the capture
//  or decoder queue; the targets and the open flag are behind a lock.
//

import CoreVideo
import Foundation

/// Something that draws the second camera: the program, a channel compositor. Held weakly.
protocol SecondCameraTarget: AnyObject {
    func offerSecondCamera(_ buffer: CVPixelBuffer, mask: CVPixelBuffer?)
    /// The camera closed: let go of its last picture.
    func clearSecondCamera()
    /// It would draw the person mask now. Any thread.
    var takesSecondCameraMask: Bool { get }
    /// A picture nobody worked on: there is no mask because nobody took one, not because nobody was found.
    func offerRestingSecondCamera(_ buffer: CVPixelBuffer)
}

extension SecondCameraTarget {
    var takesSecondCameraMask: Bool { false }
    func offerRestingSecondCamera(_ buffer: CVPixelBuffer) { offerSecondCamera(buffer, mask: nil) }
}

/// An open Mac camera.
protocol SecondCameraCapture: AnyObject {
    /// On the capture queue, for every frame: the picture and the person mask (nil unless asked for).
    var onFrame: ((CVPixelBuffer, CVPixelBuffer?) -> Void)? { get set }
    func setWantsPersonMask(_ on: Bool)
    /// While `wanted` is false no person is looked for, and the untouched picture goes to `unseen` instead of `onFrame`.
    /// Both are called on the capture queue. Set before `start`.
    func rest(unless wanted: @escaping () -> Bool, unseen: @escaping (CVPixelBuffer) -> Void)
    func start()
    /// May block on the capture session: the adapter takes it off the main thread.
    func stop()
}

extension SecondCameraCapture {
    func rest(unless wanted: @escaping () -> Bool, unseen: @escaping (CVPixelBuffer) -> Void) {}
}

enum SecondCameraOpening {
    case opened(SecondCameraCapture)
    /// Why it could not open, as one line for the log.
    case failed(String)
}

/// R67.6: the key for a phone's pictures (a phone has no person finding): a picture and, in front of a green screen, a mask.
/// Called on the decoder queue, one picture at a time.
protocol SecondCameraPhoneKey: AnyObject {
    func key(_ buffer: CVPixelBuffer) -> (picture: CVPixelBuffer, mask: CVPixelBuffer?)
    /// Nobody asks for a mask any more: forget whether there was a screen.
    func reset()
}

protocol SecondCameraOpener {
    func open(uid: String, wantsPersonMask: Bool) -> SecondCameraOpening
    func makePhoneKey() -> SecondCameraPhoneKey?
}

extension SecondCameraOpener {
    func makePhoneKey() -> SecondCameraPhoneKey? { nil }
}

final class SecondCamera {

    private struct Slot { weak var target: SecondCameraTarget? }

    private let opener: SecondCameraOpener
    private let log: (String) -> Void
    private let lock = NSLock()
    /// Under `lock`: who draws it.
    private var slots: [SecondCameraConsumer: Slot] = [:]
    /// Under `lock`: the phone's pictures are delivered only while the phone source is open.
    private var phoneOpen = false

    private var plan = CameraPictureRules.Plan.one
    private var source: SecondCameraSource?
    private var current: SecondCameraSource?
    private var capture: SecondCameraCapture?
    private var wantsPersonMask = false
    /// R67.6: under `lock` (read on the decoder queue).
    private var phoneWantsMask = false
    private let phoneKey: SecondCameraPhoneKey?
    /// R83.1: says a frame is all black (a camera that is open but not sending). Such a frame is not a picture: the target
    /// lets go of what it had and its box shows the card.
    private let isBlack: (CVPixelBuffer) -> Bool
    /// Under `lock`: the last frame was black (the log says so on a change only).
    private var sendingBlack = false

    /// While on, an opening that fails says nothing: a Greenroom Rooms room trying a busy camera again. Main thread.
    var quietFailures = false
    /// Greenroom Rooms: the person in front of it is not looked for while nobody would draw the mask. Set before it opens.
    var restsWhenUnseen = RoomsSurface.isOn

    /// Told on the main thread when it opens or closes (the phone is told whether it is on air).
    var onChange: (() -> Void)?

    init(opener: SecondCameraOpener, isBlack: @escaping (CVPixelBuffer) -> Bool = { _ in false }, log: @escaping (String) -> Void) {
        self.opener = opener
        self.isBlack = isBlack
        self.phoneKey = opener.makePhoneKey()
        self.log = log
    }

    /// Open (a capture running, or the phone's pictures being delivered).
    var isOpen: Bool { current != nil }

    // MARK: Consumers

    /// `consumer` draws the second camera into `target` from now on. Asking again with another target replaces the old
    /// one (its picture is let go).
    func want(_ consumer: SecondCameraConsumer, target: SecondCameraTarget) {
        lock.lock()
        let old = slots[consumer]?.target
        slots[consumer] = Slot(target: target)
        lock.unlock()
        if let old, old !== target { old.clearSecondCamera() }
        reevaluate()
    }

    /// `consumer` no longer draws it; its last picture goes.
    func letGo(_ consumer: SecondCameraConsumer) {
        lock.lock()
        let old = slots.removeValue(forKey: consumer)?.target
        lock.unlock()
        old?.clearSecondCamera()
        reevaluate()
    }

    // MARK: Facts

    /// The camera plan (Two needs it) and where it comes from (nil is None). Cheap to call again.
    func update(plan: CameraPictureRules.Plan, source: SecondCameraSource?) {
        self.plan = plan
        self.source = source
        reevaluate()
    }

    /// R60.3: a Cutout shape asks the camera for the person mask.
    func setWantsPersonMask(_ on: Bool) {
        wantsPersonMask = on
        lock.lock(); phoneWantsMask = on; lock.unlock()
        capture?.setWantsPersonMask(on)
    }

    // MARK: Pictures

    /// The phone's decoded pictures (R39); any thread. Delivered only while the phone is the open source.
    func sendPhoneFrame(_ buffer: CVPixelBuffer) {
        lock.lock(); let open = phoneOpen, wantsMask = phoneWantsMask; lock.unlock()
        guard open else { return }
        // R67.6: with a Cutout asked for, a phone in front of a green screen gets the key's mask; otherwise none, as before.
        if wantsMask, let phoneKey {
            guard maskIsTaken() else { deliver(buffer, mask: nil, resting: true); return }
            let keyed = phoneKey.key(buffer)
            deliver(keyed.picture, mask: keyed.mask)
        } else {
            phoneKey?.reset()
            deliver(buffer, mask: nil)
        }
    }

    /// Lets go of every target's picture (the phone's server stopped). Stays open.
    func clearPictures() {
        for target in targets() { target.clearSecondCamera() }
    }

    // MARK: Deciding

    private func targets() -> [SecondCameraTarget] {
        lock.lock(); defer { lock.unlock() }
        return SecondCameraConsumer.allCases.compactMap { slots[$0]?.target }
    }

    /// Any thread.
    private func maskIsTaken() -> Bool { !restsWhenUnseen || targets().contains { $0.takesSecondCameraMask } }

    private func deliver(_ buffer: CVPixelBuffer, mask: CVPixelBuffer?, resting: Bool = false) {
        let black = isBlack(buffer)
        lock.lock()
        let changed = black != sendingBlack
        sendingBlack = black
        lock.unlock()
        if changed {
            log(black ? "The second camera is sending only black, so its box shows the camera card until a picture arrives."
                      : "The second camera is sending a picture.")
        }
        if black {   // R83.1: never black on air; the boxes show the card
            for target in targets() { target.clearSecondCamera() }
            return
        }
        for target in targets() {
            if resting { target.offerRestingSecondCamera(buffer) } else { target.offerSecondCamera(buffer, mask: mask) }
        }
    }

    /// The consumers whose target is still there (a target that is gone is no consumer).
    private func wantingNow() -> Set<SecondCameraConsumer> {
        lock.lock(); defer { lock.unlock() }
        slots = slots.filter { $0.value.target != nil }
        return Set(slots.keys)
    }

    private func reevaluate() {
        let wanting = wantingNow()
        let was = current
        switch SecondCameraRules.action(open: current, plan: plan, source: source, wanting: wanting) {
        case .nothing: break
        case .close: closeNow()
        case .open(let next): openNow(next, wanting: wanting)
        case .restart(let next): closeNow(); openNow(next, wanting: wanting)
        }
        if (was == nil) != (current == nil) { onChange?() }
    }

    private func openNow(_ next: SecondCameraSource, wanting: Set<SecondCameraConsumer>) {
        switch next {
        case .phone:
            lock.lock(); phoneOpen = true; lock.unlock()
        case .device(let uid):
            switch opener.open(uid: uid, wantsPersonMask: wantsPersonMask) {
            case .failed(let line):
                if !quietFailures { log(line) }
                return
            case .opened(let made):
                made.onFrame = { [weak self] buffer, mask in self?.deliver(buffer, mask: mask) }
                made.rest(unless: { [weak self] in self?.maskIsTaken() ?? true },
                          unseen: { [weak self] in self?.deliver($0, mask: nil, resting: true) })
                capture = made
                made.start()
            }
        }
        current = next
        log("The second camera opened for \(SecondCameraRules.drawers(wanting).joined(separator: " and ")).")
    }

    private func closeNow() {
        log("The second camera closed: nothing draws it now.")
        lock.lock(); phoneOpen = false; lock.unlock()
        if let made = capture {
            made.onFrame = nil
            made.stop()
        }
        capture = nil
        current = nil
        lock.lock(); sendingBlack = false; lock.unlock()
        clearPictures()
    }
}
