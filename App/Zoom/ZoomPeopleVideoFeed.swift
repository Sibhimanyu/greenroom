//
//  ZoomPeopleVideoFeed.swift
//  Greenroom
//
//  Each other person's camera and the share, as plain frames for studio
//  recording (docs/specs/studio-recording.md, P2). One Zoom raw-data renderer
//  per person and one for the share; `sync` adds and removes them as the room
//  changes. The local user is never subscribed (the stage picture is ours).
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

/// One video frame of one person (or of the share), on the host clock.
struct PeopleFrame {
    /// The person's Zoom user id; for the share, the share source id.
    var userID: UInt32
    var isShare: Bool
    /// `kCVPixelFormatType_420YpCbCr8Planar`, from a pool: do not keep it long.
    var pixelBuffer: CVPixelBuffer
    /// The host clock when the frame arrived.
    var hostTime: CMTime
    var width: Int
    var height: Int
}

extension PeopleTier {
    /// The only place a tier becomes a Zoom size.
    var zoomResolution: ZoomSDKResolution {
        switch self {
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

    private var listeners: [Listener] { lock.lock(); defer { lock.unlock() }; return book.values }

    fileprivate final class Track: NSObject, ZoomSDKRendererDelegate {
        let id: UInt32
        let isShare: Bool
        weak var feed: ZoomPeopleVideoFeed?
        var renderer: ZoomSDKRenderer?
        var subscribed = false
        var attempts = 0
        var gaveUp = false
        var retry: DispatchWorkItem?

        init(id: UInt32, isShare: Bool, feed: ZoomPeopleVideoFeed) { self.id = id; self.isShare = isShare; self.feed = feed }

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

    // Shared with the SDK threads.
    private let lock = NSLock()
    private var running = false
    private var pool: CVPixelBufferPool?
    private var poolSize = (width: 0, height: 0)
    private var loggedPadding = false

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    /// Frames flow once `sync` names someone.
    private func start() {
        guard !started else { return }
        started = true
        lock.lock(); running = true; lock.unlock()
        Self.note("on.")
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
        Self.note("off: renderers destroyed.")
    }

    /// Main thread. One renderer for each of `people` (the local user left out)
    /// and one for the share's source, none when nil; the rest are destroyed.
    func sync(people wanted: [UInt32], shareSourceID: UInt32?) {
        guard started else { return }
        let me = ZoomSDK.shared().getMeetingService()?.getMeetingActionController().getMyself()?.getUserID()
        let others = Set(wanted).subtracting(me.map { [$0] } ?? [])
        let tier = PeopleRules.tier(count: others.count)

        for id in people.keys where !others.contains(id) {
            if let track = people.removeValue(forKey: id) { release(track) }
        }
        for id in others.sorted() {
            if let track = people[id] {
                if track.subscribed, track.renderer?.getResolution() != tier.zoomResolution {
                    let r = track.renderer?.setResolution(tier.zoomResolution)
                    Self.note("user \(id): size -> \(tier) (\(r.map { ZoomMeetingSDKClient.errorName($0) } ?? "no renderer")).")
                }
            } else {
                let track = Track(id: id, isShare: false, feed: self)
                people[id] = track
                subscribe(track, tier: tier)
            }
        }

        if let old = share, old.id != shareSourceID {
            release(old); share = nil
        }
        if let id = shareSourceID, share == nil {
            let track = Track(id: id, isShare: true, feed: self)
            share = track
            subscribe(track, tier: PeopleRules.shareTier)
        }
    }

    // MARK: Renderers (main thread)

    private func subscribe(_ track: Track, tier: PeopleTier) {
        track.retry = nil
        guard started, track.isShare ? share === track : people[track.id] === track else { return }
        guard let controller = ZoomSDK.shared().getRawDataController() else {
            refuse(track, tier: tier, why: "no raw data controller"); return
        }
        if track.renderer == nil {
            var made: ZoomSDKRenderer?
            let r = controller.createRender(&made)
            guard r == ZoomSDKError_Success, let made else {
                refuse(track, tier: tier, why: "createRender \(ZoomMeetingSDKClient.errorName(r)) = \(r.rawValue)"); return
            }
            made.delegate = track
            track.renderer = made
        }
        guard let renderer = track.renderer else { return }
        let wish = track.isShare ? PeopleRules.shareTier : tier
        _ = renderer.setResolution(wish.zoomResolution)
        let r = renderer.subscribe(track.id, rawDataType: track.isShare ? ZoomSDKRawDataType_Share : ZoomSDKRawDataType_Video)
        if r == ZoomSDKError_Success {
            track.subscribed = true
            Self.note("\(Self.label(track)): subscribed at \(wish).")
        } else {
            refuse(track, tier: tier, why: "subscribe \(ZoomMeetingSDKClient.errorName(r)) = \(r.rawValue)")
        }
    }

    /// A refusal: wait and ask again, up to the limit, then say so once.
    private func refuse(_ track: Track, tier: PeopleTier, why: String) {
        track.attempts += 1
        Self.note("\(Self.label(track)): refused (\(why)), attempt \(track.attempts) of \(PeopleRules.retryLimit + 1).")
        if track.attempts > PeopleRules.retryLimit {
            guard !track.gaveUp else { return }
            track.gaveUp = true
            listeners.forEach { $0.onRefused?(track.id, why) }
            return
        }
        let work = DispatchWorkItem { [weak self, weak track] in
            guard let self, let track else { return }
            let now = PeopleRules.tier(count: self.people.count)
            self.subscribe(track, tier: now)
        }
        track.retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(PeopleRules.retryWaitSeconds), execute: work)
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

    private static func label(_ track: Track) -> String { track.isShare ? "share \(track.id)" : "user \(track.id)" }

    private static func note(_ message: String) {
        // videoLog is main-actor; notes from SDK threads hop over.
        DispatchQueue.main.async { ZoomMeetingSDKClient.videoLog("People video: \(message)") }
    }

    // MARK: Frames (SDK threads)

    fileprivate func receive(_ data: ZoomSDKYUVRawDataI420?, from track: Track) {
        guard isRunning, let data, let y = data.getYBuffer(), let u = data.getUBuffer(), let v = data.getVBuffer() else { return }
        let width = Int(data.getStreamWidth()), height = Int(data.getStreamHeight())
        guard width > 0, height > 0 else { listeners.forEach { $0.onDropped?(track.id) }; return }
        // The header (ZoomSDKRenderer.h) has no stride or linesize accessor, only `getBufferLen`, so a
        // padded frame can only be told apart by its length. Refuse it rather than copy it skewed.
        guard DirectorRules.i420IsTightlyPacked(width: width, height: height, bufferLength: Int(data.getBufferLen())) else {
            if !loggedPadding {
                loggedPadding = true
                Self.note("frame \(width)x\(height) has buffer length \(data.getBufferLen()), not tightly packed; dropped.")
            }
            listeners.forEach { $0.onDropped?(track.id) }; return
        }
        let arrival = CMClockGetTime(CMClockGetHostTimeClock())

        lock.lock()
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
            listeners.forEach { $0.onDropped?(track.id) }; return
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
