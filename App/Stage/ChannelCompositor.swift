//
//  ChannelCompositor.swift
//  Greenroom
//
//  The two pictures Zoom gets, always apart (docs/specs/studio-recording.md, R29, which replaced
//  R19's switch). Neither needs a second Stage render: the Stage's own
//  layer feed already hands out references to the screen, its marks, the raw camera and the
//  camera with its background (`StageLayerFrame`). This class keeps the newest of those and,
//  on its own serial queue at its own rate, draws one picture from them for its sinks:
//
//   - `.cameraOnly` (R29.1, R49.1): the owner's camera PICTURE, fill or fit over blur in 1920x1080 over the one Ink
//     backdrop (`PictureKit`): the camera with its look's background (Blur or an Image, when the Stage made one;
//     `StageLayerFrame.picture`), never the untouched camera. No shape, no cutout, no screen. A camera that is off
//     shows the same card the Stage shows. Rate: the Stage's.
//   - `.sharePlate` (R29.2, R19.8): the screen, window or whiteboard with the drawings on it,
//     no camera, at the screen's own shape scaled down to fit 1920x1080 (`ChannelRules.shareFrameSize`),
//     at most 15 fps.
//
//   - `.cameraOnly` with an ARRANGEMENT (R49.1): when the camera picture is Two cameras, the first camera and the
//     second (its own frames, `offerCamera2`) are drawn by `CameraPictureDrawing` at 1280x720
//     (`CameraPictureRules.meetingSize`), at most 30 a second and only when one of the two pictures is new. When
//     the second camera has no fresh frame (unplugged, stalled, never opened) the picture is the first camera
//     alone. Never the screen. One line in the log says what it costs (`onMeasure`).
//
//  `stageDidCompose` only keeps the newest frame under a lock, so the Stage's render queue is
//  never held up (R19.8). The Stage's layer feed is attached only while this has a sink, and a
//  tick with nothing new draws nothing. The recording is untouched: it takes the program.
//
//  Greenroom Rooms (`StagePacedSource`): the call's sender is the clock. This class then has NO timer; the sender asks
//  for a picture just before it sends one (`drawNow`), so there are no two rates to beat against each other and nothing
//  is drawn while Zoom takes nothing. Nor is the Stage's feed held then: the sender says `rest` when Zoom stops taking,
//  so the camera is not worked on for this, and the next `drawNow` picks the feed up again. The picture is composed
//  as always (1920x1080, or 1280x720 for two cameras) and, when Zoom takes a smaller one, brought
//  down to that size by Metal's Lanczos filter in the same command buffer.
//
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Metal
import MetalPerformanceShaders

/// A room's question card, handed in so this file knows nothing of where it comes from.
struct RoomPlateCards {
    /// Changes whenever the card does, so a still screen is drawn again.
    var sequence: () -> UInt64
    var over: (CIImage) -> CIImage
}

/// A picture source that can be drawn on its sink's clock instead of its own.
protocol StagePacedSource: AnyObject {
    /// True: no timer of its own, pictures are made only when `drawNow` asks. False: its own timer again.
    func setPaced(_ paced: Bool)
    /// Draws if there is something new, for a sink that takes `size`; that picture reaches the sinks before this
    /// returns. `again` draws though nothing changed. Never call it from a sink's own delivery.
    /// False: just back from a rest and the first picture is not here yet, so what the sink still holds is old: send
    /// nothing this time and ask again.
    func drawNow(fitting size: CGSize, again: Bool) -> Bool
    /// Nothing is being sent: hold nothing and let the camera be until the next `drawNow`.
    func rest()
}

final class ChannelCompositor: StageFrameSource, StageLayerSink, StagePacedSource {
    enum Kind { case cameraOnly, sharePlate }

    let kind: Kind
    let frameRate: Int
    /// The size of the last picture drawn (the camera-only picture is always 1920x1080).
    var outputSize: CGSize { lock.lock(); defer { lock.unlock() }; return drawnSize }

    private weak var upstream: StageLayerSource?
    private let sinks = StageSinkList()
    private let queue = DispatchQueue(label: "greenroom.stage.channel", qos: .userInteractive)
    private let context: CIContext
    private let device = MTLCreateSystemDefaultDevice()
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private var timer: DispatchSourceTimer?

