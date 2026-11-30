//
//  The crash test (docs/specs/crash-safe-recording.md R12). A developer tool: compiled on its own by
//  scripts/crash-test.sh, never part of the app. No window, no app launch.
//
//    crash-harness write <dir> <seconds> <killAtMediaSeconds|0>
//        Writes a synthetic take into <dir> with the REAL StageEncoder (the MP4 and two layer files),
//        the REAL TakeVoices (two voices), the real layers.jsonl and chat.jsonl writers, in real time,
//        then SIGKILLs itself when the media clock reaches <killAt> (or after <seconds> when 0).
//        <dir>/progress.txt holds the seconds of picture appended when it died.
//    crash-harness check <dir>
//        Opens every media file with AVFoundation (and ffprobe when present), decodes the last
//        second of each, runs the real recovery pass on the folder, and checks that no media byte moved.
//

import AVFoundation
import CoreMedia
import CoreVideo
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: crash-harness write <dir> <seconds> <killAt> | check <dir>"); exit(2) }
let dir = URL(fileURLWithPath: args[2], isDirectory: true)
let takeURL = dir.appendingPathComponent("2026-11-30 10-00-00.mp4")
let layersDir = LayerStore.folder(for: takeURL)
let voicesDir = VoiceStore.folder(for: takeURL)
let progressURL = dir.appendingPathComponent("progress.txt")
let size = CGSize(width: 1280, height: 720)
let fps = 30

// MARK: Synthetic pictures and sound

func makeFrame(_ i: Int, pool: CVPixelBufferPool) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let b = buffer else { return nil }
    CVPixelBufferLockBaseAddress(b, [])
    defer { CVPixelBufferUnlockBaseAddress(b, []) }
    guard let base = CVPixelBufferGetBaseAddress(b) else { return nil }
    let rowBytes = CVPixelBufferGetBytesPerRow(b)
    let w = Int(size.width), h = Int(size.height)
    for y in 0..<h {
        let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
        // Moving bands plus a counter bar, so every frame differs and a decode shows real picture.
        let band = UInt8(truncatingIfNeeded: (y + i * 3) / 4)
        for x in 0..<w {
            let p = x * 4
            row[p] = band &+ UInt8(truncatingIfNeeded: x / 8)
            row[p + 1] = UInt8(truncatingIfNeeded: x / 3 + i)
            row[p + 2] = UInt8(truncatingIfNeeded: (y ^ x) + i * 5)
            row[p + 3] = 255
        }
    }
    return b
}

func stereoBuffer(_ samples: [Float], atFrame frame: Int64, base: CMTime) -> CMSampleBuffer? {
    let frames = samples.count / 2
    var asbd = AudioStreamBasicDescription(
        mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
    var format: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                         magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr,
          let format else { return nil }
    let bytes = samples.count * 4
    var block: CMBlockBuffer?
    guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                             customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0,
                                             blockBufferOut: &block) == noErr, let block else { return nil }
    _ = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
    var out: CMSampleBuffer?
    let pts = CMTimeAdd(base, CMTime(value: frame, timescale: 48_000))
    guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format,
                                                                sampleCount: frames, presentationTimeStamp: pts,
                                                                packetDescriptions: nil, sampleBufferOut: &out) == noErr else { return nil }
    return out
}

func tone(frames: Int, from start: Int64, hz: Double, gain: Float) -> [Float] {
    var out = [Float](repeating: 0, count: frames * 2)
    for i in 0..<frames {
        let v = Float(sin(2 * Double.pi * hz * Double(start + Int64(i)) / 48_000)) * gain
        out[i * 2] = v; out[i * 2 + 1] = v
    }
    return out
}

func hash(_ url: URL) -> String {
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return "unreadable" }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

// MARK: write

