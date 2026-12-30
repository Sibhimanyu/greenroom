//
//  RoomGalleryRules.swift
//  Greenroom Rooms
//
//  The Gallery window: when it is offered, who is in it and in what order, how many are on a page, where the talking
//  one goes, and filling a display. Pure.
//

import CoreGraphics
import Foundation

enum RoomGalleryRules {
    static let gap: CGFloat = 8
    /// Narrower than this a face is no longer a face: more people go on another page.
    static let narrowest: CGFloat = 160
    /// The user's choice (28 Dec): the call sends 34 small videos at once, shared with the recording, so 25 always
    /// have a picture. The rest go on another page.
    static let mostOnPage = 25
    /// The arrows and dots under the tiles, once there are pages.
    static let footer: CGFloat = 36
    /// More pages than this are counted, not dotted.
    static let mostDots = 9

    static let size = CGSize(width: 720, height: 480)
    static let smallest = CGSize(width: 280, height: 240)

    /// Someone else is in the call.
    static func offered(_ m: RoomModel) -> Bool { m.people.contains(where: RoomFacesRules.isFace) }

    /// Up as this room left it, and only while there is someone to see.
    static func wanted(someone: Bool, kept: Bool) -> Bool { someone && kept }

    // MARK: Pages

    /// How many tiles at least `narrowest` wide fit `area`, at most `mostOnPage`.
    static func capacity(_ area: CGSize) -> Int {
        let columns = max(1, Int((area.width + gap) / (narrowest + gap)))
        let rows = max(1, Int((area.height + gap) / (narrowest * 9 / 16 + gap)))
        return min(columns * rows, mostOnPage)
    }

    /// How many are on a page of `area`, the footer's height taken off once there is more than one.
    static func paged(_ count: Int, in area: CGSize) -> (perPage: Int, pages: Int) {
        let all = capacity(area)
        guard count > all else { return (max(all, 1), 1) }
        let each = capacity(CGSize(width: area.width, height: area.height - footer))
        return (each, (count + each - 1) / each)
    }

    static func page<T>(_ items: [T], _ number: Int, of perPage: Int) -> [T] {
        Array(items.dropFirst(max(0, number) * perPage).prefix(perPage))
    }

    /// Where `count` tiles go. On a later or short page they keep the size of a full one, the last row in the middle.
    static func places(_ count: Int, perPage: Int, in size: CGSize) -> [CGRect] {
        let full = RoomPeopleScreenContent.places(perPage, in: size, gap: gap)
        // A page that is full, or the only one: they are as large as they can all be.
        guard count > 0, count < perPage, let first = full.first else {
            return RoomPeopleScreenContent.places(count, in: size, gap: gap)
        }
        let columns = max(1, full.filter { abs($0.minY - first.minY) < 0.5 }.count)
        let rows = (count + columns - 1) / columns
        let top = (size.height - first.height * CGFloat(rows) - gap * CGFloat(rows - 1)) / 2
        return (0..<count).map { index in
            let row = index / columns, inRow = min(columns, count - row * columns)
            let left = (size.width - first.width * CGFloat(inRow) - gap * CGFloat(inRow - 1)) / 2
            return CGRect(x: left + CGFloat(index % columns) * (first.width + gap),
                          y: top + CGFloat(row) * (first.height + gap), width: first.width, height: first.height)
        }
    }

    // MARK: Filling a display

    static func isFilled(_ frame: CGRect, _ visible: CGRect) -> Bool {
        abs(frame.minX - visible.minX) < 1 && abs(frame.minY - visible.minY) < 1
            && abs(frame.width - visible.width) < 1 && abs(frame.height - visible.height) < 1
    }

    /// Back from a full display: where it was, or its first size in the middle when that was never seen.
    static func unfilled(_ had: CGRect?, visible: CGRect) -> CGRect {
        if let had, !isFilled(had, visible) { return had }
        let width = min(size.width, visible.width), height = min(size.height, visible.height)
        return CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
    }
}

/// Who is where in the Gallery. Those with a camera first, each in the order they came; whoever talks on another
/// page takes the first page's last place, and nobody else moves but the one who was there.
struct RoomGalleryOrder {
    /// Talking this long, off the first page, before they are brought to it.
    static let after: TimeInterval = 2
    /// The one brought there keeps the place at least this long.
    static let hold: TimeInterval = 6

    private var joined: [String] = []
    private(set) var promoted: String?
    private var promotedAt: TimeInterval = 0
    private var since: [String: TimeInterval] = [:]

    mutating func step(_ present: [(id: String, hasCamera: Bool)], talking: Set<String>, perPage: Int,
                       now: TimeInterval) -> [String] {
        let here = Set(present.map(\.id))
        joined.removeAll { !here.contains($0) }
        joined += present.map(\.id).filter { !joined.contains($0) }
        let cameras = Set(present.filter(\.hasCamera).map(\.id))
        let base = joined.filter(cameras.contains) + joined.filter { !cameras.contains($0) }
        let last = max(perPage, 1) - 1
        // Gone, or on the first page by their own place: nothing to hold.
        if let had = promoted, (base.firstIndex(of: had) ?? 0) <= last { promoted = nil }
        func placed() -> [String] {
            var line = base
            if let promoted, let from = line.firstIndex(of: promoted), from > last { line.swapAt(last, from) }
            return line
        }
        var line = placed()
        let off = Set(line.dropFirst(last + 1)).intersection(talking)
        since = since.filter { off.contains($0.key) }
        for id in off where since[id] == nil { since[id] = now }
        let due = since.filter { now - $0.value >= Self.after }.min { ($0.value, $0.key) < ($1.value, $1.key) }?.key
        if let due, line.indices.contains(last), !talking.contains(line[last]),
           promoted == nil || now - promotedAt >= Self.hold {
            (promoted, promotedAt) = (due, now)
            since[due] = nil
            line = placed()
        }
        return line
    }
}
