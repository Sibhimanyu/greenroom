//  Speed and memory of a room with no device (scripts/rooms-load-check.sh): the app's real program picture,
//  recorder (with layers and a voice file each), audience screen renderer and the people screens' frame
//  conversion, fed made-up pictures and tones in real time. No camera, capture, call or window.
//  Not in it: the camera and screen capture, the person mask, the call, and SwiftUI drawing into a window.

import AVFoundation
import CoreImage
import Foundation
import SwiftUI
import VideoToolbox
@testable import Greenroom

let args = CommandLine.arguments
let folder = URL(fileURLWithPath: args[1])
let guests = Int(args[2])!
let minutes = Double(args[3])!

func host() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

// MARK: Made-up pictures

func buffer(_ w: Int, _ h: Int, _ format: OSType) -> CVPixelBuffer {
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, format, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
    return made!
}

/// A moving band over a colour, so the encoder has something to do.
func bgra(_ w: Int, _ h: Int, _ n: Int) -> CVPixelBuffer {
    let b = buffer(w, h, kCVPixelFormatType_32BGRA)
    CVPixelBufferLockBaseAddress(b, [])
    let base = CVPixelBufferGetBaseAddress(b)!, row = CVPixelBufferGetBytesPerRow(b)
    for y in 0..<h { memset(base + y * row, Int32((y + n * 40) % 200 < 40 ? 210 : 70 + n * 9 % 90), w * 4) }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}

/// A guest's frame as the call gives it: planar I420.
func i420(_ n: Int) -> CVPixelBuffer {
    let b = buffer(640, 360, kCVPixelFormatType_420YpCbCr8Planar)
    CVPixelBufferLockBaseAddress(b, [])
    for plane in 0..<3 {
        let base = CVPixelBufferGetBaseAddressOfPlane(b, plane)!
        let row = CVPixelBufferGetBytesPerRowOfPlane(b, plane)
        for y in 0..<CVPixelBufferGetHeightOfPlane(b, plane) {
            memset(base + y * row, Int32(plane == 0 ? (y + n * 30) % 220 : 110 + n * 3 % 40), row)
        }
    }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}

let screens = (0..<8).map { bgra(1920, 1080, $0) }
let cameras = (0..<8).map { bgra(1280, 720, $0) }
let faces = (0..<8).map { i420($0) }
let screenImages = screens.map { CIImage(cvPixelBuffer: $0) }

/// Stands for the Stage: the composite, then its layers, as the real one hands them on.
final class MadeUpStage: StageFrameSource, StageLayerSource, StageScreenFeed {
    let outputSize = CGSize(width: 1920, height: 1080)
    let frameRate = 30
    let sinks = StageSinkList()
    let layers = StageLayerSinkList()
    var arrival: (() -> Void)?
    private let lock = NSLock()
    private var n = 0
    func addSink(_ sink: StageFrameSink) { sinks.add(sink) }
    func removeSink(_ sink: StageFrameSink) { sinks.remove(sink) }
    func addLayerSink(_ sink: StageLayerSink) { layers.add(sink) }
    func removeLayerSink(_ sink: StageLayerSink) { layers.remove(sink) }
    func currentScreen() -> (image: CIImage, seq: UInt64)? {
        lock.lock(); defer { lock.unlock() }
        return (screenImages[n % 8], UInt64(n))
    }
    func setScreenArrival(_ arrival: (() -> Void)?) { lock.lock(); self.arrival = arrival; lock.unlock() }
    func setScreenFastCapture(_ on: Bool) {}
    func tick(_ i: Int, at time: CMTime) {
        lock.lock(); n = i; let arrived = arrival; lock.unlock()
        sinks.deliver(screens[i % 8], at: time)
        let camera = cameras[i % 8]
        let scene = LayerScene(scene: StageScene(), contentRect: nil, cameraRect: nil, screenSize: outputSize,
                               cameraSize: CGSize(width: 1280, height: 720), whiteboardMode: false, marksPresent: false,
                               canvas: outputSize)
        layers.deliver(StageLayerFrame(time: time, screen: screenImages[i % 8], screenSeq: UInt64(i), marks: nil,
                                       camera: camera, cameraPTS: time, mask: nil, scene: scene))
        arrived?()
    }
}

