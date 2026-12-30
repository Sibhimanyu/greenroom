//  The recording proof (scripts/rooms-record-check.sh): the app's real recorder, mixer, voice files, program
//  picture and crash recovery, fed made-up pictures (a counter) and made-up sound (a tone per person), writing
//  real files that are read back. No camera, microphone, screen capture, call or window.

import AVFoundation
import CoreImage
import Foundation
@testable import Greenroom

// MARK: Checks

var failures: [String] = []
func check(_ ok: Bool, _ what: String) {
    print("    \(ok ? "ok  " : "FAIL") \(what)")
    if !ok { failures.append(what) }
}
func ms(_ seconds: Double) -> String { String(format: "%+.0f ms", seconds * 1000) }
func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

// MARK: Made-up picture

let blocks = 20

/// The counter as 20 black or white blocks across the top, over a colour.
func picture(_ n: Int, size: CGSize, colour: UInt8) -> CVPixelBuffer {
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
    let buffer = made!
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRow(buffer), w = Int(size.width), h = Int(size.height)
    var top = [UInt8](repeating: 255, count: w * 4), rest = top
    for x in 0..<w {
        let bit = min(blocks - 1, x * blocks / w)
        let v: UInt8 = (n >> bit) & 1 == 1 ? 235 : 16
        top[x * 4] = v; top[x * 4 + 1] = v; top[x * 4 + 2] = v
        rest[x * 4] = colour; rest[x * 4 + 1] = 120; rest[x * 4 + 2] = 40
    }
    for y in 0..<h {
        (y < h / 4 ? top : rest).withUnsafeBytes { _ = memcpy(base + y * row, $0.baseAddress!, w * 4) }
    }
    return buffer
}

/// Stands for the Stage: hands on whatever it is given.
final class MadeUpStage: StageFrameSource, StageLayerSource, StageScreenFeed {
    let outputSize: CGSize
    let frameRate: Int
    let sinks = StageSinkList()
    init(size: CGSize, frameRate: Int) { outputSize = size; self.frameRate = frameRate }
    func addSink(_ sink: StageFrameSink) { sinks.add(sink) }
    func removeSink(_ sink: StageFrameSink) { sinks.remove(sink) }
    func addLayerSink(_ sink: StageLayerSink) {}
    func removeLayerSink(_ sink: StageLayerSink) {}
    func currentScreen() -> (image: CIImage, seq: UInt64)? { nil }
    func setScreenArrival(_ arrival: (() -> Void)?) {}
    func setScreenFastCapture(_ on: Bool) {}
}

// MARK: Made-up sound

enum Tone { static let host = 440.0, mic2 = 880.0, guestA = 700.0, guestB = 1100.0, phone = 1600.0, click = 2400.0 }
let amplitude: Float = 0.2

/// One channel of a tone for [t, t + frames), phase taken from the time so blocks join.
func wave(_ freq: Double, from t: Double, frames: Int) -> [Float] {
    (0..<frames).map { amplitude * Float(sin(2 * .pi * freq * (t + Double($0) / 48_000))) }
}
func stereo(_ mono: [Float]) -> [Float] {
    var out = [Float](repeating: 0, count: mono.count * 2)
    for (i, v) in mono.enumerated() { out[i * 2] = v; out[i * 2 + 1] = v }
    return out
}

// MARK: A take

final class Take {
    let stage: MadeUpStage
    let program: ProgramCompositor?
    let rec: SessionRecorder
    let folder: URL
    let realtime: Bool
    var t0 = 0.0
    var t = 0.0
    private(set) var url: URL!
    var colour: UInt8 = 60
    var pictureOn = true
    private var frames = 0

    /// `hasMic`: false is a take that begins with no sound source.
    init(_ folder: URL, size: CGSize = CGSize(width: 320, height: 180), fps: Int = 10, realtime: Bool = false,
         program useProgram: Bool = false, hasMic: Bool = true) {
        self.folder = folder
        self.realtime = realtime
        stage = MadeUpStage(size: size, frameRate: fps)
        program = useProgram ? ProgramCompositor(upstream: stage) : nil
        rec = SessionRecorder(source: program ?? stage, microphoneUID: nil, log: { print("      log: \($0)") })
        // What a room sets (CoordinatorController+SessionRun).
        rec.hasMadeUpMicrophone = hasMic
        rec.keepsSoundTrack = true
        rec.recordsVoices = true
        rec.recordsOwnerFromStart = hasMic
        rec.recordsPhoneMic = true
        rec.voiceOwnerName = "Host"
        rec.voiceNameLookup = { id, done in done("Guest \(id)") }
    }

