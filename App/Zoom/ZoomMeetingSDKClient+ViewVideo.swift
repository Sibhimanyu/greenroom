//
//  ZoomMeetingSDKClient+ViewVideo.swift
//  Greenroom
//
//  Render elements for the view windows (.context/meeting-views-plan.md, section 2).
//
//  Each open view window owns its elements, keyed by the window and a slot in it
//  (the stage, a person's tile, a multi-speaker place, your own picture). They
//  are ordinary normal elements (createNormalVideoElement:), made one per slot
//  from the same process-wide container the Meeting window uses, and never shared
//  with it: a view has one superview, and an element belongs to one window for
//  life. The Meeting window keeps its own maps (participantElements and the
//  stage); the budget sees both (VideoBudget).
//
//  The lessons of the Meeting window apply unchanged:
//    - a subscription made before the view is in a VISIBLE window never draws, so
//      the element is made first and subscribed only once `window.isVisible`;
//    - the `userid` is the first and usually the only request (R2.7): the view's
//      size picks the tier; a lower tier (the budget) is one setResolution made
//      no earlier than 4 s later, because asked 0 to 2 s after the userid Zoom
//      refused it with code 7 (E3.12). A code 7 is asked again 2 s later, not
//      after the 8 s wait (R7.6), and never on an element the pixels show drawing;
//    - a closed window's elements stay warm for a minute (R12, WarmVideoPool):
//      the same window, or another showing the same person at the same tier,
//      takes them back with no request at all;
//    - setting `userid` already subscribes (ElementRecovery, SubscribeBackoff.swift):
//      an explicit subscribeVideo(true) on such an element is refused with code
//      7 (88 of 88 on 2026-11-23), so it is made only while dataType is None.
//      A new person gets an element of their own (R2.6); at most two seconds apart per slot,
//      half a second apart across slots, and capped;
//    - a second element asking for a remote user another element already
//      holds is refused (code 7) too: every such subscription on 2026-11-13
//      and 2026-11-16 was. The refusal lines name the other holders.
//
//  Everything is logged to Greenroom-video.log with a "View window:" prefix.
//
import AppKit
import Foundation
import ZoomSDK

struct ViewVideoKey: Hashable {
    let view: MeetingView
    let slot: ViewSlot

    var text: String { "\(view.rawValue)/\(slot)" }
}

@MainActor
final class ViewVideoStore {

    final class Entry {
        let element: ZoomSDKNormalVideoElement
        var userID: UInt32
        var tier: VideoTier
        var lastFrame: NSRect
        var watch: ElementWatch
        var subscribed: Bool { watch.subscribed }
        var subscribedAt: Date? { watch.subscribedAt }
        var gotVideo = false
        var nextSwitchAt = Date().addingTimeInterval(2)
        var warnedNoVideo = false
        /// R6.2, R8.6: whether the pixels show it drawing, and since when.
        var draw: VideoDrawWatch
        var loggedNoDrawing = false
        /// The key it had before it was parked warm, for the log.
        var key: ViewVideoKey

        init(key: ViewVideoKey, element: ZoomSDKNormalVideoElement, userID: UInt32, tier: VideoTier,
             frame: NSRect, notBefore: Date, now: Date = Date()) {
            self.key = key
            self.element = element
            self.userID = userID
            self.tier = tier
            self.lastFrame = frame
            self.watch = ElementWatch(notBefore: notBefore, userSetAt: now)
            self.draw = VideoDrawWatch(since: now)
        }

        /// Your own picture: free, and never a setResolution (R2.5).
        var ownVideo: Bool { key.slot == .selfView }
    }

    private(set) var entries: [ViewVideoKey: Entry] = [:]
    /// R12: elements a closed window gave back, still subscribed, by handle.
    var warm = WarmVideoPool<ObjectIdentifier>()
    private(set) var parked: [ObjectIdentifier: Entry] = [:]
    /// One window screenshot at a time for the drawing check (R6.2).
    var capturing = false
    var captureFailedLogged = false
    /// Per slot, across the fresh elements that replace one another.
    var backoffs: [ViewVideoKey: SubscribeBackoff] = [:]
    var rebuilds: [ViewVideoKey: Int] = [:]
    var gaveUp: Set<ViewVideoKey> = []
    var retiredAt: [ViewVideoKey: Date] = [:]