    private let lock = NSLock()
    /// Holding the Stage's layer feed (under `lock`, changed only under `gate`).
    private var attached = false
    /// Paced and nothing is being sent: the feed is let go though there are sinks. Under `gate`.
    private var resting = false
    private let gate = NSLock()
    private var latest: StageLayerFrame?
    private var drawnSize = DirectorRules.programSize
    /// R49.1: how two cameras sit in the picture (nil: one camera), and the second camera's newest frame with when it came.
    private var arrangement: CameraArrangement?
    private var camera2: (buffer: CVPixelBuffer, seen: Date, seq: UInt64)?
    private var camera2Seq: UInt64 = 0
    /// R36.2: a one-line cost measure of the arrangement, called off the main thread (the owner hops).
    var onMeasure: ((String) -> Void)?

    /// Under `lock`: the sink is the clock.
    private var paced = false
    /// The longest a rested picture waits for the Stage to bring the camera (a camera just chosen is slow with its first
    /// picture, and a camera that is off never comes) before drawing without it.
    static let wakeSeconds: TimeInterval = 1
    /// While the Stage has brought nothing, or says the camera is on its way (blur’s first picture can be slow): "Camera off" would be untrue.
    static let wakeAtMostSeconds: TimeInterval = 3
    /// Queue only: when the feed was picked up again after a rest, until its first picture.
    private var wokeAt: TimeInterval?

    // Queue only.
    private var pool: StageBufferPool?
    /// Paced: what the sender takes, nil otherwise; and what is needed to bring the picture down to it.
    private var sinkSize: CGSize?
    private var scaler: Scaler?
    private var lastKey: (pts: CMTime, seq: UInt64, marks: ObjectIdentifier?, hadPicture: Bool)?
    /// R71: a camera that is off shows the one flat Ink card (`PictureKit.card`), the same as everywhere.
    private lazy var card: CIImage = PictureKit.card(name: "Camera off", size: DirectorRules.programSize)
    /// Greenroom Rooms: what a camera that is off shows in a room, instead of that card. Queue only.
    private var roomCard: CIImage?
    private var roomFace: FaceTile?
    private var lastArrangement: (pts: CMTime, seq: UInt64, arrangement: CameraArrangement)?
    /// The share plate's last picture (R70.2); the camera kinds use `lastKey`.
    private var plateKey: ShareSurfaceRules.PlateKey?
    private var measure = (frames: 0, nanoseconds: UInt64(0), logged: false)

