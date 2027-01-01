//
//  PresenterSoundRules.swift
//  Greenroom Rooms
//
//  The presenter's computer sound (plans/rooms/briefs/day-27-presenter-sound.md), the pure parts: what their page says
//  about it, how the answer asks for stereo, and whether that sound has the call in it. The last one matters most: a
//  presenter who is also in the call on that laptop sends everybody's voices back with their slides.
//

import Accelerate
import Foundation

enum PresenterSoundRules {
    /// A laptop that sends sound but is not on the stage feeds the speakers nothing; their engine, which would go on
    /// rendering silence, is let go after this long and made again at the next block.
    static let earsIdleAfter = 3.0

    static func earsIdle(lastBlock: Double?, now: Double) -> Bool {
        lastBlock.map { now - $0 > earsIdleAfter } ?? false
    }

    /// `{"type":"sound","on":true,"has":true}` on `control`. Nil: another message.
    static func parse(_ text: String) -> (has: Bool, on: Bool)? {
        guard let said = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              said["type"] as? String == "sound" else { return nil }
        let has = said["has"] as? Bool ?? false
        return (has, has && (said["on"] as? Bool ?? false))
    }

    /// The answer with Opus asked for in stereo at a music rate. WebRTC decodes one channel unless the answer says so.
    static func stereo(sdp: String) -> String {
        let end = sdp.contains("\r\n") ? "\r\n" : "\n"
        var lines = sdp.components(separatedBy: end)
        let opus = lines.compactMap { line -> String? in
            guard line.hasPrefix("a=rtpmap:"), line.lowercased().contains(" opus/48000") else { return nil }
            return line.dropFirst("a=rtpmap:".count).split(separator: " ").first.map(String.init)
        }
        for type in Set(opus) {
            let wanted = ["stereo=1", "sprop-stereo=1", "maxaveragebitrate=128000"]
            var found = false
            for i in lines.indices where lines[i].hasPrefix("a=fmtp:\(type) ") {
                found = true
                let have = lines[i].dropFirst("a=fmtp:\(type) ".count).split(separator: ";").map(String.init)
                let keys = Set(wanted.map { $0.prefix(while: { $0 != "=" }) })
                lines[i] = "a=fmtp:\(type) " + (have.filter { !keys.contains($0.prefix(while: { $0 != "=" })) } + wanted).joined(separator: ";")
            }
            if !found, let at = lines.firstIndex(where: { $0.hasPrefix("a=rtpmap:\(type) ") }) {
                lines.insert("a=fmtp:\(type) " + wanted.joined(separator: ";"), at: at + 1)
            }
        }
        return lines.joined(separator: end)
    }

    static func echoWords(_ name: String) -> String {
        "\(name.isEmpty ? "Presenter" : name)\u{2019}s computer sound has the call in it, so it is muted."
    }

    /// "Priya, computer sound": the recording's track. Cut so the last two words stay (a file name holds 40 characters).
    static func trackName(_ name: String) -> String {
        let who = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(String((who.isEmpty ? "Presenter" : who).prefix(24))), computer sound"
    }
}

/// Is the call in the sound a laptop sends? The sound is compared with what the call plays, a second at a time: the same
/// wave shape, later by the same delay (up to 1.5 s), several times running. Loudness does not matter, and another
/// sound over it only lowers the likeness. It is compared with these, each with its own shortest delay:
///
/// - the call, and the guests who came by link (everyone else), from 50 ms;
/// - your own voice, only from 300 ms. Your microphone also hears the laptop's speakers, about 0.1 to 0.2 s before
///   the same sound arrives from that laptop, and that must never read as an echo. A voice that went to the call and
///   back takes longer.
///
/// Never by name, and never on silence.
struct PresenterEchoDetector {
    enum Heard: Int, CaseIterable { case call, own, guests }
    enum Verdict: Equatable { case echo, clean }

