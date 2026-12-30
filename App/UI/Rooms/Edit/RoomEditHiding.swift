//
//  RoomEditHiding.swift
//  Greenroom Rooms
//
//  Hiding fails safe. A hidden area is a place on the picture, so it holds only for the picture it was placed over.
//  Where the picture was changed since (Picture, or changes of the old editor taken back), the whole picture is
//  covered until the person places the area again there, or takes the hiding off there. Taking the change back
//  brings the old area back by itself. Foundation only; compiled by the tests.
//

import Foundation

/// Where a mark was placed over one picture. `rect` nil: the hiding was taken off for that picture.
struct RoomEditPlaced: Codable, Equatable {
    var mark: UUID
    var seen: String
    var rect: RoomEditRect?
}

/// Something that hides: a blur added here, or one from the old editor. Times are seconds of the strip.
struct RoomEditHidden: Equatable {
    var mark: UUID
    var rect: RoomEditRect
    /// The picture it was first placed over.
    var seen: String
    var ranges: [ClosedRange<Double>]
}

struct RoomEditStretch: Equatable {
    var range: ClosedRange<Double>
    /// Nil: the whole picture is covered.
    var rect: RoomEditRect?
}

enum RoomEditHiding {
    static let everything = RoomEditRect(x: 0, y: 0, width: 1, height: 1)
    /// A cover for a changed picture reaches this much further on both sides, so no frame slips out at a cut.
    static let edge = 0.1

    /// What the picture is at `t`: "" (or the old editor's mark) for the recording's own, else who is where.
    static func picture(at t: Double, changes: [RoomEditChange], old: Bool) -> String {
        var boxes: [RoomEditBox]?
        for change in changes where change.kind == .picture {
            for span in change.spans where span.source == nil && span.length > 0.05 && t >= span.start && t < span.end {
                if let talk = change.talk, let first = talk.first {
                    let who = talk.last { max($0.start, span.start) <= t }?.who ?? first.who
                    boxes = [RoomEditBox(who: who, x: 0, y: 0, width: 1, height: 1)]
                } else if let chosen = change.boxes, !chosen.isEmpty {
                    boxes = chosen
                }
            }
        }
        let shown = (boxes ?? []).map { String(format: "%@@%.3f,%.3f,%.3f,%.3f", $0.who, $0.x, $0.y, $0.width, $0.height) }
        return (old ? "old|" : "") + shown.joined(separator: ";")
    }

    /// The moments the picture can change.
    private static func turns(_ changes: [RoomEditChange]) -> [Double] {
        changes.filter { $0.kind == .picture }.flatMap { change in
            change.spans.filter { $0.source == nil }.flatMap { [$0.start, $0.end] } + (change.talk ?? []).map(\.start)
        }
    }

    /// What covers the picture over time for one hidden thing.
    static func stretches(_ hidden: RoomEditHidden, placed: [RoomEditPlaced], changes: [RoomEditChange],
                          old: Bool) -> [RoomEditStretch] {
        var out: [RoomEditStretch] = []
        for range in hidden.ranges {
            let cuts = [range.lowerBound]
                + turns(changes).filter { $0 > range.lowerBound + 0.001 && $0 < range.upperBound - 0.001 }.sorted()
                + [range.upperBound]
            for (from, to) in zip(cuts, cuts.dropFirst()) where to - from > 0.001 {
                let now = picture(at: (from + to) / 2, changes: changes, old: old)
                var rect: RoomEditRect? = hidden.rect
                var whole = false
                if now != hidden.seen {
                    if let again = placed.last(where: { $0.mark == hidden.mark && $0.seen == now }) {
                        rect = again.rect
                        if rect == nil { continue }
                    } else {
                        rect = nil
                        whole = true
                    }
                }
                let stretch = RoomEditStretch(range: from...to, rect: whole ? nil : rect)
                if let last = out.last, last.rect == stretch.rect, stretch.range.lowerBound - last.range.upperBound < 0.001 {
                    out[out.count - 1].range = last.range.lowerBound...stretch.range.upperBound
                } else {
                    out.append(stretch)
                }
            }
        }
        return out
    }

    /// The rooms edit's own hidden areas.
    static func own(_ changes: [RoomEditChange], files: RoomEditFiles) -> [RoomEditHidden] {
        changes.compactMap { change in
            guard change.kind == .hide, let rect = change.rect else { return nil }
            return RoomEditHidden(mark: change.id, rect: rect, seen: change.seen ?? "",
                                  ranges: RoomEditRules.ranges(of: change, files: files))
        }
    }
}
