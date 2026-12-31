//
//  RoomEditRules.swift
//  Greenroom Rooms
//
//  The pure parts of editing: where each change lands on the one timeline (the recording, then what was joined),
//  what a pick or a click does, what Tidy up finds, the words of each change. Foundation only; compiled by the tests.
//

import Foundation

struct RoomEditWord: Codable, Equatable {
    var text: String
    var start: Double
    var end: Double
    /// Who said it, when the take kept separate voices.
    var speaker: String? = nil
    var source: UUID? = nil
}

/// Where each file sits on the timeline: the recording first, then the joins in the order they were made.
struct RoomEditFiles: Equatable {
    var takeDuration: Double
    var joins: [(id: UUID, duration: Double)] = []

    static func == (a: Self, b: Self) -> Bool {
        a.takeDuration == b.takeDuration && a.joins.map(\.id) == b.joins.map(\.id) && a.joins.map(\.duration) == b.joins.map(\.duration)
    }

    init(takeDuration: Double, changes: [RoomEditChange], extra: [(id: UUID, duration: Double)] = []) {
        self.takeDuration = takeDuration
        joins = extra + changes.filter { $0.kind == .join }.map { ($0.id, $0.duration ?? 0) }
    }

    var duration: Double { takeDuration + joins.reduce(0) { $0 + $1.duration } }

    /// Nil when that file is not part of the edit any more.
    func offset(of source: UUID?) -> Double? {
        guard let source else { return 0 }
        var at = takeDuration
        for join in joins {
            if join.id == source { return at }
            at += join.duration
        }
        return nil
    }

    func timeline(_ span: RoomEditSpan) -> ClosedRange<Double>? {
        guard let offset = offset(of: span.source), span.end > span.start else { return nil }
        return (offset + span.start)...(offset + span.end)
    }

    /// A timeline stretch as spans of the files it covers.
    func spans(_ range: ClosedRange<Double>) -> [RoomEditSpan] {
        var out: [RoomEditSpan] = []
        var at = 0.0
        for file in [(id: UUID?.none, duration: takeDuration)] + joins.map({ (id: UUID?.some($0.id), duration: $0.duration) }) {
            let lo = max(range.lowerBound, at), hi = min(range.upperBound, at + file.duration)
            if hi - lo > 0.001 { out.append(RoomEditSpan(source: file.id, start: lo - at, end: hi - at)) }
            at += file.duration
        }
        return out
    }
}

/// Stretches of the timeline as sets.
enum RoomRanges {
    static func merged(_ ranges: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, range.lowerBound <= last.upperBound + 0.001 {
                out[out.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                out.append(range)
            }
        }
        return out
    }

    static func subtract(_ cut: ClosedRange<Double>, from ranges: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        ranges.flatMap { range -> [ClosedRange<Double>] in
            guard range.upperBound > cut.lowerBound, range.lowerBound < cut.upperBound else { return [range] }
            var left: [ClosedRange<Double>] = []
            if cut.lowerBound - range.lowerBound > 0.05 { left.append(range.lowerBound...cut.lowerBound) }
            if range.upperBound - cut.upperBound > 0.05 { left.append(cut.upperBound...range.upperBound) }
            return left
        }
    }

    static func contains(_ t: Double, in ranges: [ClosedRange<Double>]) -> Bool {
        ranges.contains { t >= $0.lowerBound && t < $0.upperBound }
    }

    /// Most of a word lies inside a removed stretch.
    static func covers(_ start: Double, _ end: Double, in ranges: [ClosedRange<Double>]) -> Bool {
        contains((start + end) / 2, in: ranges)
    }

    static func total(_ ranges: [ClosedRange<Double>]) -> Double {
        merged(ranges).reduce(0) { $0 + $1.upperBound - $1.lowerBound }
    }
}

enum RoomEditNudge: Equatable { case left, right, up, down }

