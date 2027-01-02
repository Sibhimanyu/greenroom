import Accelerate
import CoreImage
import CoreMedia
import CoreVideo
import IOKit
import VideoToolbox
import Vision
import XCTest

/// What a room's pictures cost while it runs: the real program, audience screen and preview code fed made-up camera,
/// share and call pictures at 30 a second. No camera, window, app or call. Off unless asked for: write a name into
/// `.build/tmp/picture-cost.on`, run this class, and read `.build/tmp/picture-cost-<name>.txt`.
final class RoomPictureCostTests: XCTestCase {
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

    private class Taken: StageFrameSink {
        private let lock = NSLock()
        private var held = 0
        var count: Int { lock.withLock { held } }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.withLock { held += 1 } }
    }
    private final class Recorder: Taken, StageOverlayFreeSink {}
    private final class People: Taken, StagePictureSink {}

    private struct Case {
        var name: String
        var recording = false
        var separate = false
        var audience = false
        /// A layout of its own in the audience screen\u{2019}s Next, looked at.
        var audienceNext = false
        var cutout = false
        var laptop = false
        /// People on the call, and how many of them have video arriving.
        var others = 4
        var videos = 4
        /// The call takes your video; `onePicture` turns One picture on, `layout` its own layout (nil: the recording\u{2019}s).
        var call = false
        var onePicture = false
        var layout: String? = nil
    }

    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }

    func testWhatTheRoomsPicturesCost() throws {
        let flag = root.appendingPathComponent(".build/tmp/picture-cost.on")
        guard let label = try? String(contentsOf: flag, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              !label.isEmpty, !label.hasPrefix("gallery"), !label.hasPrefix("onepicture") else { throw XCTSkip("the picture bench is run by hand") }
        let was = I420Conversion.reusesBuffers
        defer { I420Conversion.reusesBuffers = was; I420Conversion.letBuffersGo() }
        var lines = ["case | size | CPU ms/picture | GPU ms/picture | memory MB | recorded | window | audience"]
        let cases = [Case(name: "my view alone"),
                     Case(name: "my view + same recording", recording: true),
                     Case(name: "my view + separate recording", recording: true, separate: true),
                     Case(name: "separate, not recording yet", separate: true),
                     Case(name: "+ audience screen", recording: true, separate: true, audience: true),
                     Case(name: "+ audience screen, a layout in Next", recording: true, separate: true, audience: true,
                          audienceNext: true),
                     Case(name: "+ cutout", recording: true, separate: true, audience: true, cutout: true),
                     Case(name: "+ a laptop's screen", recording: true, separate: true, audience: true, cutout: true,
                          laptop: true)]
        for big in [false, true] {
            for one in cases {
                // Call pictures converted the old way, then the way a room does it, one straight after the other.
                for reuses in [false, true] {
                    I420Conversion.reusesBuffers = reuses
                    let line = try autoreleasepool { try measure(one, big: big) }
                    lines.append(line + (reuses ? " | room's way" : " | old way"))
                }
            }
        }
        I420Conversion.reusesBuffers = false
        lines.append(contentsOf: try parts())
        try lines.joined(separator: "\n").write(to: root.appendingPathComponent(".build/tmp/picture-cost-\(label).txt"),
                                                atomically: true, encoding: .utf8)
    }

    /// The recording showing the gallery with more and more people in it. As many tiles as
    /// `RoomAuto.everyoneSlots` allows are drawn; at most `PeopleFeedRules.maxWanted` of them have video.
    func testWhatAGalleryCosts() throws {
        let flag = root.appendingPathComponent(".build/tmp/picture-cost.on")
        guard let label = try? String(contentsOf: flag, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              label.hasPrefix("gallery") else { throw XCTSkip("the picture bench is run by hand") }
        let was = I420Conversion.reusesBuffers
        defer { I420Conversion.reusesBuffers = was; I420Conversion.letBuffersGo() }
        I420Conversion.reusesBuffers = true
        var lines = ["slots \(RoomAuto.everyoneSlots)",
                     "case | size | CPU ms/picture | GPU ms/picture | memory MB | recorded | window | audience"]
        for big in [false, true] {
            for people in [4, 8, 15, 24] {
                var one = Case(name: "gallery, \(people) others", recording: true, separate: true)
                one.others = people
                one.videos = min(people, 10)
                lines.append(try autoreleasepool { try measure(one, big: big) })
            }
        }
        try lines.joined(separator: "\n").write(to: root.appendingPathComponent(".build/tmp/picture-cost-\(label).txt"),
                                                atomically: true, encoding: .utf8)
    }

    /// Day 29: One picture, with a recording running. "Same as recording" against a layout of its own.
    func testWhatOnePictureCosts() throws {
        let flag = root.appendingPathComponent(".build/tmp/picture-cost.on")
        guard let label = try? String(contentsOf: flag, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              label.hasPrefix("onepicture") else { throw XCTSkip("the picture bench is run by hand") }
        var lines = ["case | size | CPU ms/picture | GPU ms/picture | memory MB | recorded | window | audience"]
        for one in [Case(name: "recording, your view sent", recording: true, separate: true, call: true),
                    Case(name: "one picture, same as recording", recording: true, separate: true, call: true, onePicture: true),
                    Case(name: "one picture, screen only", recording: true, separate: true, call: true, onePicture: true, layout: "screenOnly"),
                    Case(name: "one picture, you beside it", recording: true, separate: true, call: true, onePicture: true, layout: "beside"),
                    Case(name: "one picture, you large", recording: true, separate: true, call: true, onePicture: true, layout: "column"),
                    // The recording is your view here, so the window\u{2019}s tile is a picture more.
                    Case(name: "recording your view, sent", recording: true, call: true),
                    Case(name: "recording your view, one picture", recording: true, call: true, onePicture: true),
                    Case(name: "recording your view, one picture, you beside it", recording: true, call: true, onePicture: true, layout: "beside")] {
            for _ in 0..<2 { lines.append(try autoreleasepool { try measure(one, big: false) }) }
        }
        try lines.joined(separator: "\n").write(to: root.appendingPathComponent(".build/tmp/picture-cost-\(label).txt"),
                                                atomically: true, encoding: .utf8)
    }

    // MARK: The same pictures for less

    private func bytes(_ buffer: CVPixelBuffer) -> Data {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        var out = Data()
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            out.append(Data(bytes: CVPixelBufferGetBaseAddress(buffer)! + y * row, count: CVPixelBufferGetWidth(buffer) * 4))
        }
        return out
    }

    func testACallPictureInAUsedBufferIsTheSameByteForByte() throws {
        let was = I420Conversion.reusesBuffers
        defer { I420Conversion.reusesBuffers = was; I420Conversion.letBuffersGo() }
        // Both matrices: 601 under 720 lines, 709 from there up. An odd width has row padding.
        for (w, h) in [(640, 360), (1280, 720), (1918, 1078)] {
            let one = planar(w, h, seed: 1), two = planar(w, h, seed: 4)
            I420Conversion.reusesBuffers = false
            let before = (bytes(try XCTUnwrap(I420Conversion.bgra(from: one))), bytes(try XCTUnwrap(I420Conversion.bgra(from: two))))
            I420Conversion.reusesBuffers = true
            I420Conversion.letBuffersGo()
            var first: CVPixelBuffer? = try XCTUnwrap(I420Conversion.bgra(from: one))
            XCTAssertTrue(bytes(first!) == before.0, "\(h)p")
            let place = CVPixelBufferGetIOSurface(first!).map { IOSurfaceGetID($0.takeUnretainedValue()) }
            CVBufferSetAttachment(first!, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
            let held = try XCTUnwrap(I420Conversion.bgra(from: two))
            XCTAssertTrue(bytes(first!) == before.0, "a held picture is not written over, \(h)p")
            XCTAssertTrue(bytes(held) == before.1, "\(h)p")
            first = nil
            let again = try XCTUnwrap(I420Conversion.bgra(from: two))
            XCTAssertEqual(CVPixelBufferGetIOSurface(again).map { IOSurfaceGetID($0.takeUnretainedValue()) }, place, "used again")
            XCTAssertTrue(bytes(again) == before.1, "nothing of the last picture is left, \(h)p")
            XCTAssertNil(CVBufferCopyAttachment(again, kCVImageBufferTransferFunctionKey, nil))
        }
    }

    /// The Faces and people windows make their picture this way and let go of the buffer.
    func testAPictureMadeForAWindowIsNotWrittenOverByTheNext() throws {
        let was = I420Conversion.reusesBuffers
        defer { I420Conversion.reusesBuffers = was; I420Conversion.letBuffersGo() }
        I420Conversion.reusesBuffers = true
        let one = planar(1280, 720, seed: 1), two = planar(1280, 720, seed: 4)
        var picture: CGImage?
        var expected = Data()
        try autoreleasepool {
            let buffer = try XCTUnwrap(I420Conversion.bgra(from: one))
            VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &picture)
        }
        let made = try XCTUnwrap(picture)
        expected = try XCTUnwrap(made.dataProvider?.data) as Data
        for _ in 0..<12 { try autoreleasepool { _ = try XCTUnwrap(I420Conversion.bgra(from: two)) } }
        XCTAssertTrue(try XCTUnwrap(made.dataProvider?.data) as Data == expected)
        XCTAssertTrue(expected.prefix(4096) != bytes(try XCTUnwrap(I420Conversion.bgra(from: two))).prefix(4096))
    }

    func testARecordingWithItsOwnLayoutIsDrawnOnlyWhenSomethingTakesIt() throws {
        let upstream = Upstream()
        let program = try XCTUnwrap(ProgramCompositor(upstream: upstream))
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(members: [RoomMember(id: 7, name: "Noor", videoOn: false, isMyself: false)]), facts)
        room.showsCameraOff = true
        var configuration = ProgramConfiguration()
        configuration.room = room
        program.apply(configuration, shotFade: nil)
        program.setRoomView(RoomViewChoice(mode: .justMe, separate: true)) { _ in }
        let window = Recorder(), recorder = Recorder()
        program.addMyViewSink(window)
        defer { program.stop() }
        let clock = try XCTUnwrap(StageBufferPool(size: upstream.outputSize)?.make())
        /// Sends ticks, one at a time, until the window has that many more pictures.
        func run(_ ticks: Int) {
            for _ in 0..<ticks {
                let before = window.count, end = Date().addingTimeInterval(5)
                while window.count == before, Date() < end {
                    program.stageDidRender(clock, at: CMClockGetTime(CMClockGetHostTimeClock()))
                    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
                }
            }
        }
        run(5)
        XCTAssertGreaterThanOrEqual(window.count, 5, "your view goes on")
        XCTAssertEqual(program.recordingDrawn, 0, "nobody takes the recording\u{2019}s picture")
        program.addSink(recorder)
        let drawn = program.recordingDrawn, shown = window.count
        run(5)
        XCTAssertEqual(recorder.count, window.count - shown, "the recorder gets every picture")
        XCTAssertEqual(program.recordingDrawn - drawn, recorder.count)
        program.removeSink(recorder)
    }

    // MARK: Made-up pictures

    private func bgra(_ w: Int, _ h: Int, seed: Int) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                             kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<h {
            for x in 0..<w {
                let p = base + y * row + x * 4
                p[0] = UInt8(truncatingIfNeeded: x + seed * 40); p[1] = UInt8(truncatingIfNeeded: y)
                p[2] = UInt8(truncatingIfNeeded: (x ^ y) >> 2); p[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func planar(_ w: Int, _ h: Int, seed: Int) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8Planar, nil, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0..<3 {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
            for y in 0..<CVPixelBufferGetHeightOfPlane(buffer, plane) {
                for x in 0..<CVPixelBufferGetWidthOfPlane(buffer, plane) {
                    base[y * row + x] = UInt8(truncatingIfNeeded: 60 + (x + y + seed * 31) % 160)
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    /// A person-shaped blob, as the Cutout's person finding would give it.
    private func mask(_ w: Int, _ h: Int) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_OneComponent8,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<h {
            for x in 0..<w {
                let dx = Double(x - w / 2) / Double(w / 4), dy = Double(y - h * 2 / 3) / Double(h / 2)
                base[y * row + x] = dx * dx + dy * dy < 1 ? 255 : 0
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    // MARK: The meters

    private func cpu() -> Double {
        var use = rusage()
        getrusage(RUSAGE_SELF, &use)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(use.ru_utime) + s(use.ru_stime)
    }

    /// Seconds of GPU time this process has had, as the GPU's driver counts it for each of our clients.
    private func gpu() -> Double {
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators) == KERN_SUCCESS
        else { return 0 }
        defer { IOObjectRelease(accelerators) }
        var total = 0.0
        let mine = "pid \(getpid()),"
        while case let device = IOIteratorNext(accelerators), device != 0 {
            defer { IOObjectRelease(device) }
            var clients: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(device, kIOServicePlane, &clients) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(clients) }
            while case let client = IOIteratorNext(clients), client != 0 {
                defer { IOObjectRelease(client) }
                func value(_ key: String) -> Any? {
                    IORegistryEntryCreateCFProperty(client, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                }
                guard (value("IOUserClientCreator") as? String)?.hasPrefix(mine) == true else { continue }
                for use in value("AppUsage") as? [[String: Any]] ?? [] {
                    total += (use["accumulatedGPUTime"] as? Double ?? 0) / 1e9
                }
            }
        }
        return total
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

    // MARK: A case

    private func measure(_ one: Case, big: Bool) throws -> String {
        let camera = big ? (3840, 2160) : (1920, 1080)
        let share = big ? (3840, 2160) : (1920, 1080)
        let call = big ? (1920, 1080) : (1280, 720)
        let cameras = (0..<3).map { bgra(camera.0, camera.1, seed: $0) }
        let screen = CIImage(cvPixelBuffer: bgra(one.laptop ? (big ? 2992 : 1496) : share.0,
                                                 one.laptop ? (big ? 1934 : 966) : share.1, seed: 5))
        let faces: [[CVPixelBuffer]] = (0..<one.videos).map { person in (0..<3).map { planar(call.0, call.1, seed: person * 3 + $0) } }
        let person = mask(512, 384)

        let upstream = Upstream()
        upstream.screen = screen
        let program = try XCTUnwrap(ProgramCompositor(upstream: upstream))
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = true
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(members: (1...one.others).map {
            RoomMember(id: UInt32($0), name: "Guest \($0)", videoOn: $0 <= one.videos, isMyself: false)
        }), facts)
        room.showsCameraOff = true
        var configuration = ProgramConfiguration()
        configuration.room = room
        if one.cutout { configuration.cameraShape = .cutout }
        program.apply(configuration, shotFade: nil)
        program.setRoomView(RoomViewChoice(mode: one.separate ? .everyone : .auto, separate: one.separate)) { _ in }

        let recorder = Recorder()
        if one.recording { program.addSink(recorder) }
        let people = People()
        if one.call { program.addSink(people) }
        if one.onePicture {
            program.setOnePicture(RoomOnePictureChoice(layout: RoomPictureLayout.layout(one.layout, own: [])))
        }
        let window = StagePreviewSink(framesPerSecond: 20, width: 1280)
        var shown = 0
        window.onPicture = { _, _ in shown += 1 }
        program.addRoomWindowSink(window)

        var audience = 0
        let projector = one.audience ? ProjectorRenderer(program: program) : nil
        if let projector {
            let own = RoomOwnLayout(id: "aud", name: "Audience", parts: [
                RoomLayoutPart(id: "screen", role: .screen, rect: UnitRect(x: 0, y: 0, w: 0.7, h: 1), shape: .rectangle),
                RoomLayoutPart(id: "me", role: .me, rect: UnitRect(x: 0.7, y: 0, w: 0.3, h: 0.5), shape: .rectangle)])
            program.setRoomAudience(own, chat: nil, join: nil)
            let size = CGSize(width: 1920, height: 1080)
            var content = RoomAudienceFeed.Content(key: "room", under: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)))
            content.slots = [RoomAudienceFeed.Slot(rect: CGRect(origin: .zero, size: size), source: .own, square: true)]
            RoomAudienceFeed.shared.content = content
            projector.report = { _ in }
            projector.onFrame = { _, _ in audience += 1 }
            projector.start()
        }
        let next = Taken()
        if one.audienceNext {
            let layout = RoomOwnLayout(id: "next", name: "Next", parts: [
                RoomLayoutPart(id: "screen", role: .screen, rect: UnitRect(x: 0, y: 0, w: 0.7, h: 1), shape: .rectangle),
                RoomLayoutPart(id: "me", role: .me, rect: UnitRect(x: 0.7, y: 0, w: 0.3, h: 0.5), shape: .rectangle),
                RoomLayoutPart(id: "next", role: .next, rect: UnitRect(x: 0.7, y: 0.5, w: 0.3, h: 0.5), shape: .rectangle)])
            program.audienceNext.set(.init(layout: layout, chat: nil, join: nil, roomName: "Room",
                                           page: CGSize(width: 1920, height: 1080)))
            program.addAudienceNextSink(next)
        }
        defer {
            projector?.stop()
            RoomAudienceFeed.shared.content = nil
            program.stop()
        }

        let clockPool = try XCTUnwrap(StageBufferPool(size: CGSize(width: 1920, height: 1080), minimumBuffers: 1))
        let clock = try XCTUnwrap(clockPool.make())
        var tick = 0
        func send() {
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            let raw = cameras[tick % 3]
            for (index, frames) in faces.enumerated() {
                program.offer(PeopleFrame(userID: UInt32(index + 1), isShare: false, pixelBuffer: frames[tick % 3],
                                          hostTime: now, width: call.0, height: call.1))
            }
            program.stageDidRender(clock, at: now)
            let layer = LayerScene(scene: StageScene(), contentRect: nil, cameraRect: nil, screenSize: screen.extent.size,
                                   cameraSize: CGSize(width: camera.0, height: camera.1), whiteboardMode: false,
                                   marksPresent: false, canvas: CGSize(width: 1920, height: 1080))
            program.stageDidCompose(StageLayerFrame(time: now, screen: screen, screenSeq: 1, marks: nil, camera: CameraRaw(raw),
                                                    cameraPTS: now, mask: nil, scene: layer, picture: .plain(raw),
                                                    personMask: one.cutout ? person : nil))
            tick += 1
        }
        func run(_ ticks: Int) {
            var next = Date()
            for _ in 0..<ticks {
                autoreleasepool { send() }
                next += 1.0 / 30
                repeat { RunLoop.current.run(until: min(next, Date().addingTimeInterval(0.01))) } while Date() < next
            }
        }
        run(30)
        let before = (cpu: cpu(), gpu: gpu(), recorded: recorder.count, shown: shown, audience: audience)
        let began = Date()
        var top = 0.0
        for _ in 0..<6 { run(20); top = max(top, memory()) }
        let seconds = Date().timeIntervalSince(began)
        let used = (cpu: cpu() - before.cpu, gpu: gpu() - before.gpu)
        return String(format: "%@ | %@ | %.2f | %.2f | %.0f | %.1f/s | %.1f/s | %.1f/s", one.name, big ? "4K" : "1080p",
                      used.cpu * 1000 / 120, used.gpu * 1000 / 120, top,
                      Double(recorder.count - before.recorded) / seconds, Double(shown - before.shown) / seconds,
                      Double(audience - before.audience) / seconds)
    }

    // MARK: The parts on their own

    private func fresh(_ w: Int, _ h: Int) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                             kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        return made!
    }

    private func convert(_ planar: CVPixelBuffer, _ out: CVPixelBuffer, _ onePass: Bool, _ flags: vImage_Flags) -> Bool {
        var range = vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240,
                                            YpMax: 255, YpMin: 0, CbCrMax: 255, CbCrMin: 1)
        var info = vImage_YpCbCrToARGB()
        vImageConvert_YpCbCrToARGB_GenerateConversion(kvImage_YpCbCrToARGBMatrix_ITU_R_709_2, &range, &info,
                                                      kvImage420Yp8_Cb8_Cr8, kvImageARGB8888, vImage_Flags(kvImageNoFlags))
        CVPixelBufferLockBaseAddress(planar, .readOnly)
        CVPixelBufferLockBaseAddress(out, [])
        defer { CVPixelBufferUnlockBaseAddress(out, []); CVPixelBufferUnlockBaseAddress(planar, .readOnly) }
        func plane(_ i: Int) -> vImage_Buffer {
            vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(planar, i),
                          height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(planar, i)),
                          width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(planar, i)),
                          rowBytes: CVPixelBufferGetBytesPerRowOfPlane(planar, i))
        }
        var y = plane(0), cb = plane(1), cr = plane(2)
        var dest = vImage_Buffer(data: CVPixelBufferGetBaseAddress(out), height: y.height, width: y.width,
                                 rowBytes: CVPixelBufferGetBytesPerRow(out))
        var map: [UInt8] = [3, 2, 1, 0]
        if onePass { return vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(&y, &cb, &cr, &dest, &info, &map, 255, flags) == kvImageNoError }
        vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(&y, &cb, &cr, &dest, &info, nil, 255, flags)
        return vImagePermuteChannels_ARGB8888(&dest, &dest, &map, flags) == kvImageNoError
    }

    private func parts() throws -> [String] {
        func time(_ name: String, _ times: Int = 60, _ work: () -> Void) -> String {
            work()
            let before = cpu(), began = Date()
            for _ in 0..<times { autoreleasepool { work() } }
            return String(format: "%@: CPU %.2f ms, wall %.2f ms", name, (cpu() - before) * 1000 / Double(times),
                          Date().timeIntervalSince(began) * 1000 / Double(times))
        }
        var out = [""]
        // A layout of parts in the audience screen\u{2019}s Next: one page put together and drawn small, 10 times a second.
        do {
            let size = CGSize(width: 1920, height: 1080), small = RoomAudienceNextDraw.size(of: size)
            let page = CGRect(origin: .zero, size: size)
            var content = RoomAudienceFeed.Content(key: "room", under: CIImage(color: .gray).cropped(to: page))
            content.slots = [RoomAudienceFeed.Slot(rect: CGRect(x: 0, y: 0, width: 1300, height: 1080), source: .screen, square: true),
                             RoomAudienceFeed.Slot(rect: CGRect(x: 1320, y: 560, width: 580, height: 500), source: .me),
                             RoomAudienceFeed.Slot(rect: CGRect(x: 1320, y: 20, width: 580, height: 500), source: .person(1))]
            let screen = CIImage(cvPixelBuffer: bgra(1920, 1080, seed: 5)), me = bgra(1920, 1080, seed: 1)
            let face = planar(1280, 720, seed: 2)
            var held: [UInt32: (time: Int64, picture: CIImage)] = [:]
            let pool = StageBufferPool(size: small)!, context = CIContext(options: [.cacheIntermediates: false])
            out.append(time("one audience Next picture of parts, \(Int(small.width))x\(Int(small.height))") {
                let filled = ProjectorRenderer.withGuests(content, frames: [1: PeopleFrame(userID: 1, isShare: false, pixelBuffer: face,
                                                          hostTime: CMClockGetTime(CMClockGetHostTimeClock()), width: 1280, height: 720)],
                                                          held: &held) { nil }
                let image = RoomAudienceFeed.compose(filled, screen: screen, me: .plain(me))
                context.render(image.transformed(by: CGAffineTransform(scaleX: small.width / size.width, y: small.width / size.width)),
                               to: pool.make()!, bounds: CGRect(origin: .zero, size: small),
                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            })
        }
        for (w, h) in [(1280, 720), (1920, 1080)] {
            let frame = planar(w, h, seed: 1)
            out.append(time("one call picture to BGRA, \(h)p") { _ = I420Conversion.bgra(from: frame) })
            let pool = StageBufferPool(size: CGSize(width: w, height: h))!
            for (name, pooled, onePass, flags) in [("as before, by hand", false, false, kvImageNoFlags),
                                                   ("one pass", false, true, kvImageNoFlags),
                                                   ("one pass, one thread", false, true, kvImageDoNotTile),
                                                   ("one pass, pooled", true, true, kvImageNoFlags),
                                                   ("one pass, one thread, pooled", true, true, kvImageDoNotTile)] {
                out.append(time("  \(name)") {
                    _ = convert(frame, pooled ? pool.make()! : fresh(w, h), onePass, vImage_Flags(flags))
                })
            }
            out.append(time("  making the buffer only") { _ = fresh(w, h) })
        }
        for (w, h) in [(1920, 1080), (3840, 2160)] {
            let picture = bgra(w, h, seed: 2)
            let request = VNGeneratePersonSegmentationRequest()
            request.qualityLevel = .balanced
            request.outputPixelFormat = kCVPixelFormatType_OneComponent8
            let handler = VNSequenceRequestHandler()
            out.append(time("Cutout person finding (balanced), \(h)p", 30) { try? handler.perform([request], on: picture) })
        }
        return out
    }
}