    static let rate = 2_000.0
    private static let window = 2_000          // 1 s
    private static let step = 1_000            // a look every 0.5 s
    private static let longest = 3_000         // 1.5 s
    private static let after = 1_000           // 0.5 s: delays the other way, to tell them apart
    static let alike: Float = 0.35
    static let veryAlike: Float = 0.6
    /// Delays this close are one delay.
    private static let sameDelay = 0.08
    /// Under this a second of sound is silence (about -50 dBFS).
    private static let quiet: Float = 0.003

    static func shortest(_ heard: Heard) -> Double { heard == .own ? 0.3 : 0.05 }

    private struct Ring {
        static let size = 12_000               // 6 s
        var samples = [Float](repeating: 0, count: size)
        var end = 0
        var started = false

        mutating func write(_ new: [Float], at index: Int) {
            var at = index
            // A stamp a little off where the last block ended is the same stream carrying on.
            if started && abs(at - end) < 100 { at = end }
            if !started || at - end > Self.size || end - at > Self.size {
                samples = [Float](repeating: 0, count: Self.size)
                started = true
                end = at
            }
            while end < at { samples[Self.wrap(end)] = 0; end += 1 }
            for (i, v) in new.enumerated() { samples[Self.wrap(at + i)] = v }
            end = max(end, at + new.count)
        }

        static func wrap(_ i: Int) -> Int { ((i % size) + size) % size }

        func read(_ from: Int, _ count: Int) -> [Float] {
            var out = [Float](repeating: 0, count: count)
            guard started else { return out }
            let low = max(from, end - Self.size), high = min(from + count, end)
            var i = low
            while i < high { out[i - from] = samples[Self.wrap(i)]; i += 1 }
            return out
        }
    }

    private var sent = Ring()
    private var heard = [Ring](repeating: Ring(), count: Heard.allCases.count)
    /// The last looks, newest last: the delay and likeness where alike, nil where not. Each of the three on its own.
    private var looks = [[(delay: Double, alike: Float)?]](repeating: [], count: Heard.allCases.count)
    private var looked: Int?

