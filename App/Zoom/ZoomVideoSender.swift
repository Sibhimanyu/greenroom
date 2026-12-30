//
//  ZoomVideoSender.swift
//  Greenroom
//
//  Piece 2 of docs/drop-obs-plan.md: the class picture goes into the meeting
//  as Greenroom's own camera, through the SDK's external video source.
//
//  How it works:
//   - It is a `StageFrameSink`. `stageDidRender` only keeps the newest frame
//     (a lock and a pointer swap), so the compositor is never held up.
//   - A timer on its own queue runs at the rate the SDK suggested and sends
//     whatever the newest frame is. The picture's rate and the SDK's rate are
//     independent; nothing is queued. If the picture stalls, the last frame
//     keeps going out (black before the first one), so the meeting tile never
//     falls back to the SDK's placeholder. A frame that has not changed is
//     not converted again.
//   - Greenroom Rooms: this timer is also the camera picture's clock
//     (`StagePacedSource`): each tick asks for a picture at the size being
//     sent, then sends it. Nothing is drawn while Zoom takes nothing, and the source
//     rests then (the camera is not worked on for it); the first ticks after send
//     nothing until its new picture is here.
//   - Which size to send is decided by `MeetingVideoSizeNegotiation` (pure,
//     docs/specs/meeting-video-size.md). This class only turns the SDK's
//     callbacks into its events, applies the answer, schedules its quiet
//     timeout, and persists the offer it asks to remember.
//   - Conversion and letterboxing live in `I420Converter`, which has no SDK
//     dependency.
//
//  Every log line starts with "Meeting video:". `sendRawData` returns void,
//  so the only evidence of health is the achieved rate logged every 30 s.
//

import CoreMedia
import CoreVideo
import Foundation
import ZoomSDK

final class ZoomVideoSender: NSObject, StageFrameSink, ZoomSDKVirtualVideoSourceDelegate {
    private typealias Choice = StageVideoSizing.Choice

    static func log(_ message: String) {
        ZoomMeetingSDKClient.logLicenceLine("Meeting video: \(message)")
    }

    /// The size going out now, nil while the SDK is not asking for frames (R69.4's log line).
    var sendingSize: (width: Int, height: Int)? { queue.sync { sending ? (chosen.width, chosen.height) : nil } }

    /// True while the SDK has asked for frames.
    var isSending: Bool { queue.sync { sending } }

    // The newest frame, shared between the render queue and the send queue.
    private let frameLock = NSLock()
    private var latest: CVPixelBuffer?
    private var latestArrival: UInt64 = 0
    private var latestSequence: UInt64 = 0

    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "greenroom.zoomvideosender", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var sender: ZoomSDKRawDataSender?
    private var sending = false
    private var negotiation = MeetingVideoSizeNegotiation(remembered: ZoomVideoSender.storedOffer())
    private var quietWork: DispatchWorkItem?
    private var lastHealthLook = ProcessInfo.processInfo.systemUptime
    private var chosen = Choice(width: 640, height: 360, fps: 30)
    private var converter: I420Converter?
    private var stalled = false
    private var sentAny = false
    private var statFrames = 0, statTotalNs: UInt64 = 0, statWorstNs: UInt64 = 0
    private var statStart = DispatchTime.now().uptimeNanoseconds

    private weak var source: StageFrameSource?
    /// On `queue`: the source this timer is the clock of (a room).
    private weak var paced: StagePacedSource?

    /// Called on the main queue when the SDK lets go of this source (the
    /// meeting ended, or it was cleared). The client then knows the source is
    /// no longer installed and installs it again at the next start.
    var onReleased: (@MainActor () -> Void)?

    /// Called on the main queue with the tallest size Zoom offers, at setup and at every change
    /// (meeting-video-size R8); 0 when it offered nothing.
    var onOffer: (@MainActor (Int) -> Void)?

