//
//  RoomVideoPlace.swift
//  Greenroom Rooms
//
//  Where a video was taken, blanked before it leaves: in an MP4 or MOV header the ©xyz and loci boxes and the
//  com.apple.quicktime.location.* values become "free" boxes of zeros, so no size or offset changes and nothing is
//  encoded again. A header that cannot be read is left as it is. The web's half is site/shared/video-place.js.
//  Foundation only.
//

import Foundation

enum RoomVideoPlace {

    /// The same bytes with every place entry blanked; the data itself when there is none.
    static func blank(_ data: Data) -> Data {
        var found: [Box] = []
        data.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            walk(b, 0, b.count, depth: 0, into: &found)
        }
        guard !found.isEmpty else { return data }
        var out = data
        out.withUnsafeMutableBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            for box in found {
                for (i, c) in "free".utf8.enumerated() { b[box.start + 4 + i] = c }
                for i in box.body ..< box.end { b[i] = 0 }
            }
        }
        return out
    }

    private struct Box { var start: Int; var body: Int; var end: Int; var type: String }

    private static func number(_ b: UnsafeBufferPointer<UInt8>, _ at: Int, _ length: Int = 4) -> Int {
        (0 ..< length).reduce(0) { $0 << 8 | Int(b[at + $1]) }
    }

    /// The boxes of one stretch, up to the first that cannot be read. `top`: a size of 0 means "to the end".
    private static func boxes(_ b: UnsafeBufferPointer<UInt8>, _ from: Int, _ to: Int, top: Bool) -> [Box] {
        var at = from, out: [Box] = []
        while to - at >= 8, out.count < 10_000 {
            var size = number(b, at), head = 8
            if size == 1, to - at >= 16, b[at + 8] == 0, b[at + 9] == 0 { (size, head) = (number(b, at + 8, 8), 16) }
            else if size == 0, top { size = to - at }
            guard size >= head, size <= to - at else { break }
            let type = String((0 ..< 4).map { Character(UnicodeScalar(b[at + 4 + $0])) })
            out.append(Box(start: at, body: at + head, end: at + size, type: type))
            at += size
        }
        return out
    }

    private static func walk(_ b: UnsafeBufferPointer<UInt8>, _ from: Int, _ to: Int, depth: Int, into found: inout [Box]) {
        guard depth < 8 else { return }
        for box in boxes(b, from, to, top: depth == 0) {
            switch box.type {
            case "\u{A9}xyz", "loci": found.append(box)
            case "moov", "trak", "udta", "mdia", "minf": walk(b, box.body, box.end, depth: depth + 1, into: &found)
            case "meta": meta(b, box, depth: depth + 1, into: &found)
            default: break
            }
        }
    }

    private static func meta(_ b: UnsafeBufferPointer<UInt8>, _ box: Box, depth: Int, into found: inout [Box]) {
        // QuickTime's starts with its boxes; MP4's has a version and flags first.
        let plain = box.end - box.body >= 8 && (0 ..< 4).allSatisfy { b[box.body + 4 + $0] == Array("hdlr".utf8)[$0] }
        let children = boxes(b, plain ? box.body : box.body + 4, box.end, top: false)
        // "keys": the names that the list's entries are numbered by.
        var places: Set<Int> = []
        if let keys = children.first(where: { $0.type == "keys" }), keys.end - keys.body >= 8 {
            var at = keys.body + 8, index = 1
            while index <= min(number(b, keys.body + 4), 1_000), keys.end - at >= 8 {
                let size = number(b, at)
                guard size >= 8, size <= keys.end - at else { break }
                if String(decoding: b[at + 8 ..< at + size], as: UTF8.self).hasPrefix("com.apple.quicktime.location") {
                    places.insert(index)
                }
                (at, index) = (at + size, index + 1)
            }
        }
        guard let list = children.first(where: { $0.type == "ilst" }) else { return }
        for item in boxes(b, list.body, list.end, top: false)
        where item.type == "\u{A9}xyz" || places.contains(number(b, item.start + 4)) {
            found.append(item)
        }
    }
}
