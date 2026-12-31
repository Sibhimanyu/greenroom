//
//  StagePreviewSink.swift
//  Greenroom
//
//  Two small sinks for the class picture (see StageFrames.swift).
//
//  `StagePreviewSink` keeps the newest frame as a small picture for SwiftUI,
//  at `PreviewRate` (30 a second on Home), so Settings can show what the class gets without the
//  compositor doing anything extra: it takes the buffer, drops it unless a
//  picture is due, and does the downscale on its own queue.
//
//  `StageFrameProbe` only answers "has a frame arrived yet?", which Start
//  waits on before the meeting starts.
//
import AppKit
import CoreImage
import CoreMedia
import CoreVideo

final class StagePreviewSink: StageFrameSink {
    /// Called on the main thread with each new picture, and a mask that is
    /// opaque everywhere the cameras did not draw (nil when none drew over
    /// shared content).
    var onPicture: ((NSImage, NSImage?) -> Void)?
    /// In place of `onPicture`, for who shows the picture on a layer (`LiveSurfaceView`): a small buffer with a
    /// surface, drawn on the GPU and never read back. Called on the main thread.
    var onFrame: ((CVPixelBuffer) -> Void)?
    private var pool: StageBufferPool?   // queue only
    /// The camera alpha of the frame being delivered; read on the render
    /// queue inside `stageDidRender`, so it matches that frame.
    var coverage: (() -> CIImage?)?

    /// Set by whoever knows the session; picks the rate (`PreviewRate`).
    /// Read on the render queue, so it is under the lock.
    var meetingLive: Bool {
        get { lock.lock(); defer { lock.unlock() }; return live }
        set { lock.lock(); live = newValue; lock.unlock() }
    }
    private var live = false
    private let fixedRate: Double?
    /// How wide the picture is made. Set from the main thread, read on the preview queue.
    var width: CGFloat {
        get { lock.lock(); defer { lock.unlock() }; return wide }
        set { lock.lock(); wide = newValue; lock.unlock() }
    }
    private var wide: CGFloat
    private let queue = DispatchQueue(label: "greenroom.stage.preview", qos: .userInteractive)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var lastTaken: UInt64 = 0
    private var busy = false

    /// `framesPerSecond` nil: the rate follows `meetingLive`.
    init(framesPerSecond: Double? = nil, width: CGFloat = 960) {
        self.fixedRate = framesPerSecond
        wide = width
    }

    /// The next frame would be taken: a picture made for this sink alone need not be made before. Any thread.
    var isDue: Bool {
        lock.lock(); defer { lock.unlock() }
        return isDue(DispatchTime.now().uptimeNanoseconds)
    }

    /// Under `lock`.
    private func isDue(_ now: UInt64) -> Bool {
        let rate = fixedRate ?? PreviewRate.framesPerSecond(meetingLive: live)
        return !busy && Double(now &- lastTaken) / 1e9 >= 1 / rate
    }

    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        let due = isDue(now)
        if due { busy = true; lastTaken = now }
        lock.unlock()
        guard due else { return }
        let cameras = coverage?()
        queue.async { [self] in
            defer { lock.lock(); busy = false; lock.unlock() }
            let image = CIImage(cvPixelBuffer: frame)
            let scale = self.width / image.extent.width
            let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let onFrame {
                let size = CGSize(width: small.extent.width.rounded(.down), height: small.extent.height.rounded(.down))
                if pool?.size != size { pool = StageBufferPool(size: size, minimumBuffers: 3) }
                guard let out = pool?.make() else { return }
                context.render(small, to: out, bounds: CGRect(origin: .zero, size: size),
                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                #if DEBUG
                PreviewFpsLog.count(.picture)
                #endif
                if coverage == nil { RoomPictureCount.shared.add(.myView) }
                nonisolated(unsafe) let made = out
                DispatchQueue.main.async { onFrame(made) }
                return
            }
            guard let cg = context.createCGImage(small, from: small.extent) else { return }
            let picture = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            // Everything but the cameras: white, with the cameras' alpha cut
            // out. Built at the picture's size (scale first, then cut), so the
            // cutout chain is not run at canvas size for every frame.
            var mask: NSImage?
            if let cameras {
                let area = small.extent
                let all = CIImage(color: .white).cropped(to: area)
                let open = all.applyingFilter("CISourceOutCompositing",
                                              parameters: [kCIInputBackgroundImageKey:
                                                            cameras.transformed(by: CGAffineTransform(scaleX: scale, y: scale))])
                if let m = context.createCGImage(open, from: area) {
                    mask = NSImage(cgImage: m, size: picture.size)
                }
            }
            #if DEBUG
            PreviewFpsLog.count(.picture)
            #endif
            DispatchQueue.main.async { [weak self] in self?.onPicture?(picture, mask) }
        }
    }
}

final class StageFrameProbe: StageClockSink {
    private let lock = NSLock()
    private var seen = false
    var hasFrame: Bool { lock.lock(); defer { lock.unlock() }; return seen }
    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        lock.lock(); seen = true; lock.unlock()
    }
}
