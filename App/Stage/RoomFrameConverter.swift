//
//  RoomFrameConverter.swift
//  Greenroom
//
//  Turns guests' newest frames into pictures off the main thread. Only the people asked for, only a frame not
//  seen before, and while one batch is being made the next is dropped, never queued.
//

import CoreVideo
import Foundation

@MainActor final class RoomFrameConverter<Out> {
    private let convert: (CVPixelBuffer) -> Out?
    private let queue = DispatchQueue(label: "rooms.frames", qos: .userInitiated)
    private var made: [UInt32: Int64] = [:]
    private var busy = false
    private var generation = 0

    /// `convert` is given a BGRA buffer, on the background queue.
    init(_ convert: @escaping (CVPixelBuffer) -> Out?) { self.convert = convert }

    /// Forgets everything, and ignores a batch still being made.
    func reset() {
        generation += 1
        made = [:]
        busy = false
    }

    /// False when nothing was started: still busy, or nothing new.
    @discardableResult
    func offer(_ frames: [UInt32: PeopleFrame], wanted: Set<UInt32>, deliver: @escaping ([UInt32: Out]) -> Void) -> Bool {
        guard !busy else { return false }
        let fresh = frames.filter { wanted.contains($0.key) && made[$0.key] != $0.value.hostTime.value }
        guard !fresh.isEmpty else { return false }
        busy = true
        let batch = generation
        let convert = self.convert
        let work = Box(fresh)
        queue.async {
            var out: [UInt32: Out] = [:]
            for (id, frame) in work.value {
                // Core Image cannot read the call's three-plane frames (as in `ShotDrawing`).
                if let bgra = I420Conversion.bgra(from: frame.pixelBuffer), let picture = convert(bgra) { out[id] = picture }
            }
            let result = Box(out)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == batch else { return }
                    for (id, frame) in work.value { self.made[id] = frame.hostTime.value }
                    self.busy = false
                    deliver(result.value)
                }
            }
        }
        return true
    }

    /// Carries buffers and pictures across the queues; each is only read after it is handed over.
    private struct Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }
}
