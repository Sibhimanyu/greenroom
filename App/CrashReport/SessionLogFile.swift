//
//  SessionLogFile.swift
//  Greenroom
//
//  The file behind `session.log`: kept open, one stamp formatter. A line is stamped and written before `write`
//  returns, so a crash keeps every line already logged, and lines are in the file in the order of their times.
//  Safe from every thread. Past `limit` the file becomes `session.old.log` (the one old file kept) and a new one
//  starts (Rooms only). Foundation only, so the tests compile it.
//

import Foundation

final class SessionLogFile: @unchecked Sendable {
    static let shared = SessionLogFile(url: AppIdentity.logURL("session.log"), limit: limit(rooms: RoomsSurface.isOn))

    let url: URL
    let old: URL
    private let limit: Int
    private let lock = NSLock()
    private let stamp = ISO8601DateFormatter()
    private var descriptor: Int32 = -1

    /// Turning the file over is the Rooms app's: the everyday Greenroom's session.log only grows, as it always has.
    static func limit(rooms: Bool) -> Int { rooms ? 5 * 1024 * 1024 : .max }

    init(url: URL, limit: Int = 5 * 1024 * 1024) {
        self.url = url
        old = url.deletingPathExtension().appendingPathExtension("old").appendingPathExtension(url.pathExtension)
        self.limit = limit
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    deinit { close() }

    func write(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        var line = "\(stamp.string(from: Date())) \(message)\n"
        // Looked at by name each time: a file that was deleted, or moved by another copy of the app, is not
        // written into any more.
        var named = stat(), held = stat()
        let there = stat(url.path, &named) == 0
        if descriptor >= 0, !there || fstat(descriptor, &held) != 0 || held.st_ino != named.st_ino || held.st_dev != named.st_dev {
            close()
        }
        if there, named.st_size > 0, Int(named.st_size) + line.utf8.count > limit, rename(url.path, old.path) == 0 {
            close()
        }
        if descriptor < 0 { open() }
        guard descriptor >= 0 else { return }
        line.withUTF8 { bytes in
            var done = 0
            while done < bytes.count, let base = bytes.baseAddress {
                let wrote = Darwin.write(descriptor, base + done, bytes.count - done)
                if wrote > 0 { done += wrote } else if errno != EINTR { return }
            }
        }
    }

    private func open() {
        let flags = O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC
        descriptor = Darwin.open(url.path, flags, 0o644)
        if descriptor < 0, errno == ENOENT {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            descriptor = Darwin.open(url.path, flags, 0o644)
        }
    }

    private func close() {
        if descriptor >= 0 { Darwin.close(descriptor) }
        descriptor = -1
    }
}
