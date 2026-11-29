//
//  TakeJoinRules.swift
//
//  Takes and clips inside the editor as pure rules (Foundation only,
//  Tests/TakeJoinRulesTests.swift, docs/specs/editor-redesign.md R77 to R88):
//  the take switcher's rows and its line in the toolbar, whether switching
//  asks first, the "Add a take..." list (this session first, then other
//  recordings, then Browse), the join chips and their order rules, the
//  stretches a joined take fills on the Screen, Camera and Voices lanes, the
//  Clips row across every take, and "Mark as a clip" on a picked stretch.
//
import Foundation

/// A take or clip file the editor can open or join, as plain values.
struct JoinSource: Equatable, Identifiable {
    enum Kind: Equatable { case take, clip, other }
    let url: URL
    /// The name the row shows: the typed name, else "Take 2", "Clip · 12:34", or the file's name.
    var name: String
    /// When it was recorded, as the row says it: "10:34 AM".
    var stamp: String
    var length: Double?
    var kind: Kind
    /// 1 for a clip under its take in this session's list, else 0.
    var depth = 0
    var date: Date = .distantPast
    var hasLayers = false
    /// How many separate voices it saved (0 for none).
    var voiceCount = 0
    var hasVoices: Bool { voiceCount > 0 }
    var id: URL { url }
}

// MARK: - The take switcher (R77, R78)

enum TakeSwitch {
    struct Row: Equatable, Identifiable {
        let url: URL
        let name: String
        /// "9:41 AM · 48:50"
        let detail: String
        let current: Bool
        var id: URL { url }
    }

    /// The session's takes in time order (the caller passes them in the Watch list's order), the one being
    /// edited marked.
    static func rows(_ takes: [JoinSource], editing: URL?) -> [Row] {
        takes.filter { $0.kind == .take }.map { take in
            let parts = [take.stamp] + (take.length.map { [clock($0)] } ?? [])
            return Row(url: take.url, name: take.name,
                       detail: parts.filter { !$0.isEmpty }.joined(separator: " \u{00B7} "),
                       current: take.url == editing)
        }
    }

    /// Whether the toolbar's line opens a list: more than one take to choose from.
    static func offersSwitch(takeCount: Int) -> Bool { takeCount > 1 }

    /// The toolbar's line under the title while editing.
    /// - joined takes: "Take 1 and Take 2 · 55:02"; three or more: "Take 1 and 2 more · 1:02:09"
    /// - several takes: "Take 1 of 2 · 48:50" ("Warm-up, 1 of 2 · 48:50" for a typed name)
    /// - one take: its name and length.
    static func line(editingName: String, isDefaultName: Bool, index: Int?, count: Int,
                     joined: [String], length: Double) -> String {
        let head: String
        if joined.count == 1 {
            head = "\(editingName) and \(joined[0])"
        } else if joined.count > 1 {
            head = "\(editingName) and \(joined.count) more"
        } else if let index, count > 1 {
            head = isDefaultName ? "\(editingName) of \(count)" : "\(editingName), \(index + 1) of \(count)"
        } else {
            head = editingName
        }
        return "\(head) \u{00B7} \(clock(length))"
    }

    enum Decision: Equatable {
        /// The take is already open: nothing to do.
        case stay
        /// No edits would be lost: open the other take now.
        case switchNow
        /// Edits would be lost: ask to save or discard first, as Back does.
        case ask
    }

    static func decide(target: URL, editing: URL?, hasUnsavedEdits: Bool) -> Decision {
        if target == editing { return .stay }
        return hasUnsavedEdits ? .ask : .switchNow
    }
}

// MARK: - "Add a take..." (R79, R80)

enum JoinList {
    enum State: Equatable {
        case addable
        /// The take being edited (it is the first piece already).
        case editing
        /// Already joined into this edit.
        case inEdit
    }

    struct Entry: Equatable, Identifiable {
        let source: JoinSource
        let state: State
        var id: URL { source.url }
    }

    struct Section: Equatable {
        let title: String
        let entries: [Entry]
    }