    init(kind: Kind, upstream: StageLayerSource) {
        self.kind = kind
        self.upstream = upstream
        frameRate = kind == .sharePlate ? ChannelRules.shareFrameRate : 30
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB]
        if let device {
            context = CIContext(mtlDevice: device, options: options)
        } else {
            context = CIContext(options: options)
        }
    }

    // MARK: StageFrameSource

    func addSink(_ sink: StageFrameSink) { sinks.add(sink); syncAttachment() }
    func removeSink(_ sink: StageFrameSink) { sinks.remove(sink); syncAttachment() }

    /// Let go of the Stage and everything held.
    func stop() {
        lock.lock(); latest = nil; camera2 = nil; arrangement = nil; lock.unlock()
        detach()
    }

    // MARK: The sink's clock (Greenroom Rooms)

    func setPaced(_ value: Bool) {
        lock.lock(); paced = value; lock.unlock()
        // A new clock has asked for nothing yet.
        setResting(value)
        queue.async { [self] in
            sinkSize = nil; scaler = nil
            forgetDrawn()
            if value { timer?.cancel(); timer = nil; return }
            lock.lock(); let wanted = attached; lock.unlock()
            if wanted { startTimer() }
        }
    }

    @discardableResult
    func drawNow(fitting size: CGSize, again: Bool) -> Bool {
        lock.lock(); let isPaced = paced; lock.unlock()
        let woke = isPaced && setResting(false)
        return queue.sync {
            lock.lock(); let go = paced && attached; let coming = latest?.cameraAwaited ?? true, bare = latest?.camera == nil; lock.unlock()
            guard go else { return true }
            let now = ProcessInfo.processInfo.systemUptime
            if woke { wokeAt = now }
            if bare, let since = wokeAt, now - since < (coming ? Self.wakeAtMostSeconds : Self.wakeSeconds) { return false }
            wokeAt = nil
            if again || sinkSize != size { sinkSize = size; forgetDrawn() }   // a new size is followed at once
            tick()
            return true
        }
    }

    func rest() {
        lock.lock(); let isPaced = paced; lock.unlock()
        if isPaced { setResting(true) }
    }

    /// True when this changed it.
    @discardableResult
    private func setResting(_ value: Bool) -> Bool {
        gate.lock()
        let changed = resting != value
        resting = value
        gate.unlock()
        if changed { syncAttachment() }
        return changed
    }

    /// On `queue`: the next tick draws, whatever was drawn last.
    private func forgetDrawn() { lastKey = nil; lastArrangement = nil; plateKey = nil }

    // MARK: A room's camera-off tile

    func showWhenCameraOff(_ face: FaceTile?) {
        queue.async { [self] in
            guard face != roomFace else { return }
            roomFace = face
            roomCard = face.map { PictureKit.face(initials: $0.initials, fill: $0.colour.cg, ink: $0.ink.cg, size: DirectorRules.programSize) }
            lastKey = nil
        }
    }

    // MARK: The arrangement (R49.1)

    /// Nil is one camera (R29.1). Thread-safe; the next tick draws it.
    func setArrangement(_ value: CameraArrangement?) {
        lock.lock()
        let changed = arrangement != value
        arrangement = value
        lock.unlock()
        if changed { queue.async { [self] in lastKey = nil; lastArrangement = nil; measure = (0, 0, false) } }
    }

    /// Camera 2's newest frame (any thread). Kept by reference; the tick draws it with the next Camera 1 picture.
    func offerCamera2(_ buffer: CVPixelBuffer) {
        lock.lock(); camera2Seq &+= 1; camera2 = (buffer, Date(), camera2Seq); lock.unlock()
    }

    func clearCamera2() {
        lock.lock(); camera2 = nil; lock.unlock()
    }

    // MARK: A room's cards (the share plate, and a camera picture that stands in for the room's)

    /// A room with guests: a shown question is drawn on what is shared. Nil: nothing of it. Any thread.
    var cardDrawing: RoomPlateCards? {
        get { lock.lock(); defer { lock.unlock() }; return roomCards }
        set { lock.lock(); roomCards = newValue; lock.unlock() }
    }
    private var roomCards: RoomPlateCards?
    /// On `queue`: what the last plate's cards were, so a still screen is drawn again when they change.
    private var cardsDrawn: UInt64?

    // MARK: StageLayerSink (the Stage's render queue: keep and return)

    func stageDidCompose(_ frame: StageLayerFrame) {
        lock.lock(); if attached { latest = frame }; lock.unlock()   // a frame already in flight when the feed was let go is not kept
    }

    // MARK: Attachment

    private func syncAttachment() {
        gate.lock(); defer { gate.unlock() }
        let wanted = !sinks.isEmpty && !resting
        lock.lock()
        let changed = wanted != attached
        attached = wanted
        lock.unlock()
        guard changed else { return }
        if wanted {
            upstream?.addLayerSink(self)
            queue.async { [self] in startTimer() }
        } else {
            release()
        }
    }

    private func detach() {
        gate.lock(); defer { gate.unlock() }
        release()
    }

    /// Under `gate`.
    private func release() {
        upstream?.removeLayerSink(self)
        // R96: the newest frame is let go with the feed. Kept, it was drawn again the moment the plate was picked up for the
        // next share: the old window's picture, at the old window's size (which the share sender takes as the share's size).
        lock.lock(); attached = false; latest = nil; lock.unlock()
        queue.async { [self] in
            timer?.cancel(); timer = nil
            lastKey = nil; plateKey = nil; pool = nil; scaler = nil
        }
    }

    private func startTimer() {
        lock.lock(); let isPaced = paced; lock.unlock()
        guard timer == nil, !isPaced else { return }
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / max(1, frameRate)), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    // MARK: One picture (on `queue`)

    private func tick() {
        lock.lock(); let frame = latest; lock.unlock()
        guard let frame else { return }
        switch kind {
        case .cameraOnly: drawCamera(frame)
        case .sharePlate: drawShare(frame)
        }
    }

    private func output(size: CGSize) -> CVPixelBuffer? {
        if pool?.size != size { pool = StageBufferPool(size: size) }
        return pool?.make()
    }

    private func deliver(_ image: CIImage, size natural: CGSize, at time: CMTime) {
        var size = sinkSize.map { Self.drawSize(natural: natural, sink: $0) } ?? natural
        var buffer = output(size: size)
        if size != natural, let small = buffer, !scaledDown(image, from: natural, into: small) {
            size = natural; buffer = output(size: size)   // no Metal: the whole picture, and the sender scales it
        }
        guard let buffer else { return }
        if size == natural { context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: sRGB) }
        lock.lock(); drawnSize = size; lock.unlock()
        sinks.deliver(buffer, at: time)
    }

    // MARK: At the sink's size

    /// The picture's size for a sink that takes `sink`: as `I420Converter` would fit it there, and never larger than
    /// it is composed (a bigger request gets the composed picture, and the sender scales it up as before).
    static func drawSize(natural: CGSize, sink: CGSize) -> CGSize {
        let fit = I420Converter.fit(sourceWidth: Int(natural.width), sourceHeight: Int(natural.height),
                                    width: Int(sink.width) & ~1, height: Int(sink.height) & ~1)
        guard fit.0 < Int(natural.width), fit.1 < Int(natural.height) else { return natural }
        return CGSize(width: fit.0, height: fit.1)
    }

    private struct Scaler {
        let commands: MTLCommandQueue
        let textures: CVMetalTextureCache
        let filter: MPSImageLanczosScale
        var whole: CVPixelBuffer?

        init?(device: MTLDevice) {
            var made: CVMetalTextureCache?
            CVMetalTextureCacheCreate(nil, nil, device, nil, &made)
            guard MPSSupportsMTLDevice(device), let commands = device.makeCommandQueue(), let made else { return nil }
            self.commands = commands
            textures = made
            filter = MPSImageLanczosScale(device: device)
            filter.edgeMode = .clamp   // without it the right and bottom lines come out darker
        }

        func texture(_ buffer: CVPixelBuffer) -> CVMetalTexture? {
            var made: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, textures, buffer, nil, .bgra8Unorm,
                                                      CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &made)
            return made
        }
    }

    /// Composes `image` at its own size and brings it down into `out`. False when the GPU would not.
    private func scaledDown(_ image: CIImage, from natural: CGSize, into out: CVPixelBuffer) -> Bool {
        if scaler == nil { scaler = device.flatMap(Scaler.init) }
        guard var s = scaler else { return false }
        if s.whole.map({ CVPixelBufferGetWidth($0) != Int(natural.width) || CVPixelBufferGetHeight($0) != Int(natural.height) }) ?? true {
            s.whole = StageBufferPool(size: natural, minimumBuffers: 1)?.make()
            scaler = s
        }
        guard let whole = s.whole, let from = s.texture(whole), let to = s.texture(out),
              let source = CVMetalTextureGetTexture(from), let target = CVMetalTextureGetTexture(to),
              let commands = s.commands.makeCommandBuffer() else { return false }
        let destination = CIRenderDestination(mtlTexture: source, commandBuffer: commands)
        destination.colorSpace = sRGB
        destination.isFlipped = true   // rows top first, as in a pixel buffer
        guard (try? context.startTask(toRender: image, from: CGRect(origin: .zero, size: natural),
                                      to: destination, at: .zero)) != nil else { return false }
        s.filter.encode(commandBuffer: commands, sourceTexture: source, destinationTexture: target)
        commands.commit()
        commands.waitUntilCompleted()
        return withExtendedLifetime((from, to)) { commands.status == .completed }
    }

    // MARK: Camera only (R29.1)

    private func drawCamera(_ frame: StageLayerFrame) {
        lock.lock(); let design = arrangement; let two = camera2; lock.unlock()
        // A card that changed is drawn though neither camera has a new picture.
        let cards = cardDrawing?.sequence()
        if cards != cardsDrawn { cardsDrawn = cards; lastKey = nil; lastArrangement = nil }
        if let design {
            let age = two.map { Date().timeIntervalSince($0.seen) }
            let twoFresh = CameraPictureRules.drawsTwo(secondAge: age)
            if twoFresh {
                drawArrangement(design, frame, camera2: two)
                return
            }
        }
        if lastArrangement != nil { lastArrangement = nil; lastKey = nil }   // back to the plain camera: redraw it
        // On, but its look is not ready: the last picture stays.
        if frame.camera != nil, frame.picture == nil { return }
        let picture = ChannelRules.cameraPicture(cameraInFrame: frame.camera != nil)
        let key = (pts: frame.cameraPTS ?? .invalid, seq: UInt64(0), marks: ObjectIdentifier?.none, hadPicture: picture == .rawCamera)
        // The same camera picture as last time: nothing new to draw (a camera with no stamp always draws).
        if let last = lastKey, last.hadPicture == key.hadPicture,
           key.hadPicture ? (key.pts.isValid && last.pts == key.pts) : true { return }
        lastKey = key
        let size = DirectorRules.programSize
        let rect = CGRect(origin: .zero, size: size)
        var out = PictureKit.backdrop(rect)
        if picture == .rawCamera, let source = frame.picture?.image {
            // R49.1: the look's background, never a shape or the mask.
            // R71: fill when the shape is close, else the whole picture over its own blur; never plain bars.
            let e = source.extent
            if e.width > 1, e.height > 1 { out = PictureKit.placeCamera(source, in: rect).composited(over: out) }
        } else {
            out = (roomCard ?? card).composited(over: out)
        }
        out = out.cropped(to: rect)
        if let drawing = cardDrawing { out = drawing.over(out) }
        deliver(out.cropped(to: rect), size: size, at: frame.time)
    }

    // MARK: Arrangement (R49.1)

    private func drawArrangement(_ arrangement: CameraArrangement, _ frame: StageLayerFrame, camera2 two: (buffer: CVPixelBuffer, seen: Date, seq: UInt64)?) {
        let pts = frame.cameraPTS ?? .invalid
        let seq = two?.seq ?? 0
        // Nothing new in either picture: nothing to draw (a camera with no stamp always draws).
        if let last = lastArrangement, last.arrangement == arrangement, last.seq == seq, pts.isValid, last.pts == pts { return }
        lastArrangement = (pts, seq, arrangement)
        lastKey = nil
        guard let two else { return }
        let started = DispatchTime.now().uptimeNanoseconds
        let first = frame.picture?.image
        var image = CameraPictureDrawing.twoCameras(first: first, second: CIImage(cvPixelBuffer: two.buffer),
                                                    arrangement: arrangement,
                                                    size: CameraPictureRules.meetingSize)
        if let drawing = cardDrawing { image = drawing.over(image) }
        deliver(image, size: CameraPictureRules.meetingSize, at: frame.time)
        noteCost(since: started, cameras: 2)
    }

    /// One line, after the first 120 pictures: the average cost of drawing the arrangement (R36.2, the CPU measure).
    private func noteCost(since start: UInt64, cameras: Int) {
        measure.frames += 1
        measure.nanoseconds += DispatchTime.now().uptimeNanoseconds - start
        guard !measure.logged, measure.frames >= 120 else { return }
        measure.logged = true
        let ms = Double(measure.nanoseconds) / Double(measure.frames) / 1_000_000
        onMeasure?(String(format: "Camera picture: %d camera%@ drawn at %dx%d, %.1f ms a picture on average over %d pictures (about %.0f%% of one core at 30 a second).",
                          cameras, cameras == 1 ? "" : "s", Int(CameraPictureRules.meetingSize.width), Int(CameraPictureRules.meetingSize.height),
                          ms, measure.frames, ms * 30 / 10))
    }

    // MARK: Share plate (R29.2, R19.8)

    private func drawShare(_ frame: StageLayerFrame) {
        // R70.2: nothing to draw (share off, or the page not there yet): forget what was drawn, so the next picture is
        // always drawn, and never let an earlier one (the desktop, before a switch to the whiteboard) stand for it.
        guard let screen = frame.screen else { plateKey = nil; return }
        let key = ShareSurfaceRules.PlateKey(seq: frame.screenSeq, marks: frame.marks.map(ObjectIdentifier.init),
                                             content: frame.scene.whiteboardMode ? .page : .capture)
        let drawing = cardDrawing
        let cards = drawing?.sequence()
        guard ShareSurfaceRules.plateNeedsRedraw(last: plateKey, now: key) || cards != cardsDrawn else { return }
        plateKey = key
        cardsDrawn = cards
        let e = screen.extent
        guard e.width > 1, e.height > 1 else { return }
        let size = ChannelRules.shareFrameSize(screen: e.size)
        // R71: the plate keeps the screen's own shape (no bars by design), so it is stretched to the plate, not fitted.
        func fitted(_ image: CIImage) -> CIImage {
            let b = image.extent
            return image.transformed(by: CGAffineTransform(translationX: -b.minX, y: -b.minY))
                .transformed(by: CGAffineTransform(scaleX: size.width / b.width, y: size.height / b.height))
        }
        var out = fitted(screen)
        // The marks have the screen's own shape (the Stage stretches them to the screen's rect the same way).
        if let marks = frame.marks { out = fitted(marks).composited(over: out) }
        if let drawing { out = drawing.over(out.cropped(to: CGRect(origin: .zero, size: size))) }
        deliver(out.cropped(to: CGRect(origin: .zero, size: size)), size: size, at: frame.time)
    }
}
