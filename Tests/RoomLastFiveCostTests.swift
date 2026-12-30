import AVFoundation
import CoreImage
import XCTest

/// What keeping the last five minutes costs, on made pictures and made sound. Off unless asked for: make
/// `.build/tmp/last-five-cost.on` and read `.build/tmp/last-five-cost.txt`.
final class RoomLastFiveCostTests: XCTestCase {
    private final class Upstream: StageFrameSource, StageLayerSource, StageScreenFeed {
        func currentScreen() -> (image: CIImage, seq: UInt64)? { nil }
        func setScreenArrival(_ arrival: (() -> Void)?) {}
        func setScreenFastCapture(_ on: Bool) {}
        let outputSize = CGSize(width: 1920, height: 1080)
        let frameRate = 30
        private let sinks = StageSinkList()
        func addSink(_ sink: StageFrameSink) { sinks.add(sink) }
        func removeSink(_ sink: StageFrameSink) { sinks.remove(sink) }
        func addLayerSink(_ sink: StageLayerSink) {}
        func removeLayerSink(_ sink: StageLayerSink) {}
    }

    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }

    /// Moving noise: the worst the encoder can be given, so the memory is the most it can be.
    private func noise(_ seed: UInt64) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &made)
        CVPixelBufferLockBaseAddress(made!, [])
        let base = CVPixelBufferGetBaseAddress(made!)!.assumingMemoryBound(to: UInt32.self)
        var x = seed &* 0x9E3779B97F4A7C15 | 1
        for i in 0..<(CVPixelBufferGetBytesPerRow(made!) / 4 * 1080) {
            if i % 8 == 0 { x ^= x << 13; x ^= x >> 7; x ^= x << 17 }
            base[i] = UInt32(truncatingIfNeeded: x) | 0xFF00_0000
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

    private func memory() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return Double(info.phys_footprint) / 1_048_576
    }

    /// Bytes in live allocations, which the footprint does not tell: freed pages stay counted for a while.
    private func allocated() -> Double {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Double(stats.size_in_use) / 1_048_576
    }

    private static func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    func testWhatTheLastFiveMinutesCost() async throws {
        let flag = root.appendingPathComponent(".build/tmp/last-five-cost.on")
        guard FileManager.default.fileExists(atPath: flag.path) else { throw XCTSkip("the cost is measured by hand") }
        let out = root.appendingPathComponent(".build/tmp/last-five-cost.txt")
        var lines: [String] = []
        func say(_ line: String) {
            lines.append(line)
            try? lines.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8)
        }
        let pictures = (0..<6).map { noise(UInt64($0) + 1) }
        let camera = pictures[0]

        // Real time, 30 a second: the room's own drawing, off and on, alone and with five.
        for others in [0, 4] {
            for mode in ["off", "on", "recording", "recording + buffer"] {
                let upstream = Upstream()
                let program = try XCTUnwrap(ProgramCompositor(upstream: upstream))
                var facts = RoomFacts()
                facts.mode = .meeting
                facts.ownerCameraOn = true
                facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                        guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
                var configuration = ProgramConfiguration()
                configuration.room = RoomRules.make(RoomReading(members: (0..<others).map {
                    RoomMember(id: UInt32($0 + 1), name: "Guest \($0 + 1)", videoOn: false, isMyself: false)
                }), facts)
                program.apply(configuration, shotFade: nil)
                let scene = LayerScene(scene: StageScene(), contentRect: nil, cameraRect: nil, screenSize: nil,
                                       cameraSize: CGSize(width: 1920, height: 1080), whiteboardMode: false,
                                       marksPresent: false, canvas: CGSize(width: 1920, height: 1080))
                let recorder = SessionRecorder(source: program, microphoneUID: nil)
                recorder.bufferKeepsThroughTakes = true
                recorder.hasMadeUpMicrophone = true
                recorder.keepsSoundTrack = true
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("last-five-cost-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: folder) }
                if mode == "on" || mode == "recording + buffer" { recorder.armClipBuffer() }
                if mode.hasPrefix("recording") { try recorder.start(in: folder) }
                let quiet = [Float](repeating: 0.1, count: 3_200)
                let start = Self.now(), before = cpu()
                var tick = 0
                while Self.now() - start < 20 {
                    let time = CMTime(seconds: Self.now(), preferredTimescale: 48_000)
                    program.stageDidRender(pictures[tick % 6], at: time)
                    program.stageDidCompose(StageLayerFrame(time: time, screen: nil, screenSeq: 0, marks: nil,
                                                            camera: CameraRaw(camera), cameraPTS: time, mask: nil, scene: scene,
                                                            picture: .plain(camera), personMask: nil))
                    if let sound = AudioMixer.sampleBuffer(samples: quiet, at: time) { recorder.hearMadeUpMicrophone(sound) }
                    tick += 1
                    let next = start + Double(tick) / 30
                    if next > Self.now() { try await Task.sleep(nanoseconds: UInt64((next - Self.now()) * 1e9)) }
                }
                let used = (cpu() - before) / (Self.now() - start) * 100
                say(String(format: "room of %d, %@: %.1f%% of one core (the made pictures' own cost included), %.0f MB, %.0f s held",
                           others + 1, mode, used, memory(), recorder.clipBufferSeconds))
                _ = await recorder.stop()
                recorder.disarmClipBuffer()
                program.stop()
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }

        // An hour of made time, as fast as the encoder takes it: what is held must stop growing.
        let upstream = Upstream()
        let recorder = SessionRecorder(source: upstream, microphoneUID: nil)
        recorder.bufferKeepsThroughTakes = true
        recorder.hasMadeUpMicrophone = true
        recorder.keepsSoundTrack = true
        say(String(format: "hour: before %.0f MB", memory()))
        recorder.armClipBuffer()
        let began = Self.now() - 3_700, real = Self.now(), before = cpu()
        let tone = (0..<3_200).map { Float(sin(Double($0 / 2) * 0.0589)) * 0.3 }
        var most = 0.0
        for frame in 0..<108_000 { autoreleasepool {
            let time = CMTime(seconds: began + Double(frame) / 30, preferredTimescale: 48_000)
            recorder.stageDidRender(pictures[frame % 6], at: time)
            if let sound = AudioMixer.sampleBuffer(samples: tone, at: time) { recorder.hearMadeUpMicrophone(sound) }
            _ = recorder.settle()
            if frame % 300 == 0 { most = max(most, memory()) }
            if frame % 18_000 == 17_999 {
                say(String(format: "hour: at %d min, footprint %.0f MB (most so far %.0f), allocated %.0f MB, the held pieces %.0f MB, %.0f s held",
                           (frame + 1) / 1_800, memory(), most, allocated(), Double(recorder.clipBufferBytes) / 1_048_576,
                           recorder.clipBufferSeconds))
            }
        } }
        say(String(format: "hour: took %.0f s, CPU %.0f s (%.2f ms a picture, the loop included)",
                   Self.now() - real, cpu() - before, (cpu() - before) / 108_000 * 1_000))
        recorder.disarmClipBuffer()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        say(String(format: "hour: emptied, footprint %.0f MB, allocated %.0f MB", memory(), allocated()))
    }
}
