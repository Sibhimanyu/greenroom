//
//  LabWords.swift
//
//  The words both apps use (docs/specs/lab-words.md; the website keeps them in lab-rules.js). LabWordsTests holds
//  every row of that table against what the Mac says.
//
import Foundation

/// A laptop's recordings that have not been uploaded yet.
struct LabWaiting: Codable, Equatable {
    var count: Int
    var bytes: Double
}

enum LabWords {
    /// Without its last full stop: most places go on after it.
    static func asleep(_ name: String) -> String { "\(name) is asleep. Open its lid or press a key" }
    static func locked(_ name: String) -> String { "\(name) is locked. Someone there has to unlock it." }
    static func screenOff(_ name: String) -> String { "\(name)\u{2019}s screen is off." }
    static let onBattery = "On battery. Plug it in to keep it online."
    /// "trying" or "failed" (the server's `waking`), else nothing.
    static func waking(_ name: String, _ state: String?) -> String {
        switch state {
        case "trying": return "Trying to wake \(name)\u{2026}"
        case "failed": return "Nothing happened. The wake signal often does not get through on Wi-Fi. Open its lid or press a key."
        default: return ""
        }
    }
    static let windowsReach = "A Windows laptop stays on when plugged in. Its screen cannot be turned on from here, and it sets no wake-up before a booking."
    static let unsignedUpdate = "This update is not signed by Greenroom Lab, so it was not installed."
    /// From this much free, a laptop says how little is left.
    static let lowDiskFrom = 10e9
    private static func gigabytes(_ bytes: Double) -> String { (bytes >= 1e9 ? String(Int(bytes / 1e9)) : "under 1") + " GB" }
    static func left(_ bytes: Double) -> String { gigabytes(bytes) + " left" }
    static func lowDisk(_ name: String, freeBytes: Double) -> String { "\(name) has \(left(freeBytes))." }
    /// The recordings still on a laptop (CR33); "" for none.
    static func waitingUpload(_ waiting: LabWaiting?) -> String {
        guard let waiting, waiting.count >= 1 else { return "" }
        return (waiting.count == 1 ? "1 recording is" : "\(waiting.count) recordings are") + " waiting to upload (\(gigabytes(waiting.bytes)))."
    }
    /// macOS's own names for the permissions, by the server's key.
    static let permissions = [("screen", "Screen Recording"), ("camera", "Camera"), ("mic", "Microphone"),
                              ("accessibility", "Accessibility"), ("input", "Input Monitoring")]
    static func permission(_ key: String) -> String { permissions.first { $0.0 == key }?.1 ?? "" }
    static func endsSoon(_ name: String, minutes: Int) -> String { "The booking of \(name) ends in \(minutes) minutes." }
    /// What an online laptop says of itself that somebody should know.
    static func reach(_ name: String, locked isLocked: Bool?, screenOff isOff: Bool?, onBattery battery: Bool?) -> [String] {
        [isLocked == true ? locked(name) : nil, isOff == true ? screenOff(name) : nil, battery == true ? onBattery : nil].compactMap { $0 }
    }
}
