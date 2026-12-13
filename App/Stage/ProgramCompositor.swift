//
//  ProgramCompositor.swift
//  Greenroom
//
//  The program: the picture the recording takes (docs/specs/studio-recording.md,
//  R12). It is a `StageFrameSink` on the Stage and a `StageFrameSource` for its
//  own sinks (the recorder, and the meeting's `ZoomVideoSender` when "Send to
//  the meeting too" is on), always 1920x1080 BGRA so a sink never sees a size
//  change.
//
//  My stage (the default, R12.2): the Stage's own buffer is handed on untouched,
//  on the Stage's own queue, exactly as before the program existed. Nothing is
//  drawn. Any other shot, or a cross-fade, is drawn on this class's own serial
//  queue with Core Image from `DirectorRules.layout`: `stageDidRender` only keeps
//  the newest Stage frame and signals, so the Stage's render queue is never
//  blocked (R12.3).
//
//  Sources:
//   - people and the share: the newest `PeopleFrame` (P2, planar I420), offered
//     from SDK threads. A frame older than `staleAfter` counts as no picture.
//   - the owner's camera and screen: the Stage's own layer feed
//     (`StageLayerFrame`: the raw camera buffer and the screen CIImage, references
//     only). That feed is attached only while the live shot draws one of them, so
//     the default costs the Stage nothing. The camera is the raw picture (no
//     cutout or blur); the layout hides it in Only me / Off, and then it is a name
//     card (R13.2).
//   - the Stage as a whole: the Stage frame.
//
//  Layers (docs/specs/recording-layers.md) still come from the Stage's own layer feed,
//  but the recorder takes them from here: this class is a `StageLayerSource` and
//  relays each `StageLayerFrame` to its own layer sinks. On My stage the relay is
//  immediate (same queue and order as before the program existed). On a drawn shot
//  it is queued behind the program frame of the same tick on the program queue, so a
//  layer never reaches the writer before its own MP4 frame. The layer keeps the
//  Stage's stamp, and the program frame carries the same time.
//
//  The program attaches to the Stage only while it has a sink of its own, so a
//  Stage with nothing to feed keeps its early return.
//

import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

final class ProgramCompositor: StageFrameSource, StageFrameSink, StageLayerSource, StageLayerSink, StageDropCounting {
    typealias Upstream = StageFrameSource & StageLayerSource

    let outputSize = DirectorRules.programSize
    let frameRate: Int
    /// A person or share frame older than this is no picture (the camera went off, they left).
    static let staleAfter: TimeInterval = 1.5

    /// A cut happened on the program: the shot now live and, for Active speaker, who is shown
    /// (`SpeakerDwell.owner` for the owner). Any thread; must return quickly.
    var onCut: ((Shot, UInt32?) -> Void)?

    private weak var upstream: Upstream?
    private let sinks = StageSinkList()
    private let layerSinks = StageLayerSinkList()
    private let queue = DispatchQueue(label: "greenroom.stage.program", qos: .userInteractive)
    private let context: CIContext
    private let pool: StageBufferPool?
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    // All of this under `lock`.
    private let lock = NSLock()
    private var attachedToStage = false
    private var layersAttached = false
    /// The shot previews are on (R20): they draw the owner's camera and screen, so the layer feed runs.
    private var previewsWanted: Int = 0   // users: the panel's renderer, the shot editor's
    private var shot: Shot = .myStage
    private var fadesOn = true
    private var fadeFrom: (shot: Shot, sources: DirectorSources, cutAt: TimeInterval, duration: TimeInterval)?
    private var dwell = SpeakerDwell()
    private var latestSpeaker: UInt32?
    private var recentSpeakers: [UInt32] = []
    private var latestStage: (frame: CVPixelBuffer, time: CMTime)?
    private var layerFrame: StageLayerFrame?
    private var people: [UInt32: PeopleFrame] = [:]
    private var peopleSeen: [UInt32: TimeInterval] = [:]
    private var share: PeopleFrame?
    private var shareSeen: TimeInterval = 0
    /// R34: Camera 2's newest frame (BGRA from its own capture session) and when it came; stale like a person's.
    private var camera2: CVPixelBuffer?
    private var camera2Seen: TimeInterval = 0
    /// R40: finds the person in Camera 2's frames and keeps the crop around them (its own queue and lock).
    private let camera2Follower = CameraFollower()
    private var onCamera: [UInt32] = []
    private var names: [UInt32: String] = [:]
    private var ownerName = "You"
    /// R33: whose share it is (`SpeakerDwell.owner` for the owner's own), for the sharer's-camera role.
    private var sharer: UInt32?
    private var backlog = RenderBacklog()
    /// R21: the choices and the newest chat messages and reactions (arrival host times).
    private var overlaySettings = OverlaySettings()
    private var overlayMessages: [OverlayMessage] = []
    private var overlayReactions: [OverlayReaction] = []
    /// The newest Stage tick was drawn here (not passed through): its layer waits behind the picture.
    private var tickWasDrawn = false

