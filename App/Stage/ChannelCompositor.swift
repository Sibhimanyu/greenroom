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
//   - `.cameraOnly` (R29.1): the owner's RAW camera, aspect-fit into 1920x1080 over the Stage's
//     backdrop. No shape, no cutout, no background or blur, no screen: the Look belongs to the
//     recording only. A camera that is off shows the same card the Stage shows. Rate: the Stage's.
//   - `.sharePlate` (R29.2, R19.8): the screen, window or whiteboard with the drawings on it,
//     no camera, at the screen's own shape scaled down to fit 1920x1080 (`ChannelRules.shareFrameSize`),
//     at most 15 fps.
//
//   - `.cameraOnly` with an ARRANGEMENT (R36.2): when the owner chose a meeting camera made of camera boxes only,
//     Camera 1 (the same raw camera) and Camera 2 (its own frames, `offerCamera2`) are drawn by `ShotDrawing` at
//     1280x720 (`MeetingCameraRules`), at most 30 a second and only when one of the two pictures is new. When
//     Camera 2 has no fresh frame (unplugged, stalled, never opened) the picture is Camera 1 alone, as without an
//     arrangement. Never the screen. One line in the log says what it costs (`onMeasure`).
//
//  `stageDidCompose` only keeps the newest frame under a lock, so the Stage's render queue is
//  never held up (R19.8). The Stage's layer feed is attached only while this has a sink, and a
//  tick with nothing new draws nothing. The recording is untouched: it takes the program.
//
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Metal

final class ChannelCompositor: StageFrameSource, StageLayerSink {
    enum Kind { case cameraOnly, sharePlate }

    let kind: Kind
    let frameRate: Int
    /// The size of the last picture drawn (the camera-only picture is always 1920x1080).
    var outputSize: CGSize { lock.lock(); defer { lock.unlock() }; return drawnSize }

    private weak var upstream: StageLayerSource?
    private let sinks = StageSinkList()
    private let queue = DispatchQueue(label: "greenroom.stage.channel", qos: .userInteractive)
    private let context: CIContext
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private var timer: DispatchSourceTimer?

    private let lock = NSLock()
    private var attached = false
    private var latest: StageLayerFrame?
    private var drawnSize = DirectorRules.programSize
    /// R36.2: the meeting camera arrangement (camera boxes only), and Camera 2's newest frame with when it came.
    private var arrangement: ShotDesign?
    private var camera2: (buffer: CVPixelBuffer, seen: Date, seq: UInt64)?
    private var camera2Seq: UInt64 = 0
    /// R36.2: a one-line cost measure of the arrangement, called off the main thread (the owner hops).
    var onMeasure: ((String) -> Void)?

    // Queue only.
    private var pool: StageBufferPool?
    private var lastKey: (pts: CMTime, seq: UInt64, marks: ObjectIdentifier?, hadPicture: Bool)?
    private lazy var card: CIImage? = AudioOnlyCard.image(size: DirectorRules.programSize)
    private lazy var drawing = ShotDrawing()
    private var lastArrangement: (pts: CMTime, seq: UInt64, design: ShotDesign)?
    private var measure = (frames: 0, nanoseconds: UInt64(0), logged: false)