    func forget(_ key: ViewVideoKey) {
        backoffs.removeValue(forKey: key)
        rebuilds.removeValue(forKey: key)
        gaveUp.remove(key)
        retiredAt.removeValue(forKey: key)
    }

    func entry(for element: ZoomSDKVideoElement) -> Entry? {
        entries.values.first { $0.element === element } ?? parked[ObjectIdentifier(element)]
    }

    func park(_ entry: Entry) { parked[ObjectIdentifier(entry.element)] = entry }
    func unpark(_ handle: ObjectIdentifier) -> Entry? { parked.removeValue(forKey: handle) }

    func set(_ entry: Entry) { entries[entry.key] = entry }
    func remove(_ key: ViewVideoKey) { entries.removeValue(forKey: key) }

    /// What the view windows hold against the budget, warm elements included
    /// (R12.4): your own picture is free.
    var usage: VideoUsage {
        var usage = liveUsage
        for (tier, n) in warm.usage.counts { for _ in 0..<n { usage.take(tier) } }
        return usage
    }

    /// The same without the warm elements.
    var liveUsage: VideoUsage {
        var usage = VideoUsage()
        for entry in entries.values where entry.key.slot != .selfView { usage.take(entry.tier) }
        return usage
    }

    /// The tier each held slot has, for the allocation's "keep what runs" pass.
    func tier(of key: ViewVideoKey) -> VideoTier? { entries[key]?.tier }
}

@MainActor
extension ZoomMeetingSDKClient {

    static func viewLog(_ message: String) { videoLog("View window: " + message) }

    // MARK: Who the stage shows

    /// The way the Meeting window picks: spotlight, then a local pin, then whoever
    /// speaks. A 1:1 shows the other person; alone is nil ("Waiting for others").
    func stagePerson() -> RosterEntry? {
        let roster = meetingRoster()
        let others = roster.filter { !$0.isMyself }
        guard !others.isEmpty else { return nil }
        let id = others.first(where: \.isSpotlighted)?.id ?? others.first(where: \.isPinned)?.id ?? speakerToShow()
        return others.first { $0.id == id } ?? others.first
    }

    // MARK: Elements