    // Render queue only.
    private let drawing = ShotDrawing()

    init?(upstream: Upstream) {
        self.upstream = upstream
        frameRate = upstream.frameRate
        guard let pool = StageBufferPool(size: DirectorRules.programSize) else { return nil }
        self.pool = pool
        let options: [CIContextOption: Any] = [
            .cacheIntermediates: false,
            .workingColorSpace: sRGB,
            .outputColorSpace: sRGB,
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            context = CIContext(mtlDevice: device, options: options)
        } else {
            context = CIContext(options: options)
        }
    }

    // MARK: StageFrameSource

    func addSink(_ sink: StageFrameSink) { sinks.add(sink); syncAttachment() }
    func removeSink(_ sink: StageFrameSink) { sinks.remove(sink); syncAttachment() }

    // MARK: StageLayerSource (handed to the Stage)

    func addLayerSink(_ sink: StageLayerSink) { layerSinks.add(sink); syncAttachment() }
    func removeLayerSink(_ sink: StageLayerSink) { layerSinks.remove(sink); syncAttachment() }

    /// Frames the program never drew because a newer Stage frame replaced them while it was busy
    /// (R12.3). Always 0 on My stage, which forwards every frame. Any thread.
    var framesMerged: Int { lock.lock(); defer { lock.unlock() }; return backlog.merged }

    // MARK: Controls (any thread)

