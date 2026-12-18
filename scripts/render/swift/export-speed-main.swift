// Save-speed bench for a composed Stage take. See scripts/bench-export.sh. A SYNTHETIC layered take (generated pictures, never a
// real recording) is written once and cached; then the REAL export path runs on it: EditComposition.build ->
// programVideoComposition (LayerVideoCompositor + TakeComposer) -> FastExportEngine.render (reader -> writer).
//
// usage: export-speed <workdir> <seconds> <timelineMinutes> <mode>...
//   modes: base (as recorded: Blur look, chat and reactions drawn), nooverlay, follow, follow+overlay (the owner's case), normal
//          (no look, so no mask decode), decode (each layer file read alone), compose (reader loop, no writer), encode (writer alone)
//   env: CAM=alpha|split (camera layer format, default alpha), LOOK=Blur|Normal (the look the take recorded), CHAT_EVERY / REACT_EVERY seconds (default 8 / 2; a busy class is 1.5 / 0.5), SPEED_PROBE=1 prints the compositor's own timers
import AVFoundation
import AppKit
import CoreImage
import Darwin
import VideoToolbox

let args = CommandLine.arguments
guard args.count >= 5 else { fatalError("usage: export-speed <workdir> <seconds> <timelineMinutes> <mode>...") }
let work = URL(fileURLWithPath: args[1])
let seconds = Double(args[2])!
let timelineMinutes = Double(args[3])!
let modes = Array(args[4...])
let camFormat = ProcessInfo.processInfo.environment["CAM"] ?? "alpha"
let fps = 30
let fixture = work.appendingPathComponent("take-\(Int(seconds))s-\(camFormat)")
let take = fixture.appendingPathComponent("Take.mp4")
let folder = LayerStore.folder(for: take)

// MARK: Pictures

func makeBuffer(_ w: Int, _ h: Int) -> CVPixelBuffer {
    var b: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &b)
    return b!
}

/// Draws into a BGRA buffer with CoreGraphics (top-left origin flipped to match).
func draw(_ buffer: CVPixelBuffer, _ body: (CGContext, Int, Int) -> Void) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
    body(ctx, w, h)
}

struct Rng { var s: UInt64 = 0x9E3779B97F4A7C15
    mutating func next() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 1_000_000) / 1_000_000 } }

let poolSize = 60   // two seconds, cycled
func personCentre(_ i: Int, _ w: Int) -> Double { Double(w) * (0.5 + 0.12 * sin(Double(i) / Double(poolSize) * 2 * .pi)) }

func screenPool(_ w: Int, _ h: Int) -> [CVPixelBuffer] {
    var rng = Rng()
    // A slide of small "text" blocks; a pointer block moves, a few blocks change.
    var blocks: [(CGRect, CGFloat)] = []
    for _ in 0..<900 { blocks.append((CGRect(x: rng.next() * Double(w), y: rng.next() * Double(h), width: 20 + rng.next() * 260, height: 8 + rng.next() * 10), CGFloat(0.1 + rng.next() * 0.5))) }
    return (0..<poolSize).map { i in
        let b = makeBuffer(w, h)
        draw(b) { c, w, h in
            c.setFillColor(CGColor(red: 0.93, green: 0.95, blue: 0.98, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(CGColor(red: 0.24, green: 0.43, blue: 0.78, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: 90))
            for (r, g) in blocks { c.setFillColor(CGColor(gray: g, alpha: 1)); c.fill(r) }
            c.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.2, alpha: 1))
            c.fill(CGRect(x: 200 + Double(i) * 30, y: 300 + Double(i) * 9, width: 40, height: 40))
        }
        return b
    }
}

