//
//  RoomRecordingTap.swift
//  Greenroom Rooms
//
//  "Same as recording": takes the picture the recorder takes, as the program hands it over, and keeps only the
//  newest for the audience screen. Nothing is composed a second time.
//

import CoreMedia
import CoreVideo
import Foundation

/// "Same as the room": the room\u{2019}s own picture (`ProgramCompositor.addMyViewSink`). A few marks of the last moment
/// are kept, so what was there before the whiteboard can be held.
final class RoomViewTap: StageInnerSink {
    static let apart: TimeInterval = 0.25
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var marks: [(picture: CVPixelBuffer, at: TimeInterval)] = []
    private var holds = false

    var newest: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return latest }

    /// True: what was there a moment ago stays, and nothing newer is taken.
    func hold(_ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        if on && !holds { latest = marks.first?.picture; marks = [] }
        holds = on
    }

    func drop() { lock.lock(); latest = nil; marks = []; holds = false; lock.unlock() }

    /// The program\u{2019}s render queue.
    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        let now = time.seconds
        lock.lock()
        guard !holds else { lock.unlock(); return }
        latest = frame
        if marks.last.map({ now - $0.at >= Self.apart }) ?? true {
            marks.append((frame, now))
            if marks.count > 3 { marks.removeFirst() }
        }
        lock.unlock()
        RoomAudienceFeed.shared.pictureArrived()
    }
}

/// Overlay free: the recorder's picture without chat and reactions (and, put inside the screen's page, without cards).
final class RoomRecordingTap: StageOverlayFreeSink, StageInnerSink {
    private let lock = NSLock()
    private var held: CVPixelBuffer?

    var newest: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return held }

    func drop() { lock.lock(); held = nil; lock.unlock() }

    /// The program's render queue.
    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        lock.lock(); held = frame; lock.unlock()
        RoomAudienceFeed.shared.pictureArrived()
    }
}
