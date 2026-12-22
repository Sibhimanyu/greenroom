//
//  LabLog.swift
//
//  Lab's diagnostics file, for finding where talk or Listen breaks on real Macs:
//  ~/Library/Application Support/Greenroom Lab/lab.log, one line per event, rotated at 1 MB (one old file, lab.log.1).
//  `LabTally` keeps per-packet counts cheap: they are written at most once a second.
//
import CoreAudio
import Foundation

enum LabLog {
    static let limit = 1_000_000
    private static let queue = DispatchQueue(label: "greenroom.lab.log", qos: .utility)
    // Under XCTest the file goes to a temporary folder, never the person's own.
    private static var directory = NSClassFromString("XCTestCase") != nil
        ? FileManager.default.temporaryDirectory.appendingPathComponent("lab-log-tests") : LabIdentity.supportDirectory()
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static var file: URL { queue.sync { directory.appendingPathComponent("lab.log") } }

    /// For tests.
    static func use(directory new: URL) { queue.sync { directory = new } }

    static func log(_ message: String) {
        let now = Date()
        queue.async {
            let url = directory.appendingPathComponent("lab.log")
            let files = FileManager.default
            try? files.createDirectory(at: directory, withIntermediateDirectories: true)
            if let size = (try? files.attributesOfItem(atPath: url.path))?[.size] as? Int, size > limit {
                let old = directory.appendingPathComponent("lab.log.1")
                try? files.removeItem(at: old)
                try? files.moveItem(at: url, to: old)
            }
            let line = Data("\(stamp.string(from: now)) \(message)\n".utf8)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
            } else {
                try? line.write(to: url)
            }
        }
    }

    /// Waits for what was logged to be on disk (tests).
    static func flush() { queue.sync {} }

    /// The name of the Mac's default output, for the playback lines.
    static func outputDeviceName() -> String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != 0 else { return "none" }
        address.mSelector = kAudioObjectPropertyName
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return "unknown" }
        return name.takeRetainedValue() as String
    }
}

/// Counts that are logged together, at most once a second: "talk encode: packets=50".
final class LabTally: @unchecked Sendable {
    private let label: String
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private var since = DispatchTime.now().uptimeNanoseconds

    init(_ label: String) { self.label = label }

    func add(_ key: String, _ n: Int = 1) {
        lock.lock()
        counts[key, default: 0] += n
        let due = DispatchTime.now().uptimeNanoseconds - since >= 1_000_000_000
        lock.unlock()
        if due { flush() }
    }

    func flush() {
        lock.lock()
        let line = counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        counts = [:]; since = DispatchTime.now().uptimeNanoseconds
        lock.unlock()
        if !line.isEmpty { LabLog.log("\(label): \(line)") }
    }
}
