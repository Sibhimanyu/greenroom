//
//  ZoomShareSender.swift
//  Greenroom
//
//  The share channel of "Send my camera and screen separately"
//  (docs/specs/studio-recording.md, R19): the owner's shared screen, window or whiteboard goes
//  into the meeting as a normal Zoom screen share, through the SDK's external share source
//  (`ZoomSDKRawDataShareSourceController.setExternalShareSource`, started by the client).
//
//  It copies `ZoomVideoSender`'s way of working:
//   - It is a `StageFrameSink` on the share plate (`ChannelCompositor(.sharePlate)`: screen and
//     drawings, no camera). `stageDidRender` only keeps the newest frame under a lock.
//   - A timer on its own queue, started by the SDK's `onStartSend`, converts the newest frame to
//     I420 and sends it, at most 15 fps (R19.8), never queued. A frame that has not changed is
//     not converted again; the last one is repeated once a second so the share never looks dead.
//   - The size is always 1920x1080 (`ChannelRules.shareSendSize`, R100.1), from the first frame. A picture
//     of any other shape is letterboxed into it by `I420Converter`, never stretched.
//
//  Nothing here talks to the coordinator. A refusal comes out as a plain key through
//  `onRefused(String)` (see `ZoomMeetingSDKClient.shareRefusalKey`), on the main queue.
//  Log lines go to the video log, each starting "Share channel:".
//
import CoreMedia
import CoreVideo
import Foundation
import ZoomSDK

final class ZoomShareSender: NSObject, StageFrameSink, ZoomSDKShareSourceDelegate {
    static func log(_ message: String) {
        DispatchQueue.main.async { ZoomMeetingSDKClient.videoLog("Share channel: \(message)") }
    }

    /// Zoom did not start the share, or sending failed for good. A key for `ChannelRules.refusalSentence`. Main queue.
    var onRefused: ((String) -> Void)?
    /// The SDK stopped asking for frames (the share ended, ours or Zoom's). Main queue.
    var onStopped: (() -> Void)?

    /// How long to wait for `onStartSend` after asking Zoom to share, in seconds.
    static let startTimeout: TimeInterval = 6

    private let frameLock = NSLock()
    private var latest: CVPixelBuffer?
    private var latestSeq: UInt64 = 0

    // Touched only on `queue`.
    private let queue = DispatchQueue(label: "greenroom.zoomsharesender", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var sender: ZoomSDKShareSender?
    private var converter: I420Converter?
    private var target: (w: Int, h: Int)?
    private var lastData: UnsafeMutableRawPointer?
    private var sentSeq: UInt64 = 0
    private var lastSend: UInt64 = 0
    private var startedSending = false
    private var armed = false
    private var failures = 0
    private var statFrames = 0
    private var statStart = DispatchTime.now().uptimeNanoseconds
    private var startWork: DispatchWorkItem?

    private weak var source: StageFrameSource?

    func attach(_ newSource: StageFrameSource?) {
        source?.removeSink(self)
        source = newSource
        newSource?.addSink(self)
    }

    /// Zoom was asked to start the share: if it does not say go within `startTimeout`, that is a refusal.
    func armStartTimeout() {
        queue.async { [self] in
            armed = true
            startWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.armed, !self.startedSending else { return }
                self.armed = false
                Self.log("Zoom did not ask for frames within \(Int(Self.startTimeout)) s.")
                DispatchQueue.main.async { self.onRefused?("no-start") }
            }
            startWork = work
            queue.asyncAfter(deadline: .now() + Self.startTimeout, execute: work)
        }
    }

    /// Back to the start: no timer, no size, no frame.
    func reset() {
        frameLock.lock(); latest = nil; latestSeq = 0; frameLock.unlock()
        queue.async { [self] in
            armed = false
            startWork?.cancel(); startWork = nil
            timer?.cancel(); timer = nil
            sender = nil; converter = nil; target = nil; lastData = nil
            startedSending = false; failures = 0; sentSeq = 0
        }
    }

