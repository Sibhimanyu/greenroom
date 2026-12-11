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
    private var shot: Shot = .myStage
    private var fadesOn = true
    private var fadeFrom: (shot: Shot, sources: DirectorSources, cutAt: TimeInterval)?
    private var dwell = SpeakerDwell()
    private var latestSpeaker: UInt32?
    private var recentSpeakers: [UInt32] = []
    private var latestStage: (frame: CVPixelBuffer, time: CMTime)?
    private var layerFrame: StageLayerFrame?
    private var people: [UInt32: PeopleFrame] = [:]
    private var peopleSeen: [UInt32: TimeInterval] = [:]
    private var share: PeopleFrame?
    private var shareSeen: TimeInterval = 0
    private var onCamera: [UInt32] = []
    private var names: [UInt32: String] = [:]
    private var ownerName = "You"
    private var backlog = RenderBacklog()
    /// The newest Stage tick was drawn here (not passed through): its layer waits behind the picture.
    private var tickWasDrawn = false

    // Render queue only.
    private var cards: [String: CIImage] = [:]
    private var convertedCache: [UInt32: (time: CMTime, image: CIImage)] = [:]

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

    /// The live shot. A change cuts, with a cross-fade when fades are on (R13.4).
    func setShot(_ next: Shot, fades: Bool = true) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        fadesOn = fades
        guard next != shot else { lock.unlock(); return }
        let before = currentSources(now: now)
        if fades { fadeFrom = (shot, before, now) } else { fadeFrom = nil }
        shot = next
        let shown = dwell.shown
        lock.unlock()
        syncAttachment()
        if DirectorRules.notesShotEvent(.shotChanged, shot: next) { onCut?(next, shown) }
    }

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

    /// A person's or the share's newest frame (the P2 feed's `onFrame`, SDK threads).
    func offer(_ frame: PeopleFrame) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if frame.isShare { share = frame; shareSeen = now } else { people[frame.userID] = frame; peopleSeen[frame.userID] = now }
        lock.unlock()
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
        lock.unlock()
        detachFromStage()
    }

    // MARK: Attachment

    private func syncAttachment() {
        lock.lock()
        let wantsStage = !sinks.isEmpty
        // The Stage's layer feed is wanted whenever a drawn shot (or a fade out of one) may use the owner's
        // camera and screen, and whenever a layer sink of ours (the recorder) needs it relayed; My stage
        // with no such sink never asks the Stage for it.
        let wantsLayers = wantsStage && (shot != .myStage || fadeFrom != nil || !layerSinks.isEmpty)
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
        if shot == .myStage, fadeFrom == nil, !backlog.isBusy {
            // The default: the Stage's buffer, handed on as it is.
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
        var stage: (frame: CVPixelBuffer, time: CMTime)
        var shot: Shot
        var fade: (shot: Shot, sources: DirectorSources, cutAt: TimeInterval)?
        var sources: DirectorSources
        var people: [UInt32: PeopleFrame]
        var share: PeopleFrame?
        var layers: StageLayerFrame?
        var names: [UInt32: String]
        var ownerName: String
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
        if cut != nil, shot == .activeSpeaker, fadesOn {
            var old = currentSources(now: now)
            old.speaker = cutFrom
            fade = (shot, old, now)
            fadeFrom = fade
        }
        if let f = fade, ShotFade.mix(cutAt: f.cutAt, now: now, fadesOn: fadesOn) >= 1 { fade = nil; fadeFrom = nil }
        let fresh = people.filter { now - (peopleSeen[$0.key] ?? 0) < Self.staleAfter }
        let shareFrame = now - shareSeen < Self.staleAfter ? share : nil
        let snap = Snapshot(stage: stage, shot: shot, fade: fade, sources: currentSources(now: now),
                            people: fresh, share: shareFrame, layers: layerFrame, names: names,
                            ownerName: ownerName, now: now, fadesOn: fadesOn)
        return (snap, cut != nil && shot == .activeSpeaker ? cut : nil)
    }

    private func renderOnce() {
        let (snap, speakerCut) = snapshot()
        if let speakerCut { onCut?(.activeSpeaker, speakerCut) }
        guard let snap, let pool, let buffer = pool.make() else { return }
        var image = picture(for: snap.shot, snap)
        if let fade = snap.fade {
            let mix = ShotFade.mix(cutAt: fade.cutAt, now: snap.now, fadesOn: snap.fadesOn)
            if mix < 1 {
                var oldSnap = snap
                oldSnap.sources = fade.sources
                let old = picture(for: fade.shot, oldSnap)
                let faded = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(mix))])
                image = faded.composited(over: old)
            }
        }
        context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: outputSize), colorSpace: sRGB)
        sinks.deliver(buffer, at: snap.stage.time)
        // A fade back to My stage is over: let the Stage's layer feed go.
        if snap.shot == .myStage, snap.fade == nil || ShotFade.mix(cutAt: snap.fade!.cutAt, now: snap.now, fadesOn: snap.fadesOn) >= 1 {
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
                               speaker: dwell.shown)
    }

    // MARK: Drawing (own queue)

    private var canvas: CGRect { CGRect(origin: .zero, size: outputSize) }

    private func picture(for shot: Shot, _ snap: Snapshot) -> CIImage {
        var out = CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue,
                                         colorSpace: sRGB)!).cropped(to: canvas)
        for cell in DirectorRules.layout(for: shot, sources: snap.sources) {
            // The layout is top-left origin, Core Image bottom-left.
            let rect = CGRect(x: cell.rect.minX, y: outputSize.height - cell.rect.maxY,
                              width: cell.rect.width, height: cell.rect.height)
            // R13.2: no picture shows the name card, never black.
            let drawn: CIImage
            if let source = image(of: cell.source, snap) {
                drawn = Self.fit(source, in: rect)
            } else {
                drawn = card(name: name(of: cell.source, snap), size: rect.size)
                    .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
            }
            out = drawn.composited(over: out)
        }
        return out.cropped(to: canvas)
    }

    private func image(of source: ProgramSource, _ snap: Snapshot) -> CIImage? {
        switch source {
        case .stage: return CIImage(cvPixelBuffer: snap.stage.frame)
        case .person(let id): return snap.people[id].flatMap(converted)
        case .share: return snap.share.flatMap(converted)
        case .ownerCamera: return snap.layers?.camera.map { CIImage(cvPixelBuffer: $0) }
        case .ownerScreen: return snap.layers?.screen
        }
    }

    /// A people frame as a drawable picture. Core Image cannot read planar I420, so it is converted
    /// once per arriving frame (cached by who and when), not once per program tick.
    private func converted(_ frame: PeopleFrame) -> CIImage? {
        let key = frame.isShare ? UInt32.max : frame.userID
        if let hit = convertedCache[key], hit.time == frame.hostTime { return hit.image }
        guard let bgra = I420Conversion.bgra(from: frame.pixelBuffer) else { return nil }
        let image = CIImage(cvPixelBuffer: bgra)
        if convertedCache.count > 24 { convertedCache.removeAll() }
        convertedCache[key] = (frame.hostTime, image)
        return image
    }

    private func name(of source: ProgramSource, _ snap: Snapshot) -> String {
        switch source {
        case .person(let id): return snap.names[id] ?? "Participant"
        case .share: return "No share"
        case .ownerCamera: return snap.ownerName
        case .ownerScreen: return "No screen"
        case .stage: return ""
        }
    }

    /// Aspect-fit `image` inside `rect`, centred, clipped to it.
    private static func fit(_ image: CIImage, in rect: CGRect) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return image }
        let scale = min(rect.width / e.width, rect.height / e.height)
        let w = e.width * scale, h = e.height * scale
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.minX + (rect.width - w) / 2, y: rect.minY + (rect.height - h) / 2))
        return image.transformed(by: t).cropped(to: rect)
    }

    // MARK: Name cards (R13.2)

    /// A dark plate with the name, from the DESIGN.md neutrals only (`--ink`, white, the
    /// plate lightened by white at low alpha), like `AudioOnlyCard`. Cached per name and size.
    private func card(name: String, size: CGSize) -> CIImage {
        let key = "\(name)|\(Int(size.width))x\(Int(size.height))"
        if let hit = cards[key] { return hit }
        let image = Self.drawCard(name: name, size: size)
        if cards.count > 24 { cards.removeAll() }
        cards[key] = image
        return image
    }

    private static func drawCard(name: String, size: CGSize) -> CIImage {
        let width = max(Int(size.width), 1), height = max(Int(size.height), 1)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        }
        let graphics = NSGraphicsContext(cgContext: cg, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor(srgbRed: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        NSColor.white.withAlphaComponent(0.08).setFill()
        let inset = min(size.width, size.height) * 0.04
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset),
                     xRadius: inset, yRadius: inset).fill()

        let fontSize = max(14, min(size.height * 0.09, size.width * 0.08))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ])
        let box = NSRect(x: inset * 2, y: (size.height - fontSize * 1.4) / 2, width: size.width - inset * 4, height: fontSize * 1.4)
        text.draw(in: box)
        guard let made = cg.makeImage() else { return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)) }
        return CIImage(cgImage: made)
    }
}