enum RoomEditRules {
    /// The editor\u{2019}s keys are its own only while nothing is over it: the Send card, a question, a menu, a file panel.
    static func takesKeys(asking: Int, menuOpen: Bool, modal: Bool) -> Bool { asking == 0 && !menuOpen && !modal }

    static let faster = 2.0
    /// How long a blur or words stay when nothing was picked.
    static let addedLength = 8.0

    static func removed(_ changes: [RoomEditChange], files: RoomEditFiles) -> [ClosedRange<Double>] {
        RoomRanges.merged(changes.filter { $0.kind == .remove }.flatMap(\.spans).compactMap(files.timeline))
    }

    static func ranges(of change: RoomEditChange, files: RoomEditFiles) -> [ClosedRange<Double>] {
        change.spans.compactMap(files.timeline)
    }

    // MARK: What a press does

    /// Where a blur or words go: the pick, else from the playhead on. At the very end there is nothing ahead, so
    /// they go on the last seconds.
    static func addedRange(picked: ClosedRange<Double>?, at playhead: Double, duration: Double) -> ClosedRange<Double> {
        if let picked { return picked }
        let from = min(max(0, playhead), duration)
        let to = min(duration, from + addedLength)
        return to - from >= 0.5 ? from...to : max(0, duration - addedLength)...duration
    }

    static func remove(_ range: ClosedRange<Double>, tidy: RoomEditChange.Tidy? = nil, files: RoomEditFiles,
                       name: String? = nil, in doc: inout RoomEditDocument) {
        let spans = files.spans(range)
        guard !spans.isEmpty, range.upperBound - range.lowerBound > 0.05 else { return }
        doc.apply { $0.changes.append(RoomEditChange(kind: .remove, spans: spans, tidy: tidy, name: name)) }
    }

    /// A click on something removed brings that stretch back; a change left with nothing goes.
    static func bringBack(_ range: ClosedRange<Double>, files: RoomEditFiles, in doc: inout RoomEditDocument) {
        doc.apply { doc in
            doc.changes = doc.changes.compactMap { change in
                guard change.kind == .remove else { return change }
                var left = change
                left.spans = change.spans.flatMap { span -> [RoomEditSpan] in
                    guard let at = files.timeline(span), let offset = files.offset(of: span.source) else { return [span] }
                    return RoomRanges.subtract(range, from: [at]).map {
                        RoomEditSpan(source: span.source, start: $0.lowerBound - offset, end: $0.upperBound - offset)
                    }
                }
                return left.spans.isEmpty ? nil : left
            }
        }
    }

    /// The removed stretch that holds `t`.
    static func removedStretch(at t: Double, changes: [RoomEditChange], files: RoomEditFiles) -> ClosedRange<Double>? {
        removed(changes, files: files).first { t >= $0.lowerBound && t <= $0.upperBound }
    }

    /// The left and right handles of the strip: what is before `start` and after `end` goes. Each is one change.
    static func setEnds(start: Double?, end: Double?, files: RoomEditFiles, in doc: inout RoomEditDocument) {
        doc.apply { doc in
            func set(_ tidy: RoomEditChange.Tidy, _ range: ClosedRange<Double>?) {
                let index = doc.changes.firstIndex { ownsEnd($0, tidy, files: files) }
                let spans = range.map(files.spans) ?? []
                let id = index.map { doc.changes[$0].id }
                // One change holds this end, or the handle would move one and leave another standing.
                doc.changes.removeAll { $0.id != id && ownsEnd($0, tidy, files: files) }
                let still = doc.changes.firstIndex { $0.id == id }
                if spans.isEmpty {
                    if let still { doc.changes.remove(at: still) }
                } else if let still {
                    doc.changes[still].spans = spans
                } else {
                    doc.changes.append(RoomEditChange(kind: .remove, spans: spans, tidy: tidy))
                }
            }
            if let start { set(.before, start > 0.3 ? 0...start : nil) }
            if let end { set(.after, end < files.duration - 0.3 ? end...files.duration : nil) }
        }
    }