    // MARK: StageFrameSink

    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        frameLock.lock()
        latest = frame
        latestSeq &+= 1
        frameLock.unlock()
    }

    // MARK: ZoomSDKShareSourceDelegate

    func onStartSend(_ sender: ZoomSDKShareSender?) {
        Self.log("Zoom started our share (sender \(sender == nil ? "MISSING" : "present")); sending up to \(ChannelRules.shareFrameRate) fps.")
        queue.async { [self] in
            self.sender = sender
            armed = false
            startedSending = true
            failures = 0
            statFrames = 0; statStart = DispatchTime.now().uptimeNanoseconds
            startTimer()
        }
    }

    func onStopSend() {
        queue.async { [self] in
            Self.log("Zoom stopped our share.")
            startedSending = false
            timer?.cancel(); timer = nil
            sender = nil
        }
        DispatchQueue.main.async { [weak self] in self?.onStopped?() }
    }

    // MARK: Sending (on `queue`)

    private func startTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / ChannelRules.shareFrameRate), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func tick() {
        guard let sender else { return }
        frameLock.lock()
        let frame = latest, seq = latestSeq
        frameLock.unlock()
        guard let frame else { return }   // no picture yet: send nothing rather than black
        let now = DispatchTime.now().uptimeNanoseconds
        let fresh = seq != sentSeq
        guard fresh || now &- lastSend >= 1_000_000_000 else { return }

        if fresh {
            let sw = CVPixelBufferGetWidth(frame), sh = CVPixelBufferGetHeight(frame)
            if target == nil {
                target = (Int(ChannelRules.shareSendSize.width), Int(ChannelRules.shareSendSize.height))
                Self.log("sharing at \(target!.w)x\(target!.h).")
            }
            guard let target else { return }
            if converter == nil || converter!.sourceWidth != sw || converter!.sourceHeight != sh {
                let c = I420Converter(sourceWidth: sw, sourceHeight: sh, width: target.w, height: target.h)
                converter = c
                if c.isLetterboxed { Self.log("the picture is now \(sw)x\(sh); letterboxed into \(c.width)x\(c.height).") }
            }
            CVPixelBufferLockBaseAddress(frame, .readOnly)
            if let base = CVPixelBufferGetBaseAddress(frame), let c = converter {
                lastData = c.convert(base, rowBytes: CVPixelBufferGetBytesPerRow(frame))
            }
            CVPixelBufferUnlockBaseAddress(frame, .readOnly)
            sentSeq = seq
        }
        guard let data = lastData, let c = converter else { return }
        let result = sender.sendShareFrame(data.assumingMemoryBound(to: CChar.self), width: UInt32(c.width), height: UInt32(c.height),
                                           frameLength: UInt32(c.byteCount), format: ZoomSDKFrameDataFormat_I420_Limited)
        lastSend = now
        if result == ZoomSDKError_Success {
            failures = 0
            statFrames += 1
            if statFrames == 1 { Self.log("first frame handed to the SDK (\(c.width)x\(c.height)).") }
        } else {
            failures += 1
            if failures == 1 { Self.log("sendShareFrame returned \(ZoomMeetingSDKClient.errorName(result)) (\(result.rawValue)).") }
            if failures == 45 {   // about three seconds of frames in a row
                Self.log("sending failed for good; giving the single picture back.")
                timer?.cancel(); timer = nil
                DispatchQueue.main.async { [weak self] in self?.onRefused?("send-failed") }
            }
        }
        let elapsed = now &- statStart
        if elapsed >= 30_000_000_000 {
            Self.log(String(format: "%.1f fps achieved (at most %d).", Double(statFrames) / (Double(elapsed) / 1e9), ChannelRules.shareFrameRate))
            statFrames = 0; statStart = now
        }
    }
}