    func start() {
        try! rec.start(in: folder)
        url = rec.recordingURL
        t0 = now()
        t = 0
    }

    /// Runs the take for `seconds`: a picture when one is due, then `sound` with each 20 ms block.
    func run(_ seconds: Double, sound: (_ at: Double, _ t: Double, _ frames: Int) -> Void = { _, _, _ in }) {
        let step = 0.02, end = t + seconds
        while t < end - 0.001 {
            if realtime { while now() < t0 + t { usleep(1_000) } }
            if t >= Double(frames) / Double(stage.frameRate) - 0.001 {
                let n = Int((t * Double(stage.frameRate)).rounded())
                if pictureOn {
                    stage.sinks.deliver(picture(n, size: stage.outputSize, colour: colour),
                                        at: CMTime(seconds: t0 + t, preferredTimescale: 48_000))
                }
                frames = n + 1
                if !realtime { wait() }
            }
            sound(t0 + t, t, 960)
            t += step
            if !realtime { wait() }
        }
    }

    private func wait() { while !rec.settle() { usleep(2_000) } }

    // What each person's sound does in the app.
    func host(_ freq: Double, at: Double, t: Double, frames: Int) { mic(wave(freq, from: t, frames: frames), at: at) }
    func mic(_ mono: [Float], at: Double) {
        rec.hearMadeUpMicrophone(AudioMixer.sampleBuffer(samples: stereo(mono),
                                                         at: CMTime(seconds: at, preferredTimescale: 48_000))!)
    }
    func guest(_ id: UInt32, _ freq: Double, at: Double, t: Double, frames: Int) {
        let s = stereo(wave(freq, from: t, frames: frames))
        rec.appendMix(.guests, s, at: at)
        rec.appendTrack(.user(id), s, at: at)
    }
    func phone(_ mono: [Float], at: Double) {
        rec.appendTrack(.phoneMic(id: "phone", name: "Phone"), mono, at: at, mono: true)
        rec.appendPhoneMix("phone", mono, at: at)
    }

    /// Somebody joins for half a second at the start: a room keeps your own file only if someone did.
    func someoneJoins(_ at: Double, _ t: Double, _ frames: Int) {
        guard t < 0.5 else { return }
        rec.appendTrack(.user(9), stereo(wave(3200, from: t, frames: frames)), at: at)
    }

    @discardableResult
    func stop() async -> URL? { await rec.stop() }
}

// MARK: Reading back

struct Sound {
    var samples: [Float] = []
    var seconds: Double { Double(samples.count) / 48_000 }
    /// The strength of `freq` in [from, from + length): 1 is a full-scale sine.
    func level(_ freq: Double, _ from: Double, _ length: Double = 0.2) -> Double {
        let a = max(0, Int(from * 48_000)), b = min(samples.count, Int((from + length) * 48_000))
        guard b - a > 100 else { return 0 }
        let k = 2 * cos(2 * .pi * freq / 48_000)
        var s1 = 0.0, s2 = 0.0
        for i in a..<b { let s = Double(samples[i]) + k * s1 - s2; s2 = s1; s1 = s }
        return 2 * (max(0, s1 * s1 + s2 * s2 - k * s1 * s2)).squareRoot() / Double(b - a)
    }
    func has(_ freq: Double, _ from: Double, _ length: Double = 0.2) -> Bool { level(freq, from, length) > 0.1 }
    func silent(_ freq: Double, _ from: Double, _ length: Double = 0.2) -> Bool { level(freq, from, length) < 0.02 }
    /// Where `freq` begins, looked for within half a second of `near`.
    func onset(_ freq: Double, near: Double) -> Double? {
        var t = max(0, near - 0.5)
        while t < near + 0.5 {
            if level(freq, t, 0.01) > 0.1 { return t }
            t += 0.002
        }
        return nil
    }
}

