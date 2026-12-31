//
//  ZoomPeopleVideoFeed.swift
//  Greenroom
//
//  Each other person's camera and the share, as plain frames for studio
//  recording (docs/specs/studio-recording.md, P2). One Zoom raw-data renderer
//  per person and one for the share; `sync` carries out the plan it is given
//  (who and at what size, `PeopleFeedRules`, R142). The local user is never subscribed (the stage picture is ours).
//
//  Zoom types stay in this file. Frames leave as `PeopleFrame`: an I420 frame
//  copied into a pooled planar CVPixelBuffer (`420YpCbCr8Planar`, no
//  conversion, full-range flag ignored), stamped with the host clock on
//  arrival (the audio feed's stamping). The share's `userID` is its share
//  SOURCE id. Calls into the SDK are main-thread; `onRawDataReceived` arrives
//  on SDK threads and only copies and hands on, never blocking.
//
//  Zoom's I420 frames carry no row stride (the SDK header has no stride accessor),
//  so rows are taken as tightly packed (stride = width, chroma = (width + 1) / 2);
//  `getBufferLen` is checked against that (`DirectorRules.i420IsTightlyPacked`) and a
//  frame that does not fit is dropped and said once. The frame's own millisecond
//  timestamp is not used: it is Zoom's clock, not ours.
//

import Foundation
import CoreMedia
import CoreVideo
import ZoomSDK

extension PeopleTier {
    /// The only place a tier becomes a Zoom size.
    var zoomResolution: ZoomSDKResolution {
        switch self {
        case .p90: return ZoomSDKResolution_90P
        case .p180: return ZoomSDKResolution_180P
        case .p360: return ZoomSDKResolution_360P
        case .p720: return ZoomSDKResolution_720P
        case .p1080: return ZoomSDKResolution_1080P
        }
    }
}

final class ZoomPeopleVideoFeed {
    /// One user of the feed (the director, the debug probe). Several may listen at once; the feed
    /// runs while any does.
    struct Listener {
        /// A frame, on an SDK thread. Never block in it.
        var onFrame: ((PeopleFrame) -> Void)?
        /// A person's camera turned on (true) or off (false). SDK thread.
        var onCameraChange: ((UInt32, Bool) -> Void)?
        /// Zoom would not give this person's (or the share's) video after all retries,
        /// with why. Called once per source, on the main thread.
        var onRefused: ((UInt32, String) -> Void)?
        /// A frame that could not be copied (no buffer, odd planes). SDK thread.
        var onDropped: ((UInt32) -> Void)?
    }

    private var book = ListenerBook<Listener>()

    /// The one owner of Zoom's raw recording, shared with the audio feed (R28.1). Zoom gives raw video
    /// and share frames to a client that is raw-recording; without it a subscribe says NoLicense.
    private let raw: ZoomRawRecording
    private var holdsRaw = false
    private var rawObserver: Int?
    private var rawRefusalLogged: String?

    init(rawRecording: ZoomRawRecording) { raw = rawRecording }

    /// Main thread. Adds a listener; the first one starts the feed. Keep the token to remove it.
    func addListener(_ listener: Listener) -> Int {
        lock.lock()
        let added = book.add(listener)
        lock.unlock()
        if added.isFirst { start() }
        return added.token
    }

    /// Main thread. Removes a listener; the last one stops the feed (renderers destroyed).
    /// A token already gone (the feed was stopped) does nothing.
    func removeListener(_ token: Int) {
        lock.lock()
        let last = book.remove(token)
        lock.unlock()
        if last { stop() }
    }

    func hasListener(_ token: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return book.contains(token)
    }

    /// How many listen now.
    var listenerCount: Int { lock.lock(); defer { lock.unlock() }; return book.values.count }

    private var listeners: [Listener] { lock.lock(); defer { lock.unlock() }; return book.values }

