// The rebuild check (docs/specs/editor-layers.md R8.1, recording-layers.md R14): builds the editor's real composition and
// video composition for a take with layers (EditComposition.build + layeredVideoComposition, the same functions the preview and
// the export call), reads every rebuilt frame, and compares it with the decoded MP4 frame showing at the same moment by PSNR.
// Two passes: the whole take, and the take with a cut and a speed-up (the time mapping on real frames).
// Off screen, no app launch. Compiled by scripts/rebuild-layers.sh.
import AVFoundation
import CoreImage
import CoreVideo
import Foundation

let args = CommandLine.arguments
guard args.count > 1 else { print("usage: rebuild-layers <take.mp4> [outdir]"); exit(2) }
let take = URL(fileURLWithPath: args[1])
let outDir = URL(fileURLWithPath: args.count > 2 ? args[2] : NSTemporaryDirectory() + "greenroom-rebuild", isDirectory: true)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
func say(_ s: String) { print(s); fflush(stdout) }

let asset = AVURLAsset(url: take)
let duration = asset.duration.seconds
guard let track = asset.tracks(withMediaType: .video).first else { say("no video track"); exit(1) }
let size = track.naturalSize
let availability = LayerSourceRules.inspect(take: take, recordingSize: size)
guard case .usable(let source) = availability else { say("layers not usable: \(availability)"); exit(1) }
say("rebuild-layers: \(take.lastPathComponent), \(Int(size.width))x\(Int(size.height)), \(String(format: "%.2f", duration)) s, camera file \(source.camera.lastPathComponent)")

let index = LayerSceneIndex(events: source.document.events)
func label(at t: Double) -> String {
    guard let s = index.scene(forFrameAt: t) else { return "no scene" }
    var name = s.showsContent ? s.shape : "talking head"
    if !s.showsCamera { name = "camera off (Only me)" }
    else if s.background != "Normal" { name += " + \(s.background)" }
    return name
}

func buildComposition(pieces: [EditSequence.Piece], speed: [EditSpeedRange]) -> EditComposition.Built? {
    let semaphore = DispatchSemaphore(value: 0)
    var built: EditComposition.Built?
    Task {
        built = try? await EditComposition.build(urls: [take], pieces: pieces, speed: speed, layers: source)
        semaphore.signal()
    }
    semaphore.wait()
    return built
}

func reader(_ asset: AVAsset, tracks: [AVAssetTrack], composition: AVVideoComposition?) -> (AVAssetReader, AVAssetReaderOutput) {
    let r = try! AVAssetReader(asset: asset)
    let settings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let out: AVAssetReaderOutput
    if let composition {
        let o = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: settings)
        o.videoComposition = composition
        out = o
    } else {
        out = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: settings)
    }
    r.add(out)
    return (r, out)
}