    /// The live shot. `fadeSeconds` nil is a hard cut (the very next frame is the new shot); a number is a cross-fade
    /// of that length (R35.4: 0.5 s for the Fade button, `DirectorRules.fadeSeconds` for the rest, R13.4). Either way
    /// every frame is a whole picture: the fade mixes two complete pictures, never a half-drawn one.
    func setShot(_ next: Shot, fadeSeconds: TimeInterval? = DirectorRules.fadeSeconds) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard next != shot else { lock.unlock(); return }
        let before = currentSources(now: now)
        if let fadeSeconds, fadeSeconds > 0 { fadeFrom = (shot, before, now, fadeSeconds) } else { fadeFrom = nil }
        shot = next
        let shown = dwell.shown
        lock.unlock()
        syncAttachment()
        if DirectorRules.notesShotEvent(.shotChanged, shot: next) { onCut?(next, shown) }
    }

    /// R13.4: Active speaker's own changes of person fade (0.3 s) or cut, by the Fades switch.
    func setSpeakerFades(_ on: Bool) {
        lock.lock(); fadesOn = on; lock.unlock()
    }

    /// R20.5: the panel's previews are on or off. On, the Stage's layer feed is attached so the owner's
    /// camera and screen can be drawn in a tile.
    func setPreviewsWanted(_ on: Bool) {
        lock.lock(); previewsWanted = max(0, previewsWanted + (on ? 1 : -1)); lock.unlock()
        syncAttachment()
    }

    /// What the previews draw from: the newest frames, the same ones the program uses (never mutates
    /// the program's state; any thread). Nil before the Stage has made a frame.
    func previewInputs() -> ShotDrawing.Inputs? {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard let stage = latestStage else { return nil }
        let fresh = people.filter { now - (peopleSeen[$0.key] ?? 0) < Self.staleAfter }
        let shareFrame = now - shareSeen < Self.staleAfter ? share : nil
        return ShotDrawing.Inputs(stage: stage.frame, sources: currentSources(now: now), people: fresh,
                                  share: shareFrame, camera2: freshCamera2(now: now), camera2Crop: camera2Crop(now: now), layers: layerFrame, names: names, ownerName: ownerName,
                                  overlay: overlayFrame(now: now))
    }

    // MARK: Overlays (R21)

    /// The chat and reactions choices; take effect on the next frame, mid-take included.
    func setOverlays(_ next: OverlaySettings) {
        lock.lock(); overlaySettings = next; lock.unlock()
    }

    /// The messages the owner let through (R22: `ChatModeration.overlayMessages`, shown ones stamped with
    /// their show time, hidden ones with `hiddenAt`). Replaces the list. Any thread.
    func setChat(_ messages: [OverlayMessage]) {
        lock.lock()
        overlayMessages = Array(messages.suffix(40))
        lock.unlock()
    }

    /// R22.7: a meeting ended or a new one starts: no chat message and no reaction of the old one stays.
    func clearOverlays() {
        lock.lock(); overlayMessages = []; overlayReactions = []; lock.unlock()
    }

    func noteReaction(_ reaction: OverlayReaction) {
        lock.lock()
        overlayReactions.append(reaction)
        if overlayReactions.count > 40 { overlayReactions.removeFirst(overlayReactions.count - 40) }
        lock.unlock()
    }

    /// R25.6: the overlay as the recording would draw it right now, for Home's Recording preview. Nil with both
    /// off. Unlike `overlayFrame` it is returned even when nothing shows yet. Any thread.
    func overlayPreviewFrame() -> OverlayFrame? {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard !overlaySettings.isOff else { return nil }
        return OverlayFrame(settings: overlaySettings, messages: overlayMessages, reactions: overlayReactions, now: now)
    }

    /// The overlays as they are at `now` (under `lock`), nil when nothing shows: the Stage may then pass through.
    private func overlayFrame(now: TimeInterval) -> OverlayFrame? {
        guard !overlaySettings.isOff else { return nil }
        let frame = OverlayFrame(settings: overlaySettings, messages: overlayMessages, reactions: overlayReactions, now: now)
        return OverlayRules.hasContent(frame) ? frame : nil
    }

    /// Who spoke most recently, newest first (the ids Zoom gave; the owner is `SpeakerDwell.owner`).
    var recentSpeakerIDs: [UInt32] { lock.lock(); defer { lock.unlock() }; return recentSpeakers }

    var currentShot: Shot { lock.lock(); defer { lock.unlock() }; return shot }

    /// Who Active speaker is showing right now (after the dwell); nil before anyone spoke. Any thread.
    var shownSpeaker: UInt32? { lock.lock(); defer { lock.unlock() }; return dwell.shown }

    /// Who is in the room with a camera on, their names, and the owner's name. From the roster.
    func setPeople(onCamera ids: [UInt32], names: [UInt32: String], ownerName: String) {
        lock.lock()
        onCamera = ids
        self.names = names
        self.ownerName = ownerName
        lock.unlock()
    }

    /// R33: who is sharing right now, for shot designs' Sharer's camera box (from the roster tick).
    func setSharer(_ id: UInt32?) {
        lock.lock(); sharer = id; lock.unlock()
    }

    /// A person's or the share's newest frame (the P2 feed's `onFrame`, SDK threads).
    func offer(_ frame: PeopleFrame) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if frame.isShare { share = frame; shareSeen = now } else { people[frame.userID] = frame; peopleSeen[frame.userID] = now }
        lock.unlock()
    }

    /// R34.4: Camera 2's newest frame (its own capture queue). A frame older than `staleAfter` counts as no picture.
    func offerCamera2(_ buffer: CVPixelBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); camera2 = buffer; camera2Seen = now; lock.unlock()
        camera2Follower.offer(buffer)
    }

    /// R40.1: Camera 2's picture follows the person on stage (any thread). Off is the whole frame, as before.
    func setFollowSpeaker(_ on: Bool) { camera2Follower.setEnabled(on) }

    /// Camera 2 closed: its last frame is let go.
    func clearCamera2() {
        lock.lock(); camera2 = nil; camera2Seen = 0; lock.unlock()
        camera2Follower.reset()
    }

    /// Under `lock`.
    private func freshCamera2(now: TimeInterval) -> CVPixelBuffer? {
        now - camera2Seen < Self.staleAfter ? camera2 : nil
    }

    /// R40.4: the part of Camera 2's frame to draw now (normalized, top-left origin); nil is the whole frame.
    /// Steps the follower's spring to `now`, so the motion is smooth at the drawing rate.
    private func camera2Crop(now: TimeInterval) -> CGRect? {
        camera2 == nil ? nil : camera2Follower.crop(now: now)
    }

    /// The people feed stopped: nothing it gave is held any longer.
    func clearPeople() {
        lock.lock()
        people = [:]; peopleSeen = [:]; share = nil; shareSeen = 0
        lock.unlock()
    }

    /// Zoom's active-audio ids (the owner as `SpeakerDwell.owner`). Silence keeps the last speaker.
    func noteActiveSpeakers(_ ids: [UInt32]) {
        guard let first = ids.first else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        latestSpeaker = first
        for id in ids.reversed() { recentSpeakers.removeAll { $0 == id }; recentSpeakers.insert(id, at: 0) }
        if recentSpeakers.count > 12 { recentSpeakers.removeLast(recentSpeakers.count - 12) }
        let cut = feedDwell(now: now)
        let shotNow = shot
        lock.unlock()
        if let cut, DirectorRules.notesShotEvent(.speakerChanged, shot: shotNow) { onCut?(shotNow, cut) }
    }

    /// Detach from the Stage and drop everything held.
    func stop() {
        lock.lock()
        latestStage = nil; layerFrame = nil
        people = [:]; peopleSeen = [:]; share = nil
        camera2 = nil; camera2Seen = 0
        lock.unlock()
        camera2Follower.reset()
        detachFromStage()
    }

    // MARK: Attachment

    private func syncAttachment() {
        lock.lock()
        let wantsStage = !sinks.isEmpty
        // The Stage's layer feed is wanted whenever a drawn shot (or a fade out of one) may use the owner's
        // camera and screen, and whenever a layer sink of ours (the recorder) needs it relayed; My stage
        // with no such sink never asks the Stage for it.
        let wantsLayers = wantsStage && (shot != .myStage || fadeFrom != nil || !layerSinks.isEmpty || previewsWanted > 0)
        let attachStage = wantsStage && !attachedToStage
        let detachStage = !wantsStage && attachedToStage
        let attachLayers = wantsLayers && !layersAttached
        let detachLayers = !wantsLayers && layersAttached
        attachedToStage = wantsStage
        layersAttached = wantsLayers
        if detachLayers { layerFrame = nil }
        lock.unlock()
        if attachStage { upstream?.addSink(self) }
        if attachLayers { upstream?.addLayerSink(self) }
        if detachLayers { upstream?.removeLayerSink(self) }
        if detachStage { upstream?.removeSink(self); lock.lock(); latestStage = nil; lock.unlock() }
    }

    private func detachFromStage() {
        lock.lock()
        let hadStage = attachedToStage, hadLayers = layersAttached
        attachedToStage = false; layersAttached = false
        lock.unlock()
        if hadLayers { upstream?.removeLayerSink(self) }
        if hadStage { upstream?.removeSink(self) }
    }

    // MARK: StageFrameSink (the Stage's render queue)

    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        lock.lock()
        latestStage = (frame, time)
        if shot == .myStage, fadeFrom == nil, !backlog.isBusy,
           overlayFrame(now: ProcessInfo.processInfo.systemUptime) == nil {
            // The default: the Stage's buffer, handed on as it is (also while the overlays are on but quiet, R12.2).
            tickWasDrawn = false
            lock.unlock()
            sinks.deliver(frame, at: time)
            return
        }
        tickWasDrawn = true
        let arrival = backlog.arrive()
        lock.unlock()
        if arrival == .render { queue.async { [self] in renderLoop() } }
    }

    // MARK: StageLayerSink (the Stage's render queue)

    func stageDidCompose(_ frame: StageLayerFrame) {
        lock.lock()
        layerFrame = frame
        let drawn = tickWasDrawn
        lock.unlock()
        switch DirectorRules.layerRelay(tickWasDrawn: drawn) {
        case .now:
            layerSinks.deliver(frame)
        case .afterProgramFrame:
            // The program queue is serial: this block runs after the render pass its own tick started
            // (or the pass already running that takes this tick's frame as the newest), so the layer
            // follows the picture, or follows its drop.
            queue.async { [self] in layerSinks.deliver(frame) }
        }
    }

    // MARK: Render (own queue)

    private func renderLoop() {
        while true {
            renderOnce()
            lock.lock()
            let again = backlog.finished()
            lock.unlock()
            if !again { return }
        }
    }

    private struct Snapshot {
        var stageTime: CMTime
        var shot: Shot
        var fade: (shot: Shot, sources: DirectorSources, cutAt: TimeInterval, duration: TimeInterval)?
        var inputs: ShotDrawing.Inputs
        var now: TimeInterval
        var fadesOn: Bool
    }

    private func snapshot() -> (Snapshot?, speakerCut: UInt32?) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard let stage = latestStage else { return (nil, nil) }
        let cutFrom = dwell.shown
        let cut = feedDwell(now: now)
        // A speaker change on Active speaker fades like any cut.
        var fade = fadeFrom
        if cut != nil, shot.followsSpeaker, fadesOn {
            var old = currentSources(now: now)
            old.speaker = cutFrom
            fade = (shot, old, now, DirectorRules.fadeSeconds)
            fadeFrom = fade
        }
        if let f = fade, ShotFade.mix(cutAt: f.cutAt, now: now, fadesOn: true, duration: f.duration) >= 1 { fade = nil; fadeFrom = nil }
        let fresh = people.filter { now - (peopleSeen[$0.key] ?? 0) < Self.staleAfter }
        let shareFrame = now - shareSeen < Self.staleAfter ? share : nil
        let inputs = ShotDrawing.Inputs(stage: stage.frame, sources: currentSources(now: now), people: fresh,
                                        share: shareFrame, camera2: freshCamera2(now: now), camera2Crop: camera2Crop(now: now), layers: layerFrame, names: names, ownerName: ownerName,
                                        overlay: overlayFrame(now: now))
        let snap = Snapshot(stageTime: stage.time, shot: shot, fade: fade, inputs: inputs, now: now, fadesOn: fadesOn)
        return (snap, cut != nil && shot.followsSpeaker ? cut : nil)
    }

    private func renderOnce() {
        let (snap, speakerCut) = snapshot()
        if let speakerCut { onCut?(snap?.shot ?? .activeSpeaker, speakerCut) }
        guard let snap, let pool, let buffer = pool.make() else { return }
        var image = drawing.picture(for: snap.shot, snap.inputs)
        if let fade = snap.fade {
            let mix = ShotFade.mix(cutAt: fade.cutAt, now: snap.now, fadesOn: true, duration: fade.duration)
            if mix < 1 {
                var oldSnap = snap
                oldSnap.inputs.sources = fade.sources
                let old = drawing.picture(for: fade.shot, oldSnap.inputs)
                let faded = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(mix))])
                image = faded.composited(over: old)
            }
        }
        image = drawing.applyOverlays(to: image, snap.inputs.overlay, shot: snap.shot, sources: snap.inputs.sources)
        context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: outputSize), colorSpace: sRGB)
        sinks.deliver(buffer, at: snap.stageTime)
        // A fade back to My stage is over: let the Stage's layer feed go.
        if snap.shot == .myStage, snap.fade == nil || ShotFade.mix(cutAt: snap.fade!.cutAt, now: snap.now, fadesOn: true, duration: snap.fade!.duration) >= 1 {
            lock.lock(); let held = layersAttached; lock.unlock()
            if held { syncAttachment() }
        }
    }

    // MARK: Sources (under `lock`)

    /// The dwelled speaker, fed with the newest one. Returns the newly shown speaker when it changed.
    private func feedDwell(now: TimeInterval) -> UInt32? {
        let before = dwell.shown
        dwell.feed(speaker: latestSpeaker, at: now)
        return dwell.shown != before ? dwell.shown : nil
    }

    private func currentSources(now: TimeInterval) -> DirectorSources {
        let ids = DirectorRules.peopleOrder(onCamera: onCamera, recentSpeakers: recentSpeakers)
        let ownerCameraOn = layerFrame?.camera != nil
        let ownerScreenOn = layerFrame?.screen != nil
        return DirectorSources(people: ids, ownerCameraOn: ownerCameraOn, ownerScreenOn: ownerScreenOn,
                               shareOn: now - shareSeen < Self.staleAfter && share != nil,
                               speaker: dwell.shown, recent: recentSpeakers, sharer: sharer,
                               chatOn: overlaySettings.chatStyle != .off, reactionsOn: overlaySettings.reactionsOn,
                               camera2On: freshCamera2(now: now) != nil)
    }
}