    /// The video view for one slot, made if it is new and sized to `frame`, and
    /// subscribed once it is in a visible window. nil when the SDK would not make
    /// an element (logged). `tier` comes from VideoBudget.
    func viewVideoView(_ key: ViewVideoKey, userID: UInt32, frame: NSRect, tier: VideoTier, scale: CGFloat = 2) -> NSView? {
        guard didInit, frame.width > 0, frame.height > 0 else { return nil }
        guard let entry = viewVideo.entries[key] else {
            if let warm = takeWarmViewElement(key, userID: userID, frame: frame, tier: tier, scale: scale) { return warm }
            return makeViewElement(key, userID: userID, frame: frame, tier: tier)
        }
        if entry.lastFrame != frame {
            entry.lastFrame = frame
            _ = entry.element.resize(frame)
        }
        let now = Date()
        if entry.userID != userID, now >= entry.nextSwitchAt {
            // A different person: their own element (R2.6). A new `userid` on this one could leave the last
            // person's picture under the new name. This one stays warm, so going back to them is instant.
            let old = entry.userID
            parkViewVideo(key)
            Self.viewLog("new person \(old) -> \(userID) key=\(key.text): their own element")
            // Theirs first, if it is still warm: making room could release the very one wanted.
            var view = takeWarmViewElement(key, userID: userID, frame: frame, tier: tier, scale: scale)
            if view == nil {
                var others = meetingWindowVideoUsage()
                for (tier, n) in viewVideo.liveUsage.counts { for _ in 0..<n { others.take(tier) } }
                let ask = VideoRequest(key: key.text, priority: 0, wanted: tier, floor: tier, current: nil)
                releaseWarm(viewVideo.warm.evictions(for: [ask], external: others), why: "the new person's place needs the budget")
                view = makeViewElement(key, userID: userID, frame: frame, tier: tier)
            }
            viewVideo.entries[key]?.nextSwitchAt = now.addingTimeInterval(2)
            return view
        }
        if entry.watch.freshPending {
            // VideoArrival: video came to an element subscribed while it drew an avatar.
            retireViewElement(entry, why: "video arrived after an avatar subscribe; fresh element while it flows")
            viewVideo.retiredAt[key] = now
            return makeViewElement(key, userID: entry.userID, frame: frame, tier: tier)
        }
        if entry.draw.reusedButNotDrawing {
            retireViewElement(entry, why: "taken back warm, but \(entry.draw.taken) samples never saw it draw; fresh element")
            viewVideo.retiredAt[key] = now
            return makeViewElement(key, userID: entry.userID, frame: frame, tier: tier)
        }
        noteRender(entry.element, watch: &entry.watch, label: "View window: \(key.text) user=\(entry.userID)")
        let rebuilds = viewVideo.rebuilds[key] ?? 0
        switch recoveryAction(entry.element, watch: entry.watch, now: now, rebuilds: rebuilds, drawing: entry.draw.drawing) {
        case .recovered:
            let why = entry.draw.drawing ? "the pixels show it drawing - forgetting the refusal, asking nothing again"
                                         : "camera is off (avatar) - forgetting the refusal, keeping this element"
            entry.watch.recoveredByVideo()
            viewVideo.backoffs[key]?.reset()
            Self.viewLog("\(why) key=\(key.text) \(Self.tag(entry.element))")
        case .retry:
            let quick = entry.watch.quickRefusal
            entry.watch.readyToRetry()
            Self.viewLog("refused, wait over (dataType=\(entry.element.getDataType().rawValue)) - one more ask on the same element"
                + " (\(quick ? "quick retry \(entry.watch.quickRetries) of \(ElementRecovery.maxQuickRetries)" : "patient retry"),"
                + " refused=\(entry.watch.refusedRequest?.rawValue ?? "unknown"))"
                + " key=\(key.text) \(Self.tag(entry.element)) \(Self.layerProbe(entry.element))")
        case .rebuild:
            viewVideo.rebuilds[key] = rebuilds + 1
            Self.viewLog("before retiring key=\(key.text) \(Self.tag(entry.element)) \(Self.layerProbe(entry.element))")
            retireViewElement(entry, why: "refused; fresh element \(rebuilds + 1) of \(ElementRecovery.maxRebuilds)")
            viewVideo.retiredAt[key] = now
            return makeViewElement(key, userID: entry.userID, frame: frame, tier: tier)
        case .giveUp:
            if viewVideo.gaveUp.insert(key).inserted {
                Self.viewLog("GIVING UP key=\(key.text) user=\(entry.userID) \(Self.tag(entry.element))"
                    + " after \(rebuilds) fresh elements (others holding this user:"
                    + " \(otherHolders(of: entry.userID, except: entry.element))); a camera toggle tries again")
            }
        case .fine, .wait:
            break
        }
        subscribeIfReady(entry, tier: tier)
        return entry.element.getVideoView()
    }

    private func makeViewElement(_ key: ViewVideoKey, userID: UInt32, frame: NSRect, tier: VideoTier) -> NSView? {
        guard let container = ZoomSDK.shared().getMeetingService()?.getVideoContainer() else { return nil }
        adopt(container: container)
        var element = ZoomSDKNormalVideoElement(frame: frame)
        let made = container.createNormalVideoElement(&element)
        guard made == ZoomSDKError_Success else {
            Self.viewLog("FAILED step=createNormalVideoElement code=\(made.rawValue) key=\(key.text)")
            return nil
        }
        element.userid = userID
        let notBefore = (viewVideo.retiredAt[key] ?? .distantPast).addingTimeInterval(ElementRecovery.freshDelay)
        let entry = ViewVideoStore.Entry(key: key, element: element, userID: userID, tier: tier,
                                         frame: frame, notBefore: notBefore)
        viewVideo.set(entry)
        Self.viewLog("created key=\(key.text) user=\(userID) \(Self.tag(element)) tier=\(tier.rawValue)p"
            + " frame=\(Int(frame.width))x\(Int(frame.height)) request=userid")
        return element.getVideoView()
    }