/// The file's sound as one channel, each block where its own time says.
func sound(_ url: URL, from: Double = 0, length: Double? = nil) async -> Sound {
    let asset = AVURLAsset(url: url)
    guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
          let reader = try? AVAssetReader(asset: asset) else { return Sound() }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48_000])
    reader.add(output)
    if let length {
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000),
                                       duration: CMTime(seconds: length, preferredTimescale: 48_000))
    }
    reader.startReading()
    var out = Sound()
    while let buffer = output.copyNextSampleBuffer() {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
        var piece = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
        piece.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
        let at = Int(((CMSampleBufferGetPresentationTimeStamp(buffer).seconds - from) * 48_000).rounded())
        if at > out.samples.count { out.samples += repeatElement(0, count: at - out.samples.count) }
        let skip = max(0, out.samples.count - at)
        if skip < piece.count { out.samples += piece[skip...] }
    }
    return out
}

/// Every picture's time and counter.
func pictures(_ url: URL) async -> [(at: Double, n: Int)] {
    let asset = AVURLAsset(url: url)
    guard let track = try? await asset.loadTracks(withMediaType: .video).first,
          let reader = try? AVAssetReader(asset: asset) else { return [] }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    reader.startReading()
    var out: [(Double, Int)] = []
    while true {
        let more: Bool = autoreleasepool {
            guard let sample = output.copyNextSampleBuffer() else { return false }
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return true }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRow(buffer)
            let w = CVPixelBufferGetWidth(buffer), y = CVPixelBufferGetHeight(buffer) / 8
            var n = 0
            for bit in 0..<blocks where base[y * row + (bit * w / blocks + w / blocks / 2) * 4 + 1] > 128 { n |= 1 << bit }
            out.append((CMSampleBufferGetPresentationTimeStamp(sample).seconds, n))
            return true
        }
        if !more { break }
    }
    return out
}

/// When the picture that says `n` (or the first later one) is shown.
func shown(_ n: Int, _ frames: [(at: Double, n: Int)]) -> Double? { frames.first { $0.n >= n }?.at }
func longestGap(_ frames: [(at: Double, n: Int)]) -> Double {
    zip(frames.dropFirst(), frames).map { $0.at - $1.at }.max() ?? 0
}

func voiceFiles(_ recording: URL) -> [String: URL] {
    let folder = VoiceStore.folder(for: recording)
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    return Dictionary(uniqueKeysWithValues: files.filter { $0.pathExtension == "m4a" }.map { ($0.deletingPathExtension().lastPathComponent, $0) })
}

func voice(_ recording: URL, _ part: String) async -> Sound {
    guard let url = voiceFiles(recording).first(where: { $0.key.contains(part) })?.value else {
        check(false, "a voice file for \(part) (found \(voiceFiles(recording).keys.sorted()))")
        return Sound()
    }
    return await sound(url)
}

// MARK: Cases

/// Host only, through the program picture, in real time: a click on every second against the picture's counter.
func hostOnly(_ root: URL) async {
    let take = Take(root, size: CGSize(width: 1920, height: 1080), fps: 30, realtime: true, program: true)
    take.start()
    take.run(60) { at, t, n in
        take.someoneJoins(at, t, n)
        // 40 ms of click at each whole second, over a quiet tone.
        let click = t.truncatingRemainder(dividingBy: 1)
        let into = click > 0.999 ? 0 : click
        take.mic(into < 0.039 ? wave(Tone.click, from: t, frames: n) : [Float](repeating: 0, count: n), at: at)
    }
    let dropped = take.rec.droppedFrames
    guard let url = await take.stop() else { return check(false, "a file") }
    let frames = await pictures(url), audio = await sound(url)
    check(abs((frames.last?.at ?? 0) - 60) < 0.2, "picture runs 60 s (\(String(format: "%.2f", frames.last?.at ?? 0))), \(dropped) dropped")
    print("    first pictures: \(frames.prefix(4).map { "\(String(format: "%.2f", $0.at)):\($0.n)" }), at 30 s: \(frames.first { $0.at >= 30 }?.n ?? -1)")
    for second in [2, 30, 58] {
        guard let p = shown(second * 30, frames), let a = audio.onset(Tone.click, near: Double(second)) else {
            check(false, "picture and click at \(second) s"); continue
        }
        check(abs(a - p) < 0.040, "at \(second) s sound is \(ms(a - p)) from picture")
    }
    check(audio.has(Tone.click, 45, 0.04), "the voice file's click is in the mix")
    let own = await voice(url, "(you)")
    check(own.onset(Tone.click, near: 58).map { abs($0 - 58) < 0.04 } ?? false,
          "host's own file at 58 s: \(own.onset(Tone.click, near: 58).map { ms($0 - 58) } ?? "none")")
}

