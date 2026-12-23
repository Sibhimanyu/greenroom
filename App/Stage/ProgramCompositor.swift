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
//  Every shot, Me included (R54), is drawn on this class's own serial queue with
//  Core Image (`ShotDrawing`): `stageDidRender` only keeps the newest Stage frame
//  (it is the clock) and signals, so the Stage's render queue is never blocked
//  (R12.3). Me is the owner's camera picture, with the shared screen behind it
//  while they share; the Stage no longer draws a camera over the screen for it.
//
//  Sources:
//   - people and the share: the newest `PeopleFrame` (P2, planar I420), offered
//     from SDK threads. A frame older than `staleAfter` counts as no picture.
//   - the owner's camera and screen: the Stage's own layer feed
//     (`StageLayerFrame`: the raw camera buffer and the screen CIImage, references
//     only), attached whenever the program has a sink. The camera is the picture with
//     its look's background (Blur or an Image, R49.1); Only me / Off leave it out, and
//     then it is a name card (R13.2).
//
//  Layers (docs/specs/recording-layers.md) still come from the Stage's own layer feed,
//  but the recorder takes them from here: this class is a `StageLayerSource` and
//  relays each `StageLayerFrame` to its own layer sinks. It is queued behind the
//  program frame of the same tick on the program queue, so a layer never reaches the
//  writer before its own MP4 frame. The layer keeps the
//  Stage's stamp, and the program frame carries the same time.
//
//  The program attaches to the Stage only while it has a sink of its own, so a
//  Stage with nothing to feed keeps its early return.
//
//  One configuration (R62.3): every setting arrives as a `ProgramConfiguration` through `apply`, which
//  is idempotent (it does only what changed). Frames, people frames, chat and reactions are data and
//  have their own entries. Home's Recording preview (R62.1) is a preview sink (`addPreviewSink`): while
//  only previews watch, the program draws at the preview's rate, not the Stage's.
//

import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

final class ProgramCompositor: StageFrameSource, StageFrameSink, StageLayerSource, StageLayerSink, StageDropCounting {
    typealias Upstream = StageFrameSource & StageLayerSource & StageScreenFeed

    let outputSize = DirectorRules.programSize
    let frameRate: Int
    /// A person or share frame older than this is no picture (the camera went off, they left).
    static let staleAfter: TimeInterval = 1.5

    /// A cut happened on the program: the shot now live and, for Active speaker, who is shown
    /// (`SpeakerDwell.owner` for the owner). Any thread; must return quickly.
    var onCut: ((Shot, UInt32?) -> Void)?