    /// R12.2: a warm element for this person at the tier this place would hold,
    /// handed back with no request at all. Its view goes into the new host.
    private func takeWarmViewElement(_ key: ViewVideoKey, userID: UInt32, frame: NSRect, tier: VideoTier,
                                     scale: CGFloat) -> NSView? {
        guard !viewVideo.warm.isEmpty else { return nil }
        let now = Date()
        let held = VideoFirstAsk.plan(wish: tier, heightPixels: Double(frame.height * scale),
                                      ownVideo: key.slot == .selfView, userSetAt: now).tier
        guard let warm = viewVideo.warm.take(user: userID, tier: held, at: now),
              let entry = viewVideo.unpark(warm.handle) else { return nil }
        let from = entry.key
        entry.key = key
        entry.lastFrame = frame
        _ = entry.element.resize(frame)
        entry.draw = VideoDrawWatch(since: now, reused: true)
        entry.loggedNoDrawing = false
        entry.warnedNoVideo = false
        viewVideo.set(entry)
        Self.viewLog("reused warm key=\(key.text) from=\(from.text) user=\(userID) \(Self.tag(entry.element)) tier=\(held.rawValue)p"
            + " parked=\(String(format: "%.1f", now.timeIntervalSince(warm.parkedAt)))s - no request")
        return entry.element.getVideoView()
    }

    /// Unsubscribes and destroys a slot's element; the slot's counters stay.
    private func retireViewElement(_ entry: ViewVideoStore.Entry, why: String) {
        _ = entry.element.subscribeVideo(false)
        _ = videoContainer?.clean(entry.element)
        entry.element.getVideoView().removeFromSuperview()
        viewVideo.remove(entry.key)
        Self.viewLog("retired key=\(entry.key.text) user=\(entry.userID) \(Self.tag(entry.element)) - \(why)")
    }

    private func subscribeIfReady(_ entry: ViewVideoStore.Entry, tier: VideoTier) {
        let now = Date()
        let label = "View window: \(entry.key.text)"
        guard entry.element.getVideoView().window?.isVisible == true else { return }
        guard ElementRecovery.mayAsk(watch: entry.watch, gaveUp: viewVideo.gaveUp.contains(entry.key), now: now) else {
            // Subscribed: the plan's one later setResolution, when it is due (R2.7).
            var watch = entry.watch
            let asked = paceLowering(entry.element, watch: &watch, label: label)
            entry.watch = ElementWatch.merged(pass: watch, stored: entry.watch)
            if asked { entry.draw.noteRequest(at: now) }
            return
        }
        if entry.watch.plan == nil { entry.tier = tier }
        let requestsBefore = entry.watch.lastRequestAt
        // A copy across the SDK calls: a callback inside them writes entry.watch (exclusivity).
        var watch = entry.watch
        let paced = paceSubscribe(entry.element, watch: &watch, wish: tier, ownVideo: entry.ownVideo, label: label)
        entry.watch = ElementWatch.merged(pass: watch, stored: entry.watch)
        if entry.watch.lastRequestAt != requestsBefore { entry.draw.noteRequest(at: now) }
        if let plan = entry.watch.plan { entry.tier = plan.tier }
        guard let (setCode, sub, implicit) = paced else { return }
        let others = otherHolders(of: entry.userID, except: entry.element)
        if sub == ZoomSDKError_Success {
            let shown = entry.element.showVideo(true)
            if shown != ZoomSDKError_Success { Self.viewLog("FAILED step=showVideo code=\(shown.rawValue) key=\(entry.key.text)") }
            entry.watch.subscribed = true
            entry.watch.subscribedAt = now
            entry.gotVideo = false
            Self.viewLog((implicit ? "subscribed by userid (no explicit ask) key=" : "subscribed key=")
                + "\(entry.key.text) user=\(entry.userID) \(Self.tag(entry.element))"
                + " tier=\(entry.tier.rawValue)p setResolution=\(setCode) others=\(others) \(Self.layerProbe(entry.element))")
        } else {
            Self.viewLog("FAILED step=subscribeVideo code=\(sub.rawValue) key=\(entry.key.text) user=\(entry.userID)")
            backOff(entry, code: Int(sub.rawValue), at: now)
        }
    }

    /// Notes a refusal (R7.6). Returns the run's count and the wait before acting.
    @discardableResult
    private func backOff(_ entry: ViewVideoStore.Entry, code: Int, at now: Date) -> (attempts: Int, wait: TimeInterval) {
        let step = viewVideo.backoffs[entry.key, default: SubscribeBackoff()].failed(at: now)
        let wait = entry.watch.noteRefusal(code: code, at: now, backoffDelay: step.delay)
        entry.draw.noteRefusal(at: now)
        return (step.attempts, wait)
    }

