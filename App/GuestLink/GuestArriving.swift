//
//  GuestArriving.swift
//  Greenroom Rooms
//
//  Whether a direct guest's sound and picture are still arriving, from the packets the connection counts. Someone
//  who is only quiet still sends packets, so quiet is never taken for stopped.
//

import Foundation

struct GuestArriving: Equatable {
    static let seconds: TimeInterval = 5

    private struct Track: Equatable {
        var count: Int
        var at: TimeInterval
    }

    private var sound: Track?
    private var picture: Track?
    private(set) var soundStopped = false
    private(set) var pictureStopped = false

    /// A count is nil when there is nothing to expect: muted, camera off, or nothing measured. That forgets what
    /// came before, so turning it back on starts again.
    mutating func look(sound soundCount: Int?, picture pictureCount: Int?, now: TimeInterval) {
        soundStopped = Self.stopped(&sound, soundCount, now)
        pictureStopped = Self.stopped(&picture, pictureCount, now)
    }

    private static func stopped(_ track: inout Track?, _ count: Int?, _ now: TimeInterval) -> Bool {
        // Nothing has ever arrived: not something that stopped.
        guard let count, count > 0 else { track = nil; return false }
        if let last = track, last.count == count { return now - last.at >= seconds }
        track = Track(count: count, at: now)
        return false
    }

    static func words(_ guests: [(name: String, sound: Bool, picture: Bool)]) -> String? {
        let gone = guests.filter { $0.sound || $0.picture }
        guard let first = gone.first else { return nil }
        let sound = gone.contains(where: \.sound), picture = gone.contains(where: \.picture)
        let what = sound && picture ? "sound and picture have" : sound ? "sound has" : "picture has"
        return gone.count == 1 ? "\(first.name)\u{2019}s \(what) stopped."
            : "\(gone.count) participants\u{2019} \(what) stopped."
    }
}