    /// Interleaved stereo at 48 kHz down to mono at 2 kHz: the mean of each 24 frames.
    static func down(_ stereo: [Float]) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(stereo.count / 48 + 1)
        var at = 0
        while at + 48 <= stereo.count {
            var sum: Float = 0
            for i in at..<at + 48 { sum += stereo[i] }
            out.append(sum.isFinite ? sum / 48 : 0)
            at += 48
        }
        return out
    }

    private static func index(_ time: Double) -> Int { Int((time * rate).rounded()) }

    /// What the call, or your microphone, played or heard at `time` (host seconds).
    mutating func hear(_ kind: Heard, _ stereo: [Float], at time: Double) {
        heard[kind.rawValue].write(Self.down(stereo), at: Self.index(time))
    }

    /// The laptop's sound. A verdict when a look was due and there was something on both sides to compare.
    mutating func sent(_ stereo: [Float], at time: Double) -> Verdict? {
        sent.write(Self.down(stereo), at: Self.index(time))
        guard let last = looked else { looked = sent.end; return nil }
        guard sent.end - last >= Self.step || sent.end < last else { return nil }
        looked = sent.end
        return look()
    }

    private mutating func look() -> Verdict? {
        let start = sent.end - Self.after - Self.window
        let ours = sent.read(start, Self.window)
        var energy: Float = 0
        vDSP_svesq(ours, 1, &energy, vDSP_Length(Self.window))
        guard energy > Self.quiet * Self.quiet * Float(Self.window) else { return nil }
        var compared = false
        for kind in Heard.allCases {
            guard let best = Self.best(ours, energy, in: heard[kind.rawValue].read(start - Self.longest, Self.window + Self.longest + Self.after)) else { continue }
            compared = true
            let hit = best.alike >= Self.alike && best.delay >= Self.shortest(kind)
            looks[kind.rawValue] = Array((looks[kind.rawValue] + [hit ? best : nil]).suffix(5))
            if Self.isEcho(looks[kind.rawValue]) { return .echo }
        }
        guard compared else { return nil }
        // Clean once the last three looks of none of them found anything.
        let clean = looks.allSatisfy { $0.suffix(3).allSatisfy { $0 == nil } } && looks.contains { $0.count >= 3 }
        return clean ? .clean : nil
    }

    private static func isEcho(_ looks: [(delay: Double, alike: Float)?]) -> Bool {
        let hits = looks.compactMap { $0 }
        return hits.contains { hit in
            let same = hits.filter { abs($0.delay - hit.delay) <= sameDelay }
            return same.count >= 3 || same.filter { $0.alike >= veryAlike }.count >= 2
        }
    }

    /// The delay at which `ours` is most like `theirs`, which starts 1.5 s before it. Nil when theirs is silent.
    private static func best(_ ours: [Float], _ energy: Float, in theirs: [Float]) -> (delay: Double, alike: Float)? {
        let lags = longest + after + 1
        let padded = theirs + [0]
        var products = [Float](repeating: 0, count: lags)
        vDSP_conv(padded, 1, ours, 1, &products, 1, vDSP_Length(lags), vDSP_Length(window))
        var sum = 0.0
        for i in 0..<window { sum += Double(theirs[i]) * Double(theirs[i]) }
        let floor = Double(quiet * quiet) * Double(window)
        var found: (delay: Double, alike: Float)?
        for lag in 0..<lags {
            if lag > 0 {
                let old = Double(theirs[lag - 1]), new = Double(theirs[lag + window - 1])
                sum += new * new - old * old
            }
            guard sum > floor else { continue }
            let alike = Float(Double(abs(products[lag])) / (Double(energy) * sum).squareRoot())
            if alike > (found?.alike ?? -1) { found = (Double(longest - lag) / rate, alike) }
        }
        return found
    }
}

/// The pulled blocks on their way from the pulling thread to the reading queue: 10 ms each, stereo 16-bit, in room made
/// once (the pulling thread allocates nothing). Each is stamped by counting blocks, not by when the thread woke: a late
/// wake would leave a hole or an overlap in the recording. The count leans towards the clock a little at a time, and
/// starts again after a real break.
final class PresenterSoundRing: @unchecked Sendable {
    static let frames = 480
    static let slots = 32
    /// Further than this from the clock, the pulling had stopped: the count starts again.
    static let lost = 0.2

    private let lock = NSLock()
    private let ring = UnsafeMutablePointer<Int16>.allocate(capacity: frames * 2 * slots)
    private var times = [Double](repeating: 0, count: slots)
    private var written = 0, read = 0
    private var next = -Double.infinity

    init() { ring.initialize(repeating: 0, count: Self.frames * 2 * Self.slots) }
    deinit { ring.deallocate() }

    /// `frames` stereo frames, pulled at `now` host seconds.
    func write(_ block: UnsafePointer<Int16>, now: Double) {
        lock.lock(); defer { lock.unlock() }
        if abs(now - next) > Self.lost { next = now } else { next += (now - next) * 0.01 }
        let at = written % Self.slots
        (ring + at * Self.frames * 2).update(from: block, count: Self.frames * 2)
        times[at] = next
        next += Double(Self.frames) / 48_000
        written += 1
    }

    /// The oldest block not yet read; nil: none. A reader more than the ring behind loses the oldest.
    func take() -> (samples: [Float], time: Double)? {
        lock.lock(); defer { lock.unlock() }
        guard read < written else { return nil }
        if written - read > Self.slots { read = written - Self.slots }
        let at = read % Self.slots
        let start = ring + at * Self.frames * 2
        var samples = [Float](repeating: 0, count: Self.frames * 2)
        for i in samples.indices { samples[i] = Float(start[i]) / 32_768 }
        read += 1
        return (samples, times[at])
    }
}