func guests(_ root: URL, realtime: Bool = false) async {
    let take = Take(root, realtime: realtime)
    take.start()
    take.run(20) { at, t, n in
        if t >= 4, !take.rec.recordsMeetingAudio { take.rec.openMeetingLane() }
        take.host(Tone.host, at: at, t: t, frames: n)
        if t >= 4, t < 9 { take.guest(7, Tone.guestA, at: at, t: t, frames: n) }
        if t >= 12, t < 17 { take.guest(8, Tone.guestB, at: at, t: t, frames: n) }
    }
    guard let url = await take.stop() else { return check(false, "a file") }
    let mix = await sound(url), a = await voice(url, "Guest 7"), b = await voice(url, "Guest 8"), host = await voice(url, "(you)")
    for (name, file, freq, from, to) in [("guest A", a, Tone.guestA, 4.0, 9.0), ("guest B", b, Tone.guestB, 12.0, 17.0)] {
        for (where_, s) in [("mix", mix), ("own file", file)] {
            let on = s.onset(freq, near: from)
            check(on.map { abs($0 - from) < 0.04 } ?? false, "\(name) in the \(where_) begins at \(from) s (\(on.map { ms($0 - from) } ?? "never"))")
            check(s.has(freq, to - 0.3) && s.silent(freq, to + 0.1), "\(name) in the \(where_) ends at \(to) s")
        }
    }
    check([1, 6, 11, 18.5].allSatisfy { mix.has(Tone.host, $0) && host.has(Tone.host, $0) }, "host is heard all through, in the mix and own file")
    check(abs(mix.seconds - 20) < 0.3, "sound runs 20 s (\(String(format: "%.2f", mix.seconds)))")
}

func mute(_ root: URL) async {
    let take = Take(root)
    take.rec.mixesPhones = true
    take.start()
    take.run(12) { at, t, n in
        take.someoneJoins(at, t, n)
        take.rec.ownerMuted = t >= 3.999 && t < 7.999
        take.host(Tone.host, at: at, t: t, frames: n)
        take.phone(wave(Tone.phone, from: t, frames: n), at: at)
    }
    take.rec.ownerMuted = false
    guard let url = await take.stop() else { return check(false, "a file") }
    let files = [("mix", await sound(url), [Tone.host, Tone.phone]), ("own file", await voice(url, "(you)"), [Tone.host]),
                 ("phone's file", await voice(url, "Phone"), [Tone.phone])]
    for (name, s, freqs) in files {
        for f in freqs {
            let who = f == Tone.host ? "host" : "phone"
            check(s.has(f, 3.6) && s.silent(f, 4.06, 1) && s.silent(f, 6.9, 1) && s.has(f, 8.1),
                  "\(name): \(who) silent from 4 s to 8 s only (inside \(String(format: "%.3f", s.level(f, 4.06, 3.8))))")
        }
    }
}