    fileprivate final class Track: NSObject, ZoomSDKRendererDelegate {
        let id: UInt32
        let isShare: Bool
        weak var feed: ZoomPeopleVideoFeed?
        var renderer: ZoomSDKRenderer?
        var subscribed = false
        var retryState = SubscribeRetry()
        var retry: DispatchWorkItem?
        /// The plan's size for this source, and whether it is still wanted (R142).
        var ask: PeopleFeedRules.Ask
        /// Zoom refused it: ask one size lower.
        var refused = false
        /// A size change Zoom refused, not to be asked again each tick.
        var refusedSize: PeopleTier?

        init(id: UInt32, isShare: Bool, ask: PeopleFeedRules.Ask, feed: ZoomPeopleVideoFeed) {
            self.id = id; self.isShare = isShare; self.ask = ask; self.feed = feed
        }

        /// The size to ask Zoom for now.
        var tier: PeopleTier { isShare ? PeopleRules.shareTier : PeopleFeedRules.askTier(ask.tier, refused: refused) }

        func onSubscribedUserDataOn() { if !isShare { feed?.listeners.forEach { $0.onCameraChange?(id, true) } } }
        func onSubscribedUserDataOff() { if !isShare { feed?.listeners.forEach { $0.onCameraChange?(id, false) } } }
        func onRawDataReceived(_ data: ZoomSDKYUVRawDataI420?) { feed?.receive(data, from: self) }
        func onSubscribedUserLeft() {}
        func onRendererBeDestroyed() {}
    }

    // Main-thread state.
    private var people: [UInt32: Track] = [:]
    private var share: Track?
    private var started = false
    /// Who had a camera on at the last `sync`, to see a camera turn on (R28.2).
    private var lastCameraOn: Set<UInt32> = []
    /// The plan in one line, without names; logged when it changes and with each refusal (R142).
    private var summary = ""

    // Shared with the SDK threads.
    private let lock = NSLock()
    private var running = false
    private var pool: CVPixelBufferPool?
    private var poolSize = (width: 0, height: 0)
    /// Per source (user id; the share's source id with bit 32 set): the size of the last frame, and
    /// the sources whose dropped frames were already said (R28.4).
    private var frameSizes: [UInt64: (width: Int, height: Int)] = [:]
    private var droppedLogged: Set<UInt64> = []

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    /// Frames flow once `sync` names someone.
    private func start() {
        guard !started else { return }
        started = true
        lock.lock(); running = true; frameSizes = [:]; droppedLogged = []; lock.unlock()
        Self.note("on.")
        // R28.1: raw video needs a raw recording, so the feed asks for it itself (shared with the audio
        // feed). The director's previews work before the owner presses record.
        ensureRawRecording()
        if rawObserver == nil {
            rawObserver = raw.observe { [weak self] on in
                guard let self, self.started, on else { return }
                // Someone else (the audio feed) started it: everything refused can go again now.
                Self.note("raw recording is on; asking again for everyone refused.")
                self.retryRefused()
            }
        }
    }

    /// Main thread. Holds the raw recording for the video, logging each change of answer once.
    @discardableResult
    private func ensureRawRecording() -> Bool {
        if holdsRaw { return true }
        if let refused = raw.acquire(.video) {
            let why = "\(refused.stage) \(ZoomMeetingSDKClient.errorName(refused.error)) = \(refused.error.rawValue)"
            if rawRefusalLogged != why {
                rawRefusalLogged = why
                Self.note("no raw recording for the video (\(why)); will ask again.")
            }
            return false
        }
        holdsRaw = true
        rawRefusalLogged = nil
        Self.note("holding the raw recording for video.")
        return true
    }

    /// R28.2: raw recording came on, or the camera did: every refused track starts its quick schedule again, now.
    private func retryRefused() {
        for track in Array(people.values) + (share.map { [$0] } ?? []) where !track.subscribed && track.ask.needed {
            if track.retryState.trigger() || track.renderer == nil {
                track.refused = false
                track.retry?.cancel()
                subscribe(track)
            }
        }
    }

    /// Main thread. Stops the feed for everyone and forgets every listener (the meeting ended). Safe to call
    /// again and when nothing runs.
    func stop() {
        lock.lock(); running = false; book.removeAll(); pool = nil; poolSize = (0, 0); lock.unlock()
        guard started || !people.isEmpty || share != nil else { return }
        started = false
        for track in Array(people.values) { release(track) }
        people = [:]
        if let share { release(share) }
        share = nil
        lastCameraOn = []
        summary = ""
        if let token = rawObserver { raw.stopObserving(token); rawObserver = nil }
        if holdsRaw { holdsRaw = false; raw.release(.video) }
        Self.note("off: renderers destroyed.")
    }

