//
//  HelperControlRules.swift
//
//  The pure rules of the machine controls: what a command may carry, how typed text becomes events, when a
//  change in `device.info` is worth saying, which files "empty Downloads" moves. The service checks commands too
//  (src/control.rs); these are the helper's own checks, so it never acts on something odd.
//
import Foundation

enum ControlRules {
    static let maxTypeCharacters = 4000
    static let maxClipboardBytes = 64 * 1024
    static let quitTimeout = 5.0
    static let quitPoll = 0.1
    static let infoPollSeconds = 5.0

    static func isWebURL(_ s: String) -> Bool {
        let lower = s.lowercased()
        guard s.utf8.count <= 2048, lower.hasPrefix("http://") || lower.hasPrefix("https://"),
              !s.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              let url = URL(string: s), url.host?.isEmpty == false else { return false }
        return true
    }

    static func isBundleID(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 255 && s.utf8.allSatisfy {
            (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || $0 == 0x2E || $0 == 0x2D || $0 == 0x5F
        }
    }

    /// Why a preset cannot be run, or nil.
    static func presetProblem(_ p: PreparePreset) -> String? {
        for level in [p.volume, p.brightness].compactMap({ $0 }) where !(level.isFinite && (0...1).contains(level)) { return "volume and brightness must be within 0 and 1" }
        if let u = p.openURL, !isWebURL(u) { return "open_url must be an http or https address" }
        if let b = p.openApp, !isBundleID(b) { return "open_app is not a bundle identifier" }
        if let keep = p.keep, keep.count > 50 || !keep.allSatisfy(isBundleID) { return "keep holds up to 50 bundle identifiers" }
        return nil
    }
}

/// Text typed on the tester's Mac: runs of characters (sent as characters, so keyboard layouts do not matter), with
/// Return and Tab as the real keys.
enum TypingRules {
    enum Segment: Equatable { case text(String), returnKey, tab }

    /// A CGEvent carries about 20 UTF-16 units; a character (an emoji) is never split.
    static let chunkUnits = 20

    static func segments(_ s: String) -> [Segment] {
        var out: [Segment] = []
        var run = ""
        func flush() { if !run.isEmpty { out.append(.text(run)); run = "" } }
        for ch in s {
            switch ch {
            case "\n", "\r\n", "\r": flush(); out.append(.returnKey)
            case "\t": flush(); out.append(.tab)
            default:
                if ch.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { continue }   // other control characters are not typed
                if !run.isEmpty, run.utf16.count + String(ch).utf16.count > chunkUnits { flush() }
                run.append(ch)
            }
        }
        flush()
        return out
    }
}

enum InfoRules {
    /// Signal strength wobbles and free space creeps: only a real move is sent.
    static func changed(from last: SystemDetails?, to new: SystemDetails) -> Bool {
        guard var old = last else { return true }
        var fresh = new
        if let a = old.wifi, let b = fresh.wifi, a.ssid == b.ssid,
           near(a.rssiDBm, b.rssiDBm, 5), near(a.noiseDBm, b.noiseDBm, 5), near(a.txRateMbps, b.txRateMbps, max(20, (a.txRateMbps ?? 0) / 4)) {
            old.wifi = nil; fresh.wifi = nil
        }
        if let a = old.diskFreeBytes, let b = fresh.diskFreeBytes, (a > b ? a - b : b - a) < 500_000_000 {
            old.diskFreeBytes = nil; fresh.diskFreeBytes = nil
        }
        return old != fresh
    }

    private static func near(_ a: Int?, _ b: Int?, _ tolerance: Int) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): abs(a - b) < tolerance
        default: false
        }
    }
}

/// "Empty Downloads" moves what is there into a dated folder inside Downloads. Nothing is deleted.
enum DownloadsRules {
    static let prefix = "Before test "

    static func folderName(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd h.mm.ss a"        // 12-hour, as every time a person reads
        return prefix + f.string(from: date)
    }

    /// Hidden files, earlier dated folders and downloads still in progress stay where they are.
    static func shouldMove(_ name: String) -> Bool {
        let lower = name.lowercased()
        return !name.hasPrefix(".") && !name.hasPrefix(prefix) && ![".download", ".crdownload", ".part", ".partial"].contains(where: lower.hasSuffix)
    }
}