/// `micAtStart` false: the take begins with no sound source at all.
func phoneTurnedOn(_ root: URL, at on: Double, micAtStart: Bool) async {
    let take = Take(root, hasMic: micAtStart)
    if on == 0 { take.rec.mixesPhones = true }
    take.start()
    take.run(8) { at, t, n in
        if micAtStart { take.host(Tone.host, at: at, t: t, frames: n) }
        if t >= on - 0.001 { take.phone(wave(Tone.phone, from: t, frames: n), at: at) }
    }
    guard let url = await take.stop() else { return check(false, "a file") }
    let mix = await sound(url), own = await voice(url, "Phone"), frames = await pictures(url)
    for (name, s) in [("recording", mix), ("phone's file", own)] {
        let begins = s.onset(Tone.phone, near: on)
        check(begins.map { abs($0 - on) < 0.04 } ?? false, "\(name): phone begins at \(on) s (\(begins.map { ms($0 - on) } ?? "never"))")
        check(s.has(Tone.phone, 7.5), "\(name): phone to the end")
    }
    if micAtStart { check([0.2, on + 0.5, 7.5].allSatisfy { mix.has(Tone.host, $0) }, "host all through") }
    check(abs((frames.last?.at ?? 0) - 7.9) < 0.2 && longestGap(frames) < 0.15, "picture unbroken")
}

func pause(_ root: URL) async {
    let take = Take(root, realtime: true)
    take.rec.mixesPhones = true
    take.start()
    // A click at 1 s and at 6 s of the room's time; 2 s from 3 s are paused out, so they land at 1 s and 4 s.
    let sounds: (Double, Double, Int) -> Void = { at, t, n in
        take.someoneJoins(at, t, n)
        if t >= 2.999, t < 3.019 { take.rec.pause() }
        if t >= 4.999, t < 5.019 { take.rec.resume() }
        take.host((t >= 1 && t < 1.1) || (t >= 6 && t < 6.1) ? Tone.click : Tone.host, at: at, t: t, frames: n)
        take.phone(wave(Tone.phone, from: t, frames: n), at: at)
    }
    take.run(8, sound: sounds)
    guard let url = await take.stop() else { return check(false, "a file") }
    let mix = await sound(url), host = await voice(url, "(you)"), phone = await voice(url, "Phone"), frames = await pictures(url)
    check(abs((frames.last?.at ?? 0) - 6) < 0.25, "picture lasts 6 s (\(String(format: "%.2f", frames.last?.at ?? 0)))")
    check(longestGap(frames) < 0.25, "picture has no gap (longest \(String(format: "%.2f", longestGap(frames))) s)")
    for (name, s) in [("mix", mix), ("host's file", host)] {
        for (click, frame) in [(1.0, 10), (4.0, 60)] {
            let a = s.onset(Tone.click, near: click), p = shown(frame, frames)
            check(a != nil && p != nil && abs(a! - p!) < 0.040, "\(name): click near \(click) s is \(a.flatMap { a in p.map { ms(a - $0) } } ?? "missing") from its picture")
        }
    }
    for (name, s, f) in [("mix", mix, Tone.phone), ("phone's file", phone, Tone.phone)] {
        check([2.7, 2.9, 3.05, 3.25].allSatisfy { s.has(f, $0, 0.1) }, "\(name): no hole where the pause was")
    }
}

func twoInARow(_ root: URL) async {
    var urls: [URL] = [], folders: [URL] = []
    var held: URL?
    for i in 0..<2 {
        let folder = RoomRecordingFolder.next(held: held, name: "Weekly", now: Date(), in: root)
        held = folder
        let take = Take(folder)
        take.start()
        take.run(3) { at, t, n in take.host(i == 0 ? Tone.host : Tone.mic2, at: at, t: t, frames: n) }
        folders.append(folder)
        if let url = await take.stop() { urls.append(url) }
    }
    check(urls.count == 2, "two files")
    check(folders[0] != folders[1], "own folders: \(folders.map(\.lastPathComponent))")
    print("    file names: \(urls.map(\.lastPathComponent))")
    for (i, url) in urls.enumerated() {
        let s = await sound(url), frames = await pictures(url)
        check(s.has(i == 0 ? Tone.host : Tone.mic2, 2.5) && abs((frames.last?.at ?? 0) - 2.9) < 0.2, "recording \(i + 1) is whole and its own")
    }
}