    struct Plan: Equatable {
        /// "Add all takes in order" adds these, in this order; empty hides it.
        let addAll: [URL]
        let sections: [Section]
    }

    /// This session's takes and clips first (in the Watch list's order, so both pages show one picture of the
    /// session), then other recordings newest first. A file is listed once: other recordings that are in this
    /// session are left out.
    static func plan(session: [JoinSource], others: [JoinSource], editing: URL?, joined: [URL]) -> Plan {
        let inEdit = Set(joined)
        func state(_ url: URL) -> State {
            url == editing ? .editing : inEdit.contains(url) ? .inEdit : .addable
        }
        let mine = session.map { Entry(source: $0, state: state($0.url)) }
        let here = Set(session.map(\.url))
        let rest = others.filter { !here.contains($0.url) && $0.url != editing }
            .sorted { $0.date > $1.date }
            .map { Entry(source: $0, state: state($0.url)) }
        var sections: [Section] = []
        if !mine.isEmpty { sections.append(Section(title: "This session", entries: mine)) }
        if !rest.isEmpty { sections.append(Section(title: "Other recordings", entries: rest)) }
        return Plan(addAll: addAll(session: session, editing: editing, joined: joined), sections: sections)
    }

    /// The session's other takes (not clips) not yet in the edit, in time order. Offered only when there are two
    /// or more: for one, its own row is the same click.
    static func addAll(session: [JoinSource], editing: URL?, joined: [URL]) -> [URL] {
        let inEdit = Set(joined)
        let takes = session.filter { $0.kind == .take && $0.url != editing && !inEdit.contains($0.url) }
            .sorted { $0.date != $1.date ? $0.date < $1.date : $0.url.lastPathComponent < $1.url.lastPathComponent }
        return takes.count >= 2 ? takes.map(\.url) : []
    }
}

// MARK: - Join chips (R81, R82)

enum JoinChips {
    struct Piece: Equatable {
        var name: String
        var stamp: String
        /// Where it starts on the timeline (the join point), in seconds.
        var offset: Double
    }

    struct Chip: Equatable, Identifiable {
        /// The joined piece's place among the joins (0 is the first piece after the edited take).
        let index: Int
        let label: String
        let offset: Double
        let canMoveEarlier: Bool
        let canMoveLater: Bool
        var id: Int { index }
    }

    /// "Take 2 · 10:34 AM", or just the name when there is no time to show.
    static func label(name: String, stamp: String) -> String {
        stamp.isEmpty ? name : "\(name) \u{00B7} \(stamp)"
    }

    /// The joined take's page line: "10:34 AM \u{00B7} 6:12 \u{00B7} after Take 1".
    static func pageLine(stamp: String, length: Double, after: String) -> String {
        [stamp, clock(length), "after \(after)"].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    /// One chip per join. The edited take has none: it is first, cannot be moved or taken out, because the saved
    /// folder is named after it.
    static func chips(_ joined: [Piece]) -> [Chip] {
        joined.enumerated().map { index, piece in
            Chip(index: index, label: label(name: piece.name, stamp: piece.stamp), offset: piece.offset,
                 canMoveEarlier: index > 0, canMoveLater: index < joined.count - 1)
        }
    }

    /// The joins' order after moving one a place; nil when it cannot move that way.
    static func moved<T>(_ items: [T], index: Int, earlier: Bool) -> [T]? {
        let target = earlier ? index - 1 : index + 1
        guard items.indices.contains(index), items.indices.contains(target) else { return nil }
        var out = items
        out.swapAt(index, target)
        return out
    }

    /// The joins' order after a drag in the inspector's "In this edit" list: `from` and `to` count the edited
    /// take as row 0, which never moves and nothing moves above. nil when nothing changes.
    static func dragged<T>(_ joined: [T], fromRow: Int, toRow: Int) -> [T]? {
        let from = fromRow - 1
        let to = max(0, toRow - 1)
        guard fromRow >= 1, joined.indices.contains(from), from != min(to, joined.count - 1) else { return nil }
        var out = joined
        let item = out.remove(at: from)
        out.insert(item, at: min(to, out.count))
        return out
    }
}

// MARK: - Per-take layers and voices across joins (R83, R84)

enum JoinStretches {
    /// What a stretch of the Screen and Camera lanes holds.
    enum Picture: Equatable {
        /// The edited take's own layers: its edits and camera changes live here.
        case layers
        /// A joined take with no layers: hatched, "No layers"; it plays its picture as recorded.
        case noLayers
        /// A joined take that has layers: they are not rebuilt in a join, so it plays as recorded too.
        case asRecorded
    }

