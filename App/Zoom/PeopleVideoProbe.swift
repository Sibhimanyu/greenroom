//
//  PeopleVideoProbe.swift
//  Greenroom
//
//  DEBUG only. Studio recording P0 (docs/specs/studio-recording.md): in a live
//  meeting, subscribe raw video for everyone else plus the share and log, every
//  5 s, one line per track (size, frames per second over the window, frames
//  dropped, refusals) and the Meeting window's own video usage, so we can see
//  whether it degrades. "Debug > People Video Probe…" toggles it. Outside a
//  meeting it only logs "not in a meeting". Lines start "People probe:".
//

#if DEBUG
import Foundation
import ZoomSDK

@MainActor
final class PeopleVideoProbe {
    static let shared = PeopleVideoProbe()

    private final class Stats {
        var frames = 0
        var dropped = 0
        var width = 0, height = 0
        var refusals = 0
        var cameraOn: Bool?
    }

    private var client: ZoomMeetingSDKClient?
    private var feedToken: Int?
    private var timer: Timer?
    private let lock = NSLock()
    private var stats: [UInt32: Stats] = [:]   // key: user id, or share source id
    private var shareIDs = Set<UInt32>()
    private var windowStart = Date()
    private var running: Bool { timer != nil }

    private static func log(_ message: String) { ZoomMeetingSDKClient.videoLog("People probe: " + message) }

    /// The menu item: start, or stop when running.
    static func toggle(client: ZoomMeetingSDKClient) { shared.toggle(client: client) }

    private func toggle(client: ZoomMeetingSDKClient) {
        if running { stop(); return }
        guard !client.meetingRoster().isEmpty else { Self.log("not in a meeting"); return }
        self.client = client
        let feed = client.peopleFeed
        var mine = ZoomPeopleVideoFeed.Listener()
        mine.onFrame = { [weak self] f in self?.with(f.userID, share: f.isShare) { $0.frames += 1; $0.width = f.width; $0.height = f.height } }
        mine.onDropped = { [weak self] id in self?.with(id, share: nil) { $0.dropped += 1 } }
        mine.onCameraChange = { [weak self] id, on in self?.with(id, share: false) { $0.cameraOn = on } }
        mine.onRefused = { [weak self] id, why in
            self?.with(id, share: nil) { $0.refusals += 1 }
            Self.log("user/source \(id) refused for good: \(why)")
        }
        feedToken = feed.addListener(mine)
        syncNow()
        windowStart = Date()
        Self.log("started")
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func stop() {
        timer?.invalidate(); timer = nil
        // Only this probe's listener goes; the feed stops by itself when it was the last one.
        if let feed = client?.peopleFeed, let token = feedToken { feed.removeListener(token) }
        feedToken = nil
        lock.lock(); stats = [:]; shareIDs = []; lock.unlock()
        client = nil
        Self.log("stopped")
    }

    private func with(_ id: UInt32, share: Bool?, _ body: (Stats) -> Void) {
        lock.lock(); defer { lock.unlock() }
        let s = stats[id] ?? Stats()
        stats[id] = s
        if share == true { shareIDs.insert(id) }
        body(s)
    }

    private func syncNow() {
        guard let client else { return }
        // While the recording drives the feed, its plan stands (R142) and the probe only watches.
        guard client.peopleFeed.listenerCount <= 1 else { return }
        let people = client.meetingRoster().filter { !$0.isMyself }.map { $0.id }
        client.shareViewer.reconcile()
        let ask = PeopleFeedRules.Ask(tier: PeopleRules.tier(count: people.count))
        let plan = Dictionary(people.map { ($0, ask) }, uniquingKeysWith: { a, _ in a })
        client.peopleFeed.sync(plan: plan, shareSourceID: client.shareViewer.current?.sourceID,
                               cameraOn: Set(client.meetingRoster().filter { !$0.isMyself && $0.videoOn }.map { $0.id }),
                               summary: "probe asks for all \(plan.count)")
    }

    private func tick() {
        guard let client else { return }
        guard !client.meetingRoster().isEmpty else {
            Self.log("meeting ended")
            stop(); return
        }
        syncNow()
        let seconds = max(0.1, Date().timeIntervalSince(windowStart))
        windowStart = Date()
        lock.lock()
        let snapshot = stats.map { ($0.key, $0.value.frames, $0.value.dropped, $0.value.width, $0.value.height, $0.value.refusals, $0.value.cameraOn, shareIDs.contains($0.key)) }
        for s in stats.values { s.frames = 0; s.dropped = 0 }
        lock.unlock()
        if snapshot.isEmpty { Self.log("no tracks yet") }
        for (id, frames, dropped, w, h, refusals, camera, isShare) in snapshot.sorted(by: { $0.0 < $1.0 }) {
            let fps = Double(frames) / seconds
            Self.log("\(isShare ? "share" : "user") \(id) size=\(w)x\(h) fps=\(String(format: "%.1f", fps)) dropped=\(dropped) refusals=\(refusals)"
                     + (camera.map { " camera=\($0 ? "on" : "off")" } ?? ""))
        }
        let usage = client.meetingWindowVideoUsage()
        let held = [VideoTier.p720, .p360, .p180, .p90].map { "\($0.rawValue)p=\(usage.count($0))" }.joined(separator: " ")
        Self.log("meeting window holds \(held)")
    }
}
#endif