    /// A "Start removed" or "End removed" that is still at that end. An end removed before a recording was joined
    /// is in the middle now, and stays as it is.
    static func ownsEnd(_ change: RoomEditChange, _ tidy: RoomEditChange.Tidy, files: RoomEditFiles) -> Bool {
        guard change.kind == .remove, change.tidy == tidy, tidy == .before || tidy == .after else { return false }
        let ranges = ranges(of: change, files: files)
        return tidy == .before ? ranges.contains { $0.lowerBound <= 0.35 }
            : ranges.contains { $0.upperBound >= files.duration - 0.35 }
    }

    // MARK: Without a mouse

    /// I sets the pick's start at the playhead and O its end; the other side stays where it can.
    static func pick(_ picked: ClosedRange<Double>?, start: Bool, at playhead: Double, duration: Double) -> ClosedRange<Double>? {
        let t = min(max(0, playhead), duration)
        if start {
            let end = picked.flatMap { $0.upperBound > t + 0.2 ? $0.upperBound : nil } ?? min(duration, t + 5)
            return end - t > 0.05 ? t...end : picked
        }
        let from = picked.flatMap { $0.lowerBound < t - 0.2 ? $0.lowerBound : nil } ?? max(0, t - 5)
        return t - from > 0.05 ? from...t : picked
    }

    /// One press of an arrow on a box, in fractions of the picture: moved, or grown from its top left corner.
    static func nudge(_ rect: RoomEditRect, _ way: RoomEditNudge, resize: Bool) -> RoomEditRect {
        let step = 0.02
        var r = rect
        let dx = way == .left ? -step : way == .right ? step : 0
        let dy = way == .up ? -step : way == .down ? step : 0
        if resize {
            r.width = min(max(0.04, r.width + dx), 1 - r.x)
            r.height = min(max(0.04, r.height + dy), 1 - r.y)
        } else {
            r.x = min(max(0, r.x + dx), 1 - r.width)
            r.y = min(max(0, r.y + dy), 1 - r.height)
        }
        return r
    }

    static func nudge(_ box: RoomEditBox, _ way: RoomEditNudge, resize: Bool) -> RoomEditBox {
        var out = box
        let moved = nudge(RoomEditRect(x: box.x, y: box.y, width: box.width, height: box.height), way, resize: resize)
        (out.x, out.y, out.width, out.height) = (moved.x, moved.y, moved.width, moved.height)
        return out
    }

    // MARK: Keys

    enum Key: Equatable {
        case undo, redo, escape, play, delete, left, right, up, down, start, end, box, back
    }

    /// What a key on the editor does, if anything. `command`, `shift` and `other` (Control or Option) are what is
    /// held. `typing`: words are being typed. `focused`: a control has the keyboard, which then keeps Space, the
    /// arrows and Return.
    static func key(code: UInt16, letter: String, command: Bool, shift: Bool, other: Bool,
                    typing: Bool, focused: Bool) -> Key? {
        if typing || other { return nil }
        let letter = letter.lowercased()
        if command { return letter == "z" ? (shift ? .redo : .undo) : nil }
        switch code {
        case 53: return .escape
        case 51, 117: return .delete
        case 49: return focused ? nil : .play
        case 36, 76: return focused ? nil : .back
        case 123: return focused ? nil : .left
        case 124: return focused ? nil : .right
        case 126: return focused ? nil : .up
        case 125: return focused ? nil : .down
        default: break
        }
        switch letter {
        case "i": return .start
        case "o": return .end
        case "b": return .box
        default: return nil
        }
    }

    // MARK: Words of a change

    static func clock(_ seconds: Double) -> String {
        RoomsClock.mmss(Int(seconds.rounded()))
    }