/// A microphone changed, a camera changed, and 10 s with nothing arriving (a sleep).
func changes(_ root: URL, mixed: Bool) async {
    let take = Take(root)
    take.rec.mixesPhones = mixed
    take.start()
    take.run(24) { at, t, n in
        take.pictureOn = !(t >= 6 && t < 6.5) && !(t >= 10 && t < 20)
        if t >= 6.5 { take.colour = 180 }
        take.someoneJoins(at, t, n)
        let asleep = t >= 10 && t < 20
        if t < 3 { take.host(Tone.host, at: at, t: t, frames: n) }
        else if t >= 3.4, !asleep { take.host(t >= 22 && t < 22.1 ? Tone.click : Tone.mic2, at: at, t: t, frames: n) }
    }
    guard let url = await take.stop() else { return check(false, "a file") }
    let mix = await sound(url), own = await voice(url, "(you)"), frames = await pictures(url)
    check(abs((frames.last?.at ?? 0) - 23.9) < 0.2, "picture runs to 24 s")
    for (name, s) in [("recording", mix), ("host's file", own)] {
        check(s.has(Tone.host, 2.5) && s.has(Tone.mic2, 4), "\(name): the new microphone follows the old")
        check(s.silent(Tone.mic2, 11, 8), "\(name): silent through the sleep")
        let a = s.onset(Tone.click, near: 22), p = shown(220, frames)
        check(a != nil && p != nil && abs(a! - p!) < 0.040, "\(name): after the sleep, sound is \(a.flatMap { a in p.map { ms(a - $0) } } ?? "not where the picture is") from picture")
    }
}

func diskFull(_ root: URL) async {
    let take = Take(root, realtime: true)
    var full = false
    var said: String?
    take.rec.freeBytesForTests = { full ? 100_000_000 : 50_000_000_000 }
    take.rec.onUnexpectedStop = { said = $0 }
    take.start()
    take.run(8) { at, t, n in
        take.someoneJoins(at, t, n)
        full = t >= 2
        take.host(Tone.host, at: at, t: t, frames: n)
    }
    check(!take.rec.isRecording, "it stopped itself")
    check(said?.contains("disk is almost full") == true, "it said why: \(said ?? "nothing")")
    guard let url = await take.stop() else { return check(false, "the file so far") }
    let s = await sound(url), frames = await pictures(url), last = frames.last?.at ?? 0
    check(last > 2 && last < 7.6 && s.has(Tone.host, 1) && s.has(Tone.host, last - 0.5),
          "what was recorded plays: \(String(format: "%.1f", last)) s")
    let own = await voice(url, "(you)")
    check(own.has(Tone.host, 1), "host's own file plays")
    check(TakeMarkerStore.read(in: root) == nil, "nothing left to recover")
}

func footprint() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return Double(info.phys_footprint) / 1_048_576
}

/// Two hours of made-up time, as fast as the writer takes it: a click a minute from the host, a guest all through.
func twoHours(_ root: URL) async {
    let take = Take(root)
    take.start()
    take.rec.openMeetingLane()
    let sounds: (Double, Double, Int) -> Void = { at, t, n in
        autoreleasepool {
            let click = t.truncatingRemainder(dividingBy: 60)
            take.mic(click >= 29.999 && click < 30.099 ? wave(Tone.click, from: t, frames: n) : [Float](repeating: 0, count: n), at: at)
            take.guest(7, Tone.guestA, at: at, t: t, frames: n)
        }
    }
    var memory: [Double] = []
    let began = now()
    for _ in 0..<12 { take.run(600, sound: sounds); memory.append(footprint()) }
    let dropped = take.rec.droppedFrames
    guard let url = await take.stop() else { return check(false, "a file") }
    print("    made in \(Int(now() - began)) s; memory by ten minutes (MB): \(memory.map { Int($0) })")
    check(memory.last! - memory[1] < 60, "memory flat: \(Int(memory[1])) MB at 20 min, \(Int(memory.last!)) MB at 120 min")
    let frames = await pictures(url)
    check(abs((frames.last?.at ?? 0) - 7199.9) < 0.2, "picture ends at \(String(format: "%.2f", frames.last?.at ?? 0)) s, \(dropped) dropped")
    for minute in [0, 60, 119] {
        let second = Double(minute * 60 + 30)
        let window = await sound(url, from: second - 2, length: 4)
        let a = window.onset(Tone.click, near: 2), p = shown(Int(second) * 10, frames)
        check(a != nil && p != nil && abs(second - 2 + a! - p!) < 0.040, "minute \(minute): sound is \(a.flatMap { a in p.map { ms(second - 2 + a - $0) } } ?? "missing") from picture")
    }
    for (name, part, f) in [("host's file", "(you)", Tone.click), ("guest's file", "Guest 7", Tone.guestA)] {
        guard let file = voiceFiles(url).first(where: { $0.key.contains(part) })?.value else { check(false, name); continue }
        let window = await sound(file, from: 7168, length: 4)
        let on = window.onset(f, near: 2)
        if f == Tone.click { check(on.map { abs($0 - 2) < 0.040 } ?? false, "\(name) at minute 119: \(on.map { ms($0 - 2) } ?? "missing")") }
        else { check(window.has(f, 1), "\(name) plays at minute 119") }
    }
}