func psnr(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Double {
    CVPixelBufferLockBaseAddress(a, .readOnly); CVPixelBufferLockBaseAddress(b, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(a, .readOnly); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
    let w = min(CVPixelBufferGetWidth(a), CVPixelBufferGetWidth(b)), h = min(CVPixelBufferGetHeight(a), CVPixelBufferGetHeight(b))
    let pa = CVPixelBufferGetBaseAddress(a)!, pb = CVPixelBufferGetBaseAddress(b)!
    let ra = CVPixelBufferGetBytesPerRow(a), rb = CVPixelBufferGetBytesPerRow(b)
    var sum = 0.0
    for y in 0..<h {
        let la = (pa + y * ra).assumingMemoryBound(to: UInt8.self), lb = (pb + y * rb).assumingMemoryBound(to: UInt8.self)
        for x in 0..<w { for c in 0..<3 { let d = Double(la[x * 4 + c]) - Double(lb[x * 4 + c]); sum += d * d } }
    }
    let mse = sum / Double(w * h * 3)
    return mse == 0 ? 99 : 10 * log10(255 * 255 / mse)
}

let ci = CIContext()
func savePNG(_ buffer: CVPixelBuffer, _ name: String) {
    try? ci.writePNGRepresentation(of: CIImage(cvPixelBuffer: buffer), to: outDir.appendingPathComponent(name), format: .BGRA8,
                                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
}

struct Row { var t: Double; var source: Double; var psnr: Double; var label: String }

/// One pass. `toSource` maps a rebuilt frame's composition time to the MP4 time it should show.
func pass(_ name: String, pieces: [EditSequence.Piece], speed: [EditSpeedRange], toSource: (Double) -> Double, save: Bool) -> [Row] {
    say("\n== \(name)")
    guard let built = buildComposition(pieces: pieces, speed: speed),
          let composition = EditComposition.layeredVideoComposition(for: built, crop: nil) else { say("could not build the composition"); exit(1) }
    say("composition: \(built.composition.tracks(withMediaType: .video).count) video tracks, \(composition.instructions.count) instructions, "
        + "\(String(format: "%.2f", built.composition.duration.seconds)) s, videoStart \(String(format: "%.4f", built.layerMap?.videoStart ?? 0)) s")
    let (rebuiltReader, rebuiltOut) = reader(built.composition, tracks: built.composition.tracks(withMediaType: .video), composition: composition)
    let (mp4Reader, mp4Out) = reader(asset, tracks: [track], composition: nil)
    guard rebuiltReader.startReading(), mp4Reader.startReading() else {
        say("could not start reading: \(String(describing: rebuiltReader.error ?? mp4Reader.error))"); exit(1)
    }
    func nextMP4() -> (pts: Double, buffer: CVPixelBuffer)? {
        guard let s = mp4Out.copyNextSampleBuffer(), let b = CMSampleBufferGetImageBuffer(s) else { return nil }
        var copy: CVPixelBuffer?   // the reader reuses its buffers
        CVPixelBufferCreate(nil, CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(b), kCVPixelFormatType_32BGRA, nil, &copy)
        CVPixelBufferLockBaseAddress(b, .readOnly); CVPixelBufferLockBaseAddress(copy!, [])
        for y in 0..<CVPixelBufferGetHeight(b) {
            memcpy(CVPixelBufferGetBaseAddress(copy!)! + y * CVPixelBufferGetBytesPerRow(copy!),
                   CVPixelBufferGetBaseAddress(b)! + y * CVPixelBufferGetBytesPerRow(b), CVPixelBufferGetWidth(b) * 4)
        }
        CVPixelBufferUnlockBaseAddress(copy!, []); CVPixelBufferUnlockBaseAddress(b, .readOnly)
        return (CMSampleBufferGetPresentationTimeStamp(s).seconds, copy!)
    }
    var rows: [Row] = []
    var current: (pts: Double, buffer: CVPixelBuffer)?
    var upcoming: (pts: Double, buffer: CVPixelBuffer)?
    var saved = Set<Int>()
    let began = Date()
    while let sample = rebuiltOut.copyNextSampleBuffer(), let rebuilt = CMSampleBufferGetImageBuffer(sample) {
        let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let wanted = toSource(t)
        if current == nil { current = nextMP4() }
        // The MP4 frame showing at `wanted`: the latest one that has started.
        while true {
            if upcoming == nil { upcoming = nextMP4() }
            guard let next = upcoming, current != nil, next.pts <= wanted + 0.0005 else { break }
            current = next; upcoming = nil
        }
        guard let reference = current else { continue }
        rows.append(Row(t: t, source: wanted, psnr: psnr(rebuilt, reference.buffer), label: label(at: wanted)))
        let bucket = Int(t / 4)
        if save, !saved.contains(bucket) {
            saved.insert(bucket)
            savePNG(rebuilt, String(format: "t%05.1f-rebuilt.png", t)); savePNG(reference.buffer, String(format: "t%05.1f-mp4.png", t))
        }
    }
    let took = Date().timeIntervalSince(began)
    guard !rows.isEmpty else { say("no frames were rebuilt (\(String(describing: rebuiltReader.error)))"); exit(1) }
    var gap = 0.0, gapAt = 0.0
    for k in 1..<max(rows.count, 2) where rows[k].t - rows[k - 1].t > gap { gap = rows[k].t - rows[k - 1].t; gapAt = rows[k - 1].t }
    say("first rebuilt frame at \(String(format: "%.3f", rows[0].t)) s, last at \(String(format: "%.3f", rows[rows.count - 1].t)) s, largest gap \(String(format: "%.0f", gap * 1000)) ms after \(String(format: "%.2f", gapAt)) s")
    let holes = (1..<max(rows.count, 2)).filter { rows[$0].t - rows[$0 - 1].t > 0.04 }.map { String(format: "%.2f", rows[$0 - 1].t) }
    if !holes.isEmpty { say("gaps over 40 ms after: \(holes.joined(separator: ", ")) s") }
    say("rebuilt \(rows.count) frames in \(String(format: "%.1f", took)) s (\(String(format: "%.0f", Double(rows.count) / took)) frames a second)")
    return rows
}

func report(_ rows: [Row]) -> Bool {
    say("PSNR against the MP4 frame (dB, target 35 or more)")
    say("  sampled times (a look's first frame, then about one a second):")
    var lastLabel = ""
    for (i, row) in rows.enumerated() where i % 30 == 15 || row.label != lastLabel {
        say("    t \(String(format: "%6.2f", row.t)) s (take \(String(format: "%6.2f", row.source)) s)  \(String(format: "%5.1f", row.psnr)) dB  \(row.label)")
        lastLabel = row.label
    }
    say("  per look (every frame):")
    var groups: [String: [Double]] = [:]
    for r in rows { groups[r.label, default: []].append(r.psnr) }
    for (name, values) in groups.sorted(by: { $0.key < $1.key }) {
        let sorted = values.sorted()
        say("    \(name.padding(toLength: 28, withPad: " ", startingAt: 0)) frames \(String(format: "%4d", values.count))  min \(String(format: "%5.1f", sorted[0]))  median \(String(format: "%5.1f", sorted[sorted.count / 2]))  mean \(String(format: "%5.1f", values.reduce(0, +) / Double(values.count)))")
    }
    // The first second of a take is two encoders still finding their rate: counted apart.
    let start = rows.filter { $0.source < 0.7 }, rest = rows.filter { $0.source >= 0.7 }
    let under = rest.filter { $0.psnr < 35 }
    say("  after the first 0.7 s: \(under.count) of \(rest.count) frames under 35 dB, worst \(String(format: "%.1f", rest.map(\.psnr).min() ?? 0)) dB, mean \(String(format: "%.1f", rest.map(\.psnr).reduce(0, +) / Double(max(rest.count, 1)))) dB")
    if !start.isEmpty { say("  first 0.7 s: worst \(String(format: "%.1f", start.map(\.psnr).min() ?? 0)) dB, mean \(String(format: "%.1f", start.map(\.psnr).reduce(0, +) / Double(start.count))) dB") }
    if !under.isEmpty { say("    under 35 at: " + under.prefix(20).map { String(format: "%.2f s %.1f dB", $0.t, $0.psnr) }.joined(separator: ", ")) }
    // A frame on a boundary (a cut, a look change, the take's start) may sit one frame off the reference's own mapping: up to 1% may.
    return Double(under.count) <= Double(rest.count) * 0.01
}

// Pass 1: the whole take.
let whole = EditComposition.wholeFilePieces(fileDurations: [duration])
var ok = report(pass("the whole take", pieces: whole, speed: [], toSource: { $0 }, save: true))

// Pass 2: a cut (8 s to 10 s) and a stretch at double speed (12 s to 16 s of the take), the export's own time mapping.
let segment = EditSegment(id: UUID(), url: take, fileDuration: duration, srcStart: 0, srcEnd: duration)
let timeline = EditSequence(segments: [segment]).timeline(cuts: [(8, 10)], speed: [EditSpeedSpan(start: 12, end: 16, factor: 2)])
let edited = pass("a cut 8 to 10 s and 2x speed from 12 to 16 s", pieces: timeline.pieces, speed: timeline.speedRanges,
                  toSource: { timeline.timelineTime(forFinal: $0) }, save: false)
ok = report(edited) && ok
// Pass 3 (stage 3, docs/specs/editor-layers.md R10 to R17): the sample edit set laid over the take, a few frames rendered
// with the edits and without, written for a person to look at. A frame no edit reaches must be identical to the plain one.
func grabFrames(_ overrides: LayerOverrides, at times: [Double]) -> [Double: CGImage] {
    guard let built = buildComposition(pieces: whole, speed: []),
          let composition = EditComposition.layeredVideoComposition(for: built, crop: nil, overrides: overrides) else {
        say("could not build the composition for the edits"); exit(1)
    }
    let generator = AVAssetImageGenerator(asset: built.composition)
    generator.videoComposition = composition
    generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
    generator.appliesPreferredTrackTransform = false
    var out: [Double: CGImage] = [:]
    for t in times {
        if let image = try? generator.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) { out[t] = image }
        else { say("  no frame at \(t) s") }
    }
    return out
}
func pixels(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return data
}
func writePNG(_ image: CGImage, _ url: URL) {
    guard let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(d, image, nil); CGImageDestinationFinalize(d)
}
let editDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/.context/render/layers-edits", isDirectory: true)
try? FileManager.default.createDirectory(at: editDir, withIntermediateDirectories: true)
let sample = LayerEditSet.sample
say("\n== the sample edit set (\(sample.edits.count) edits) laid over the take")
let sampleTimes: [Double] = [0.5, 2.5, 3.5, 6.0, 11.0, 13.0, 15.0, 18.0, 20.5, 22.5, 24.6]
let plain = grabFrames(.none, at: sampleTimes)
let withEdits = grabFrames(sample.overrides(canvas: size), at: sampleTimes)
for t in sampleTimes {
    guard let a = plain[t], let b = withEdits[t] else { ok = false; continue }
    let pa = pixels(a), pb = pixels(b)
    let differing = zip(pa, pb).filter { $0 != $1 }.count
    let active = sample.active(at: t).map { $0.kind.rawValue }.joined(separator: ", ")
    say("  t \(String(format: "%5.1f", t)) s  \(differing == 0 ? "identical to the plain rebuild" : "\(differing * 100 / pa.count) % of values differ")   active: \(active.isEmpty ? "none" : active)")
    if active.isEmpty, differing != 0 { say("    FAIL: no edit is active here, the frame must not change"); ok = false }
    if !active.isEmpty, differing == 0 { say("    FAIL: an edit is active here, the frame must change"); ok = false }
    writePNG(b, editDir.appendingPathComponent(String(format: "t%05.1f-edited.png", t)))
    writePNG(a, editDir.appendingPathComponent(String(format: "t%05.1f-plain.png", t)))
}
say("edit pictures in \(editDir.path)")

say("\npictures (rebuilt and MP4 side by side) in \(outDir.path)")
exit(ok ? 0 : 3)