func runWrite() {
    let seconds = Double(args[3]) ?? 10
    let killAt = Double(args[4]) ?? 0
    try? FileManager.default.removeItem(at: dir)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: layersDir, withIntermediateDirectories: true)
    TakeMarkerStore.write(TakeMarker(file: takeURL.lastPathComponent, startedAt: Date(), pid: getpid()), in: dir)

    guard let main = try? StageEncoder(output: .file(takeURL), size: size, frameRate: fps, withAudio: true),
          let screen = try? StageEncoder(output: .file(layersDir.appendingPathComponent(LayerStore.screenName)), size: size,
                                         frameRate: fps, withAudio: false, layer: LayerEncoderRules.screen),
          let camera = try? StageEncoder(output: .file(layersDir.appendingPathComponent(LayerStore.cameraName)), size: size,
                                         frameRate: fps, withAudio: false, layer: LayerEncoderRules.cameraPlain)
    else { print("could not make the encoders"); exit(3) }
    let live = layersDir.appendingPathComponent(LayerStore.liveName)
    LayerStore.appendLine(LayerStore.headerEvent(canvas: LayerSize(size), frameRate: fps), to: live)

    var pool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                       kCVPixelBufferWidthKey: Int(size.width), kCVPixelBufferHeightKey: Int(size.height)] as CFDictionary, &pool)
    guard let pool else { exit(3) }

    let voiceQueue = DispatchQueue(label: "crash-test.voices")
    let voices = TakeVoices(folder: voicesDir, ownerName: "Sam", ownerUserID: 1, queue: voiceQueue,
                            lookup: { _, done in voiceQueue.asyncAfter(deadline: .now() + 0.2) { done("Priya") } },
                            log: { print("log:", $0) })

    let fd = open(progressURL.path, O_CREAT | O_WRONLY, 0o644)
    func progress(_ t: Double) { let s = String(format: "%012.4f\n", t); _ = s.withCString { pwrite(fd, $0, strlen($0), 0) } }

    let t0 = ProcessInfo.processInfo.systemUptime
    let first = CMTime(seconds: t0, preferredTimescale: 48_000)
    var audioFrame: Int64 = 0
    var chatCount = 0
    var lastSceneSecond = -1
    var lastTick = 0.0
    var i = 0
    setvbuf(stdout, nil, _IOLBF, 0)
    print("writing; first frame at \(t0)")
    while true {
        let media = Double(i) / Double(fps)
        if killAt > 0 ? media >= killAt : media >= seconds {
            print("killing at media time \(media)")
            kill(getpid(), SIGKILL)
        }
        let wall = t0 + media
        let wait = wall - ProcessInfo.processInfo.systemUptime
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        let now = CMTime(seconds: wall, preferredTimescale: 48_000)
        if let frame = makeFrame(i, pool: pool) {
            main.appendVideo(frame, at: now)
            if i == 0 {
                screen.start(at: now); camera.start(at: now)
                voiceQueue.async { voices.setFirstFrame(wall) }
                LayerStore.appendLine(LayerStore.firstFrameEvent(seconds: wall), to: live)
                LayerStore.appendLine(LayerEvent(t: 0, type: "snapshot", fields: ["shape": .string("full")]), to: live)
            }
            screen.appendVideo(frame, at: now)
            camera.appendVideo(frame, at: now)
        }
        // Sound: 20 ms blocks up to the media clock, to the MP4 and to the voices.
        while Double(audioFrame) / 48_000 <= media {
            let block = 960
            let mix = tone(frames: block, from: audioFrame, hz: 440, gain: 0.3)
            if let b = stereoBuffer(mix, atFrame: audioFrame, base: first) { main.appendAudio(b) }
            let at = wall + Double(audioFrame) / 48_000 - media
            let ownerBlock = mix
            // The second voice talks in two-second bursts with four seconds of quiet between.
            let talking = Int(Double(audioFrame) / 48_000) % 6 < 2
            let guest = tone(frames: block, from: audioFrame, hz: 660, gain: 0.25)
            voiceQueue.async {
                voices.add(.owner, stereo: ownerBlock, at: at)
                if talking { voices.add(.user(2), stereo: guest, at: at) }
            }
            audioFrame += Int64(block)
        }
        if media - lastTick >= VoiceRules.padTickSeconds {
            lastTick = media
            voiceQueue.async { voices.tick(position: media) }
        }
        let sec = Int(media)
        if sec != lastSceneSecond {
            lastSceneSecond = sec
            LayerStore.appendLine(LayerEvent(t: media, type: "scene", fields: ["marks": .bool(sec % 2 == 0)]), to: live)
            let entry = ChatLogEntry(id: "m\(chatCount)", sender: "Priya", fromMe: false, isPrivate: false, recipient: nil,
                                     text: "message \(chatCount)", files: [], time: Date(), positionMs: Int(media * 1000))
            ChatLogStore.append(entry, for: takeURL)
            chatCount += 1
        }
        progress(media)
        i += 1
    }
}

// MARK: check

struct Probe {
    var name: String
    var seconds: Double?
    var tracks = 0
    var decoded = false
    var ffprobe: String = "-"
}

func decodeTail(_ url: URL, seconds: Double) async -> Bool {
    let asset = AVURLAsset(url: url)
    guard let tracks = try? await asset.load(.tracks), !tracks.isEmpty else { return false }
    let from = max(0, seconds - 1)
    for track in tracks {
        guard let reader = try? AVAssetReader(asset: asset) else { return false }
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), duration: .positiveInfinity)
        let settings: [String: Any]
        if track.mediaType == .video {
            settings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        } else {
            settings = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                        AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(out) else { return false }
        reader.add(out)
        guard reader.startReading() else { return false }
        var got = 0
        while let sample = out.copyNextSampleBuffer() {
            if track.mediaType == .video, let image = CMSampleBufferGetImageBuffer(sample) {
                CVPixelBufferLockBaseAddress(image, .readOnly)
                if let base = CVPixelBufferGetBaseAddress(image) {
                    // A decoded picture is not a blank one: some byte differs from the first.
                    let p = base.assumingMemoryBound(to: UInt8.self)
                    var differs = false
                    for k in stride(from: 4, to: 4096, by: 4) where p[k] != p[0] || p[k + 1] != p[1] { differs = true; break }
                    if differs { got += 1 }
                }
                CVPixelBufferUnlockBaseAddress(image, .readOnly)
            } else if track.mediaType == .audio {
                got += CMSampleBufferGetNumSamples(sample) > 0 ? 1 : 0
            }
        }
        if reader.status == .failed || got == 0 { return false }
    }
    return true
}

