//
//  RoomLayoutGlide.swift
//  Greenroom Rooms
//
//  "Tidy up" in motion (plans/rooms/briefs/day-28-layout-tidy.md). The canvas's outline and tiles move by SwiftUI's
//  spring; the engine draws the picture of the draft, so with a room open it is sent the places on the way there.
//  A press during the motion goes on from where the parts are.
//

import SwiftUI

@MainActor final class RoomLayoutGlide {
    static let seconds = 0.35
    static let spring = Animation.spring(response: seconds, dampingFraction: 1)

    private var task: Task<Void, Never>?
    private var shown: [RoomLayoutPart] = []
    /// Where the parts are going; nil when they are still.
    private(set) var target: [RoomLayoutPart]?

    /// The same spring, as a share of the way at `t` seconds.
    static func way(_ t: Double) -> Double {
        let x = 2 * .pi / seconds * t
        return 1 - (1 + x) * exp(-x)
    }

    static func between(_ from: [RoomLayoutPart], _ to: [RoomLayoutPart], _ share: Double) -> [RoomLayoutPart] {
        to.map { part in
            guard let was = from.first(where: { $0.id == part.id }) else { return part }
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * share }
            var out = part
            out.rect = UnitRect(x: mix(was.rect.x, part.rect.x), y: mix(was.rect.y, part.rect.y),
                                w: mix(was.rect.w, part.rect.w), h: mix(was.rect.h, part.rect.h))
            return out
        }
    }

    func run(from: [RoomLayoutPart], to: [RoomLayoutPart], draw: @escaping ([RoomLayoutPart]) -> Void) {
        let start = target == nil ? from : shown
        stop()
        target = to
        shown = start
        task = Task { [weak self] in
            let began = Date()
            while !Task.isCancelled {
                let t = Date().timeIntervalSince(began)
                if t >= Self.seconds { break }
                let parts = Self.between(start, to, Self.way(t))
                self?.shown = parts
                draw(parts)
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
            guard !Task.isCancelled else { return }
            draw(to)
            self?.target = nil
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        target = nil
    }
}
