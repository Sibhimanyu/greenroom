//
//  ClipRing.swift
//  Greenroom
//
//  The last few minutes of the class, as encoded segments held in memory.
//
//  Memory and not disk on purpose, as the clip buffer always was: a teacher
//  who chose not to record a class of children should end that class with
//  nothing written down, and a buffer only becomes a file when a clip
//  shortcut is pressed. Five minutes at 6 Mbps plus audio is about 230 MB.
//
//  The writer cuts a segment at the first keyframe after its interval, so every
//  segment starts on a keyframe and can begin a file. An initialisation segment
//  plus any run of consecutive media segments, concatenated byte for byte, is
//  a valid fragmented MP4: "joined losslessly" costs nothing but a file write.
//

import AVFoundation
import Foundation

final class ClipRing: NSObject, AVAssetWriterDelegate {
    struct Segment {
        let data: Data
        let duration: Double
    }

    private let lock = NSLock()
    private var initialization: Data?
    private var segments: [Segment] = []
    private var received = 0
    private var receivedLength = 0.0
    private let window: Double
    private let fallbackDuration: Double

    init(window: TimeInterval, segmentInterval: TimeInterval) {
        self.window = window
        self.fallbackDuration = segmentInterval
    }

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData segmentData: Data,
                     segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
        lock.lock(); defer { lock.unlock() }
        switch segmentType {
        case .initialization:
            initialization = segmentData
        case .separable:
            let reported = segmentReport?.trackReports
                .first(where: { $0.mediaType == .video })?.duration.seconds
            let duration = (reported?.isFinite == true && reported! > 0) ? reported! : fallbackDuration
            segments.append(Segment(data: segmentData, duration: duration))
            received += 1
            receivedLength += duration
            // Keep the window, plus enough that the oldest kept segment still
            // reaches back to it.
            var total = segments.reduce(0) { $0 + $1.duration }
            while let first = segments.first, total - first.duration >= window {
                total -= first.duration
                segments.removeFirst()
            }
        @unknown default:
            break
        }
    }

    /// How many media segments have ever arrived; lets a caller wait for a flush.
    var receivedCount: Int { lock.lock(); defer { lock.unlock() }; return received }

    /// Everything that has arrived since the last `reset`, the parts since forgotten included: where the newest ends.
    var receivedSeconds: Double { lock.lock(); defer { lock.unlock() }; return receivedLength }

    /// What is held takes this much memory.
    var bufferedBytes: Int {
        lock.lock(); defer { lock.unlock() }
        return segments.reduce(initialization?.count ?? 0) { $0 + $1.data.count }
    }

    var bufferedSeconds: Double {
        lock.lock(); defer { lock.unlock() }
        return segments.reduce(0) { $0 + $1.duration }
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        initialization = nil; segments = []; receivedLength = 0
    }

    /// The newest segments covering at least `seconds` (or all there are),
    /// with the initialisation segment, written to `url`. Returns the length
    /// of what was written.
    func write(lastSeconds seconds: Double, to url: URL) throws -> Double {
        try newest(seconds).write(to: url)
    }

    /// What `write` would write, held by itself: emptying the buffer does not take it.
    struct Held {
        let head: Data?
        let segments: [Segment]
        let seconds: Double
        /// `receivedSeconds` as it was taken.
        let end: Double

        func write(to url: URL) throws -> Double {
            guard let head, !segments.isEmpty else { throw RecorderError.nothingBuffered }
            try? FileManager.default.removeItem(at: url)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.write(contentsOf: head)
            for segment in segments { try handle.write(contentsOf: segment.data) }
            return seconds
        }
    }

    func newest(_ seconds: Double) -> Held {
        lock.lock(); defer { lock.unlock() }
        var picked: [Segment] = []
        var covered = 0.0
        for segment in segments.reversed() {
            picked.insert(segment, at: 0)
            covered += segment.duration
            if covered >= seconds { break }
        }
        return Held(head: initialization, segments: picked, seconds: covered, end: receivedLength)
    }

    /// The newest `seconds` with the moment of asking in it: the piece being written then, and the one before it that
    /// may still be on its way, have arrived. If they never do, or the buffer is emptied meanwhile, what there was.
    func newestWithThisMoment(_ seconds: Double, patience: TimeInterval = 2.5) async -> Held {
        let early = newest(seconds), wanted = receivedCount + 2
        let until = Date().addingTimeInterval(patience)
        while receivedCount < wanted, Date() < until { try? await Task.sleep(for: .milliseconds(50)) }
        let late = newest(seconds)
        return late.segments.isEmpty || late.end < early.end ? early : late
    }
}