    /// What a stretch of the Voices lanes holds.
    enum Sound: Equatable {
        /// The edited take's separate voices (Mute, Solo and volume act here).
        case voices
        /// A joined take: its own mixed sound on one "Meeting sound" stretch; each person's lane is empty here.
        case meetingSound
    }

    struct Stretch: Equatable {
        let start: Double
        let end: Double
        let picture: Picture
        let sound: Sound
        /// The piece: 0 is the edited take, 1... the joins in order.
        let piece: Int
    }

    struct Joined: Equatable {
        var offset: Double
        var duration: Double
        var hasLayers: Bool
    }

    /// One stretch per piece. The edited take's stretch is the only place its layer and voice edits can be: the
    /// lanes are empty (and say why) over every join.
    static func stretches(mainDuration: Double, joins: [Joined]) -> [Stretch] {
        var out = [Stretch(start: 0, end: mainDuration, picture: .layers, sound: .voices, piece: 0)]
        for (index, join) in joins.enumerated() {
            out.append(Stretch(start: join.offset, end: join.offset + join.duration,
                               picture: join.hasLayers ? .asRecorded : .noLayers,
                               sound: .meetingSound, piece: index + 1))
        }
        return out
    }

    /// The label drawn in a joined stretch of the Screen and Camera lanes.
    static func pictureLabel(_ picture: Picture) -> String? {
        switch picture {
        case .layers: nil
        case .noLayers: "No layers"
        case .asRecorded: "As recorded"
        }
    }

    static let meetingSound = "Meeting sound"

    /// A layer edit or camera change stays inside the edited take: its range is cut to the take's end.
    static func boundToTake(_ start: Double, _ end: Double, mainDuration: Double) -> (Double, Double)? {
        let s = max(0, start)
        let e = min(end, mainDuration)
        return e - s > 0.01 ? (s, e) : nil
    }

    /// The inspector's "What this take has" lines for a joined take (m10).
    static func hasLines(hasLayers: Bool, voices: Int?, markedClips: [String]) -> [String] {
        var lines: [String] = []
        lines.append(hasLayers
                     ? "Layers, not rebuilt in a join. Camera changes stop at the join; this take shows its picture as recorded."
                     : "No layers. Camera changes stop at the join; this take shows its picture as recorded.")
        if let voices, voices > 0 {
            lines.append("Voices for \(voices) \(voices == 1 ? "person" : "people"). In a join it plays its meeting sound; the voice settings stay with the edited take.")
        } else {
            lines.append("No separate voices. It plays its meeting sound; each person's lane is empty here.")
        }
        switch markedClips.count {
        case 0: break
        case 1: lines.append("1 marked clip, \(markedClips[0]), shows on the Clips row.")
        default: lines.append("\(markedClips.count) marked clips show on the Clips row.")
        }
        return lines
    }
}

// MARK: - The Clips row across takes (R85 to R87)

enum ClipRow {
    struct Piece: Equatable {
        var offset: Double
        var duration: Double
    }

    struct Mark: Equatable {
        var id: UUID
        var piece: Int
        /// Seconds in the piece's own file.
        var start: Double
        var end: Double
        var label: String
    }

    struct Placed: Equatable, Identifiable {
        let id: UUID
        let piece: Int
        /// Timeline seconds.
        let start: Double
        let end: Double
        let label: String
    }

