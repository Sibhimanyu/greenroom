// Off-screen proof of "one drawer" (studio-recording R64.3) on a synthetic layered take. See scripts/render/take-compose.sh.
import AVFoundation
import AppKit
import CoreImage

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let work = FileManager.default.temporaryDirectory.appendingPathComponent("take-compose-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
let take = work.appendingPathComponent("Take.mp4")
let folder = LayerStore.folder(for: take)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

// MARK: Synthetic pictures

func bytes(_ w: Int, _ h: Int, _ f: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
    var out = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h { for x in 0..<w { let c = f(x, y); let i = (y * w + x) * 4; out[i] = c.2; out[i + 1] = c.1; out[i + 2] = c.0 } }
    return out
}
func inEllipse(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Bool {
    let dx = (Double(x) - Double(w) / 2) / (Double(w) * 0.22), dy = (Double(y) - Double(h) * 0.55) / (Double(h) * 0.38)
    return dx * dx + dy * dy < 1
}

func writeMovie(_ url: URL, _ w: Int, _ h: Int, frames: Int, _ pixels: [UInt8]) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(input)
    guard writer.startWriting() else { fatalError("writer \(url.lastPathComponent): \(String(describing: writer.error))") }
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<frames {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        let px = buffer!
        CVPixelBufferLockBaseAddress(px, [])
        let base = CVPixelBufferGetBaseAddress(px)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(px)
        pixels.withUnsafeBufferPointer { src in for y in 0..<h { memcpy(base + y * stride, src.baseAddress! + y * w * 4, w * 4) } }
        CVPixelBufferUnlockBaseAddress(px, [])
        adaptor.append(px, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else { fatalError("writer \(url.lastPathComponent) failed") }
}

let seconds = 2.0, frames = 60
// The flat copy (what the program recorded): plain ink.
try writeMovie(take, 1920, 1080, frames: frames, bytes(1920, 1080) { _, _ in (16, 24, 40) })
// The screen at its own shape (16:10), a slide: light with blue blocks.
try writeMovie(folder.appendingPathComponent("screen.mp4"), 1600, 1000, frames: frames, bytes(1600, 1000) { x, y in
    (x / 200 + y / 250) % 2 == 0 ? (235, 240, 248) : (60, 110, 200) })
// Camera 1: a teal room with a warm ellipse person; its mask is white on the person (the fallback's mask.mp4).
try writeMovie(folder.appendingPathComponent("camera.mp4"), 640, 360, frames: frames, bytes(640, 360) { x, y in
    inEllipse(x, y, 640, 360) ? (232, 160, 110) : (40 + UInt8(x * 90 / 640), 150, 150) })
try writeMovie(folder.appendingPathComponent("mask.mp4"), 640, 360, frames: frames, bytes(640, 360) { x, y in
    inEllipse(x, y, 640, 360) ? (255, 255, 255) : (0, 0, 0) })
// Camera 2: a plum room with a pale ellipse person, no mask.
try writeMovie(folder.appendingPathComponent("camera2.mp4"), 640, 360, frames: frames, bytes(640, 360) { x, y in
    inEllipse(x, y, 640, 360) ? (240, 220, 190) : (120, 60, 110) })

var document = LayerDocument(take: take.lastPathComponent, canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
document.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hevc", size: LayerSize(width: 1600, height: 1000), status: "ok")
document.tracks.camera = LayerTrackInfo(file: "camera.mp4", codec: "h264", status: "ok", maskFile: "mask.mp4")
document.tracks.camera2 = LayerTrackInfo(file: "camera2.mp4", codec: "h264", status: "ok")
_ = LayerStore.writeFinal(document, in: folder)

func box(_ role: String, _ source: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, fit: String) -> ProgramLayoutSnapshot.Box {
    .init(role: role, sources: [source], rect: LayerRect(x: x, y: y, width: w, height: h), radius: role == "share" ? 0 : 0.2,
          border: role != "share", fit: fit, nameChip: false)
}
let layout = ProgramLayoutSnapshot(shot: "Record", cameraShape: "rounded", chatOn: false, reactionsOn: false, boxes: [
    box("share", "ownerScreen", 0, 0, 1920, 1080, fit: "fit"),
    box("mainCamera", "camera1", 1430, 760, 440, 248, fit: "fill"),
    box("secondCamera", "camera2", 960, 760, 440, 248, fit: "fill"),
], look: "Blur")
ProgramLayoutStore.finish(ProgramLayoutTimeline(entries: [ProgramLayoutEntry(t: 0, layout: layout)]), for: take)

// MARK: Decide

let manifest = TakeLayerManifest(document: LayerStore.readFinal(in: folder), fileExists: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) })
let timeline = ProgramLayoutStore.load(for: take)
let availability = TakeComposeRules.decide(manifest: manifest, timeline: timeline)
guard let plan = availability.plan, let timeline else { fatalError("not composable: \(availability)") }
print("plan: needs \(plan.needs.map(\.rawValue)), movable \(plan.movable.map(\.rawValue)), masked \(plan.maskedCameras.map(\.rawValue).sorted()), look changeable: \(plan.canChangeAnyLook)")
let source = TakeComposeSource(take: take, plan: plan, timeline: timeline, document: LayerStore.readFinal(in: folder)!, removed: TimelineEdits())

// MARK: Compose

func compose(_ name: String, _ arrangement: TakeArrangement) async throws {
    let built = try await EditComposition.build(urls: [take], pieces: EditComposition.wholeFilePieces(fileDurations: [seconds]), program: source)
    guard let video = EditComposition.programVideoComposition(for: built, composer: TakeComposer(source: source, arrangement: arrangement), crop: nil)
    else { fatalError("no composition") }
    let generator = AVAssetImageGenerator(asset: built.composition)
    generator.videoComposition = video
    generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
    let image = try generator.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil)
    let rep = NSBitmapImageRep(cgImage: image)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("\(name).png"))
    print("wrote \(name).png \(image.width)x\(image.height)")
}

