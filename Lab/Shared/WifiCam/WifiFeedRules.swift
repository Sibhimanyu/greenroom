//
//  WifiFeedRules.swift
//  Greenroom
//
//  The live feed from a phone (docs/specs/studio-recording.md, R50): the pure decisions the server and the decoder
//  make while pictures are coming in. When the Mac lets go of a quiet socket, whether a new "config" rebuilds the
//  decoder, which frames are too old to show, and the one status line every 10 s. Foundation only; the tests compile
//  this file as it is. Also holds `WifiCamLog`, the sink for the "Wifi camera:" lines in the session log.
//

import Foundation

/// Where the "Wifi camera:" lines go: the coordinator points this at its session log.
enum WifiCamLog {
    static var sink: ((String) -> Void)?
    static func line(_ s: String) { sink?(s) }
}

enum WifiFeedRules {

    // MARK: Keepalive (R50.3)

    /// The Mac pings the socket this often; a browser answers at the protocol level even when its page is busy or
    /// throttled, so a slow picture is never mistaken for a dead socket.
    static let pingInterval: Double = 2
    /// Quiet seconds (no frame, text or pong of any kind) before the Mac lets go of a socket.
    static let silenceLimit: Double = WifiDeviceRules.silenceLimit
    /// A page that said it went to the background is let go later (the system may freeze it, but not the socket).
    static let awaySilenceLimit: Double = WifiDeviceRules.awaySilenceLimit
    static func silenceLimit(away: Bool) -> Double { away ? awaySilenceLimit : silenceLimit }
    static func isDead(silentFor: Double, away: Bool) -> Bool { silentFor > silenceLimit(away: away) }

    // MARK: Config changes (R50.2)

    enum ConfigAction: Equatable {
        /// The same config again (a page repeats it with its hello): keep the session, do nothing.
        case keep
        /// Build a decoder session. `from` is the previous picture size, nil for the first config.
        case rebuild(from: Size?, to: Size)
    }

    struct Size: Equatable, CustomStringConvertible {
        var width: Int
        var height: Int
        var isPortrait: Bool { height > width }
        var description: String { "\(width)\u{00D7}\(height)" }
    }

    static func configAction(current: WifiCamWire.Config?, new: WifiCamWire.Config) -> ConfigAction {
        if let current, current == new { return .keep }
        return .rebuild(from: current.map { Size(width: $0.width, height: $0.height) }, to: Size(width: new.width, height: new.height))
    }

    /// The log line for a rebuild: "config h264 1920×1080 (was 1080×1920, turned)".
    static func configLine(_ cfg: WifiCamWire.Config, from: Size?) -> String {
        let to = Size(width: cfg.width, height: cfg.height)
        guard let from else { return "config \(cfg.codec) \(to)" }
        let how = from == to ? "same size, new parameters" : (from.isPortrait != to.isPortrait ? "turned" : "resized")
        return "config \(cfg.codec) \(to) (was \(from), \(how))"
    }

    // MARK: Which frames are shown (R50.3)

    /// A frame this much later than the phone's best case is dropped, not shown late.
    static let maxLateness: Double = 0.3
    /// More waiting frames than this and delta frames are dropped until the next key frame.
    static let maxPending = 6

    enum Verdict: Equatable {
        case decode
        /// Dropped: a key frame has to be asked for (the picture after it would not decode).
        case dropAndAskKey(Reason)
        /// Dropped: already waiting for a key frame.
        case dropWaiting
    }
    enum Reason: String, Equatable { case late, backlog }

    /// Decides per frame. The phone's clock is not the Mac's, so lateness is measured against the smallest
    /// (arrival - capture time) seen so far, which creeps up slowly so two drifting clocks do not look like lateness.
    struct Gate {
        private var base: Double?
        private var waitingForKey = true
        private(set) var drops = 0
        static let creepPerFrame: Double = 0.00002

        /// A new session or a new config: forget the clock offset and wait for a key frame.
        mutating func reset() { base = nil; waitingForKey = true }

