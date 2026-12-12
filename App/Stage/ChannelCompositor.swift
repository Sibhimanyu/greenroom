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

    // Queue only.
    private var pool: StageBufferPool?
    private var lastKey: (pts: CMTime, seq: UInt64, marks: ObjectIdentifier?, hadPicture: Bool)?
    private lazy var card: CIImage? = AudioOnlyCard.image(size: DirectorRules.programSize)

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
        lock.lock(); latest = nil; lock.unlock()
        detach()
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