    // MARK: Status, for the black-window fallback

    /// How long this slot has been subscribed without a video frame being reported.
    func viewVideoWaiting(_ key: ViewVideoKey) -> TimeInterval? {
        guard let entry = viewVideo.entries[key], entry.subscribed, !entry.gotVideo,
              let at = entry.subscribedAt else { return nil }
        // The SDK only calls onRenderDataTypeChanged when a camera turns on or
        // off, so a window opened while the camera is already on never hears
        // that video arrived (a view window said "Video didn't start" over
        // your own picture, 2026-11-16). Ask the element itself.
        if entry.element.getDataType() == VideoRenderDataType_Video {
            entry.gotVideo = true
            return nil
        }
        return Date().timeIntervalSince(at)
    }

    /// Once per slot: the line that says the black window happened.
    func noteViewVideoMissing(_ key: ViewVideoKey) {
        guard let entry = viewVideo.entries[key], !entry.warnedNoVideo else { return }
        entry.warnedNoVideo = true
        Self.viewLog("no video after 6s key=\(key.text) user=\(entry.userID) tier=\(entry.tier.rawValue)p")
    }

    // MARK: Delegate hooks (called from the video container delegate)

    func noteViewVideoFailure(_ element: ZoomSDKVideoElement, code: Int, reason: String) -> Bool {
        guard let entry = viewVideo.entry(for: element) else { return false }
        let now = Date()
        let head = "SUBSCRIBE FAIL key=\(entry.key.text) code=\(code) user=\(entry.userID) \(Self.tag(element)) \(reason)"
        let others = otherHolders(of: entry.userID, except: element)
        if viewVideo.entries[entry.key] !== entry {
            // Refused while warm: it is no use to anyone (R12.1).
            let handle = ObjectIdentifier(entry.element)
            _ = viewVideo.warm.remove(handle)
            Self.viewLog(head + " - refused while warm")
            releaseWarm([handle], why: "refused while warm")
            return true
        }
        if entry.watch.isRepeatRefusal(at: now) {
            Self.viewLog(head + " - same refusal again, not counted")
            return true
        }
        let refused = entry.watch.lastRequest?.rawValue ?? "unknown"
        let sinceRequest = Self.since(entry.watch.lastRequestAt, now)
        let wasDrawing = entry.draw.drawing
        let step = backOff(entry, code: code, at: now)
        Self.viewLog(head + " others=\(others) dataType=\(element.getDataType().rawValue) \(Self.layerProbe(element))"
            + " refused=\(refused) sinceRequest=\(sinceRequest) wasDrawing=\(wasDrawing)"
            + " - \(code == ElementRecovery.slowDownCode ? "code 7 means slow down" : "refused"): waiting \(Self.seconds(step.wait)),"
            + " checking the pixels, then \(refused == "resolution" ? "the refused setResolution is asked again" : "a fresh element") unless it draws"
            + " (refusal \(step.attempts), fresh elements so far \(viewVideo.rebuilds[entry.key] ?? 0)/\(ElementRecovery.maxRebuilds))")
        return true
    }

    func noteViewVideoDataType(_ element: ZoomSDKVideoElement, type: VideoRenderDataType) -> Bool {
        guard let entry = viewVideo.entry(for: element) else { return false }
        let word = type == VideoRenderDataType_Video ? "video" : type == VideoRenderDataType_Avatar ? "avatar" : "none"
        Self.viewLog("render data type key=\(entry.key.text) user=\(entry.userID) \(Self.tag(element)) type=\(word)"
            + " sublayers=\(element.getVideoView().layer?.sublayers?.count ?? -1)")
        if entry.watch.noteDataType(Self.renderedKind(type)) == .freshElement {
            Self.viewLog("subscribed while it drew an avatar: a fresh element on the next pass key=\(entry.key.text)")
        }
        if type == VideoRenderDataType_Video {
            if entry.warnedNoVideo, let at = entry.subscribedAt {
                Self.viewLog("video arrived after \(Int(Date().timeIntervalSince(at)))s key=\(entry.key.text)")
            }
            entry.gotVideo = true
            // Not a reason to subscribe again (refused, code 7).
            if viewVideo.gaveUp.remove(entry.key) != nil {
                viewVideo.rebuilds[entry.key] = 0
                viewVideo.backoffs[entry.key]?.reset()
                Self.viewLog("camera came on after giving up - trying again key=\(entry.key.text)")
            }
        }
        return true
    }