        mutating func admit(isKey: Bool, phoneMicros: UInt64, arrival: Double, pending: Int) -> Verdict {
            let offset = arrival - Double(phoneMicros) / 1_000_000
            base = min(base.map { $0 + Self.creepPerFrame } ?? offset, offset)
            let lateness = offset - (base ?? offset)
            if isKey {
                waitingForKey = false     // a key frame re-syncs everything, even a slightly late one
                return .decode
            }
            if waitingForKey { return .dropWaiting }
            if lateness > WifiFeedRules.maxLateness { return drop(.late) }
            if pending > WifiFeedRules.maxPending { return drop(.backlog) }
            return .decode
        }

        /// The decoder failed: nothing decodes until the next key frame.
        mutating func needKey() { waitingForKey = true }

        private mutating func drop(_ why: Reason) -> Verdict { waitingForKey = true; drops += 1; return .dropAndAskKey(why) }
    }

    // MARK: Status line every 10 s (R50.1)

    /// Counts what arrived and says it once every `period` seconds: "feed 29.8 fps, 2310 kbps, 0 gaps, 1 dropped".
    struct Stats {
        static let period: Double = 10
        static let gapThreshold: Double = 0.5
        private var windowStart: Double?
        private var frames = 0, bytes = 0, gaps = 0, dropped = 0
        private var longestGap: Double = 0
        private var lastFrame: Double?

        /// Returns the length of a gap when this frame ended one (so it can be logged as it happens).
        @discardableResult
        mutating func record(bytes n: Int, at now: Double) -> Double? {
            if windowStart == nil { windowStart = now }
            frames += 1; bytes += n
            defer { lastFrame = now }
            guard let last = lastFrame, now - last > Self.gapThreshold else { return nil }
            gaps += 1; longestGap = max(longestGap, now - last)
            return now - last
        }

        mutating func recordDrop() { dropped += 1 }

        /// The line when the window is over, else nil. Starts the next window.
        mutating func report(now: Double) -> String? {
            guard let start = windowStart, now - start >= Self.period else { return nil }
            let secs = now - start
            let line = String(format: "feed %.1f fps, %d kbps, %d gaps (longest %.1f s), %d dropped",
                              Double(frames) / secs, Int(Double(bytes) * 8 / secs / 1000), gaps, longestGap, dropped)
            let quiet = frames == 0
            windowStart = now; frames = 0; bytes = 0; gaps = 0; dropped = 0; longestGap = 0
            return quiet ? nil : line
        }

        mutating func reset() { self = Stats() }
    }

    // MARK: The page is the right build (R51.1)

    /// A short fingerprint of the page's files (FNV-1a over the bytes, 16 hex digits). The Mac tells it to the page in
    /// the welcome and serves `/cam.js?v=<it>`; a page whose own fingerprint differs reloads itself once.
    static func pageVersion(of parts: [Data]) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for part in parts {
            for b in part { h = (h ^ UInt64(b)) &* 0x100000001b3 }
            h = (h ^ 0xff) &* 0x100000001b3          // a separator, so ("ab","c") differs from ("a","bc")
        }
        return String(format: "%016llx", h)
    }

    /// A page that reports nothing (an older build) or something else is old.
    static func pageIsOld(reported: String?, current: String) -> Bool { reported != current }

    static func oldPageLine(reported: String?) -> String {
        "phone page is old (\(reported ?? "no version")), asked it to reload"
    }

    // MARK: A feed that went quiet (R51.2)

    /// No picture for this long from a page that is not in the background: the Mac asks for a key frame and a restart.
    static let stallAfter: Double = 3
    /// ... and asks again no sooner than this.
    static let restartGap: Double = 4

    /// `silentFor`: seconds since the last frame (or since the hello, when the feed has not started yet).
    static func shouldRestart(silentFor: Double, away: Bool, sinceLastRestart: Double?) -> Bool {
        guard !away, silentFor > stallAfter else { return false }
        return sinceLastRestart.map { $0 > restartGap } ?? true
    }

    // MARK: Words for a close (R50.1)

    /// "code 1006 (no reason)" / "code 1000 \"stopped by the phone\"".
    static func closeLine(code: UInt16?, reason: String) -> String {
        let c = code.map { "code \($0)" } ?? "no code"
        return reason.isEmpty ? "\(c) (no reason)" : "\(c) \"\(reason)\""
    }
}
