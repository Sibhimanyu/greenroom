//
//  StageFrames.swift
//  Greenroom
//
//  The one seam between the picture and everything that uses it.
//
//  `StageCompositor` makes the class picture in-process, and three things
//  consume it: the meeting
//  (`ZoomVideoSender`), the recorder (`SessionRecorder`) and the Settings
//  preview. They meet here, and only here, so each side can be built and
//  tested against `StageTestPattern` without the others existing.
//
//  The contract:
//   - Frames are `kCVPixelFormatType_32BGRA`, IOSurface-backed, at the
//     source's `outputSize` (1920x1080 by default). One format keeps the
//     compositor simple. Each sink converts for itself: the meeting to I420
//     at whatever size the SDK asks for, and the recorder through
//     VideoToolbox, which takes BGRA directly.
//   - `stageDidRender` is called on the compositor's render queue, at the
//     source's frame rate. A sink must not block it. Retain the buffer and
//     hand it to your own queue. Drop frames rather than queue them up.
//   - Timestamps are host-clock `CMTime` (`CMClockGetHostTimeClock`), so the
//     recorder can line video up with microphone audio from AVFoundation.
//   - The source holds sinks weakly. Whoever creates a sink keeps it alive.
//

import CoreImage
import CoreMedia
import CoreVideo
import Foundation

protocol StageFrameSink: AnyObject {
    /// Called on the source's render queue. Must return quickly.
    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime)
}

/// A sink that reads only the frame\u{2019}s time, never its pixels. While every frame sink is one, the Stage need not draw
/// the picture it would hand on (Greenroom Rooms).
protocol StageClockSink: StageFrameSink {}

/// R63.6: a sink that wants the program picture WITHOUT chat and reactions (the recorder; they are drawn later from the take's
/// layout timeline). Only `ProgramCompositor` tells it apart; any other source hands such a sink its one picture.
protocol StageOverlayFreeSink: StageFrameSink {}

/// The one that writes takes: a room\u{2019}s rising reactions (`RoomFloats`) are drawn into its picture alone.
protocol StageTakeSink: StageOverlayFreeSink {
    /// When the take being written began (`ProcessInfo.systemUptime`); nil while nothing records.
    var takeBegan: Double? { get }
}

/// A sink that puts the picture inside another finished picture (the audience screen\u{2019}s recording and room parts): it
/// gets it without a room\u{2019}s cards, which go on the outermost picture only.
protocol StageInnerSink: StageFrameSink {}

/// What people are sent (guests, in the call or direct): the picture without chat and reactions, and always my view,
/// never a room\u{2019}s separate recording layout. Everywhere else it is the recorder\u{2019}s own buffer.
protocol StageViewerSink: StageOverlayFreeSink {}

/// Who gets "One picture" while it is on (the call\u{2019}s video, guests): your screen with you in it
/// (`ProgramCompositor.setOnePicture`). Otherwise a viewer like any other.
protocol StagePictureSink: StageViewerSink {}

protocol StageFrameSource: AnyObject {
    var outputSize: CGSize { get }
    var frameRate: Int { get }
    func addSink(_ sink: StageFrameSink)
    func removeSink(_ sink: StageFrameSink)
}

/// Weak list of sinks with a lock, shared by every source so fan-out is
/// written once.
final class StageSinkList {
    private struct Weak { weak var sink: StageFrameSink? }
    private var sinks: [Weak] = []
    private let lock = NSLock()

    func add(_ sink: StageFrameSink) {
        lock.lock(); defer { lock.unlock() }
        sinks.removeAll { $0.sink == nil || $0.sink === sink }
        sinks.append(Weak(sink: sink))
    }

    func remove(_ sink: StageFrameSink) {
        lock.lock(); defer { lock.unlock() }
        sinks.removeAll { $0.sink == nil || $0.sink === sink }
    }

    func deliver(_ frame: CVPixelBuffer, at time: CMTime) {
        for sink in live() { sink.stageDidRender(frame, at: time) }
    }