func throughput(_ arrangement: TakeArrangement) async throws {
    let built = try await EditComposition.build(urls: [take], pieces: EditComposition.wholeFilePieces(fileDurations: [seconds]), program: source)
    let video = EditComposition.programVideoComposition(for: built, composer: TakeComposer(source: source, arrangement: arrangement), crop: nil)!
    let reader = try AVAssetReader(asset: built.composition)
    let out = AVAssetReaderVideoCompositionOutput(videoTracks: built.composition.tracks(withMediaType: .video),
                                                  videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    out.videoComposition = video
    reader.add(out)
    reader.startReading()
    let start = Date(); var n = 0
    while let sample = out.copyNextSampleBuffer() { _ = sample; n += 1 }
    let elapsed = Date().timeIntervalSince(start)
    print(String(format: "composed %d frames in %.2f s: %.1f frames a second at 1920x1080 (needs 30 for real time)", n, elapsed, Double(n) / max(elapsed, 0.001)))
}

var moved = TakeArrangement()
moved.set(LayerRect(x: 80, y: 60, width: 640, height: 360), for: .camera1)
var normal = TakeArrangement(); normal.look = "Normal"
var both = moved; both.set(LayerRect(x: 1200, y: 60, width: 640, height: 360), for: .camera2)

try await compose("1-as-recorded-blur", TakeArrangement())
try await compose("2-look-normal", normal)
try await compose("3-camera1-moved", moved)
try await compose("4-both-moved", both)
try await throughput(TakeArrangement())

// MARK: Fallbacks (R64.4, R64.5)

try FileManager.default.removeItem(at: folder.appendingPathComponent("camera2.mp4"))
let missing = TakeLayerManifest(document: LayerStore.readFinal(in: folder), fileExists: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) })
print("camera 2 file gone: \(TakeComposeRules.decide(manifest: missing, timeline: timeline))")
print("old take (no timeline): \(TakeComposeRules.decide(manifest: manifest, timeline: nil))")
try? FileManager.default.removeItem(at: work)