/// The camera picture: textured room and a person; with `alpha` the person's mask is the alpha (straight), else opaque.
func cameraPool(_ w: Int, _ h: Int, tint: (CGFloat, CGFloat, CGFloat), alpha: Bool, mask: Bool) -> [CVPixelBuffer] {
    (0..<poolSize).map { i in
        var rng = Rng(s: 0x1234_5678 &+ UInt64(i) &* 7919)
        let b = makeBuffer(w, h)
        let cx = personCentre(i, w)
        draw(b) { c, w, h in
            if mask {
                c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                c.setFillColor(CGColor(gray: 1, alpha: 1))
                c.fillEllipse(in: CGRect(x: cx - Double(w) * 0.2, y: Double(h) * 0.16, width: Double(w) * 0.4, height: Double(h) * 0.8))
                return
            }
            let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
                CGColor(red: tint.0, green: tint.1, blue: tint.2, alpha: 1), CGColor(red: tint.2, green: tint.0, blue: tint.1, alpha: 1)] as CFArray,
                                  locations: [0, 1])!
            c.drawLinearGradient(grad, start: .zero, end: CGPoint(x: w, y: h), options: [])
            for _ in 0..<260 {   // room texture, different every frame (sensor noise stand-in)
                c.setFillColor(CGColor(gray: rng.next(), alpha: 0.25))
                c.fillEllipse(in: CGRect(x: rng.next() * Double(w), y: rng.next() * Double(h), width: 10 + rng.next() * 60, height: 10 + rng.next() * 60))
            }
            c.setFillColor(CGColor(red: 0.91, green: 0.63, blue: 0.43, alpha: 1))
            c.fillEllipse(in: CGRect(x: cx - Double(w) * 0.2, y: Double(h) * 0.16, width: Double(w) * 0.4, height: Double(h) * 0.8))
        }
        if alpha {   // straight alpha: the colour under a transparent pixel stays, so only the alpha channel changes
            CVPixelBufferLockBaseAddress(b, [])
            let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(b)
            for y in 0..<h {
                for x in 0..<w {
                    let dx = (Double(x) - cx) / (Double(w) * 0.2), dy = (Double(y) - Double(h) * 0.56) / (Double(h) * 0.4)
                    base[y * stride + x * 4 + 3] = dx * dx + dy * dy < 1 ? 255 : 0
                }
            }
            CVPixelBufferUnlockBaseAddress(b, [])
        }
        return b
    }
}

// MARK: Writing a layer file

enum Codec { case h264, hevc, hevcAlpha }

func writeMovie(_ url: URL, _ w: Int, _ h: Int, codec: Codec, mbps: Int, pool: [CVPixelBuffer], withTone: Bool = false) throws {
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: url.pathExtension == "mov" ? .mov : .mp4)
    var compression: [String: Any] = [AVVideoAverageBitRateKey: mbps * 1_000_000, AVVideoMaxKeyFrameIntervalKey: 60,
                                      AVVideoAllowFrameReorderingKey: false, AVVideoExpectedSourceFrameRateKey: fps]
    let avCodec: AVVideoCodecType
    switch codec {
    case .h264: avCodec = .h264; compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
    case .hevc: avCodec = .hevc
    case .hevcAlpha:
        avCodec = .hevcWithAlpha
        compression[kVTCompressionPropertyKey_TargetQualityForAlpha as String] = 0.8
        compression[kVTCompressionPropertyKey_AlphaChannelMode as String] = kVTAlphaChannelMode_StraightAlpha as String
    }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: avCodec, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true],
        AVVideoCompressionPropertiesKey: compression])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    var audio: AVAssetWriterInput?
    if withTone {
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                                                                       AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])
        a.expectsMediaDataInRealTime = false
        writer.add(a); audio = a
    }
    guard writer.startWriting() else { fatalError("writer \(url.lastPathComponent): \(String(describing: writer.error))") }
    writer.startSession(atSourceTime: .zero)
    let total = Int(seconds * Double(fps))
    var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                           mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 4,
                                           mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                   extensions: nil, formatDescriptionOut: &format)
    var audioSent = 0   // frames of audio written
    for frame in 0..<total {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.001) }
        adaptor.append(pool[frame % pool.count], withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
        if let audio {   // the tone, kept level with the pictures so the writer can interleave
            var left = (frame + 1) * 48_000 / fps - audioSent
            while left > 0 {
                let n = min(1024, left)
                var samples = [Int16](repeating: 0, count: n * 2)
                for k in 0..<n { let v = Int16(6000 * sin(2 * .pi * 220 * Double(audioSent + k) / 48_000)); samples[2 * k] = v; samples[2 * k + 1] = v }
                var block: CMBlockBuffer?
                samples.withUnsafeBytes { raw in
                    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: raw.count, blockAllocator: nil,
                                                       customBlockSource: nil, offsetToData: 0, dataLength: raw.count, flags: 0, blockBufferOut: &block)
                    CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: raw.count)
                }
                var sample: CMSampleBuffer?
                CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: n,
                                                                     presentationTimeStamp: CMTime(value: CMTimeValue(audioSent), timescale: 48_000),
                                                                     packetDescriptions: nil, sampleBufferOut: &sample)
                while !audio.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.001) }
                audio.append(sample!)
                audioSent += n; left -= n
            }
        }
    }
    input.markAsFinished(); audio?.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else { fatalError("writer \(url.lastPathComponent) failed: \(String(describing: writer.error))") }
}