    static func title(_ change: RoomEditChange, names: (String) -> String) -> String {
        switch change.kind {
        case .remove:
            let n = change.spans.count
            switch change.tidy {
            case .before: return "Start removed"
            case .after: return "End removed"
            case .quiet: return "\(RoomsWords.count(n, "quiet part")) removed"
            case .ums: return "\(n) ums and repeats removed"
            case nil: return change.name.map { "\u{201C}\($0)\u{201D} removed" } ?? "Part removed"
            }
        case .faster: return "Part made faster"
        case .picture:
            switch RoomPictureChoice(word: change.picture ?? "") {
            case .everyone: return "Gallery in the picture"
            case .justYou: return "Only you in the picture"
            case .just(let id): return "Only \(names("person.\(id)")) in the picture"
            case .screen: return "The screen in the picture"
            case .screenAndPeople: return "Screen and people"
            case .talker: return "Active speaker in the picture"
            case nil: return "Picture changed"
            }
        case .hide: return "Something hidden"
        case .text: return "Text \u{201C}\(change.text ?? "")\u{201D}"
        case .music: return "Music added"
        case .join: return "\(change.name ?? "A recording") joined at the end"
        }
    }

    static func detail(_ change: RoomEditChange, files: RoomEditFiles) -> String {
        let ranges = ranges(of: change, files: files)
        switch change.kind {
        case .remove:
            return clock(RoomRanges.total(ranges))
        case .join: return clock(change.duration ?? 0)
        case .music: return "Under the whole recording"
        default:
            guard let first = ranges.map(\.lowerBound).min(), let last = ranges.map(\.upperBound).max() else { return "" }
            return "\(clock(first)) to \(clock(last))"
        }
    }

    // MARK: Tidy up

    static let fillers: Set<String> = ["um", "uh", "uhm", "umm", "uhh", "er", "erm", "hmm", "mm", "mmm", "ah"]
    static let quietOver = 3.0

    struct Found: Equatable, Identifiable {
        var kind: RoomEditChange.Tidy
        var title: String
        var detail: String
        var ranges: [ClosedRange<Double>]
        var id: String { kind.rawValue }
        var saves: Double { RoomRanges.total(ranges) }
    }

    static func plain(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
    }

    /// Before you started and after you finished: the silence at the ends, and with it a few words of getting ready
    /// that stand alone before a long pause. Quiet: 3 seconds or more without a voice. Ums (only when the words are
    /// as they were said) and words said twice running. `voiced` and `words` are timeline seconds.
    static func tidy(voiced: [ClosedRange<Double>], words: [RoomEditWord], duration: Double, verbatim: Bool,
                     removed: [ClosedRange<Double>]) -> [Found] {
        guard !voiced.isEmpty else { return [] }
        var found: [Found] = []
        // A few words (under 25 s of speech) in the first or last two minutes, cut off by a long pause.
        var gaps: [ClosedRange<Double>] = []
        for (a, b) in zip(voiced, voiced.dropFirst()) where b.lowerBound - a.upperBound >= quietOver {
            gaps.append(a.upperBound...b.lowerBound)
        }
        func speech(in range: ClosedRange<Double>) -> Double {
            voiced.reduce(0) { $0 + max(0, min($1.upperBound, range.upperBound) - max($1.lowerBound, range.lowerBound)) }
        }
        var startAt = voiced[0].lowerBound
        for gap in gaps where gap.upperBound < 120 && speech(in: 0...gap.lowerBound) < 25 { startAt = gap.upperBound }
        var endAt = voiced[voiced.count - 1].upperBound
        for gap in gaps.reversed() where gap.lowerBound > duration - 120 && gap.lowerBound > startAt
            && speech(in: gap.upperBound...duration) < 25 { endAt = gap.lowerBound }

        func quote(_ range: ClosedRange<Double>) -> String? {
            let said = words.filter { $0.start >= range.lowerBound && $0.start < range.upperBound }.prefix(5).map(\.text)
            return said.isEmpty ? nil : "\u{201C}\(said.joined(separator: " "))\u{201D}"
        }
        let lead = max(0, startAt - 0.3)
        if lead > 2 {
            found.append(Found(kind: .before, title: "Before you started", detail: quote(0...lead) ?? "Nobody speaking", ranges: [0...lead]))
        }
        let tail = min(duration, endAt + 0.6)
        if duration - tail > 2 {
            found.append(Found(kind: .after, title: "After you finished", detail: quote(tail...duration) ?? "Nobody speaking",
                               ranges: [tail...duration]))
        }
        let quiet = gaps.filter { $0.lowerBound >= startAt && $0.upperBound <= endAt }
            .map { ($0.lowerBound + 0.5)...($0.upperBound - 0.5) }
        if !quiet.isEmpty {
            found.append(Found(kind: .quiet, title: "Long quiet parts",
                               detail: "\(RoomsWords.count(quiet.count, "place")) over 3 seconds", ranges: quiet))
        }
        var ums: [ClosedRange<Double>] = []
        for (i, word) in words.enumerated() where word.end > word.start {
            let said = plain(word.text)
            guard !said.isEmpty else { continue }
            let isFiller = verbatim && fillers.contains(said)
            let next = i + 1 < words.count ? words[i + 1] : nil
            let isRepeat = next.map { plain($0.text) == said && $0.source == word.source && $0.start - word.end < 0.6
                && word.text.last.map { !".?!".contains($0) } ?? true } ?? false
            if isFiller || isRepeat { ums.append(word.start...word.end) }
        }
        if !ums.isEmpty {
            found.append(Found(kind: .ums, title: verbatim ? "Ums and repeats" : "Repeats",
                               detail: RoomsWords.count(ums.count, "word"), ranges: ums))
        }
        // What is removed already saves nothing.
        return found.compactMap { item in
            var item = item
            item.ranges = item.ranges.filter { range in
                !RoomRanges.covers(range.lowerBound, range.upperBound, in: removed)
            }
            return item.ranges.isEmpty ? nil : item
        }
    }