    private func reportOffer(_ caps: [ZoomSDKVideoCapabilityItem]) {
        let tallest = caps.map { Int($0.getHeight()) }.max() ?? 0
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onOffer?(tallest) } }
    }

    /// Forget the newest frame: the next meeting starts on black, not on the
    /// last picture of the previous class.
    func resetPicture() {
        frameLock.lock()
        latest = nil
        latestArrival = 0
        frameLock.unlock()
    }

    /// Point the sender at a picture source, or at nothing (it then keeps
    /// sending the last frame). Safe to call at any time.
    func attach(_ newSource: StageFrameSource?) {
        // The same picture again (a share started or stopped; the camera did not change): leave it be,
        // so the plain camera never restarts under a share (studio-recording R29.2).
        if let newSource, newSource === source { return }
        (source as? StagePacedSource)?.setPaced(false)
        source?.removeSink(self)
        source = newSource
        // Before the sink is added, so no timer is started only to be stopped.
        let mine = RoomsSurface.isOn ? newSource as? StagePacedSource : nil
        mine?.setPaced(true)
        newSource?.addSink(self)
        queue.async { [self] in paced = mine }
    }

    func detach() { attach(nil) }

    // MARK: StageFrameSink

    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        let now = DispatchTime.now().uptimeNanoseconds
        frameLock.lock()
        latest = frame
        latestArrival = now
        latestSequence &+= 1
        frameLock.unlock()
    }

    // MARK: ZoomSDKVirtualVideoSourceDelegate

    private static func describe(_ c: ZoomSDKVideoCapabilityItem) -> String {
        "\(c.getWidth())x\(c.getHeight())@\(c.getFrame())"
    }

    private static func choice(_ c: ZoomSDKVideoCapabilityItem) -> Choice {
        Choice(width: Int(c.getWidth()), height: Int(c.getHeight()), fps: Int(c.getFrame()))
    }

    func onInitialize(_ sender: ZoomSDKRawDataSender?, supportedCapabilityList capabilityList: [Any]?, suggestCapability suggestCap: ZoomSDKVideoCapabilityItem?) {
        let caps = (capabilityList ?? []).compactMap { $0 as? ZoomSDKVideoCapabilityItem }
        Self.log("the SDK set up our video source (sender \(sender == nil ? "MISSING" : "present")). Offered: \(caps.isEmpty ? "(none)" : caps.map(Self.describe).joined(separator: ", ")); suggested \(suggestCap.map(Self.describe) ?? "none").")
        let offer = Offer(sizes: caps.map(Self.choice), suggested: suggestCap.map(Self.choice))
        reportOffer(caps)
        queue.async { [self] in
            self.sender = sender
            feed(.setup(offer))
        }
    }

    func onPropertyChange(_ supportedCapabilityList: [Any]?, suggestCapability suggestCap: ZoomSDKVideoCapabilityItem?) {
        let caps = (supportedCapabilityList ?? []).compactMap { $0 as? ZoomSDKVideoCapabilityItem }
        Self.log("the SDK changed its offered sizes: \(caps.isEmpty ? "(none)" : caps.map(Self.describe).joined(separator: ", ")); suggested \(suggestCap.map(Self.describe) ?? "none").")
        let offer = Offer(sizes: caps.map(Self.choice), suggested: suggestCap.map(Self.choice))
        reportOffer(caps)
        queue.async { [self] in feed(.propertyChange(offer)) }
    }

    func onStartSend() {
        Self.log("start sending: the SDK wants frames now.")
        queue.async { [self] in
            sending = true
            feed(.startSend)
            startTimer()
        }
    }

    func onStopSend() {
        queue.async { [self] in
            Self.log("stop sending.")
            sending = false
            timer?.cancel(); timer = nil
            paced?.rest()
            feed(.stopSend)
        }
    }

    /// Greenroom turned the host's video on (the meeting started with it off);
    /// Zoom may then never send a size change (meeting-video-size R3).
    func videoTurnedOnByGreenroom() {
        queue.async { [self] in feed(.videoTurnedOnByGreenroom) }
    }

    func onUninitialize() {
        queue.async { [self] in
            Self.log("the SDK let go of our video source.")
            sending = false
            timer?.cancel(); timer = nil
            sender = nil
            converter = nil
            paced?.rest()
            feed(.uninitialize)
        }
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onReleased?() } }
    }

    // MARK: Size (on `queue`)

    private typealias Offer = MeetingVideoSizeNegotiation.Offer

    /// The offer Zoom last lowered us to, kept across launches (meeting-video-size R5).
    static let rememberedOfferKey = "meetingVideoRememberedOffer"
    private static func storedOffer() -> Offer? {
        UserDefaults.standard.string(forKey: rememberedOfferKey).flatMap(Offer.init(encoded:))
    }

    /// Gives the machine one event and applies its answer.
    private func feed(_ event: MeetingVideoSizeNegotiation.Event) {
        let step = negotiation.handle(event, at: ProcessInfo.processInfo.systemUptime)
        if !step.reason.isEmpty { Self.log(step.reason) }
        if let warning = step.warning { Self.log(warning) }
        if let offer = step.remember { UserDefaults.standard.set(offer.encoded, forKey: Self.rememberedOfferKey) }
        let resized = step.send != chosen
        chosen = step.send
        // The converter notices the new size on the next frame. The SDK is never
        // told to stop; if it was already asking for frames the timer just re-times.
        if sending && event != .startSend && (resized || timer == nil) { startTimer() }
        scheduleQuietTimeout()
    }

    /// Runs the machine's `.quietTimeout` when its deadline falls due.
    private func scheduleQuietTimeout() {
        quietWork?.cancel(); quietWork = nil
        guard let deadline = negotiation.quietDeadline else { return }
        let work = DispatchWorkItem { [weak self] in self?.feed(.quietTimeout) }
        quietWork = work
        let wait = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        queue.asyncAfter(deadline: .now() + wait + 0.001, execute: work)
    }

    private func startTimer() {
        timer?.cancel()
        resetStats()
        Self.log("sending \(chosen.width)x\(chosen.height) at \(chosen.fps) fps, I420 limited range.")
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / max(1, chosen.fps)), leeway: .microseconds(200))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func resetStats() {
        statFrames = 0; statTotalNs = 0; statWorstNs = 0
        statStart = DispatchTime.now().uptimeNanoseconds
    }

    // MARK: One frame (on `queue`)

    private func tick() {
        guard let sender else { return }
        // A room: the picture for this send is drawn now, at the size being sent, and is `latest` on return.
        // Nothing kept (a new meeting): drawn though nothing changed, or a camera that is off would stay black. And the
        // converter is let go of, so "black" is never the last meeting's picture.
        if let paced {
            frameLock.lock(); let bare = latest == nil; frameLock.unlock()
            if bare { converter = nil }
            // False: it is only just back and `latest` is from before the rest.
            guard paced.drawNow(fitting: CGSize(width: chosen.width, height: chosen.height), again: bare) else { return }
        }
        let t0 = DispatchTime.now().uptimeNanoseconds
        let uptime = ProcessInfo.processInfo.systemUptime
        if uptime - lastHealthLook >= 1 { lastHealthLook = uptime; feed(.healthTick) }

        frameLock.lock()
        let frame = latest, arrival = latestArrival, sequence = latestSequence
        frameLock.unlock()

        // Say so once when the picture stops and once when it comes back.
        let isStalled = frame != nil && (arrival > t0 ? 0 : t0 - arrival) > 1_000_000_000
        if isStalled != stalled {
            stalled = isStalled
            Self.log(isStalled ? "the picture stopped for over 1 s; repeating the last frame." : "the picture is moving again.")
        }

        var data: UnsafeMutableRawPointer?
        var length = 0, w = chosen.width & ~1, h = chosen.height & ~1
        if let frame {
            let sw = CVPixelBufferGetWidth(frame), sh = CVPixelBufferGetHeight(frame)
            if converter == nil || converter!.sourceWidth != sw || converter!.sourceHeight != sh || converter!.width != w || converter!.height != h {
                let c = I420Converter(sourceWidth: sw, sourceHeight: sh, width: w, height: h)
                converter = c
                Self.log("converting \(sw)x\(sh) to \(c.width)x\(c.height): " + (c.isLetterboxed ? "picture \(c.fitWidth)x\(c.fitHeight) with black bars." : c.needsScale ? "scaled, no bars." : "no scaling needed."))
            }
            if let c = converter {
                data = c.convert(frame, sequence: sequence)
                w = c.width; h = c.height; length = c.byteCount
            }
        } else {
            // Nothing yet: black, so the tile shows a picture and not the SDK's placeholder.
            if converter == nil || converter!.width != w || converter!.height != h {
                converter = I420Converter(sourceWidth: 1920, sourceHeight: 1080, width: w, height: h)
            }
            if let c = converter { data = c.blackFrame; w = c.width; h = c.height; length = c.byteCount }
        }
        guard let data else { return }

        sender.sendRawData(data.assumingMemoryBound(to: CChar.self), width: UInt32(w), height: UInt32(h),
                           dataLength: UInt32(length), rotation: ZoomSDKLOCAL_DEVICE_ROTATION_ACTION_0)

        let t1 = DispatchTime.now().uptimeNanoseconds
        let spent = t1 > t0 ? t1 - t0 : 0
        statFrames += 1; statTotalNs += spent; statWorstNs = max(statWorstNs, spent)
        if !sentAny { sentAny = true; Self.log("first frame handed to the SDK (\(frame == nil ? "black, no picture yet" : "from the stage"))") }

        let elapsed = t1 > statStart ? t1 - statStart : 0
        if elapsed >= 30_000_000_000 {
            let secs = Double(elapsed) / 1e9
            Self.log(String(format: "%dx%d: %.1f fps achieved (asked for %d), %.1f ms per frame on average, %.1f ms worst.",
                            w, h, Double(statFrames) / secs, chosen.fps, Double(statTotalNs) / Double(statFrames) / 1e6, Double(statWorstNs) / 1e6))
            resetStats()
        }
    }
}

#if DEBUG
extension ZoomVideoSender {
    /// Debug switch: UserDefaults bool `GreenroomRawVideoSpike` feeds a
    /// `StageTestPattern` into the meeting so the path can be tested end to end.
    static var debugTestPatternEnabled: Bool { UserDefaults.standard.bool(forKey: "GreenroomRawVideoSpike") }
}
#endif