// MARK: The take

let dims = (screen: (2560, 1440), cam: (1920, 1080), canvas: (1920, 1080))
func buildFixture() throws {
    let marker = fixture.appendingPathComponent("ready")
    if FileManager.default.fileExists(atPath: marker.path) { return }
    try? FileManager.default.removeItem(at: fixture)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let t0 = Date()
    print("building fixture (\(Int(seconds)) s, camera \(camFormat))...")
    // The flat copy the program recorded: ink, with sound.
    let ink = makeBuffer(1920, 1080); draw(ink) { c, w, h in c.setFillColor(CGColor(red: 0.06, green: 0.09, blue: 0.16, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
    try writeMovie(take, 1920, 1080, codec: .h264, mbps: 4, pool: [ink], withTone: true)
    try writeMovie(folder.appendingPathComponent("screen.mp4"), dims.screen.0, dims.screen.1, codec: .hevc, mbps: 4, pool: screenPool(dims.screen.0, dims.screen.1))
    let (cw, ch) = dims.cam
    if camFormat == "alpha" {
        try writeMovie(folder.appendingPathComponent("camera.mov"), cw, ch, codec: .hevcAlpha, mbps: 5,
                       pool: cameraPool(cw, ch, tint: (0.16, 0.6, 0.6), alpha: true, mask: false))
    } else {
        try writeMovie(folder.appendingPathComponent("camera.mp4"), cw, ch, codec: .h264, mbps: 5, pool: cameraPool(cw, ch, tint: (0.16, 0.6, 0.6), alpha: false, mask: false))
        try writeMovie(folder.appendingPathComponent("mask.mp4"), cw, ch, codec: .h264, mbps: 2, pool: cameraPool(cw, ch, tint: (0, 0, 0), alpha: false, mask: true))
    }
    try writeMovie(folder.appendingPathComponent("camera2.mp4"), cw, ch, codec: .h264, mbps: 5, pool: cameraPool(cw, ch, tint: (0.47, 0.24, 0.43), alpha: false, mask: false))
    var document = LayerDocument(take: take.lastPathComponent, canvas: LayerSize(width: 1920, height: 1080), frameRate: fps, firstFramePTS: 0)
    document.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hevc", size: LayerSize(width: Double(dims.screen.0), height: Double(dims.screen.1)), status: "ok")
    if camFormat == "alpha" {
        document.tracks.camera = LayerTrackInfo(file: "camera.mov", codec: "hevcWithAlpha", alpha: true, status: "ok")
    } else {
        document.tracks.camera = LayerTrackInfo(file: "camera.mp4", codec: "h264", status: "ok", maskFile: "mask.mp4")
    }
    document.tracks.camera2 = LayerTrackInfo(file: "camera2.mp4", codec: "h264", status: "ok")
    _ = LayerStore.writeFinal(document, in: folder)
    FileManager.default.createFile(atPath: marker.path, contents: nil)
    print(String(format: "fixture built in %.0f s", Date().timeIntervalSince(t0)))
}

func layoutTimeline(chat: Bool, minutes: Double) -> ProgramLayoutTimeline {
    func box(_ role: String, _ source: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, fit: String) -> ProgramLayoutSnapshot.Box {
        .init(role: role, sources: [source], rect: LayerRect(x: x, y: y, width: w, height: h), radius: role == "share" ? 0 : 0.2,
              border: role != "share", fit: fit, nameChip: false)
    }
    func snapshot(_ n: Int) -> ProgramLayoutSnapshot {
        var s = ProgramLayoutSnapshot(shot: "Record", cameraShape: "rounded", chatOn: chat, reactionsOn: chat, boxes: [
            box("share", "ownerScreen", 0, 0, 1920, 1080, fit: "fit"),
            box("mainCamera", "camera1", 1380 - Double(n % 3) * 20, 700, 480, 270, fit: "fill"),
            box("secondCamera", "camera2", 880, 700, 480, 270, fit: "fill"),
        ], look: ProcessInfo.processInfo.environment["LOOK"] ?? "Blur")
        s.chatRegion = LayerRect(x: 40, y: 560, width: 560, height: 480)
        s.reactionsRegion = LayerRect(x: 1500, y: 300, width: 380, height: 360)
        return s
    }
    var entries = [ProgramLayoutEntry(t: 0, layout: snapshot(0))]
    let total = minutes * 60
    // A layout change a minute (a camera nudged, a shot switched): what a long Stage take collects.
    var t = 60.0, n = 1
    while t < total { entries.append(ProgramLayoutEntry(t: t, layout: snapshot(n))); t += 60; n += 1 }
    if chat {
        // A chat message every 8 s, a reaction every 2 s, like a busy class.
        let chatEvery = Double(ProcessInfo.processInfo.environment["CHAT_EVERY"] ?? "8")!, reactEvery = Double(ProcessInfo.processInfo.environment["REACT_EVERY"] ?? "2")!
        var m = 0; t = 3
        while t < total { var e = ProgramLayoutEntry(t: t); e.chatShown = "m\(m)"; e.sender = "Student \(m % 17)"
            e.text = "Question \(m): could you explain how the second step works again, please?"; entries.append(e); t += chatEvery; m += 1 }
        var r = 0; t = 1
        while t < total { var e = ProgramLayoutEntry(t: t); e.reaction = "r\(r)"; e.sender = "Student \(r % 17)"; e.glyph = "👍"; entries.append(e); t += reactEvery; r += 1 }
        entries.sort { $0.t < $1.t }
    }
    return ProgramLayoutTimeline(overlaysBurnedIn: false, entries: entries)
}

func followEdit() -> LayerEdit {
    var keys: [FollowKey] = []
    var t = 0.0
    while t <= seconds + 1 {
        let i = Int(t * Double(fps)) % poolSize
        let cx = 0.5 + 0.12 * sin(Double(i) / Double(poolSize) * 2 * .pi)
        keys.append(FollowKey(t: t, x: cx - 0.2, y: 0.05, w: 0.4, h: 0.9)); t += 0.2
    }
    let track = FollowTrack(seedT: 0, seed: FollowBox(x: 0.3, y: 0.05, w: 0.4, h: 0.9), sourceW: 1920, sourceH: 1080, aspect: 480.0 / 270.0,
                            outputWidth: 480, keys: keys, lost: [], done: true)
    return LayerEdit.followPerson(track, start: 0, end: LayerEdit.untilTheEnd)
}

func makeSource(chat: Bool, minutes: Double) -> TakeComposeSource {
    let timeline = layoutTimeline(chat: chat, minutes: minutes)
    let manifest = TakeLayerManifest(document: LayerStore.readFinal(in: folder), fileExists: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) })
    guard let plan = TakeComposeRules.decide(manifest: manifest, timeline: timeline).plan else { fatalError("not composable") }
    return TakeComposeSource(take: take, plan: plan, timeline: timeline, document: LayerStore.readFinal(in: folder)!, removed: TimelineEdits())
}

// MARK: Measuring

func cpuSeconds() -> Double {
    var u = rusage(); getrusage(RUSAGE_SELF, &u)
    func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return s(u.ru_utime) + s(u.ru_stime)
}

func report(_ name: String, frames: Int, wall: Double, cpu: Double, extra: String = "") {
    print(String(format: "RESULT %-22@ media %5.0f s  wall %7.1f s  %6.2f x realtime  %6.1f fps  cpu %5.0f%%  %@", name as NSString,
                 seconds, wall, seconds / wall, Double(frames) / wall, cpu / wall * 100, extra as NSString))
}

func run(_ name: String, chat: Bool, follow: Bool, look: String?, writer: Bool) async throws {
    let source = makeSource(chat: chat, minutes: timelineMinutes)
    var arrangement = TakeArrangement()
    arrangement.look = look
    if follow { arrangement.edits.add(followEdit()) }
    let built = try await EditComposition.build(urls: [take], pieces: EditComposition.wholeFilePieces(fileDurations: [seconds]), program: source)
    guard let video = EditComposition.programVideoComposition(for: built, composer: TakeComposer(source: source, arrangement: arrangement), crop: nil)
    else { fatalError("no composition") }
    ExportProbe.shared = ProcessInfo.processInfo.environment["SPEED_PROBE"] == nil ? nil : ExportProbe()
    let c0 = cpuSeconds(), t0 = Date()
    var frames = 0
    var extra = ""
    if writer {
        let out = fixture.appendingPathComponent("out-\(name).mp4")
        try await FastExportEngine.render(asset: built.composition, videoComposition: video, audioMix: nil, audioPitch: .timeDomain,
                                          to: out, fileType: .mp4, hevc: true, maxHeight: nil, onProgress: { _ in })
        let a = AVURLAsset(url: out)
        let track = try await a.loadTracks(withMediaType: .video).first!
        let reader = try AVAssetReader(asset: a)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(o); reader.startReading()
        while o.copyNextSampleBuffer() != nil { frames += 1 }
        let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
        extra = String(format: "out %d frames %.1f MB", frames, Double(size) / 1e6)
    } else {
        let reader = try AVAssetReader(asset: built.composition)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: built.composition.tracks(withMediaType: .video),
                                                      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = video; out.alwaysCopiesSampleData = false
        reader.add(out); reader.startReading()
        while out.copyNextSampleBuffer() != nil { frames += 1 }
        extra = "frames \(frames) (no writer)"
    }
    let wall = Date().timeIntervalSince(t0), cpu = cpuSeconds() - c0
    report(name, frames: frames, wall: wall, cpu: cpu, extra: extra)
    if let probe = ExportProbe.shared { print(probe.summary()) }
}

/// Pixel proof: every composed frame of the all-on picture (Follow person, chat, Blur look) is hashed, and a few are kept whole,
/// so two builds can be compared bit for bit (scripts/bench-export.sh frames; env FRAMES_OUT names the file prefix).
func dumpFrames() async throws {
    let source = makeSource(chat: true, minutes: timelineMinutes)
    var arrangement = TakeArrangement()
    arrangement.edits.add(followEdit())
    let built = try await EditComposition.build(urls: [take], pieces: EditComposition.wholeFilePieces(fileDurations: [seconds]), program: source)
    let video = EditComposition.programVideoComposition(for: built, composer: TakeComposer(source: source, arrangement: arrangement), crop: nil)!
    let reader = try AVAssetReader(asset: built.composition)
    let out = AVAssetReaderVideoCompositionOutput(videoTracks: built.composition.tracks(withMediaType: .video),
                                                  videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    out.videoComposition = video
    reader.add(out); reader.startReading()
    let prefix = ProcessInfo.processInfo.environment["FRAMES_OUT"] ?? fixture.appendingPathComponent("frames").path
    var hashes = "", kept = Data(), n = 0
    while let sample = out.copyNextSampleBuffer() {
        let px = CMSampleBufferGetImageBuffer(sample)!
        CVPixelBufferLockBaseAddress(px, .readOnly)
        let base = CVPixelBufferGetBaseAddress(px)!, stride = CVPixelBufferGetBytesPerRow(px), h = CVPixelBufferGetHeight(px), w = CVPixelBufferGetWidth(px)
        var hash: UInt64 = 1469598103934665603
        var rows = Data()
        for y in 0..<h {
            let row = UnsafeBufferPointer(start: base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self), count: w * 4)
            for b in row { hash = (hash ^ UInt64(b)) &* 1099511628211 }
            if [10, 100, 300].contains(n % 600 == 0 ? n / 600 : -1) || n % 600 == 0 { rows.append(row) }
        }
        CVPixelBufferUnlockBaseAddress(px, .readOnly)
        hashes += "\(n) \(CMSampleBufferGetPresentationTimeStamp(sample).seconds) \(hash)\n"
        if n % 600 == 0 { kept.append(rows) }
        n += 1
    }
    try hashes.write(toFile: prefix + ".hashes.txt", atomically: true, encoding: .utf8)
    try kept.write(to: URL(fileURLWithPath: prefix + ".raw"))
    print("frames: \(n) hashed, \(n / 600 + 1) kept whole -> \(prefix).*")
}

/// Each layer file read alone as the compositor receives it (BGRA), to price the decoders.
func decodeOnly() async throws {
    for file in ["screen.mp4", camFormat == "alpha" ? "camera.mov" : "camera.mp4", camFormat == "alpha" ? nil : "mask.mp4", "camera2.mp4"].compactMap({ $0 }) {
        let asset = AVURLAsset(url: folder.appendingPathComponent(file))
        let track = try await asset.loadTracks(withMediaType: .video).first!
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.alwaysCopiesSampleData = false
        reader.add(out); reader.startReading()
        let c0 = cpuSeconds(), t0 = Date(); var n = 0
        while out.copyNextSampleBuffer() != nil { n += 1 }
        report("decode " + file, frames: n, wall: Date().timeIntervalSince(t0), cpu: cpuSeconds() - c0)
    }
}

/// The writer alone: the same 1920x1080 HEVC settings the export uses, fed one finished picture over and over.
func encodeOnly() async throws {
    let pool = cameraPool(1920, 1080, tint: (0.2, 0.5, 0.5), alpha: false, mask: false)
    let out = fixture.appendingPathComponent("encode-only.mp4")
    let c0 = cpuSeconds(), t0 = Date()
    try writeMovie(out, 1920, 1080, codec: .hevc, mbps: 7, pool: pool)
    report("encode 1080p HEVC", frames: Int(seconds * Double(fps)), wall: Date().timeIntervalSince(t0), cpu: cpuSeconds() - c0)
}

try buildFixture()
for mode in modes {
    switch mode {
    case "base": try await run("base", chat: true, follow: false, look: nil, writer: true)
    case "nooverlay": try await run("nooverlay", chat: false, follow: false, look: nil, writer: true)
    case "follow": try await run("follow", chat: false, follow: true, look: nil, writer: true)
    case "follow+overlay": try await run("follow+overlay", chat: true, follow: true, look: nil, writer: true)
    case "normal": try await run("normal-look", chat: false, follow: false, look: "Normal", writer: true)
    case "compose": try await run("compose-only (all on)", chat: true, follow: true, look: nil, writer: false)
    case "compose-bare": try await run("compose-only (bare)", chat: false, follow: false, look: "Normal", writer: false)
    case "frames": try await dumpFrames()
    case "decode": try await decodeOnly()
    case "encode": try await encodeOnly()
    default: print("unknown mode \(mode)")
    }
}