    /// Every take's marks at their place on the one timeline: moved by the piece's offset and cut to the piece.
    /// A mark wholly outside its file is left out.
    static func placed(_ marks: [Mark], pieces: [Piece]) -> [Placed] {
        marks.compactMap { mark in
            guard pieces.indices.contains(mark.piece) else { return nil }
            let piece = pieces[mark.piece]
            let s = max(0, mark.start)
            let e = min(mark.end, piece.duration)
            guard e - s > 0.01 else { return nil }
            return Placed(id: mark.id, piece: mark.piece, start: piece.offset + s, end: piece.offset + e, label: mark.label)
        }
        .sorted { $0.start != $1.start ? $0.start < $1.start : $0.id.uuidString < $1.id.uuidString }
    }

    /// The name on the Clips row: the clip file's typed name when it has one, else "Clip · 2:10".
    static func label(customName: String?, length: Double) -> String {
        customName ?? "Clip \u{00B7} \(clock(length))"
    }

    enum Action: Equatable { case saveAsVideo, removeStretch }

    /// A marked clip's page offers, in order: Save as its own video (lossless), Remove this stretch.
    static let actions: [Action] = [.saveAsVideo, .removeStretch]

    static func title(_ action: Action) -> String {
        switch action {
        case .saveAsVideo: "Save as its own video"
        case .removeStretch: "Remove this stretch"
        }
    }

    static func detail(_ action: Action, exported: Bool) -> String {
        switch action {
        case .saveAsVideo:
            exported ? "Saved next to the take."
                     : "A new file next to the take, copied as recorded: no quality lost."
        case .removeStretch: "Take it out of this edit."
        }
    }

    // MARK: Mark as a clip

    enum MarkCheck: Equatable {
        /// Write a mark on this piece's take, in its own file's milliseconds.
        case ok(piece: Int, startMs: Int, endMs: Int)
        /// The stretch runs over a join: a mark belongs to one take.
        case crossesJoin
        /// Under a second: too short to be a clip.
        case tooShort
        /// The piece is a clip file, not a take: marks are notes on a take.
        case notATake
    }

    static let shortest = 1.0

    /// "Mark as a clip" on a picked stretch (timeline seconds): it must sit inside one piece, be at least a second,
    /// and that piece must be a take.
    static func markCheck(pick: ClosedRange<Double>, pieces: [Piece], isTake: [Bool]) -> MarkCheck {
        guard pick.upperBound - pick.lowerBound >= shortest else { return .tooShort }
        let eps = 0.001
        guard let index = pieces.firstIndex(where: {
            pick.lowerBound >= $0.offset - eps && pick.lowerBound < $0.offset + $0.duration
        }) else { return .crossesJoin }
        let piece = pieces[index]
        guard pick.upperBound <= piece.offset + piece.duration + eps else { return .crossesJoin }
        guard isTake.indices.contains(index), isTake[index] else { return .notATake }
        let start = max(0, pick.lowerBound - piece.offset)
        let end = min(piece.duration, pick.upperBound - piece.offset)
        return .ok(piece: index, startMs: Int((start * 1000).rounded()), endMs: Int((end * 1000).rounded()))
    }

    /// Why "Mark as a clip" is off, in a few words; nil when it is on.
    static func markReason(_ check: MarkCheck) -> String? {
        switch check {
        case .ok: nil
        case .crossesJoin: "It runs over a join: pick inside one take."
        case .tooShort: "Pick at least a second."
        case .notATake: "A clip file: marks belong to a take."
        }
    }

    /// When a mark made in the editor says it was marked: the take's start plus the mark's end (the recorder marks
    /// at the moment the key is pressed, which is the clip's end). The take's file is finished when it stops, so
    /// its start is its date less its length.
    static func markedAt(takeEnded: Date, takeLength: Double, markEnd: Double) -> Date {
        takeEnded.addingTimeInterval(-takeLength + markEnd)
    }
}

// MARK: - Words

private func clock(_ seconds: Double) -> String {
    let total = Int(max(0, seconds).rounded())
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}
