import CoreImage
import CoreMedia
import CoreVideo
import VideoToolbox
import XCTest

/// What each picture of "a room, a call and a share" costs, on made pictures at the real rates: no camera, screen,
/// window or call. Off unless asked for: make `.build/tmp/share-cost.on`, run this class, read `.build/tmp/share-cost.txt`.
final class RoomShareCostTests: XCTestCase {
    private final class Upstream: StageFrameSource, StageLayerSource, StageScreenFeed {
        let outputSize = CGSize(width: 1920, height: 1080)
        let frameRate = 30
        func addSink(_ sink: StageFrameSink) {}
        func removeSink(_ sink: StageFrameSink) {}
        func addLayerSink(_ sink: StageLayerSink) {}
        func removeLayerSink(_ sink: StageLayerSink) {}
        var screen: CIImage?
        func currentScreen() -> (image: CIImage, seq: UInt64)? { screen.map { ($0, 1) } }
        func setScreenArrival(_ arrival: (() -> Void)?) {}
        func setScreenFastCapture(_ on: Bool) {}
    }

    private final class Sink: StageFrameSink, StageOverlayFreeSink {
        var frame: ((CVPixelBuffer) -> Void)?
        func stageDidRender(_ buffer: CVPixelBuffer, at time: CMTime) { frame?(buffer) }
    }

    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }

    private func picture(_ width: Int, _ height: Int, _ seed: Int) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &made)
        CVPixelBufferLockBaseAddress(made!, [])
        let base = CVPixelBufferGetBaseAddress(made!)!.assumingMemoryBound(to: UInt32.self)
        let row = CVPixelBufferGetBytesPerRow(made!) / 4
        for y in 0..<height {
            for x in 0..<width { base[y * row + x] = 0xFF00_0000 | UInt32(truncatingIfNeeded: (x / 7 ^ y / 5 &+ seed) &* 2_654_435) }
        }
        CVPixelBufferUnlockBaseAddress(made!, [])
        return made!
    }

    private func cpu() -> Double {
        var use = rusage()
        getrusage(RUSAGE_SELF, &use)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(use.ru_utime) + s(use.ru_stime)
    }

    private static func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    func testWhatEachPartOfARoomWithACallAndAShareCosts() async throws {
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".build/tmp/share-cost.on").path) else {
            throw XCTSkip("the cost is measured by hand")
        }
        var lines = ["part | times a second | CPU ms each | % of one core"]
        let cameras = (0..<4).map { picture(1920, 1080, $0) }
        let screens = (0..<4).map { picture(1662, 1080, $0 * 3) }
        let scene = LayerScene(scene: StageScene(), contentRect: nil, cameraRect: nil, screenSize: CGSize(width: 1662, height: 1080),
                               cameraSize: CGSize(width: 1920, height: 1080), whiteboardMode: false,
                               marksPresent: false, canvas: CGSize(width: 1920, height: 1080))
        func layer(_ tick: Int, moving: Bool) -> StageLayerFrame {
            let time = CMTime(seconds: Self.now(), preferredTimescale: 48_000)
            let camera = cameras[tick % 4]
            return StageLayerFrame(time: time, screen: CIImage(cvPixelBuffer: screens[moving ? tick % 4 : 0]),
                                   screenSeq: moving ? UInt64(tick) : 1, marks: nil, camera: CameraRaw(camera), cameraPTS: time,
                                   mask: nil, scene: scene, picture: .plain(camera), personMask: nil)
        }
        /// `work` at `rate` a second for six seconds; the whole process's CPU over them, less the idle loop's.
        func paced(_ rate: Double, _ work: (Int) -> Void) async throws -> Double {
            let start = Self.now(), before = cpu()
            var tick = 0
            while Self.now() - start < 6 {
                autoreleasepool { work(tick) }
                tick += 1
                let next = start + Double(tick) / rate
                if next > Self.now() { try await Task.sleep(nanoseconds: UInt64((next - Self.now()) * 1e9)) }
            }
            try await Task.sleep(nanoseconds: 100_000_000)
            return (cpu() - before) / (Self.now() - start)
        }
        var idle: [Double: Double] = [:]
        func measure(_ name: String, _ rate: Double, _ work: (Int) -> Void) async throws {
            if idle[rate] == nil { idle[rate] = try await paced(rate) { _ in } }
            let used = max(0, try await paced(rate, work) - idle[rate]!)
            lines.append(String(format: "%@ | %.0f | %.2f | %.1f", name, rate, used / rate * 1000, used * 100))
        }

        // The recording picture (you beside your screen), with a taker, as the last five minutes take it.
        for keeps in [false, true] {
            let upstream = Upstream()
            upstream.screen = CIImage(cvPixelBuffer: screens[0])
            let program = try XCTUnwrap(ProgramCompositor(upstream: upstream))
            var facts = RoomFacts()
            facts.mode = .meeting
            facts.ownerCameraOn = true
            facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                    guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
            var configuration = ProgramConfiguration()
            configuration.room = RoomRules.make(RoomReading(), facts)
            program.apply(configuration, shotFade: nil)
            let sink = Sink()
            program.addSink(sink)
            let recorder = SessionRecorder(source: program, microphoneUID: nil)
            recorder.bufferKeepsThroughTakes = true
            recorder.hasMadeUpMicrophone = true
            recorder.keepsSoundTrack = true
            if keeps { recorder.armClipBuffer() }
            let quiet = [Float](repeating: 0.1, count: 3_200)
            try await measure(keeps ? "recording picture + last five minutes kept" : "recording picture alone (1920x1080)", 30) { tick in
                let frame = layer(tick, moving: true)
                program.stageDidRender(cameras[tick % 4], at: frame.time)
                program.stageDidCompose(frame)
                if keeps, let sound = AudioMixer.sampleBuffer(samples: quiet, at: frame.time) { recorder.hearMadeUpMicrophone(sound) }
            }
            recorder.disarmClipBuffer()
            program.stop()
        }

        // The call\u{2019}s camera picture, drawn at what Zoom takes and converted.
        do {
            let upstream = Upstream()
            let compositor = ChannelCompositor(kind: .cameraOnly, upstream: upstream)
            var converter: I420Converter?
            let sink = Sink()
            sink.frame = { buffer in
                if converter == nil {
                    converter = I420Converter(sourceWidth: CVPixelBufferGetWidth(buffer), sourceHeight: CVPixelBufferGetHeight(buffer),
                                              width: 640, height: 480)
                }
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                _ = converter?.convert(CVPixelBufferGetBaseAddress(buffer)!, rowBytes: CVPixelBufferGetBytesPerRow(buffer))
                CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            }
            compositor.setPaced(true)
            compositor.addSink(sink)
            try await measure("call camera: draw + convert to 640x480", 25) { tick in
                compositor.stageDidCompose(layer(tick, moving: true))
                _ = compositor.drawNow(fitting: CGSize(width: 640, height: 480), again: false)
            }
            compositor.stop()
        }

        // The share: the plate, then the sender\u{2019}s conversion; and the preview the everyday Meeting window takes of it.
        var plates: [CVPixelBuffer] = []
        do {
            let upstream = Upstream()
            let compositor = ChannelCompositor(kind: .sharePlate, upstream: upstream)
            let sink = Sink()
            let lock = NSLock()
            sink.frame = { buffer in lock.withLock { if plates.count < 4 { plates.append(buffer) } } }
            compositor.addSink(sink)
            var seq = 0
            try await measure("share plate, screen moving (1662x1080)", 15) { _ in
                seq += 1
                compositor.stageDidCompose(layer(seq, moving: true))
            }
            try await measure("share plate, screen still", 15) { _ in compositor.stageDidCompose(layer(0, moving: false)) }
            compositor.stop()
        }
        XCTAssertFalse(plates.isEmpty)
        let converter = I420Converter(sourceWidth: CVPixelBufferGetWidth(plates[0]), sourceHeight: CVPixelBufferGetHeight(plates[0]),
                                      width: 1920, height: 1080)
        try await measure("share: convert to 1920x1080 I420", 15) { tick in
            let buffer = plates[tick % plates.count]
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            _ = converter.convert(CVPixelBufferGetBaseAddress(buffer)!, rowBytes: CVPixelBufferGetBytesPerRow(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        let preview = StagePreviewSink(framesPerSecond: 12, width: 640)
        try await measure("own-share preview (seen only in the everyday Meeting window)", 12) { tick in
            preview.stageDidRender(plates[tick % plates.count], at: .zero)
        }
        try await measure("Faces: one new face picture", 15) { tick in
            var made: CGImage?
            VTCreateCGImageFromCVPixelBuffer(plates[tick % plates.count], options: nil, imageOut: &made)
        }
        try lines.joined(separator: "\n").write(to: root.appendingPathComponent(".build/tmp/share-cost.txt"),
                                                atomically: true, encoding: .utf8)
    }
}