    init(kind: Kind, upstream: StageLayerSource) {
        self.kind = kind
        self.upstream = upstream
        frameRate = kind == .sharePlate ? ChannelRules.shareFrameRate : 30
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB]
        if let device = MTLCreateSystemDefaultDevice() {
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

    // MARK: The arrangement (R36.2)

    /// Nil is Camera 1 alone (the plain camera, R29.1). Thread-safe; the next tick draws it.
    func setArrangement(_ design: ShotDesign?) {
        lock.lock()
        let changed = arrangement != design
        arrangement = design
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

    // MARK: StageLayerSink (the Stage's render queue: keep and return)

    func stageDidCompose(_ frame: StageLayerFrame) {
        lock.lock(); latest = frame; lock.unlock()
    }

    // MARK: Attachment

    private func syncAttachment() {
        let wanted = !sinks.isEmpty
        lock.lock()
        let changed = wanted != attached
        attached = wanted
        lock.unlock()
        guard changed else { return }
        if wanted {
            upstream?.addLayerSink(self)
            queue.async { [self] in startTimer() }
        } else {
            detach()
        }
    }

    private func detach() {
        upstream?.removeLayerSink(self)
        lock.lock(); attached = false; lock.unlock()
        queue.async { [self] in
            timer?.cancel(); timer = nil
            lastKey = nil; pool = nil
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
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

    private func backdrop(_ size: CGSize) -> CIImage {
        CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue, colorSpace: sRGB)!)
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    private func deliver(_ image: CIImage, size: CGSize, at time: CMTime) {
        guard let buffer = output(size: size) else { return }
        context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: sRGB)
        lock.lock(); drawnSize = size; lock.unlock()
        sinks.deliver(buffer, at: time)
    }

    // MARK: Camera only (R29.1)

    private func drawCamera(_ frame: StageLayerFrame) {
        lock.lock(); let design = arrangement; let two = camera2; lock.unlock()
        if let design {
            let age = two.map { Date().timeIntervalSince($0.seen) }
            let twoFresh = age.map { $0 <= MeetingCameraRules.staleAfter } ?? false
            let wantsArrangement = MeetingCameraRules.drawsArrangement(design, camera2Age: age)
                && (frame.camera != nil || (MeetingCameraRules.usesCamera2(design) && twoFresh))
            if wantsArrangement {
                drawArrangement(design, frame, camera2: twoFresh ? two : nil)
                return
            }
        }
        if lastArrangement != nil { lastArrangement = nil; lastKey = nil }   // back to the plain camera: redraw it
        let picture = ChannelRules.cameraPicture(cameraInFrame: frame.camera != nil)
        let key = (pts: frame.cameraPTS ?? .invalid, seq: UInt64(0), marks: ObjectIdentifier?.none, hadPicture: picture == .rawCamera)
        // The same camera picture as last time: nothing new to draw (a camera with no stamp always draws).
        if let last = lastKey, last.hadPicture == key.hadPicture,
           key.hadPicture ? (key.pts.isValid && last.pts == key.pts) : true { return }
        lastKey = key
        let size = DirectorRules.programSize
        var out = backdrop(size)
        if picture == .rawCamera, let raw = frame.camera {
            let source = CIImage(cvPixelBuffer: raw)   // R29.1: never `cameraLook`, the mask or a shape
            let e = source.extent
            if e.width > 1, e.height > 1 {
                let s = min(size.width / e.width, size.height / e.height)
                let w = e.width * s, h = e.height * s
                let placed = source
                    .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                    .transformed(by: CGAffineTransform(scaleX: s, y: s))
                    .transformed(by: CGAffineTransform(translationX: (size.width - w) / 2, y: (size.height - h) / 2))
                out = placed.composited(over: out)
            }
        } else if let card {
            out = card.composited(over: out)
        }
        deliver(out.cropped(to: CGRect(origin: .zero, size: size)), size: size, at: frame.time)
    }

    // MARK: Arrangement (R36.2)

    private func drawArrangement(_ design: ShotDesign, _ frame: StageLayerFrame, camera2 two: (buffer: CVPixelBuffer, seen: Date, seq: UInt64)?) {
        let pts = frame.cameraPTS ?? .invalid
        let seq = two?.seq ?? 0
        // Nothing new in either picture: nothing to draw (a camera with no stamp always draws).
        if let last = lastArrangement, last.design == design, last.seq == seq, pts.isValid, last.pts == pts { return }
        lastArrangement = (pts, seq, design)
        lastKey = nil
        let started = DispatchTime.now().uptimeNanoseconds
        let inputs = ShotDrawing.Inputs(stage: nil,
                                        sources: DirectorSources(ownerCameraOn: frame.camera != nil, camera2On: two != nil),
                                        camera2: two?.buffer, layers: frame)
        let image = drawing.picture(for: .design(design), inputs, scale: MeetingCameraRules.scale)
        deliver(image, size: MeetingCameraRules.size, at: frame.time)
        noteCost(since: started, cameras: two == nil ? 1 : 2)
    }

    /// One line, after the first 120 pictures: the average cost of drawing the arrangement (R36.2, the CPU measure).
    private func noteCost(since start: UInt64, cameras: Int) {
        measure.frames += 1
        measure.nanoseconds += DispatchTime.now().uptimeNanoseconds - start
        guard !measure.logged, measure.frames >= 120 else { return }
        measure.logged = true
        let ms = Double(measure.nanoseconds) / Double(measure.frames) / 1_000_000
        onMeasure?(String(format: "Meeting camera: %d camera%@ drawn at %dx%d, %.1f ms a picture on average over %d pictures (about %.0f%% of one core at 30 a second).",
                          cameras, cameras == 1 ? "" : "s", Int(MeetingCameraRules.size.width), Int(MeetingCameraRules.size.height),
                          ms, measure.frames, ms * 30 / 10))
    }

    // MARK: Share plate (R29.2, R19.8)

    private func drawShare(_ frame: StageLayerFrame) {
        guard let screen = frame.screen else { return }
        let key = (pts: CMTime.invalid, seq: frame.screenSeq, marks: frame.marks.map(ObjectIdentifier.init), hadPicture: true)
        if let last = lastKey, last.seq == key.seq, last.marks == key.marks { return }
        lastKey = key
        let e = screen.extent
        guard e.width > 1, e.height > 1 else { return }
        let size = ChannelRules.shareFrameSize(screen: e.size)
        func fitted(_ image: CIImage) -> CIImage {
            let b = image.extent
            return image.transformed(by: CGAffineTransform(translationX: -b.minX, y: -b.minY))
                .transformed(by: CGAffineTransform(scaleX: size.width / b.width, y: size.height / b.height))
        }
        var out = fitted(screen)
        // The marks have the screen's own shape (the Stage stretches them to the screen's rect the same way).
        if let marks = frame.marks { out = fitted(marks).composited(over: out) }
        deliver(out.cropped(to: CGRect(origin: .zero, size: size)), size: size, at: frame.time)
    }
}