    /// R63.6: the layout and overlay style as the program draws them changed (and once at the first frame). Render queue; must
    /// return quickly. Nil: nobody wants it, so nothing is worked out.
    var onLayout: ((ProgramLayoutSnapshot) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return layoutObserver }
        set { lock.lock(); layoutObserver = newValue; lastLayout = nil; lock.unlock() }   // a new observer is told the layout in force
    }
    private var layoutObserver: ((ProgramLayoutSnapshot) -> Void)?
    /// Under `lock`.
    private var lastLayout: ProgramLayoutSnapshot?

    private weak var upstream: Upstream?
    private let sinks = StageSinkList()
    /// R63.6: sinks that get the picture without chat and reactions (the recorder).
    private let cleanSinks = StageSinkList()
    /// R62.1: Home's preview (a small, slow feed). Counted for attachment, but a program that only they watch draws slowly.
    private let previewSinks = StageSinkList()
    /// R106.2: previews of what the meeting gets In my video: the picture without chat and reactions.
    private let cleanPreviewSinks = StageSinkList()
    private let layerSinks = StageLayerSinkList()
    private let queue = DispatchQueue(label: "greenroom.stage.program", qos: .userInteractive)
    private let context: CIContext
    private let pool: StageBufferPool?
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    // All of this under `lock`.
    private let lock = NSLock()
    private var attachedToStage = false
    private var layersAttached = false
    private var shot: Shot = .myStage
    private var fadesOn = true
    /// R62.3: what `apply` last took; the next one does only what differs.
    private var applied: ProgramConfiguration?
    private var demoOverlays = false
    private var demoStartedAt: TimeInterval = 0
    private var lastPreviewDraw: TimeInterval = 0
    private var fadeFrom: (shot: Shot, sources: DirectorSources, cutAt: TimeInterval, duration: TimeInterval)?
    private var dwell = SpeakerDwell()
    /// R140: the one holder of the Everyone order (under `lock`); the previews and the take's layout read its pictures.
    private var seats = EveryoneSeats()
    /// R142: the scenes each preview renderer draws, so their people are asked for (under `lock`).
    private var previewShots: [ObjectIdentifier: [Shot]] = [:]
    private var latestSpeaker: UInt32?
    private var recentSpeakers: [UInt32] = []
    private var latestStage: (frame: CVPixelBuffer, time: CMTime)?
    private var layerFrame: StageLayerFrame?
    private var people: [UInt32: PeopleFrame] = [:]
    private var peopleSeen: [UInt32: TimeInterval] = [:]
    private var share: PeopleFrame?
    private var shareSeen: TimeInterval = 0
    /// S18: the Projector's arrival call, while it is open (under `lock`).
    private var projectorArrival: (() -> Void)?
    /// R34: Camera 2's newest frame (BGRA from its own capture session) and when it came; stale like a person's.
    private var camera2: CVPixelBuffer?
    private var camera2Seen: TimeInterval = 0
    /// R49.1: how two cameras sit in the camera picture (nil: the picture is one camera). Under `lock`.
    private var arrangement: CameraArrangement?
    /// R78: two cameras are to be drawn (the recorder's first frame waits for the second).
    var drawsTwoCameras: Bool { lock.lock(); defer { lock.unlock() }; return arrangement != nil }
    /// R60: how my camera is drawn over something, and the second camera's person mask (for a Cutout of Two). Under `lock`.
    private var cameraShape: RecordingCameraShape = .rounded
    private var camera2Mask: CVPixelBuffer?
    /// R123: the one Room, as the last configuration had it (who is here, who shares, my camera setting).
    private var room = Room()
    private var names: [UInt32: String] = [:]
    private var ownerName = "You"
    private var camera2Name: String?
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

    func addSink(_ sink: StageFrameSink) {
        if sink is StageOverlayFreeSink { cleanSinks.add(sink) } else { sinks.add(sink) }
        syncAttachment()
    }
    func removeSink(_ sink: StageFrameSink) { sinks.remove(sink); cleanSinks.remove(sink); syncAttachment() }

    /// R62.1: a sink that only previews the picture (Home). Hands it the same frames; the Stage is wanted while it is there.
    /// `chatAndReactions` false: the clean picture, the one the recorder and the meeting's video get (R106.2).
    func addPreviewSink(_ sink: StageFrameSink, chatAndReactions: Bool = true) {
        if chatAndReactions { previewSinks.add(sink) } else { cleanPreviewSinks.add(sink) }
        syncAttachment()
    }
    func removePreviewSink(_ sink: StageFrameSink) { previewSinks.remove(sink); cleanPreviewSinks.remove(sink); syncAttachment() }

    /// Draw rate while only previews watch (the preview sink takes about this many a second).
    static let previewOnlyFramesPerSecond = 15.0

    // MARK: StageLayerSource (handed to the Stage)

    func addLayerSink(_ sink: StageLayerSink) { layerSinks.add(sink); syncAttachment() }
    func removeLayerSink(_ sink: StageLayerSink) { layerSinks.remove(sink); syncAttachment() }

    /// Frames the program never drew because a newer Stage frame replaced them while it was busy
    /// (R12.3). Always 0 on My stage, which forwards every frame. Any thread.
    var framesMerged: Int { lock.lock(); defer { lock.unlock() }; return backlog.merged }

    // MARK: Controls (any thread)

    /// R62.3: the one way every setting reaches the program. Idempotent: a configuration equal to the last one does nothing,
    /// otherwise only what differs is taken. `shotFade` is how a changed `shot` arrives: nil is a hard cut (the very next frame
    /// is the new shot); a number is a cross-fade of that length (R35.4: 0.5 s for the Fade button, `DirectorRules.fadeSeconds`
    /// for the rest, R13.4). Either way every frame is a whole picture: the fade mixes two complete pictures, never a half-drawn
    /// one. Any thread.
    func apply(_ config: ProgramConfiguration, shotFade: TimeInterval? = DirectorRules.fadeSeconds) {
        lock.lock()
        guard config != applied else { lock.unlock(); return }
        applied = config
        fadesOn = config.speakerFades
        cameraShape = config.cameraShape
        arrangement = config.arrangement
        overlaySettings = config.overlays
        if config.demoOverlays, !demoOverlays { demoStartedAt = ProcessInfo.processInfo.systemUptime }
        demoOverlays = config.demoOverlays
        room = config.room
        names = config.names
        ownerName = config.ownerName
        camera2Name = config.camera2Name
        // R123 (P1): the last share picture is held while the Room has someone's share; the share ending drops it.
        if !ProgramFreshnessRules.keepsShareFrame(room: room, frameSource: share?.userID) { share = nil; shareSeen = 0 }
        lock.unlock()
        cut(to: config.shot, fadeSeconds: shotFade)
    }

    /// The configuration last applied (nil before the first). Any thread.
    var appliedConfiguration: ProgramConfiguration? { lock.lock(); defer { lock.unlock() }; return applied }

    private func cut(to next: Shot, fadeSeconds: TimeInterval?) {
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

    /// What the previews draw from: the newest frames, the same ones the program uses (never mutates
    /// the program's state; any thread). Nil before the Stage has made a frame.
    func previewInputs() -> ShotDrawing.Inputs? {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard latestStage != nil else { return nil }
        let fresh = people.filter { now - (peopleSeen[$0.key] ?? 0) < Self.staleAfter }
        let shareFrame = ProgramFreshnessRules.drawsShareFrame(room: room, hasFrame: share != nil, frameSource: share?.userID) ? share : nil
        return ShotDrawing.Inputs(sources: currentSources(now: now), people: fresh,
                                  share: shareFrame, camera2: freshCamera2(now: now), arrangement: arrangement, layers: layerFrame, cameraShape: cameraShape, camera2Mask: camera2Mask, now: now, names: names, ownerName: ownerName, camera2Name: camera2Name,
                                  overlay: overlayFrame(now: now))
    }

    // MARK: Overlays (R21)

    /// The chat messages that qualified (`OverlayRules.admit`), each stamped with its arrival. Replaces the list. Any thread.
    func setChat(_ messages: [OverlayMessage]) {
        lock.lock()
        overlayMessages = Array(messages.suffix(40))
        lock.unlock()
    }

    /// A meeting ended or a new one starts: no chat message and no reaction of the old one stays.
    func clearOverlays() {
        lock.lock(); overlayMessages = []; overlayReactions = []; lock.unlock()
    }

    func noteReaction(_ reaction: OverlayReaction) {
        lock.lock()
        overlayReactions.append(reaction)
        let keep = RisingReactionRules.history
        if overlayReactions.count > keep { overlayReactions.removeFirst(overlayReactions.count - keep) }
        lock.unlock()
    }

    /// R25.6: the overlay as the recording would draw it right now, for Home's Recording preview. Nil without a meeting
    /// chat (Record, Stage). Any thread.
    func overlayPreviewFrame() -> OverlayFrame? {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard overlaySettings.available else { return nil }
        if demoOverlays { return OverlayDemoRules.frame(settings: overlaySettings, secondsSinceStart: now - demoStartedAt) }
        return OverlayFrame(settings: overlaySettings, messages: overlayMessages, reactions: overlayReactions, now: now)
    }

    /// The overlays as they are at `now` (under `lock`), nil without a meeting chat. Not yet cut to a scene: each scene
    /// drawn from it applies `OverlaySettings.effective` itself (R133, `ShotDrawing.applyOverlays`).
    private func overlayFrame(now: TimeInterval) -> OverlayFrame? {
        guard overlaySettings.available else { return nil }
        // R62.4: before a meeting the program draws the looping sample itself (preview only: the flag is false for a take).
        let frame = demoOverlays
            ? OverlayDemoRules.frame(settings: overlaySettings, secondsSinceStart: now - demoStartedAt)
            : OverlayFrame(settings: overlaySettings, messages: overlayMessages, reactions: overlayReactions, now: now)
        return frame
    }

    /// Who spoke most recently, newest first (the ids Zoom gave; the owner is `SpeakerDwell.owner`).
    var recentSpeakerIDs: [UInt32] { lock.lock(); defer { lock.unlock() }; return recentSpeakers }

    var currentShot: Shot { lock.lock(); defer { lock.unlock() }; return shot }

    /// Who Active speaker is showing right now (after the dwell); nil before anyone spoke. Any thread.
    var shownSpeaker: UInt32? { lock.lock(); defer { lock.unlock() }; return dwell.shown }

    /// R142: the scenes a preview renderer draws now (none: it stopped).
    func setPreviewShots(_ shots: [Shot], for key: ObjectIdentifier) {
        lock.lock(); previewShots[key] = shots.isEmpty ? nil : shots; lock.unlock()
    }

    /// R142: who the pictures draw right now, for the people feed's plan: the scene on air, `next` (lined up), the
    /// speakers and the previews, resolved against the same sources the drawing uses. Any thread.
    func peopleDemand(next: Shot?) -> PeopleFeedRules.Demand {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        return PeopleFeedRules.demand(onAir: shot, next: next, previews: previewShots.values.flatMap { $0 },
                                      sources: currentSources(now: now), pending: latestSpeaker,
                                      onCamera: room.others.filter(\.cameraOn).map(\.id), present: Set(room.others.map(\.id)))
    }

    /// A person's or the share's newest frame (the P2 feed's `onFrame`, SDK threads).
    func offer(_ frame: PeopleFrame) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if frame.isShare { share = frame; shareSeen = now } else { people[frame.userID] = frame; peopleSeen[frame.userID] = now }
        let arrival = frame.isShare ? projectorArrival : nil
        lock.unlock()
        arrival?()   // S18: a screen someone else shares reaches the audience screen on arrival too
    }

    // MARK: The Projector's own feed (S18, R54.8)

    /// The Projector opened its window on this program: `arrival` is called (any thread, return at once) whenever a new
    /// screen picture may have come (the owner's capture frame, a change of the presenter's picture or cards, a shared
    /// frame), and the owner's own screen is captured at up to 60 fps while it is on. The program and the recording are
    /// not touched: they read on the Stage's tick at 30.
    func startProjectorFeed(arrival: @escaping () -> Void) {
        lock.lock(); projectorArrival = arrival; lock.unlock()
        upstream?.setScreenArrival(arrival)
        upstream?.setScreenFastCapture(true)
        PresentationFeed.shared.setArrivalObserver(arrival)
    }

    func stopProjectorFeed() {
        lock.lock(); projectorArrival = nil; lock.unlock()
        upstream?.setScreenArrival(nil)
        upstream?.setScreenFastCapture(false)
        PresentationFeed.shared.setArrivalObserver(nil)
    }

    /// The screen slot's newest picture straight from the Stage (not the last tick's). Any thread.
    func projectorScreen() -> CIImage? { upstream?.currentScreen()?.image }

    /// R34.4: Camera 2's newest frame (its own capture queue). A frame older than `staleAfter` counts as no picture.
    func offerCamera2(_ buffer: CVPixelBuffer, mask: CVPixelBuffer? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); camera2 = buffer; camera2Mask = mask; camera2Seen = now; lock.unlock()
    }

    /// Camera 2 closed: its last frame is let go.
    func clearCamera2() {
        lock.lock(); camera2 = nil; camera2Mask = nil; camera2Seen = 0; lock.unlock()
    }

    /// Under `lock`.
    private func freshCamera2(now: TimeInterval) -> CVPixelBuffer? {
        // R83.1: the one rule for a usable picture (black frames never get here: `SecondCamera` drops them).
        CameraPictureRules.hasUsablePicture(age: camera2 == nil ? nil : now - camera2Seen, looksBlack: false) ? camera2 : nil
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
        seats = EveryoneSeats()
        lock.unlock()
        detachFromStage()
    }

    // MARK: Attachment

    private func syncAttachment() {
        lock.lock()
        let wantsStage = !sinks.isEmpty || !cleanSinks.isEmpty || !previewSinks.isEmpty || !cleanPreviewSinks.isEmpty
        // The Stage's layer feed is wanted whenever a drawn shot (or a fade out of one) may use the owner's
        // camera and screen, and whenever a layer sink of ours (the recorder) needs it relayed; My stage
        // with no such sink never asks the Stage for it.
        // R54: Me is drawn here from the owner's camera and screen, so the feed is wanted whenever there is a sink.
        let wantsLayers = wantsStage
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
        // Only previews watch: draw at their rate, not the Stage's (R62.2, the preview costs little).
        if sinks.isEmpty, cleanSinks.isEmpty {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastPreviewDraw < 1 / Self.previewOnlyFramesPerSecond { lock.unlock(); return }
            lastPreviewDraw = now
        }
        latestStage = (frame, time)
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
        // R64.1: Camera 2 raw with its mask, only while the camera is in the picture and two cameras are drawn.
        var frame = frame
        if frame.camera != nil, arrangement != nil, let two = freshCamera2(now: ProcessInfo.processInfo.systemUptime) {
            frame.camera2 = two
            frame.camera2Mask = camera2Mask
        }
        // R148: only for someone who reads the layers, and only in a meeting.
        if room.rosterKnown, !layerSinks.isEmpty { frame.meeting = meetingPictures(now: ProcessInfo.processInfo.systemUptime) }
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

    /// R148 (under `lock`): the pictures the drawing would use now, by the same freshness rules, and who is on air.
    /// Reads only what the feed already holds: nothing more is asked of Zoom.
    private func meetingPictures(now: TimeInterval) -> MeetingLayerPictures {
        var out = MeetingLayerPictures()
        out.people = people.filter { $0.key != SpeakerDwell.owner && now - (peopleSeen[$0.key] ?? 0) < Self.staleAfter }
            .map(\.value)
        out.share = ProgramFreshnessRules.drawsShareFrame(room: room, hasFrame: share != nil, frameSource: share?.userID) ? share : nil
        var known = names
        for person in room.others { known[person.id] = person.name }
        known[SpeakerDwell.owner] = nil
        out.names = known
        out.ownerName = ownerName
        out.onAir = Set(PeopleFeedRules.drawn(shot, currentSources(now: now)).map(\.id))
        return out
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
        var settings: OverlaySettings
        var wantsLayout: Bool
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
        let shareFrame = ProgramFreshnessRules.drawsShareFrame(room: room, hasFrame: share != nil, frameSource: share?.userID) ? share : nil
        let inputs = ShotDrawing.Inputs(sources: currentSources(now: now), people: fresh,
                                        share: shareFrame, camera2: freshCamera2(now: now), arrangement: arrangement, layers: layerFrame, cameraShape: cameraShape, camera2Mask: camera2Mask, now: now, names: names, ownerName: ownerName, camera2Name: camera2Name,
                                        overlay: overlayFrame(now: now))
        let snap = Snapshot(stageTime: stage.time, shot: shot, fade: fade, inputs: inputs, now: now, fadesOn: fadesOn,
                            settings: overlaySettings, wantsLayout: layoutObserver != nil)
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
        if snap.wantsLayout {
            // R148: how two cameras sit in the camera picture, so a take composes "My camera" with both.
            var twoCameras: String?
            if case .both(let arrangement) = CameraPictureRules.pane(arrangement: snap.inputs.arrangement,
                                                                     firstHasPicture: snap.inputs.layers?.camera != nil,
                                                                     secondHasPicture: snap.inputs.camera2 != nil) {
                twoCameras = arrangement.rawValue
            }
            let layout = ProgramLayoutSnapshot.make(shot: snap.shot, sources: snap.inputs.sources, settings: snap.settings,
                                                    cameraShape: snap.inputs.cameraShape,
                                                    look: snap.inputs.layers?.scene.background,
                                                    lookImage: snap.inputs.layers?.scene.backgroundImage,
                                                    cameraArrangement: twoCameras)
            lock.lock()
            let changed = layout != lastLayout
            if changed { lastLayout = layout }
            let observer = layoutObserver
            lock.unlock()
            if changed { observer?(layout) }
        }
        // R63.6: the recorder gets the picture without chat and reactions. With nothing to draw the one render serves everyone;
        // otherwise a second render adds the overlays for the viewers (the meeting's sender, the previews).
        // R133: whether the scene on air has anything to draw, with its own boxes; if not, one render serves everyone.
        let overlaid = snap.inputs.overlay.map {
            OverlayRules.hasContent($0.effective(regions: ShotDrawing.overlayRegions(snap.shot, snap.inputs.sources)))
        } ?? false
        let wantsViewers = !sinks.isEmpty || !previewSinks.isEmpty
        let cleanRect = CGRect(origin: .zero, size: outputSize)
        context.render(image, to: buffer, bounds: cleanRect, colorSpace: sRGB)
        cleanSinks.deliver(buffer, at: snap.stageTime)
        cleanPreviewSinks.deliver(buffer, at: snap.stageTime)
        if overlaid, wantsViewers, let second = pool.make() {
            let drawn = drawing.applyOverlays(to: image, snap.inputs.overlay, shot: snap.shot, sources: snap.inputs.sources)
            context.render(drawn, to: second, bounds: cleanRect, colorSpace: sRGB)
            sinks.deliver(second, at: snap.stageTime)
            previewSinks.deliver(second, at: snap.stageTime)
        } else {
            sinks.deliver(buffer, at: snap.stageTime)
            previewSinks.deliver(buffer, at: snap.stageTime)
        }
    }

    // MARK: Sources (under `lock`)

    /// The dwelled speaker, fed with the newest one. Returns the newly shown speaker when it changed.
    private func feedDwell(now: TimeInterval) -> UInt32? {
        let before = dwell.shown
        dwell.feed(speaker: latestSpeaker, at: now)
        return dwell.shown != before ? dwell.shown : nil
    }

    /// R84: the shot on air with what the drawing resolves it against right now: the sources, the camera's shape and how many
    /// pictures the camera draws. Read from the program itself, so the preview's arranger outlines come from the very values
    /// the drawing uses (`ShotOutlineRules.outlines`). Any thread.
    struct OnAir {
        var shot: Shot
        var sources: DirectorSources
        var cameraShape: RecordingCameraShape
        var cameraCount: Int
    }

    func onAirNow(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> OnAir {
        lock.lock(); defer { lock.unlock() }
        let pane = CameraPictureRules.pane(arrangement: arrangement, firstHasPicture: layerFrame?.camera != nil,
                                           secondHasPicture: freshCamera2(now: now) != nil)
        var count = 1
        if case .both = pane { count = 2 }
        return OnAir(shot: shot, sources: currentSources(now: now), cameraShape: cameraShape, cameraCount: count)
    }

    private func currentSources(now: TimeInterval) -> DirectorSources {
        // R123: one rule (`ProgramFreshnessRules`) for what exists (the Room) and what has a picture (held here).
        ProgramFreshnessRules.sources(room: room, live: .init(
            sharePictureHeld: share != nil, ownerScreenOn: layerFrame?.screen != nil, camera2On: freshCamera2(now: now) != nil,
            speaker: dwell.shown, recent: recentSpeakers,
            chatOn: overlaySettings.available, reactionsOn: overlaySettings.available), seats: &seats)
    }

    /// R123 (P1): a picture of someone else's share has arrived (and the share has not ended since).
    var sharePictureArrived: Bool { lock.lock(); defer { lock.unlock() }; return share.map { ProgramFreshnessRules.frameIsOfTheShare(room: room, frameSource: $0.userID) } ?? false }
}