    /// Nothing happens until the button: then each ticked kind is one change, in one step.
    static func applyTidy(_ found: [Found], ticked: Set<RoomEditChange.Tidy>, files: RoomEditFiles, in doc: inout RoomEditDocument) {
        doc.apply { doc in
            for item in found where ticked.contains(item.kind) {
                let spans = item.ranges.flatMap(files.spans)
                // What is found at an end takes the place of what the handle there had taken.
                if !spans.isEmpty { doc.changes.removeAll { ownsEnd($0, item.kind, files: files) } }
                if !spans.isEmpty { doc.changes.append(RoomEditChange(kind: .remove, spans: spans, tidy: item.kind)) }
            }
        }
    }

    // MARK: Picking

    /// The words a pick covers, as a stretch with a little air on both sides, never into the next word.
    static func range(of first: Int, _ last: Int, words: [RoomEditWord]) -> ClosedRange<Double>? {
        let lo = min(first, last), hi = max(first, last)
        guard words.indices.contains(lo), words.indices.contains(hi) else { return nil }
        let before = lo > 0 ? words[lo - 1].end : 0
        let after = hi + 1 < words.count ? words[hi + 1].start : words[hi].end + 0.1
        let start = max(min(before, words[lo].start), words[lo].start - 0.06)
        let end = min(max(after, words[hi].end), words[hi].end + 0.06)
        return max(0, start)...max(end, start + 0.05)
    }

    /// The sentence a word is in: between full stops, long breaths or another speaker.
    static func sentence(at index: Int, words: [RoomEditWord]) -> ClosedRange<Int> {
        func ends(_ i: Int) -> Bool {
            guard i + 1 < words.count else { return true }
            return words[i].text.last.map { ".?!".contains($0) } ?? false
                || words[i + 1].start - words[i].end > 1.2 || words[i + 1].speaker != words[i].speaker
        }
        var lo = index, hi = index
        while lo > 0 && !ends(lo - 1) { lo -= 1 }
        while !ends(hi) { hi += 1 }
        return lo...hi
    }
}