    /// Who is listening now. A source that asks whether anyone reads the picture delivers to the same list, so a sink
    /// that joins in between is never handed a picture that was not drawn.
    func live() -> [StageFrameSink] {
        lock.lock(); defer { lock.unlock() }
        return sinks.compactMap(\.sink)
    }

    static func readsPictures(_ sinks: [StageFrameSink]) -> Bool { sinks.contains { !($0 is StageClockSink) } }

    var isEmpty: Bool {
        lock.lock(); defer { lock.unlock() }
        return sinks.allSatisfy { $0.sink == nil }
    }
}

// MARK: Layers (docs/specs/recording-layers.md R11)

/// What one tick was drawn from, handed on right after the composite. References only: nothing here was
/// copied or rendered on the render queue. `time` is the composite's own stamp, so a layer and the MP4 agree.
struct StageLayerFrame {
    var time: CMTime
    /// The screen picture the tick drew (nil when the layout shows no content), and a number that changes
    /// whenever a new one arrives or the whiteboard page changes.
    var screen: CIImage?
    var screenSeq: UInt64
    /// The marks drawn on the screen, when there are any. The same object while they do not change.
    var marks: CIImage?
    /// The camera's untouched pixels and when they were captured. Nil when the camera is not in the composite (Only me,
    /// Off) so nothing downstream can copy them (R6.1). Not a picture to show: that is `picture`.
    var camera: CameraRaw?
    var cameraPTS: CMTime?
    /// The mask the look used (the person, one component 8-bit), nil when the look uses none or found nobody.
    var mask: CVPixelBuffer?
    var scene: LayerScene
    /// The camera as it may be shown, with its look. Nil while there is no camera, or its look is not ready.
    var picture: CameraPicture? = nil
    /// `camera` is missing only because its first worked picture is still being made: it is not off.
    var cameraAwaited = false
    /// R60: the person mask of the camera when the recording's camera shape is a Cutout (also set with a Blur or Image
    /// look); never written into the layers (`mask` is the look's). One component, 8 bits.
    var personMask: CVPixelBuffer? = nil
    /// R64.1: the second camera's raw picture and its person mask, when two cameras are in the picture. Added by
    /// the program on its way to the layers (the Stage has no second camera). Nil otherwise (R6.1: never while the
    /// camera is out of the picture).
    var camera2: CVPixelBuffer? = nil
    var camera2Mask: CVPixelBuffer? = nil
    /// R148: the other people and the screen someone else shares, added by the program in a meeting. Nil otherwise.
    var meeting: MeetingLayerPictures? = nil
}

/// R148: what a meeting take saves besides the owner's own layers, references only. The pictures are the people
/// feed's planar 420 ones the drawing calls fresh: whoever keeps one longer than a moment converts it first.
struct MeetingLayerPictures {
    var people: [PeopleFrame] = []
    var share: PeopleFrame? = nil
    /// Everyone else a box can show, by Zoom id, people with no camera too.
    var names: [UInt32: String] = [:]
    var ownerName = "You"
    /// Who the scene on air draws right now.
    var onAir: Set<UInt32> = []
}

/// A source that can lose frames before they reach a sink (the program merges frames while it draws).
/// The recorder adds the count to its end-of-take drop line.
protocol StageDropCounting: AnyObject {
    /// Frames lost so far since the source was made. Never goes down.
    var framesMerged: Int { get }
}

protocol StageLayerSink: AnyObject {
    /// Called on the source's render queue, after the composite was delivered. Must return quickly.
    func stageDidCompose(_ frame: StageLayerFrame)
}

protocol StageLayerSource: AnyObject {
    func addLayerSink(_ sink: StageLayerSink)
    func removeLayerSink(_ sink: StageLayerSink)
}

