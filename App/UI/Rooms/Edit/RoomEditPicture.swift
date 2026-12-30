//
//  RoomEditPicture.swift
//  Greenroom Rooms
//
//  "Picture": the room's own layouts for a stretch or all of a recording, drawn from the separately kept cameras
//  and screen. What a recording can offer comes from the files it kept. Foundation only; compiled by the tests.
//

import Foundation

/// Who a recording kept a picture of.
struct RoomEditCast: Equatable {
    struct Person: Equatable { var id: UInt32; var name: String }
    var hasYou = false
    var hasScreen = false
    var hasShare = false
    var people: [Person] = []
    /// Separate voices say who is talking.
    var hasVoices = false

    var everyone: [String] { (hasYou ? ["you"] : []) + people.map { "person.\($0.id)" } }
    var screenWord: String? { hasShare ? "share" : (hasScreen ? "screen" : nil) }

    func name(_ who: String) -> String {
        if who == "you" { return "you" }
        return people.first { "person.\($0.id)" == who }?.name ?? "one person"
    }
}

enum RoomPictureChoice: Equatable, Hashable {
    case everyone, justYou, just(UInt32), screen, screenAndPeople, talker

    var word: String {
        switch self {
        case .everyone: return "everyone"
        case .justYou: return "you"
        case .just(let id): return "person.\(id)"
        case .screen: return "screen"
        case .screenAndPeople: return "screenAndPeople"
        case .talker: return "talker"
        }
    }

    init?(word: String) {
        switch word {
        case "everyone": self = .everyone
        case "you": self = .justYou
        case "screen": self = .screen
        case "screenAndPeople": self = .screenAndPeople
        case "talker": self = .talker
        default:
            guard word.hasPrefix("person."), let id = UInt32(word.dropFirst(7)) else { return nil }
            self = .just(id)
        }
    }

    func title(_ cast: RoomEditCast) -> String {
        switch self {
        case .everyone: return "Gallery"
        case .justYou: return "Just you"
        case .just(let id): return "Just \(cast.name("person.\(id)"))"
        case .screen: return "Screen"
        case .screenAndPeople: return "Screen and people"
        case .talker: return "Active speaker"
        }
    }

    /// Only what the recording's files can draw.
    static func offered(_ cast: RoomEditCast) -> [RoomPictureChoice] {
        var out: [RoomPictureChoice] = []
        if cast.everyone.count > 1 { out.append(.everyone) }
        if cast.hasYou { out.append(.justYou) }
        out += cast.people.map { .just($0.id) }
        if cast.screenWord != nil {
            out.append(.screen)
            if !cast.everyone.isEmpty { out.append(.screenAndPeople) }
        }
        if cast.hasVoices && cast.everyone.count > 1 { out.append(.talker) }
        return out
    }

    /// Where each one sits, back to front.
    func boxes(_ cast: RoomEditCast) -> [RoomEditBox] {
        let margin = 0.02, marginY = 0.02 * 16 / 9
        func full(_ who: String) -> RoomEditBox { RoomEditBox(who: who, x: 0, y: 0, width: 1, height: 1) }
        switch self {
        case .justYou: return [full("you")]
        case .just(let id): return [full("person.\(id)")]
        case .talker: return cast.everyone.prefix(1).map(full)
        case .screen: return cast.screenWord.map { [full($0)] } ?? []
        case .everyone:
            // A grid: one row up to two, then two rows and more, each box 16:9 (equal fractions of the canvas).
            let people = cast.everyone
            guard !people.isEmpty else { return [] }
            let columns = Int(Double(people.count).squareRoot().rounded(.up))
            let rows = (people.count + columns - 1) / columns
            let side = min((1 - 2 * margin - Double(columns - 1) * margin) / Double(columns),
                           (1 - 2 * marginY - Double(rows - 1) * marginY) / Double(rows))
            let height = Double(rows) * side + Double(rows - 1) * marginY
            return people.enumerated().map { i, who in
                let row = i / columns
                let inRow = row == rows - 1 ? people.count - row * columns : columns
                let width = Double(inRow) * side + Double(inRow - 1) * margin
                return RoomEditBox(who: who, x: (1 - width) / 2 + Double(i % columns) * (side + margin),
                                   y: (1 - height) / 2 + Double(row) * (side + marginY), width: side, height: side)
            }
        case .screenAndPeople:
            guard let screen = cast.screenWord else { return [] }
            let people = Array(cast.everyone.prefix(4))
            let side = 0.22
            var out = [RoomEditBox(who: screen, x: margin, y: (1 - 0.72) / 2, width: 0.72, height: 0.72)]
            let total = Double(people.count) * side + Double(max(0, people.count - 1)) * marginY
            out += people.enumerated().map { i, who in
                RoomEditBox(who: who, x: 1 - margin - side, y: (1 - total) / 2 + Double(i) * (side + marginY),
                            width: side, height: side)
            }
            return out
        }
    }

    /// Who is large when, from who is loudest: never a change sooner than `dwell` after the last.
    static func talk(levels: [(who: String, levels: [Float])], step: Double, from: Double, to: Double,
                     dwell: Double = 3) -> [RoomTalk] {
        guard !levels.isEmpty, step > 0, to > from else { return [] }
        var out: [RoomTalk] = []
        var t = from
        while t < to {
            let i = Int(t / step), span = Int(1 / step)
            var best: (String, Float)?
            for voice in levels {
                let slice = voice.levels.dropFirst(i).prefix(max(1, span))
                let loud = slice.max() ?? -120
                if loud > -45, loud > (best?.1 ?? -120) { best = (voice.who, loud) }
            }
            if let best, out.last?.who != best.0, out.last.map({ t - $0.start >= dwell }) ?? true {
                out.append(RoomTalk(start: out.isEmpty ? from : t, who: best.0))
            }
            t += 0.5
        }
        if out.isEmpty { out = [RoomTalk(start: from, who: levels[0].who)] }
        return out
    }
}