    /// Main thread. One renderer for each person in `plan` (the local user left out), at its size, and one for the
    /// share's source, none when nil; the rest are destroyed. `summary` is the plan's log line.
    func sync(plan: [UInt32: PeopleFeedRules.Ask], shareSourceID: UInt32?, cameraOn: Set<UInt32> = [], summary line: String) {
        guard started else { return }
        // R28.2: a camera turning on is a reason to ask again for a person Zoom refused.
        let newlyOn = cameraOn.subtracting(lastCameraOn)
        lastCameraOn = cameraOn
        if line != summary { summary = line; Self.note("\(line).") }
        let me = ZoomSDK.shared().getMeetingService()?.getMeetingActionController().getMyself()?.getUserID()
        var wanted = plan
        if let me { wanted[me] = nil }

        for id in Array(people.keys) where wanted[id] == nil {
            if let track = people.removeValue(forKey: id) { release(track) }
        }
        // The biggest first: Zoom serves them in the order asked.
        for (id, ask) in wanted.sorted(by: { ($1.value.tier, $0.key) < ($0.value.tier, $1.key) }) {
            guard let track = people[id] else {
                let track = Track(id: id, isShare: false, ask: ask, feed: self)
                people[id] = track
                subscribe(track)
                continue
            }
            if ask.tier != track.ask.tier { track.refused = false }   // a new size is asked as planned
            track.ask = ask
            if track.subscribed {
                let tier = track.tier
                guard tier != track.refusedSize, track.renderer?.getResolution() != tier.zoomResolution else { continue }
                let r = track.renderer?.setResolution(tier.zoomResolution)
                track.refusedSize = r == ZoomSDKError_Success ? nil : tier
                Self.note("user \(id): size -> \(tier) (\(r.map { ZoomMeetingSDKClient.errorName($0) } ?? "no renderer")).")
            } else if newlyOn.contains(id), track.retryState.trigger() {
                Self.note("user \(id): camera on; asking again.")
                track.refused = false
                track.retry?.cancel()
                subscribe(track)
            } else if ask.needed, track.retry == nil {
                subscribe(track)   // its retry fell due while it was not wanted
            }
        }

        if let old = share, old.id != shareSourceID {
            release(old); share = nil
        }
        if let id = shareSourceID, share == nil {
            let track = Track(id: id, isShare: true, ask: PeopleFeedRules.Ask(tier: PeopleRules.shareTier), feed: self)
            share = track
            subscribe(track)
        }
    }

    // MARK: Renderers (main thread)