/// Not a room: the everyday app's microphone-only file after 10 s with nothing. Measured, never failed.
func everydayGap(_ root: URL) async {
    let take = Take(root)
    take.rec.keepsSoundTrack = false
    take.start()
    take.run(20) { at, t, n in
        if t < 5 { take.host(Tone.host, at: at, t: t, frames: n) }
        else if t >= 15 { take.host(t < 17 || t >= 17.1 ? Tone.mic2 : Tone.click, at: at, t: t, frames: n) }
    }
    guard let url = await take.stop() else { return check(false, "a file") }
    let s = await sound(url)
    var at = 0.0
    while at < s.seconds, s.level(Tone.click, at, 0.01) < 0.1 { at += 0.002 }
    print("    measured: a click made at 17.0 s plays at \(String(format: "%.2f", at)) s")
}

// MARK: The killed process

/// Records until killed.
func recordUntilKilled(_ root: URL) {
    let take = Take(RoomRecordingFolder.next(held: nil, name: "Weekly", now: Date(), in: root), realtime: true)
    take.start()
    take.run(120) { at, t, n in
        take.someoneJoins(at, t, n)
        take.host(Tone.host, at: at, t: t, frames: n)
    }
}

func recovered(_ root: URL) async {
    let done = await CrashRecovery.run(root: root, log: { print("      log: \($0)") })
    check(done.count == 1, "recovery found it (\(done.count))")
    let found = RoomSessionsScan.scan(RoomSessionsScan.folders(in: [root]),
                                      isRecording: RoomRecordingFolder.isRecording)
    check(found.files.count == 1, "listed once (\(found.files.count))")
    guard let file = found.files.first?.file else { return }
    check(file.deletingLastPathComponent().lastPathComponent.hasPrefix("Weekly - "), "under its room: \(file.deletingLastPathComponent().lastPathComponent)")
    let s = await sound(file), frames = await pictures(file), last = frames.last?.at ?? 0
    check(last > 5 && s.has(Tone.host, 4), "it plays: \(String(format: "%.1f", last)) s of the 8 before the kill")
    let own = await voice(file, "(you)")
    check(own.has(Tone.host, 4), "host's own file plays")
    let again = await CrashRecovery.run(root: root, log: { _ in })
    check(again.isEmpty, "a second launch finds nothing more")
}

// MARK: Run

let arguments = CommandLine.arguments
guard arguments.count >= 3 else { fatalError("usage: record-proof <folder> <case>") }
let root = URL(fileURLWithPath: arguments[1])
try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
let began = now()
switch arguments[2] {
case "host": await hostOnly(root)
case "guests": await guests(root)
case "guests-live": await guests(root, realtime: true)
case "mute": await mute(root)
case "phone-before": await phoneTurnedOn(root, at: 0, micAtStart: true)
case "phone-middle": await phoneTurnedOn(root, at: 3, micAtStart: true)
case "phone-nosound": await phoneTurnedOn(root, at: 3, micAtStart: false)
case "pause": await pause(root)
case "twice": await twoInARow(root)
case "changes": await changes(root, mixed: false)
case "changes-mixed": await changes(root, mixed: true)
case "everyday-gap": await everydayGap(root)
case "disk": await diskFull(root)
case "hours": await twoHours(root)
case "crash-record": recordUntilKilled(root)
case "crash-recover": await recovered(root)
default: fatalError("no such case")
}
print("    (\(String(format: "%.1f", now() - began)) s)")
exit(failures.isEmpty ? 0 : 1)