func ffprobeDuration(_ url: URL) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", url.path]
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
    guard (try? p.run()) != nil else { return "-" }
    p.waitUntilExit()
    let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return p.terminationStatus == 0 && !text.isEmpty ? text : "unreadable"
}

func probe(_ url: URL) async -> Probe {
    var p = Probe(name: url.path.replacingOccurrences(of: dir.path + "/", with: ""))
    p.seconds = await CrashRecovery.readableSeconds(url)
    if let s = p.seconds {
        p.tracks = (try? await AVURLAsset(url: url).load(.tracks).count) ?? 0
        p.decoded = await decodeTail(url, seconds: s)
    }
    p.ffprobe = ffprobeDuration(url)
    return p
}

func runCheck() async -> Int32 {
    let written = Double((try? String(contentsOf: progressURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
    var media = [takeURL, layersDir.appendingPathComponent(LayerStore.screenName), layersDir.appendingPathComponent(LayerStore.cameraName)]
    let voiceFiles = ((try? FileManager.default.contentsOfDirectory(atPath: voicesDir.path)) ?? []).filter { $0.hasSuffix(".m4a") }.sorted()
    media += voiceFiles.map { voicesDir.appendingPathComponent($0) }
    let before = Dictionary(uniqueKeysWithValues: media.map { ($0.path, hash($0)) })
    print(String(format: "picture appended before the kill: %.2f s", written))
    var failures: [String] = []
    var lossLine: [String] = []

    for url in media {
        let p = await probe(url)
        let lost = p.seconds.map { written - $0 }
        let shown = p.seconds.map { String(format: "%.2f", $0) } ?? "UNREADABLE"
        let lostText = lost.map { String(format: "%.2f", $0) } ?? "-"
        print(String(format: "  %-44@ plays %@ s, lost %@ s, tracks %d, last second decodes %@, ffprobe %@",
                     p.name as NSString, shown as NSString, lostText as NSString, p.tracks, p.decoded ? "yes" : "NO", p.ffprobe as NSString))
        lossLine.append("\(p.name)=\(lostText)")
        guard let s = p.seconds else { failures.append("\(p.name) does not open"); continue }
        if s < written - 3 { failures.append("\(p.name) lost more than 3 s") }
        if !p.decoded { failures.append("\(p.name) last second did not decode") }
    }
    if media.count < 5 { failures.append("expected the take, two layers and two voices, found \(media.count) files") }
    print("LOSS " + lossLine.joined(separator: "; "))

    // Recovery.
    let log = LogBox()
    let recovered = await CrashRecovery.recover(folder: dir, log: { log.lines.append($0) })
    for l in log.lines { print("  recovery log:", l) }
    func expect(_ ok: Bool, _ what: String) { print("  \(ok ? "ok  " : "FAIL") \(what)"); if !ok { failures.append(what) } }
    expect(recovered == [takeURL], "the take was recovered")
    expect(TakeMarkerStore.read(in: dir) == nil, "the marker is gone")
    expect(FileManager.default.fileExists(atPath: layersDir.appendingPathComponent("layers.json").path), "layers.json written")
    expect(!FileManager.default.fileExists(atPath: layersDir.appendingPathComponent("layers.jsonl").path), "layers.jsonl removed after")
    let doc = LayerStore.readFinal(in: layersDir)
    expect(doc?.canvas == LayerSize(size) && (doc?.events.first?.type == "snapshot") && (doc?.events.count ?? 0) > 1,
           "layers.json has the canvas and \(doc?.events.count ?? 0) events, snapshot first")
    expect(doc?.tracks.screen?.status == "ok" && doc?.tracks.camera?.status == "ok", "both layer files listed ok")
    expect(VoiceStore.load(for: takeURL).count == voiceFiles.count && !voiceFiles.isEmpty, "voices.json lists \(voiceFiles.count) voices")
    expect(!ChatLogStore.load(for: takeURL).isEmpty && FileManager.default.fileExists(atPath: ChatLogStore.jsonURL(for: takeURL).path)
           && !FileManager.default.fileExists(atPath: ChatLogStore.linesURL(for: takeURL).path), "chat.json written from chat.jsonl")
    expect(SessionMetadata.load(in: dir).recovered?[takeURL.lastPathComponent] != nil, "session.json marks the take recovered")
    expect(media.allSatisfy { hash($0) == before[$0.path] }, "no media file changed by recovery")
    let again = await CrashRecovery.recover(folder: dir, log: { _ in })
    expect(again.isEmpty, "a second pass finds nothing to do")

    if failures.isEmpty { print("RESULT PASS"); return 0 }
    print("RESULT FAIL: " + failures.joined(separator: "; "))
    return 1
}

final class LogBox: @unchecked Sendable { var lines: [String] = [] }

switch args[1] {
case "write": runWrite()
case "check":
    let sem = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { code = await runCheck(); sem.signal() }
    sem.wait()
    exit(code)
default: print("unknown mode"); exit(2)
}