/// The screen picture read straight from the Stage, off the Stage's 30 fps tick (S18, R54.8): the Projector draws on
/// arrival of a new picture, and while it is open the owner's own screen is captured at up to 60 fps. The program
/// and the recording keep reading it on the tick, at 30.
protocol StageScreenFeed: AnyObject {
    /// The picture the screen slot has right now (the owner's capture, the whiteboard page, or Stage's presenter
    /// video) and its sequence number. Any thread.
    func currentScreen() -> (image: CIImage, seq: UInt64)?
    /// Called on the capture queue for each new owner-screen frame (return at once; nil stops it).
    func setScreenArrival(_ arrival: (() -> Void)?)
    /// Capture the owner's screen at up to 60 fps (true) or the usual 30 (false).
    func setScreenFastCapture(_ on: Bool)
}

/// Weak list of layer sinks, like `StageSinkList`.
final class StageLayerSinkList {
    private struct Weak { weak var sink: StageLayerSink? }
    private var sinks: [Weak] = []
    private let lock = NSLock()

    func add(_ sink: StageLayerSink) {
        lock.lock(); defer { lock.unlock() }
        sinks.removeAll { $0.sink == nil || $0.sink === sink }
        sinks.append(Weak(sink: sink))
    }

    func remove(_ sink: StageLayerSink) {
        lock.lock(); defer { lock.unlock() }
        sinks.removeAll { $0.sink == nil || $0.sink === sink }
    }

    func deliver(_ frame: StageLayerFrame) {
        lock.lock()
        let live = sinks.compactMap(\.sink)
        lock.unlock()
        for sink in live { sink.stageDidCompose(frame) }
    }

    var isEmpty: Bool {
        lock.lock(); defer { lock.unlock() }
        return sinks.allSatisfy { $0.sink == nil }
    }
}

/// Makes BGRA IOSurface-backed buffers of one size, reused through a pool.
final class StageBufferPool {
    let size: CGSize
    private let pool: CVPixelBufferPool

    init?(size: CGSize, minimumBuffers: Int = 6) {
        self.size = size
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: Int(size.width),
            kCVPixelBufferHeightKey: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        let poolAttrs: [CFString: Any] = [kCVPixelBufferPoolMinimumBufferCountKey: minimumBuffers]
        var made: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, poolAttrs as CFDictionary, attrs as CFDictionary, &made) == kCVReturnSuccess,
              let made else { return nil }
        pool = made
    }

    func make() -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }
}

/// A moving test picture at a fixed clock: a stand-in for the compositor,
/// so a sink can be built and measured before the real picture exists.
/// Kept in all builds because the tests and the debug engine switch use it.
/// It draws nothing a user can see unless a debug path wires it up.
final class StageTestPattern: StageFrameSource {
    let outputSize: CGSize
    let frameRate: Int
    private let sinks = StageSinkList()
    private let queue = DispatchQueue(label: "greenroom.stage.testpattern", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var pool: StageBufferPool?
    private var frameIndex = 0

    init(size: CGSize = CGSize(width: 1920, height: 1080), frameRate: Int = 30) {
        outputSize = size
        self.frameRate = frameRate
        pool = StageBufferPool(size: size)
    }

    func addSink(_ sink: StageFrameSink) { sinks.add(sink) }
    func removeSink(_ sink: StageFrameSink) { sinks.remove(sink) }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: 1.0 / Double(frameRate))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    func stop() {
        queue.async { [self] in timer?.cancel(); timer = nil }
    }

    private func tick() {
        guard let pool, let buffer = pool.make() else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let bar = (frameIndex % frameRate) * w / frameRate
            let barWidth = max(w / 20, 1)
            for y in 0..<h {
                let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
                for x in 0..<w {
                    // BGRA little-endian: 0xAARRGGBB. Navy, with a yellow bar.
                    row[x] = (x >= bar && x < bar + barWidth) ? 0xFFFF_D400 : 0xFF14_2850
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        frameIndex += 1
        sinks.deliver(buffer, at: CMClockGetTime(CMClockGetHostTimeClock()))
    }
}
