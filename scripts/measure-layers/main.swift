// Off-screen measurement of the recording layers (docs/specs/recording-layers.md R13).
// Compiled by scripts/measure-layers.sh with the real writers. Never launches the app.
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreText
import CoreVideo
import Foundation

let args = CommandLine.arguments
let seconds = args.count > 1 ? Double(args[1]) ?? 120 : 120
let outDir = URL(fileURLWithPath: args.count > 2 ? args[2] : NSTemporaryDirectory() + "greenroom-measure-layers", isDirectory: true)
let screenMode = ProcessInfo.processInfo.environment["LAYERS_SCREEN"] ?? "busy"
let baselineSeconds = ProcessInfo.processInfo.environment["LAYERS_TAKE"] == "1" ? 0
    : Double(ProcessInfo.processInfo.environment["LAYERS_BASELINE"] ?? "20") ?? 20
let canvas = CGSize(width: 1920, height: 1080)
let fps = 30
/// LAYERS_TAKE=1 (docs/specs/editor-layers.md R8.2): write a test take, not a measurement. The MP4 and the layers are drawn
/// from one scene per moment (shape changes, an Only me stretch, Blur, a talking head, a pause) so the editor's rebuild can be
/// compared with the MP4. Short by default, no baseline run.
let takeMode = ProcessInfo.processInfo.environment["LAYERS_TAKE"] == "1"

func say(_ s: String) { print(s); fflush(stdout) }
func percentile(_ values: [Double], _ p: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let s = values.sorted()
    return s[min(s.count - 1, Int(Double(s.count) * p))]
}
func cpuSeconds() -> Double {
    var u = rusage(); getrusage(RUSAGE_SELF, &u)
    func t(_ v: timeval) -> Double { Double(v.tv_sec) + Double(v.tv_usec) / 1e6 }
    return t(u.ru_utime) + t(u.ru_stime)
}
func hostNow() -> CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

// MARK: Sources

func makeBuffer(_ w: Int, _ h: Int, format: OSType) -> CVPixelBuffer {
    var b: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, format, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &b)
    return b!
}

func drawBGRA(_ buffer: CVPixelBuffer, _ draw: (CGContext, Int, Int) -> Void) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    draw(ctx, w, h)
}

/// A scrolling document with a moving highlight: real-looking text, so the encoder has real work.
func makeScreenFrames(_ count: Int) -> [CVPixelBuffer] {
    (0..<count).map { i in
        let b = makeBuffer(1920, 1080, format: kCVPixelFormatType_32BGRA)
        drawBGRA(b) { ctx, w, h in
            ctx.setFillColor(CGColor(red: 0.97, green: 0.97, blue: 0.95, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.5, alpha: 1)); ctx.fill(CGRect(x: 0, y: h - 90, width: w, height: 90))
            let font = CTFontCreateWithName("Menlo" as CFString, 26, nil)
            for line in 0..<40 {
                let y = CGFloat(h - 140 - line * 34) + CGFloat((i * 7) % 34)
                let text = "let slide\(line + i / 3) = render(frame: \(i), title: \"Lesson plan \(line * 31 % 97)\", points: [\(line), \(i), \(line * i % 13)])"
                let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: CGColor(gray: 0.12, alpha: 1)])
                ctx.textPosition = CGPoint(x: 60, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            }
            ctx.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.1, alpha: 0.5))
            ctx.fill(CGRect(x: 40 + CGFloat(i * 17 % 1500), y: CGFloat(300 + i * 5 % 400), width: 360, height: 40))
        }
        return b
    }
}