// MARK: Watching

final class Watch: StageFrameSink {
    private let lock = NSLock()
    private var sent: [Int64: Double] = [:]
    private var waits: [Double] = []
    private(set) var frames = 0
    func sending(_ time: CMTime) { lock.lock(); sent[time.value] = host(); lock.unlock() }
    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        lock.lock(); defer { lock.unlock() }
        frames += 1
        if let began = sent.removeValue(forKey: time.value) { waits.append(host() - began) }
        if sent.count > 300 { sent = [:] }   // frames merged away never come back
    }
    /// Median and 99th of the milliseconds since the last call.
    func take() -> (Double, Double, Int) {
        lock.lock(); defer { waits = []; frames = 0; lock.unlock() }
        let s = waits.sorted()
        guard !s.isEmpty else { return (0, 0, frames) }
        return (s[s.count / 2] * 1000, s[min(s.count - 1, s.count * 99 / 100)] * 1000, frames)
    }
}

final class Count: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func add() { lock.lock(); n += 1; lock.unlock() }
    func take() -> Int { lock.lock(); defer { n = 0; lock.unlock() }; return n }
}

func footprint() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return Double(info.phys_footprint) / 1_048_576
}
func processor() -> Double {
    var use = rusage()
    getrusage(RUSAGE_SELF, &use)
    func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return s(use.ru_utime) + s(use.ru_stime)
}
// MARK: The room

try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let stage = MadeUpStage()
let program = ProgramCompositor(upstream: stage)!
var room = Room()
room.others = (1...max(guests, 1)).map { PanelPerson(id: UInt32($0), name: "Guest \($0)") }
room.rosterKnown = true
room.showsCameraOff = true
room.faces = RoomFaces(ownerName: "Host", you: .init(red: 0.81, green: 0.85, blue: 0.68), guest: .init(red: 0.95, green: 0.86, blue: 0.67),
                       ink: .init(red: 0.05, green: 0.14, blue: 0.09))
var config = ProgramConfiguration(shot: .everyone)
config.room = room
program.apply(config, shotFade: nil)

let watch = Watch()
program.addSink(watch)

let rec = SessionRecorder(source: program, microphoneUID: nil, log: { line in
    if line.contains("drop") || line.contains("stop") { print("    log: \(line)") }
})
rec.hasMadeUpMicrophone = true
rec.keepsSoundTrack = true
rec.recordsVoices = true
rec.recordsOwnerFromStart = true
rec.recordsPhoneMic = true
rec.recordsLayers = true
rec.voiceOwnerName = "Host"
rec.voiceNameLookup = { id, done in done("Guest \(id)") }

let audienceFrames = Count()
let projector = ProjectorRenderer(program: program)
projector.onFrame = { _, _ in audienceFrames.add() }
let page = CIImage(color: CIColor(red: 0.95, green: 0.95, blue: 0.92)).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))

let peopleMade = Count()
MainActor.assumeIsolated {
    try! rec.start(in: folder)
    projector.start()
}

MainActor.assumeIsolated {
    // The people screen and the audience screen, each converting guests' newest frames ten times a second.
    let forPeople = RoomFrameConverter<CGImage> { b in
        var made: CGImage?
        VTCreateCGImageFromCVPixelBuffer(b, options: nil, imageOut: &made)
        return made
    }
    var pictures: [UInt32: CGImage] = [:]
    let wanted = Set(room.others.map(\.id))
    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
        MainActor.assumeIsolated {
            forPeople.offer(program.newestPeopleFrames(), wanted: wanted) { pictures.merge($0) { $1 }; peopleMade.add() }
            let slots = AudienceScreenLayout.tiles(guests + 1, in: CGSize(width: 1920, height: 1080)).enumerated().map { i, r -> RoomAudienceFeed.Slot in
                let rect = CGRect(x: r.minX, y: 1080 - r.maxY, width: r.width, height: r.height)
                if i == 0 { return .init(rect: rect, source: .me) }
                return .init(rect: rect, source: .person(UInt32(i)))
            }
            RoomAudienceFeed.shared.content = RoomAudienceFeed.Content(key: "people", under: page, slots: slots, over: nil)
        }
    }
}