    private func subscribe(_ track: Track) {
        track.retry = nil
        guard started, track.isShare ? share === track : people[track.id] === track else { return }
        // R28.1: with no raw recording a subscribe says NoLicense; try to hold it first (it may have been refused
        // earlier, say a participant the host has not allowed yet).
        _ = ensureRawRecording()
        guard let controller = ZoomSDK.shared().getRawDataController() else {
            refuse(track, why: "no raw data controller"); return
        }
        if track.renderer == nil {
            var made: ZoomSDKRenderer?
            let r = controller.createRender(&made)
            guard r == ZoomSDKError_Success, let made else {
                refuse(track, why: "createRender \(ZoomMeetingSDKClient.errorName(r)) = \(r.rawValue)"); return
            }
            made.delegate = track
            track.renderer = made
        }
        guard let renderer = track.renderer else { return }
        let wish = track.tier
        track.refusedSize = nil
        _ = renderer.setResolution(wish.zoomResolution)
        let r = renderer.subscribe(track.id, rawDataType: track.isShare ? ZoomSDKRawDataType_Share : ZoomSDKRawDataType_Video)
        if r == ZoomSDKError_Success {
            track.subscribed = true
            let wasRefused = track.retryState.succeeded()
            Self.note("\(Self.label(track)): subscribed at \(wish)\(wasRefused ? " (after being refused)" : "") (raw recording \(raw.isRunning ? "on" : "off")).")
            // R28.4: say so when a subscription that succeeded brings no picture.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self, weak track] in
                guard let self, let track, track.subscribed, track.renderer != nil else { return }
                self.lock.lock(); let got = self.frameSizes[Self.key(track)] != nil; self.lock.unlock()
                if !got { Self.note("\(Self.label(track)): subscribed 6 s ago, no frame yet.") }
            }
        } else {
            refuse(track, why: "subscribe \(ZoomMeetingSDKClient.errorName(r)) = \(r.rawValue)")
        }
    }

    /// A refusal (R28.2): ask again soon, then slowly, and never give up for good. Each new reason, and
    /// the move to the slow schedule, is said once; the listeners hear of the refusal once.
    private func refuse(_ track: Track, why: String) {
        track.refused = true
        let verdict = track.retryState.failed(why: why)
        if verdict.logIt {
            let wait = Int(verdict.wait)
            Self.note("\(Self.label(track)): refused (\(why)); asking again in \(wait) s while wanted, and after that whenever raw recording or the camera turns on. Plan: \(summary).")
        }
        if verdict.reportRefusal { listeners.forEach { $0.onRefused?(track.id, why) } }
        let work = DispatchWorkItem { [weak self, weak track] in
            guard let self, let track else { return }
            track.retry = nil
            // R142: only while the person is still wanted; `sync` asks when they are again.
            guard track.ask.needed else { return }
            self.subscribe(track)
        }
        track.retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + verdict.wait, execute: work)
    }

    private func release(_ track: Track) {
        track.retry?.cancel(); track.retry = nil
        guard let renderer = track.renderer else { return }
        if track.subscribed { _ = renderer.unSubscribe() }
        renderer.delegate = nil
        _ = ZoomSDK.shared().getRawDataController()?.destroyRender(renderer)
        track.renderer = nil
        track.subscribed = false
    }

    private static func key(_ track: Track) -> UInt64 { track.isShare ? (UInt64(1) << 32) | UInt64(track.id) : UInt64(track.id) }

    private static func label(_ track: Track) -> String { track.isShare ? "share \(track.id)" : "user \(track.id)" }

    private static func note(_ message: String) {
        // videoLog is main-actor; notes from SDK threads hop over.
        DispatchQueue.main.async { ZoomMeetingSDKClient.videoLog("People video: \(message)") }
    }

    // MARK: Frames (SDK threads)

    fileprivate func receive(_ data: ZoomSDKYUVRawDataI420?, from track: Track) {
        guard isRunning, let data, let y = data.getYBuffer(), let u = data.getUBuffer(), let v = data.getVBuffer() else { return }
        let width = Int(data.getStreamWidth()), height = Int(data.getStreamHeight())
        guard width > 0, height > 0 else { dropped(track, "zero size"); return }
        // The header (ZoomSDKRenderer.h) has no stride or linesize accessor, only `getBufferLen`, so a
        // padded frame can only be told apart by its length. Refuse it rather than copy it skewed.
        guard DirectorRules.i420IsTightlyPacked(width: width, height: height, bufferLength: Int(data.getBufferLen())) else {
            dropped(track, "frame \(width)x\(height) has buffer length \(data.getBufferLen()), not tightly packed")
            return
        }
        let arrival = CMClockGetTime(CMClockGetHostTimeClock())

        // R28.4: the first frame of each source, and each change of size, with its size.
        lock.lock()
        let previous = frameSizes[Self.key(track)]
        if previous?.width != width || previous?.height != height {
            frameSizes[Self.key(track)] = (width, height)
            let first = previous == nil
            lock.unlock()
            Self.note("\(Self.label(track)): \(first ? "first frame" : "frame size now") \(width)x\(height) (buffer \(data.getBufferLen()) bytes).")
            lock.lock()
        }
        if pool == nil || poolSize.width != width || poolSize.height != height {
            var made: CVPixelBufferPool?
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8Planar,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any],
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &made)
            pool = made; poolSize = (width, height)
        }
        let source = pool
        lock.unlock()

        var buffer: CVPixelBuffer?
        guard let source, CVPixelBufferPoolCreatePixelBuffer(nil, source, &buffer) == kCVReturnSuccess, let buffer else {
            dropped(track, "no pixel buffer for \(width)x\(height)"); return
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        Self.copyPlane(from: y, width: width, rows: height, into: buffer, plane: 0)
        let cw = (width + 1) / 2, ch = (height + 1) / 2
        Self.copyPlane(from: u, width: cw, rows: ch, into: buffer, plane: 1)
        Self.copyPlane(from: v, width: cw, rows: ch, into: buffer, plane: 2)
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let frame = PeopleFrame(userID: track.id, isShare: track.isShare, pixelBuffer: buffer,
                                hostTime: arrival, width: width, height: height)
        for l in listeners { l.onFrame?(frame) }
    }

    /// A frame that could not be used: said once per source with why, then counted by the listeners.
    private func dropped(_ track: Track, _ why: String) {
        lock.lock(); let first = droppedLogged.insert(Self.key(track)).inserted; lock.unlock()
        if first { Self.note("\(Self.label(track)): frame dropped, \(why).") }
        listeners.forEach { $0.onDropped?(track.id) }
    }

    private static func copyPlane(from source: UnsafeMutablePointer<CChar>, width: Int, rows: Int, into buffer: CVPixelBuffer, plane: Int) {
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { return }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
        if stride == width {
            memcpy(base, source, width * rows)
        } else {
            for row in 0..<rows { memcpy(base + row * stride, source + row * width, width) }
        }
    }
}