/// A camera picture: noisy room and a person (head and shoulders) that sways, plus the person mask Vision would give.
func makeCameraFrames(_ count: Int) -> [(raw: CVPixelBuffer, mask: CVPixelBuffer)] {
    var seed: UInt64 = 12345
    func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 33) % 1000) / 1000 }
    return (0..<count).map { i in
        let sway = CGFloat(sin(Double(i) / 14)) * 90
        let raw = makeBuffer(1920, 1080, format: kCVPixelFormatType_32BGRA)
        drawBGRA(raw) { ctx, w, h in
            ctx.setFillColor(CGColor(red: 0.25, green: 0.4, blue: 0.35, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for _ in 0..<1800 {   // room texture: blinds, shelves, grain
                ctx.setFillColor(CGColor(gray: rnd(), alpha: 0.25))
                ctx.fill(CGRect(x: rnd() * CGFloat(w), y: rnd() * CGFloat(h), width: 6 + rnd() * 70, height: 4 + rnd() * 30))
            }
            ctx.setFillColor(CGColor(red: 0.2, green: 0.2, blue: 0.45, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 560 + sway, y: -300, width: 800, height: 760))
            ctx.setFillColor(CGColor(red: 0.85, green: 0.65, blue: 0.55, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 810 + sway, y: 380, width: 300, height: 380))
            for _ in 0..<2500 {
                ctx.setFillColor(CGColor(gray: rnd(), alpha: 0.08))
                ctx.fill(CGRect(x: rnd() * CGFloat(w), y: rnd() * CGFloat(h), width: 3, height: 3))
            }
        }
        let mask = makeBuffer(480, 272, format: kCVPixelFormatType_OneComponent8)
        CVPixelBufferLockBaseAddress(mask, [])
        let mctx = CGContext(data: CVPixelBufferGetBaseAddress(mask), width: 480, height: 272, bitsPerComponent: 8,
                             bytesPerRow: CVPixelBufferGetBytesPerRow(mask), space: CGColorSpaceCreateDeviceGray(),
                             bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        mctx.setFillColor(gray: 0, alpha: 1); mctx.fill(CGRect(x: 0, y: 0, width: 480, height: 272))
        mctx.setFillColor(gray: 1, alpha: 1)
        let k: CGFloat = 480 / 1920
        mctx.fillEllipse(in: CGRect(x: (560 + sway) * k, y: -300 * k, width: 800 * k, height: 760 * k))
        mctx.fillEllipse(in: CGRect(x: (810 + sway) * k, y: 380 * k, width: 300 * k, height: 380 * k))
        CVPixelBufferUnlockBaseAddress(mask, [])
        return (raw, mask)
    }
}

// MARK: The other people (studio-recording R148)

/// LAYERS_PEOPLE=n: n other people as the Zoom feed gives them (planar 420), at 640x360 and 1280x720 in turn, 15 to
/// 25 pictures a second each, the first of them changing size half way. LAYERS_SHARE=1: a shared screen too, 5 a second.
let peopleCount = Int(ProcessInfo.processInfo.environment["LAYERS_PEOPLE"] ?? "0") ?? 0
let shares = ProcessInfo.processInfo.environment["LAYERS_SHARE"] == "1"

/// A textured room, a swaying head and shoulders, and a little grain.
func makePersonFrames(_ w: Int, _ h: Int, seed: Int, count: Int = 30) -> [CVPixelBuffer] {
    var state = UInt64(seed &* 2654435761 &+ 7)
    func rnd() -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int((state >> 33) % 1000) }
    let texture = (0..<(w * h / 64 + w)).map { _ in UInt8(60 + rnd() % 90) }
    return (0..<count).map { i in
        let b = makeBuffer(w, h, format: kCVPixelFormatType_420YpCbCr8Planar)
        CVPixelBufferLockBaseAddress(b, [])
        let sway = Int(sin(Double(i) / 9 + Double(seed)) * Double(w) / 20)
        let y = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        for row in 0..<h {
            let line = y + row * stride
            for col in 0..<w {
                let dx = col - (w / 2 + sway), head = row - h * 2 / 5, body = row - h
                let inHead = dx * dx + head * head < (h / 5) * (h / 5)
                let inBody = dx * dx + body * body < (h * 2 / 5) * (h * 2 / 5)
                line[col] = inHead ? 170 : inBody ? 80 : texture[(row / 8) * (w / 8) + col / 8]
            }
            for _ in 0..<(w / 40) { line[rnd() * w / 1000] &+= 6 }
        }
        for plane in 1...2 {
            let c = CVPixelBufferGetBaseAddressOfPlane(b, plane)!
            memset(c, Int32(plane == 1 ? 110 + seed % 30 : 140 - seed % 30),
                   CVPixelBufferGetBytesPerRowOfPlane(b, plane) * CVPixelBufferGetHeightOfPlane(b, plane))
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
    }
}

struct FakePerson {
    var id: UInt32
    var rate: Double
    var small: [CVPixelBuffer]
    var large: [CVPixelBuffer]
    var startsLarge: Bool
    var changes: Bool
}

let fakes: [FakePerson] = (0..<peopleCount).map { i in
    let large = i % 2 == 1
    return FakePerson(id: UInt32(100 + i), rate: 15 + Double(i * 10 / max(peopleCount - 1, 1)),
                      small: large && i != 0 ? [] : makePersonFrames(640, 360, seed: i + 1),
                      large: large || i == 0 ? makePersonFrames(1280, 720, seed: i + 1) : [],
                      startsLarge: large, changes: i == 0)
}
let sharedScreen = shares ? makePersonFrames(1920, 1080, seed: 77, count: 10) : []

/// The pictures the program holds at `elapsed` seconds: each person's newest, stamped when it "arrived".
func meetingPictures(_ elapsed: Double) -> MeetingLayerPictures? {
    guard peopleCount > 0 || shares else { return nil }
    var out = MeetingLayerPictures()
    for p in fakes {
        let n = Int(elapsed * p.rate)
        let large = p.changes && elapsed > seconds / 2 ? !p.startsLarge : p.startsLarge
        let buffers = large ? p.large : p.small
        let buffer = buffers[n % buffers.count]
        out.people.append(PeopleFrame(userID: p.id, isShare: false, pixelBuffer: buffer,
                                      hostTime: CMTime(value: Int64(n), timescale: 600), width: CVPixelBufferGetWidth(buffer),
                                      height: CVPixelBufferGetHeight(buffer)))
        out.names[p.id] = "Person \(p.id)"
    }
    if shares {
        let n = Int(elapsed * 5)
        out.share = PeopleFrame(userID: 9, isShare: true, pixelBuffer: sharedScreen[n % sharedScreen.count],
                                hostTime: CMTime(value: Int64(n), timescale: 600), width: 1920, height: 1080)
    }
    out.onAir = fakes.isEmpty ? [] : [fakes[Int(elapsed / 3) % fakes.count].id]
    return out
}

// MARK: The feed

struct Stats { var cpu = 0.0; var wall = 0.0; var ticks = 0 }

/// Runs a 30 fps feed on its own queue for `duration` seconds. `onTick` gets the tick index and its stamp.
func feed(duration: Double, onTick: @escaping (Int, CMTime) -> Void) -> Stats {
    let queue = DispatchQueue(label: "measure.feed", qos: .userInteractive)
    let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
    var i = 0
    let began = ProcessInfo.processInfo.systemUptime
    let cpu0 = cpuSeconds()
    let done = DispatchSemaphore(value: 0)
    timer.schedule(deadline: .now(), repeating: 1.0 / Double(fps), leeway: .microseconds(200))
    timer.setEventHandler {
        if ProcessInfo.processInfo.systemUptime - began >= duration { timer.cancel(); done.signal(); return }
        onTick(i, hostNow()); i += 1
    }
    timer.resume()
    done.wait()
    return Stats(cpu: cpuSeconds() - cpu0, wall: ProcessInfo.processInfo.systemUptime - began, ticks: i)
}

func readTrack(_ url: URL) -> (first: Double, frames: Int, size: CGSize)? {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else { return nil }
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(out)
    guard reader.startReading() else { return nil }
    var first: Double?, frames = 0
    while let s = out.copyNextSampleBuffer() {
        if first == nil { first = CMSampleBufferGetPresentationTimeStamp(s).seconds }
        frames += 1
    }
    return first.map { ($0, frames, track.naturalSize) }
}

func fileBytes(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

// MARK: Run

try? FileManager.default.removeItem(at: outDir)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
say("measure-layers: \(Int(seconds)) s at \(fps) fps, screen \(screenMode), people \(ProcessInfo.processInfo.environment["LAYERS_PEOPLE"] ?? "0"), output \(outDir.path)")
say("  machine: \(ProcessInfo.processInfo.processorCount) cores, macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")

// 1. The format check (R5.2).
let probeStart = Date()
let hw = LayerAlphaProbe.canMakeHardwareSession()
say("  hevc-with-alpha hardware session: \(hw ? "YES" : "NO")")
let probeFile = outDir.appendingPathComponent("alpha-probe.mov")
var straight = false
do {
    let size = CGSize(width: 1280, height: 720)
    let pool = StageBufferPool(size: size, minimumBuffers: 2)!
    let enc = try StageEncoder(output: .file(probeFile), size: size, frameRate: 30, withAudio: false, layer: LayerEncoderRules.camera)
    for i in 0..<6 {
        let b = pool.make()!
        CVPixelBufferLockBaseAddress(b, [])
        let base = CVPixelBufferGetBaseAddress(b)!, stride = CVPixelBufferGetBytesPerRow(b)
        for y in 0..<720 { let row = (base + y * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<1280 { row[x * 4] = 50; row[x * 4 + 1] = 100; row[x * 4 + 2] = 200; row[x * 4 + 3] = x < 640 ? 0 : 255 } }
        CVPixelBufferUnlockBaseAddress(b, [])
        LayerCameraPixels.markStraight(b)
        enc.appendVideo(b, at: CMTime(value: Int64(i), timescale: 30))
    }
    let sem = DispatchSemaphore(value: 0)
    Task.detached { _ = await enc.finish(timeout: 10); sem.signal() }
    _ = sem.wait(timeout: .now() + 15)
    let px = LayerAlphaProbe.decodedColourUnderAlphaZero(probeFile)
    straight = px != nil
    if let px { say("  straight alpha keeps RGB where alpha=0: YES (decoded B\(px.b) G\(px.g) R\(px.r) A\(px.a); wrote B50 G100 R200 A0)") }
    else { say("  straight alpha keeps RGB where alpha=0: NO (the decoded colour under alpha 0 was not the one written)") }
} catch { say("  straight alpha check could not run: \(error.localizedDescription)") }
let probe = LayerAlphaProbe.run()
say("  probe verdict: \(probe.detail) -> camera format \(probe.format == .alphaMovie ? "camera.mov (HEVC with alpha)" : "camera.mp4 + mask.mp4 (fallback)") [\(String(format: "%.2f", Date().timeIntervalSince(probeStart))) s]")

// 2. Sources.
let screens = makeScreenFrames(90)
let cameras = makeCameraFrames(90)
var scene = StageScene()
scene.layout.shape = .circle
scene.layout.showsContent = true
scene.layout.showsCamera = true
scene.background = .normal

let renderer = StageRenderer(canvas: canvas)
let pool = StageBufferPool(size: canvas)!

func screenImage(_ i: Int) -> (CIImage, UInt64) {
    let step = screenMode == "slides" ? i / (2 * fps) : i
    return (CIImage(cvPixelBuffer: screens[step % screens.count]), UInt64(step + 1))
}

/// The test take's scene at a moment: the look changes every few seconds (R8.2).
func takeScene(_ e: Double) -> StageScene {
    var s = StageScene()
    s.layout.showsContent = true; s.layout.showsCamera = true
    switch e {
    case ..<5: s.layout.shape = .circle
    case ..<10: s.layout.shape = .cutout                               // the shape change at 5 s: the person cut out
    case ..<13: s.layout.shape = .circle; s.layout.showsCamera = false; s.layout.mirrorsCamera = true   // Only me
    case ..<17: s.layout.shape = .square; s.background = .blur         // Blur behind the person
    case ..<21: s.layout.shape = .roundedRectangle; s.layout.rightInset = 0.2; s.layout.widthFraction = 0.3
    default: s.layout.shape = .presenterLarge                          // Presenter: the panel and the person at full height
    }
    return s
}

/// What the compositor hands the renderer for a camera frame under a scene (cutout and Blur as the cutout publisher makes them).
func cameraInput(for s: StageScene, _ cam: (raw: CVPixelBuffer, mask: CVPixelBuffer)) -> StageCameraInput {
    let raw = CIImage(cvPixelBuffer: cam.raw)
    var input = StageCameraInput(raw: raw, cutout: nil)
    if s.layout.shape.usesChromaKey {
        let matte = CIImage(cvPixelBuffer: cam.mask).transformed(by: CGAffineTransform(
            scaleX: raw.extent.width / 480, y: raw.extent.height / 272))
        input.cutout = raw.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: raw.extent), kCIInputMaskImageKey: matte])
    } else if s.background != .normal {
        input.background = CameraEffects.apply(raw, maskBuffer: cam.mask, mode: s.background, background: nil)
    }
    return input
}

/// What the compositor does each tick: compose the picture and render it for the MP4.
func compositeTick(_ i: Int, main: StageEncoder?, at stamp: CMTime) {
    let (img, _) = screenImage(i)
    let camIndex = takeMode ? (i - i / 10) % cameras.count : i % cameras.count
    let cam = cameras[camIndex]
    let live = takeMode ? takeScene(Double(i) / Double(fps)) : scene
    let cameraInput = takeMode ? cameraInput(for: live, cam) : StageCameraInput(raw: CIImage(cvPixelBuffer: cam.raw), cutout: nil)
    let composed = renderer.compose(scene: live, screen: img, cameras: [0: cameraInput])
    if let buffer = pool.make() { renderer.render(composed, to: buffer); main?.appendVideo(buffer, at: stamp) }
}

// 3. Baseline: the composite and the MP4 alone.
var baseline: Stats?
if baselineSeconds > 0 {
    say("  baseline: composite + MP4 only, \(Int(baselineSeconds)) s ...")
    let mainURL = outDir.appendingPathComponent("baseline.mp4")
    let main = try StageEncoder(output: .file(mainURL), size: canvas, frameRate: fps, withAudio: false)
    baseline = feed(duration: baselineSeconds) { i, t in compositeTick(i, main: main, at: t) }
    let sem = DispatchSemaphore(value: 0); Task.detached { _ = await main.finish(); sem.signal() }; sem.wait()
}

// 4. With layers.
say("  with layers: composite + MP4 + screen layer + camera layer, \(Int(seconds)) s ...")
let mainURL = outDir.appendingPathComponent("take.mp4")
let main = try StageEncoder(output: .file(mainURL), size: canvas, frameRate: fps, withAudio: false)
let layersFolder = LayerStore.folder(for: mainURL)
let layers = TakeLayers(folder: layersFolder, takeName: mainURL.lastPathComponent, canvas: canvas, frameRate: fps,
                        freeBytes: { nil }, log: { say("  log: \($0)") }, mp4Drops: { main.videoNotReady })
var firstStamp: CMTime?
var mainFirst: CMTime?
// The recorder's own pause arithmetic: a pause a quarter of the way in, two seconds long (when the run is long enough).
let clock = PauseClock()
let pauseAt = takeMode ? 8.0 : (seconds >= 20 ? seconds * 0.25 : .infinity)
let pauseFor = takeMode ? 1.0 : 2.0
var pauseBegan: Double?
var pausedOnce = false
var pausedTicks = 0
let layerStats = feed(duration: seconds) { i, stamp in
    let elapsed = Double(i) / Double(fps)
    if pauseBegan == nil, !pausedOnce, elapsed >= pauseAt { pausedOnce = true; pauseBegan = stamp.seconds; clock.pause(at: stamp.seconds) }
    if let began = pauseBegan, stamp.seconds - began >= pauseFor { clock.resume(at: stamp.seconds); pauseBegan = nil }
    let moved = clock.offset(at: stamp.seconds)          // nil inside the pause
    let mapped = moved.map { PauseClock.shifted(stamp, by: $0) }
    if mapped == nil { pausedTicks += 1 }
    if let mapped { compositeTick(i, main: main, at: mapped) }
    if let mapped, mainFirst == nil, main.framesWritten > 0 { mainFirst = main.startTime; firstStamp = mapped; layers.setFirstFrame(mapped) }
    let (screenPic, seq) = screenImage(i)
    let camIndex = (i - i / 10) % cameras.count        // one tick in ten shows the same camera picture again
    let cam = cameras[camIndex]
    // The look is Cutout (the person's mask in alpha). Part of the way in, the camera is turned Only me for five seconds,
    // and for a few seconds the bubble moves: both must leave the files in step.
    var s = scene
    s.layout.shape = .cutout
    if elapsed > 8, elapsed < 12 { s.layout.rightInset = 0.2 }
    if elapsed > seconds * 0.6, elapsed < seconds * 0.6 + 5 { s.layout.showsCamera = false; s.layout.mirrorsCamera = true }
    if takeMode { s = takeScene(elapsed) }                 // the same scene the MP4 was drawn with
    let showsCamera = s.layout.showsCamera
    let ls = LayerScene(scene: s, contentRect: CGRect(origin: .zero, size: canvas), cameraRect: CGRect(x: 1400, y: 700, width: 360, height: 360),
                        screenSize: CGSize(width: 1920, height: 1080), cameraSize: showsCamera ? CGSize(width: 1920, height: 1080) : nil,
                        whiteboardMode: false, marksPresent: false, canvas: canvas)
    var tick = StageLayerFrame(time: stamp, screen: screenPic, screenSeq: seq, marks: nil,
                               camera: showsCamera ? cam.raw : nil,
                               cameraPTS: showsCamera ? CMTime(value: Int64(camIndex), timescale: 30) : nil,
                               mask: showsCamera ? cam.mask : nil, scene: ls)
    tick.meeting = meetingPictures(elapsed)
    layers.offer(tick, mapped: mapped)
}
let othersLive = layers.meetingStats()
let sem = DispatchSemaphore(value: 0)
var summary: TakeLayers.Summary?
Task.detached {
    async let closed: Bool = main.finish()
    summary = await layers.finish()
    _ = await closed
    sem.signal()
}
sem.wait()

// 5. Report.
say("")
say("RESULTS (\(Int(seconds)) s, screen \(screenMode))")
say("  camera format used: \(summary?.format == .splitMovies ? "camera.mp4 + mask.mp4" : "camera.mov (HEVC with alpha)")")
func report(_ name: String, _ s: TakeLayers.LayerStats) {
    let ms = s.latencies.map { $0 * 1000 }
    say("  \(name): frames \(s.frames), repeated \(s.repeated), dropped \(s.dropped), failure \(s.failure ?? "none"); "
        + "append latency p50 \(String(format: "%.1f", percentile(ms, 0.5))) ms, p95 \(String(format: "%.1f", percentile(ms, 0.95))) ms, max \(String(format: "%.1f", ms.max() ?? 0)) ms")
}
if let summary { report("screen layer", summary.screen); report("camera layer", summary.camera) }
if let summary, !summary.people.isEmpty || summary.share != nil {
    let ms = othersLive.flatMap(\.latencies).map { $0 * 1000 }
    let infos = summary.people.map(\.info) + (summary.share.map { [$0] } ?? [])
    say("  others: \(summary.people.count) people\(summary.share == nil ? "" : " and the share"), frames \(infos.reduce(0) { $0 + ($1.frames ?? 0) }), repeated \(infos.reduce(0) { $0 + ($1.repeated ?? 0) }), dropped \(infos.reduce(0) { $0 + ($1.dropped ?? 0) }), not ok \(infos.filter { $0.status != "ok" }.count); "
        + "append latency p50 \(String(format: "%.1f", percentile(ms, 0.5))) ms, p95 \(String(format: "%.1f", percentile(ms, 0.95))) ms, max \(String(format: "%.1f", ms.max() ?? 0)) ms")
    var total = 0
    for info in infos {
        let url = layersFolder.appendingPathComponent(info.file)
        let length = AVURLAsset(url: url).duration.seconds
        total += fileBytes(url)
        say("    \(info.file): \(info.status), \(info.frames ?? 0) frames (\(info.repeated ?? 0) repeats), \(info.dropped ?? 0) dropped, \(String(format: "%.2f", length)) s, \(String(format: "%.1f", Double(fileBytes(url)) / (layerStats.wall / 60) / 1_000_000)) MB a minute")
    }
    say("  others together: \(String(format: "%.1f", Double(total) / (layerStats.wall / 60) / 1_000_000)) MB a minute")
}
say("  main MP4: \(main.framesWritten) frames, not-ready drops \(main.videoNotReady), failure \(main.failure ?? "none")")
let minutes = layerStats.wall / 60
say("  process CPU: composite + MP4 alone \(baseline.map { String(format: "%.0f%% of one core", $0.cpu / $0.wall * 100) } ?? "not measured"); "
    + "with layers \(String(format: "%.0f%% of one core", layerStats.cpu / layerStats.wall * 100)) (hardware encoders run outside this process)")
for name in [LayerStore.screenName, LayerStore.cameraAlphaName, LayerStore.cameraName, LayerStore.maskName] {
    let url = layersFolder.appendingPathComponent(name)
    guard FileManager.default.fileExists(atPath: url.path) else { continue }
    let bytes = fileBytes(url)
    say("  \(name): \(bytes) bytes, \(String(format: "%.1f", Double(bytes) / minutes / 1_000_000)) MB a minute, \(String(format: "%.0f", Double(bytes) * 8 / layerStats.wall / 1000)) kbps")
}
say("  take.mp4: \(String(format: "%.1f", Double(fileBytes(mainURL)) / minutes / 1_000_000)) MB a minute")
// Alignment: every file starts at its first frame (the writers shift the session start to 0), has no gap
// where the pause was, and holds about as many frames as the MP4.
func trackInfo(_ url: URL) -> (first: Double, last: Double, frames: Int, maxGap: Double)? {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else { return nil }
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(out)
    guard reader.startReading() else { return nil }
    var pts: [Double] = []
    while let sample = out.copyNextSampleBuffer() { pts.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
    pts.sort()
    guard let f = pts.first, let l = pts.last else { return nil }
    var gap = 0.0
    for k in 1..<max(pts.count, 1) { gap = max(gap, pts[k] - pts[k - 1]) }
    return (f, l, pts.count, gap)
}
say("  pause: \(pausedTicks) ticks (\(String(format: "%.1f", Double(pausedTicks) / Double(fps))) s) were dropped by every file")
for (name, url) in [("take.mp4", mainURL)] + [LayerStore.screenName, LayerStore.cameraAlphaName, LayerStore.cameraName, LayerStore.maskName].map({ ($0, layersFolder.appendingPathComponent($0)) }) {
    guard FileManager.default.fileExists(atPath: url.path), let t = trackInfo(url) else { continue }
    say("  \(name): first PTS \(String(format: "%.4f", t.first)), last \(String(format: "%.3f", t.last)), \(t.frames) frames, largest gap between frames \(String(format: "%.0f", t.maxGap * 1000)) ms")
}
if let doc = LayerStore.readFinal(in: layersFolder) {
    say("  layers.json: version \(doc.version), \(doc.events.count) events (\(doc.events.map(\.type).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))); screen \(doc.tracks.screen?.status ?? "-"), camera \(doc.tracks.camera?.status ?? "-")")
}
// What is really in camera.mov: transparent stretches hold no camera colour (privacy), and a person-free pixel
// keeps its room colour under alpha 0 (straight alpha).
let camURL = layersFolder.appendingPathComponent(LayerStore.cameraAlphaName)
if FileManager.default.fileExists(atPath: camURL.path) {
    let asset = AVURLAsset(url: camURL)
    if let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) {
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(out); reader.startReading()
        var clear = 0, clearWithColour = 0, visible = 0
        var example = ""
        while let sample = out.copyNextSampleBuffer(), let img = CMSampleBufferGetImageBuffer(sample) {
            CVPixelBufferLockBaseAddress(img, .readOnly)
            let base = CVPixelBufferGetBaseAddress(img)!, rowBytes = CVPixelBufferGetBytesPerRow(img)
            var maxAlpha: UInt8 = 0, maxColour: UInt8 = 0
            for gy in stride(from: 4, to: 1080, by: 60) { for gx in stride(from: 4, to: 1920, by: 60) {
                let p = (base + gy * rowBytes + gx * 4).assumingMemoryBound(to: UInt8.self)
                maxAlpha = max(maxAlpha, p[3]); maxColour = max(maxColour, p[0], p[1], p[2])
            } }
            if maxAlpha <= 2 { clear += 1; if maxColour > 8 { clearWithColour += 1 } }
            else {
                visible += 1
                if example.isEmpty {
                    func px(_ x: Int, _ y: Int) -> String { let p = (base + y * rowBytes + x * 4).assumingMemoryBound(to: UInt8.self); return "B\(p[0]) G\(p[1]) R\(p[2]) A\(p[3])" }
                    example = "outside the person (100,100) \(px(100, 100)); inside the person (960,700) \(px(960, 700))"
                }
            }
            CVPixelBufferUnlockBaseAddress(img, .readOnly)
        }
        say("  camera.mov content: \(visible) frames with a picture, \(clear) fully transparent frames, \(clearWithColour) of those with colour in them (must be 0)")
        if !example.isEmpty { say("  first decoded picture: \(example)") }
    }
}
say("  files kept in \(outDir.path)")