// The clock: pictures and guests' frames 30 times a second, sound in 20 ms blocks.
let began = host()
let feeding = DispatchQueue(label: "load.feed", qos: .userInteractive)
var frame = 0, block = 0
func tone(_ hz: Double, _ t: Double) -> [Float] {
    var out = [Float](repeating: 0, count: 1920)
    for i in 0..<960 { let v = Float(0.1 * sin(2 * .pi * hz * (t + Double(i) / 48_000))); out[i * 2] = v; out[i * 2 + 1] = v }
    return out
}
let clock = DispatchSource.makeTimerSource(queue: feeding)
clock.schedule(deadline: .now(), repeating: 0.005, leeway: .milliseconds(1))
clock.setEventHandler {
    let t = host() - began
    while Double(block) * 0.02 <= t {
        let at = began + Double(block) * 0.02, s = Double(block) * 0.02
        rec.hearMadeUpMicrophone(AudioMixer.sampleBuffer(samples: tone(440, s), at: CMTime(seconds: at, preferredTimescale: 48_000))!)
        for id in 1...guests {
            let sound = tone(600 + Double(id) * 37, s)
            rec.appendMix(.guests, sound, at: at)
            rec.appendTrack(.user(UInt32(id)), sound, at: at)
        }
        block += 1
    }
    if Double(frame) / 30 <= t {
        let time = CMTime(seconds: began + Double(frame) / 30, preferredTimescale: 48_000)
        for id in 1...guests {
            program.offer(PeopleFrame(userID: UInt32(id), isShare: false, pixelBuffer: faces[(frame + id) % 8],
                                      hostTime: time, width: 640, height: 360))
        }
        watch.sending(time)
        stage.tick(frame, at: time)
        frame += 1
    }
}
clock.resume()

print("guests \(guests), \(minutes) min")
print("    at     frames/s  draw ms (median, 99th)  audience f/s  people batches/s  cpu %   MB    merged")
var lastCPU = processor(), lastAt = host(), lastMerged = 0, samples = 0
Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
    MainActor.assumeIsolated {
        let now = host(), used = processor(), span = now - lastAt
        let (median, high, frames) = watch.take()
        let merged = program.framesMerged
        samples += 1
        print(String(format: "  %5.2f min  %5.1f     %6.1f  %6.1f            %5.1f         %5.1f          %4.0f  %6.0f  %5d",
                     (now - began) / 60, Double(frames) / span, median, high, Double(audienceFrames.take()) / span,
                     Double(peopleMade.take()) / span, 100 * (used - lastCPU) / span, footprint(), merged - lastMerged))
        lastCPU = used; lastAt = now; lastMerged = merged
        fflush(stdout)
    }
}

RunLoop.main.run(until: Date(timeIntervalSinceNow: minutes * 60))
clock.cancel()
MainActor.assumeIsolated { projector.stop() }
var done = false
// Saving that never ends is a result too: say so and leave, rather than hold the run (and the build lock).
DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
    print("  SAVING DID NOT FINISH in 20 s (the video encoder did not answer)")
    fflush(stdout)
    _exit(5)
}
Task { @MainActor in
    let stopAt = host()
    let url = await rec.stop()
    let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
    print(String(format: "  saved in %.2f s%@; people's video files %d", host() - stopAt, url == nil ? " (NOTHING)" : "",
                 files.filter { $0.lastPathComponent.hasPrefix("person-") }.count))
    program.stop()
    if let url {
        let size = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? [])
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        let length = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
        print(String(format: "  take %.0f s, everything written %.0f MB, %d samples",
                     length, Double(size) / 1_048_576, samples))
    }
    done = true
}
while !done { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