    // MARK: Releasing

    /// Gives a slot's element back for good: unsubscribed and cleaned.
    func releaseViewVideo(_ key: ViewVideoKey) {
        guard let entry = viewVideo.entries[key] else { return }
        destroyViewElement(entry)
        viewVideo.remove(key)
        viewVideo.forget(key)
        Self.viewLog("released key=\(key.text) \(Self.tag(entry.element))")
    }

    private func destroyViewElement(_ entry: ViewVideoStore.Entry) {
        _ = entry.element.subscribeVideo(false)
        _ = videoContainer?.clean(entry.element)
        entry.element.getVideoView().removeFromSuperview()
    }

    /// R12.1: a slot the window no longer shows. An element that was showing
    /// video (drawing, or presumed) stays subscribed, out of every window, for
    /// `WarmVideo.keepFor`; anything else is released.
    func parkViewVideo(_ key: ViewVideoKey) {
        guard let entry = viewVideo.entries[key] else { return }
        let showing = entry.draw.drawing || entry.draw.presumedAt != nil
        guard showing, entry.watch.refusedUntil == nil, !entry.watch.freshPending,
              !viewVideo.gaveUp.contains(key) else {
            releaseViewVideo(key)
            return
        }
        let now = Date()
        entry.element.getVideoView().removeFromSuperview()
        viewVideo.remove(key)
        viewVideo.forget(key)
        viewVideo.park(entry)
        let over = viewVideo.warm.park(WarmVideoEntry(handle: ObjectIdentifier(entry.element), user: entry.userID,
                                                      tier: entry.tier, free: entry.ownVideo, parkedAt: now))
        Self.viewLog("parked warm key=\(key.text) user=\(entry.userID) \(Self.tag(entry.element)) tier=\(entry.tier.rawValue)p"
            + " for \(Int(WarmVideo.keepFor))s (warm now \(viewVideo.warm.entries.count))")
        releaseWarm(over, why: "more than \(WarmVideo.maxEntries) warm")
        // Nothing else may tick while every window is closed: expire on time.
        DispatchQueue.main.asyncAfter(deadline: .now() + WarmVideo.keepFor + 0.5) { [weak self] in
            self?.expireWarmViewVideo()
        }
    }

    /// Releases warm elements, each with one log line.
    func releaseWarm(_ handles: [ObjectIdentifier], why: String) {
        for handle in handles {
            guard let entry = viewVideo.unpark(handle) else { continue }
            destroyViewElement(entry)
            Self.viewLog("released warm user=\(entry.userID) \(Self.tag(entry.element)) was=\(entry.key.text) - \(why)")
        }
    }

    func expireWarmViewVideo() {
        releaseWarm(viewVideo.warm.expire(at: Date()), why: "kept \(Int(WarmVideo.keepFor))s, not reused")
    }

    /// The view windows' tick: people who left, and the budget the live places need (R12.3, R12.4).
    func trimWarmViewVideo(present: Set<UInt32>, live: [VideoRequest], external: VideoUsage) {
        guard !viewVideo.warm.isEmpty else { return }
        expireWarmViewVideo()
        releaseWarm(viewVideo.warm.drop(usersNotIn: present), why: "left the meeting")
        releaseWarm(viewVideo.warm.evictions(for: live, external: external), why: "a live place needs the budget")
    }

    /// Everything one window holds, or only what is not in `keeping`. Parked
    /// warm unless `park` is false.
    func releaseViewVideo(of view: MeetingView, keeping: Set<ViewVideoKey> = [], park: Bool = true) {
        for key in viewVideo.entries.keys where key.view == view && !keeping.contains(key) {
            if park { parkViewVideo(key) } else { releaseViewVideo(key) }
        }
    }

    /// The meeting is over: every element, warm ones too.
    func releaseAllViewVideo() {
        for key in Array(viewVideo.entries.keys) { releaseViewVideo(key) }
        releaseWarm(viewVideo.warm.drain(), why: "the meeting ended")
    }

}
