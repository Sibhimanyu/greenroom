//
//  SessionTimelineRules.swift
//  Greenroom
//
//  A session's Timeline (docs/specs/studio-recording.md R63): everything that
//  happened in one take as a single time-ordered list, the filter chips over it,
//  the per-take reactions log (R63.3) and the "Remove from the video" marks
//  (R63.4). Foundation only; the tests compile this file as it is.
//

import Foundation

// MARK: The list

enum TimelineKind: String, Codable, CaseIterable {
    case clip, question, note, chat, reaction, scene, share, pause

    /// Order of kinds at the same instant, so the list never flickers.
    var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    /// R63.4: only what is drawn from the audience can be taken out of the video.
    var canRemoveFromVideo: Bool { self == .chat || self == .reaction }
}

struct TimelineEntry: Identifiable, Equatable {
    var id: String
    /// Seconds from the take's first frame, pauses removed.
    var time: Double
    var kind: TimelineKind
    /// Who or what: the sender, "Clip", "Note", "Paused".
    var title: String
    /// One line: the words, the glyph, the layout's name.
    var detail: String
    /// R63.4: marked "Remove from the video".
    var isRemoved = false
    /// A quiet second line: a note taken while a question was on screen says which (stage-questions Q2.6, Q3.2).
    var context = ""
    /// Where a click goes when it is not `time` (a question answered later is still found at its first appearance: `time`).
    var answeredAt: Double?
}

/// What the view hands over for the take's clips and notes (it owns those types' ids).
struct TimelineClipInput: Equatable { var id: String; var at: Double; var label: String }
struct TimelineNoteInput: Equatable { var id: String; var atMs: Int; var text: String; var by: String? = nil }

enum SessionTimelineRules {
    static func merge(clips: [TimelineClipInput] = [], notes: [TimelineNoteInput] = [],
                      chat: [ChatLogEntry] = [], reactions: [ReactionLogEntry] = [],
                      layerEvents: [LayerEvent] = [], edits: TimelineEdits = TimelineEdits(),
                      questions: QuestionTrack = QuestionTrack()) -> [TimelineEntry] {
        var all: [TimelineEntry] = []
        all += clips.map {
            TimelineEntry(id: $0.id, time: $0.at, kind: .clip, title: "Clip", detail: $0.label)
        }
        all += notes.map {
            let at = Double($0.atMs) / 1000
            return TimelineEntry(id: $0.id, time: at, kind: .note, title: $0.by.map { "Feedback \u{00B7} \($0)" } ?? "Feedback", detail: $0.text,
                                 context: duringQuestion(questions, at: at))
        }
        // Q3.2: one entry per question, where it first came on screen (or was answered); deleted ones are left out.
        all += questions.visible.compactMap { item in
            guard let at = item.firstTime else { return nil }
            let asker = QuestionWords.asker(item)
            return TimelineEntry(id: "question-\(item.id)", time: at, kind: .question,
                                 title: asker.isEmpty ? "Question" : asker,
                                 detail: [item.text, QuestionWords.answeredLabel(item) ?? ""].filter { !$0.isEmpty }
                                     .joined(separator: "  \u{00B7}  "),
                                 answeredAt: item.answeredAt)
        }
        all += chat.map { c in
            let words = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = [words, c.files.isEmpty ? "" : "\u{1F4CE} " + c.files.joined(separator: ", ")]
                .filter { !$0.isEmpty }.joined(separator: " ")
            return TimelineEntry(id: "chat-\(c.id)", time: Double(c.positionMs) / 1000, kind: .chat,
                                 title: ChatLogRules.who(c), detail: detail,
                                 isRemoved: edits.hidesChat(c.id))
        }
        all += ReactionLogRules.listed(reactions).map {
            TimelineEntry(id: "reaction-\($0.id)", time: Double($0.positionMs) / 1000, kind: .reaction,
                          title: $0.sender, detail: $0.glyph, isRemoved: edits.hidesReaction($0.id))
        }
        all += moments(from: layerEvents)
        return all.enumerated().sorted { a, b in
            if a.element.time != b.element.time { return a.element.time < b.element.time }
            if a.element.kind != b.element.kind { return a.element.kind.rank < b.element.kind.rank }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// "During a question: How do I start?" for a note taken while one was on screen; empty otherwise. Worked out from the times.
    static func duringQuestion(_ track: QuestionTrack, at time: Double) -> String {
        track.onScreen(at: time).map { "During a question: \(QuestionWords.short($0.text))" } ?? ""
    }

    /// Scene cuts, share starts and stops and pauses from the take's layer timeline.
    /// What is true at the start (time 0) is the starting state, not something that happened.
    static func moments(from events: [LayerEvent]) -> [TimelineEntry] {
        var out: [TimelineEntry] = []
        var lastShare: String?
        var lastShot: String?
        for (index, event) in events.enumerated() {
            let id = "moment-\(index)"
            func text(_ key: String) -> String? {
                if case .string(let s)? = event.fields[key], !s.isEmpty { return s }
                return nil
            }
            switch event.type {
            case "pausedHere":
                guard case .bool(let paused)? = event.fields["paused"] else { continue }
                out.append(TimelineEntry(id: id, time: event.t, kind: .pause,
                                         title: paused ? "Paused" : "Resumed", detail: ""))
            case "share":
                let kind = text("kind") ?? ""
                let label = kind == "nothing" ? "Stopped sharing"
                    : "Sharing " + (text("label") ?? text("text") ?? "your screen")
                let changed = label != lastShare
                lastShare = label
                guard event.t > 0, changed else { continue }
                out.append(TimelineEntry(id: id, time: event.t, kind: .share, title: label, detail: ""))
            case "shot":
                guard let label = text("label") else { continue }
                // The event is also written when the speaker in the scene changes; that is not a new scene.
                let shot = text("shot") ?? label
                let changed = shot != lastShot
                lastShot = shot
                guard event.t > 0, changed else { continue }
                out.append(TimelineEntry(id: id, time: event.t, kind: .scene, title: "Scene", detail: label))
            case "layoutSwitched":
                guard event.t > 0, let name = text("name") else { continue }
                out.append(TimelineEntry(id: id, time: event.t, kind: .scene, title: "Layout", detail: name))
            default: break
            }
        }
        return out
    }

    // MARK: The current row

    /// The row at the playhead: the last one at or just before it, as the chat panel marks its message.
    static func currentIndex(_ entries: [TimelineEntry], at time: Double) -> Int? {
        entries.lastIndex { $0.time <= time + 0.05 }
    }

    // MARK: Filter chips (R63.2)

    enum Filter: String, CaseIterable, Equatable {
        case all = "All", clips = "Clips", questions = "Questions", notes = "Feedback", chat = "Chat", reactions = "Reactions", moments = "Moments"

        func matches(_ kind: TimelineKind) -> Bool {
            switch self {
            case .all: return true
            case .clips: return kind == .clip
            case .questions: return kind == .question
            case .notes: return kind == .note
            case .chat: return kind == .chat
            case .reactions: return kind == .reaction
            case .moments: return kind == .scene || kind == .share || kind == .pause
            }
        }
    }

    /// Each chip with something behind it (R63.2). There is no All chip: tapping the
    /// chosen chip again unselects it, which shows everything. None when the take has
    /// nothing, or only one sort of thing (a chip to pick it would do nothing).
    static func chips(for entries: [TimelineEntry]) -> [Filter] {
        let some = Filter.allCases.filter { f in f != .all && entries.contains { f.matches($0.kind) } }
        return some.count < 2 ? [] : some
    }

    /// The chosen chip if it is still shown, else All.
    static func resolved(_ chosen: Filter, in chips: [Filter]) -> Filter {
        chips.contains(chosen) ? chosen : .all
    }

    /// A tap on a chip: it becomes the filter, or, if it already is, the filter goes back to All.
    static func tapped(_ chip: Filter, current: Filter) -> Filter {
        chip == current ? .all : chip
    }

    /// "Export all clips" belongs to a list that shows clips, when the take has clips.
    static func showsExportAll(filter: Filter, entries: [TimelineEntry]) -> Bool {
        (filter == .all || filter == .clips) && entries.contains { $0.kind == .clip }
    }

    static func filtered(_ entries: [TimelineEntry], by filter: Filter) -> [TimelineEntry] {
        filter == .all ? entries : entries.filter { filter.matches($0.kind) }
    }

    static let emptyLine = "Nothing happened in this take yet that the Timeline can list."
}

// MARK: Reactions log (R63.3)

/// One Zoom reaction as a take keeps it.
struct ReactionLogEntry: Codable, Equatable, Identifiable {
    var id: String
    var sender: String
    var glyph: String
    /// Wall time.
    var time: Date
    /// Milliseconds from the take's first frame, minus pauses.
    var positionMs: Int
    // Greenroom Rooms (day 28), absent in an everyday take: `plans/rooms/briefs/day-28-reactions-kept-types.md`.
    var count: Int? = nil
    /// `ReactionLogRules.call` or `.page`.
    var source: String? = nil
    /// `"up"` or `"down"`: a hand, not a reaction.
    var hand: String? = nil
    var paused: Bool? = nil
    var estimated: Bool? = nil

    var number: Int { max(1, count ?? 1) }
}

/// What a room keeps of its reactions and hands, and what of it is shown. Pure.
enum ReactionLogRules {
    static let call = "call", page = "page", handGlyph = "\u{270B}"
    /// The service counts the questions page\u{2019}s taps in buckets this long (`reactions.js`).
    static let bucketMs: Int64 = 10_000

    /// What goes in a picture: no hands, nothing that came in a pause.
    static func drawn(_ entries: [ReactionLogEntry]) -> [ReactionLogEntry] {
        entries.filter { $0.hand == nil && $0.paused != true }
    }

    /// A Timeline\u{2019}s rows: people\u{2019}s reactions. No hands, no batches of the page\u{2019}s taps.
    static func listed(_ entries: [ReactionLogEntry]) -> [ReactionLogEntry] {
        entries.filter { $0.hand == nil && $0.source != page }
    }

    struct Step: Equatable {
        /// Milliseconds into the take where the step begins.
        var startMs: Int
        var counts: [String: Int]
    }

    /// How many of each emoji in every `stepMs` of the take, for a graph. Every step up to the last reaction, the empty
    /// ones too. Hands are not counted, nor what came in a pause.
    static func counts(_ entries: [ReactionLogEntry], stepMs: Int) -> [Step] {
        let kept = drawn(entries)
        guard stepMs > 0, let last = kept.map(\.positionMs).max() else { return [] }
        var steps = (0...(max(0, last) / stepMs)).map { Step(startMs: $0 * stepMs, counts: [:]) }
        for entry in kept { steps[max(0, entry.positionMs) / stepMs].counts[entry.glyph, default: 0] += entry.number }
        return steps
    }

    /// The graph\u{2019}s step, ms, on this Mac and on the web.
    static let graphStepMs = 10_000

    /// What the service is sent of a take after an upload (`plans/rooms/briefs/day-28-reactions-graph.md`): counts only,
    /// no names, a hundred steps to a message. `rev` marks this upload, so it stands for the whole take. None: nothing to send.
    static func graphBodies(_ entries: [ReactionLogEntry], takeNo: Int, rev: Int64) -> [Data] {
        let steps = counts(entries, stepMs: graphStepMs).filter { !$0.counts.isEmpty }
        // The take\u{2019}s start by the wall clock, near enough: the service files the counts with that visit.
        guard let first = entries.min(by: { $0.time < $1.time }), !steps.isEmpty else { return [] }
        let began = ms(first.time) - Int64(first.positionMs)
        return stride(from: 0, to: steps.count, by: 100).enumerated().compactMap { part, from in
            let slice = steps[from..<min(from + 100, steps.count)]
            let data: [String: Any] = ["rev": rev, "part": part,
                                       "steps": slice.map { [$0.startMs / 1000, $0.counts] as [Any] }]
            return try? JSONSerialization.data(withJSONObject: ["cid": "rg-\(takeNo)-\(part)-\(rev)", "kind": "reactsum",
                                                                "take_no": takeNo, "at": began, "data": data],
                                               options: [.sortedKeys])
        }
    }

    // MARK: Making the totals agree

    /// One of the service\u{2019}s 10-second totals: `t` is its start, server milliseconds.
    struct Total: Equatable {
        var t: Int64
        var counts: [String: Int]
    }

    static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    /// The buckets that touch a take and no earlier one of this room (`used`), so that a tap is never counted for two.
    static func buckets(_ all: [Total], from: Date, to: Date, used: Set<Int64>) -> [Total] {
        all.filter { $0.t + bucketMs > ms(from) && $0.t < ms(to) && !used.contains($0.t) }.sorted { $0.t < $1.t }
    }

    /// The page\u{2019}s taps the live way missed: for each emoji, what the buckets have more than the take\u{2019}s page entries,
    /// put where the shortfall is largest. Nothing when the take already has as many, so it is never added twice.
    static func missing(_ entries: [ReactionLogEntry], buckets: [Total]) -> [(t: Int64, glyph: String, count: Int)] {
        let taps = entries.filter { $0.source == page && $0.hand == nil }
        var out: [(t: Int64, glyph: String, count: Int)] = []
        for glyph in Set(buckets.flatMap { $0.counts.keys }).sorted() {
            var owed = buckets.reduce(0) { $0 + ($1.counts[glyph] ?? 0) }
                - taps.filter { $0.glyph == glyph }.reduce(0) { $0 + $1.number }
            guard owed > 0 else { continue }
            let short = buckets.map { bucket in
                (t: bucket.t, by: (bucket.counts[glyph] ?? 0) - taps.filter {
                    $0.glyph == glyph && ms($0.time) >= bucket.t && ms($0.time) < bucket.t + bucketMs
                }.reduce(0) { $0 + $1.number })
            }.filter { $0.by > 0 }.sorted { $0.by != $1.by ? $0.by > $1.by : $0.t < $1.t }
            for place in short where owed > 0 {
                out.append((place.t, glyph, min(owed, place.by)))
                owed -= min(owed, place.by)
            }
        }
        return out.sorted { $0.t != $1.t ? $0.t < $1.t : $0.glyph < $1.glyph }
    }

    // MARK: Leaving this Mac

    /// A room\u{2019}s log as it may go into a share: no names, no hands. Nil for a file with nothing of a room\u{2019}s in it,
    /// which goes as it is.
    static func forSharing(_ entries: [ReactionLogEntry]) -> [ReactionLogEntry]? {
        guard entries.contains(where: { $0.source != nil }) else { return nil }
        return entries.filter { $0.hand == nil }.map { entry in
            var kept = entry
            kept.sender = ""
            return kept
        }
    }
}

/// The take's reactions, beside its MP4, as the chat is: a crash-safe `.reactions.jsonl`, then a final `.reactions.json`.
enum ReactionLogStore {
    static func jsonURL(for recording: URL) -> URL { TakeFiles.url(.reactionsJSON, for: recording) }
    static func linesURL(for recording: URL) -> URL { TakeFiles.url(.reactionsLines, for: recording) }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    static func jsonLine(_ entry: ReactionLogEntry) -> Data? { try? encoder().encode(entry) }

    /// A line that does not decode is skipped.
    static func parseLines(_ data: Data) -> [ReactionLogEntry] {
        let d = decoder()
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? d.decode(ReactionLogEntry.self, from: Data($0)) }
    }

    static func encodeList(_ entries: [ReactionLogEntry]) -> Data? {
        let e = encoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? e.encode(entries)
    }

    static func decodeList(_ data: Data) -> [ReactionLogEntry]? { try? decoder().decode([ReactionLogEntry].self, from: data) }

    @discardableResult
    static func append(_ entry: ReactionLogEntry, for recording: URL) -> Bool {
        guard var line = jsonLine(entry) else { return false }
        line.append(UInt8(ascii: "\n"))
        let url = linesURL(for: recording)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            return (try? handle.write(contentsOf: line)) != nil
        }
        return (try? line.write(to: url, options: .atomic)) != nil
    }

    /// Writes `.reactions.json` and removes the `.jsonl`. Nothing is written with no reactions.
    static func finish(_ entries: [ReactionLogEntry], for recording: URL) {
        var all = entries
        if all.isEmpty, let data = try? Data(contentsOf: linesURL(for: recording)) { all = parseLines(data) }
        TakeFiles.finishLog(lines: linesURL(for: recording)) {
            guard !all.isEmpty else { return true }
            guard let data = encodeList(all) else { return false }
            return (try? data.write(to: jsonURL(for: recording), options: .atomic)) != nil
        }
    }

    /// In position order; falls back to the `.jsonl` of a take that never finished. Takes from before: none.
    static func load(for recording: URL) -> [ReactionLogEntry] {
        let list: [ReactionLogEntry]
        if let data = try? Data(contentsOf: jsonURL(for: recording)), let decoded = decodeList(data) {
            list = decoded
        } else if let data = try? Data(contentsOf: linesURL(for: recording)) {
            list = parseLines(data)
        } else {
            list = []
        }
        return list.enumerated().sorted {
            $0.element.positionMs != $1.element.positionMs
                ? $0.element.positionMs < $1.element.positionMs : $0.offset < $1.offset
        }.map(\.element)
    }
}

// MARK: Removing from the video (R63.4)

/// Which chat messages and reactions the owner took out of the video. Only the marks are kept here:
/// a later export or playback renderer reads `hiddenChatIDs` and `hiddenReactionIDs` (R63.6).
struct TimelineEdits: Codable, Equatable {
    var hiddenChatIDs: Set<String> = []
    var hiddenReactionIDs: Set<String> = []

    /// Greenroom Rooms: a take\u{2019}s rising reactions, all or none; nil: as the room\u{2019}s switch stood when it was recorded.
    var reactionsOn: Bool? = nil
    /// Greenroom Rooms: which of them, chosen in the editor; nil: as the room had it.
    var reactionsShown: RoomShownReactions? = nil

    var isEmpty: Bool { hiddenChatIDs.isEmpty && hiddenReactionIDs.isEmpty && reactionsOn == nil && reactionsShown == nil }
    func hidesChat(_ id: String) -> Bool { hiddenChatIDs.contains(id) }
    func hidesReaction(_ id: String) -> Bool { hiddenReactionIDs.contains(id) }

    /// The ids in a row's own id space ("chat-<id>", "reaction-<id>"); false for any other row.
    @discardableResult
    mutating func hide(entryID: String) -> Bool { set(entryID, hidden: true) }
    @discardableResult
    mutating func restore(entryID: String) -> Bool { set(entryID, hidden: false) }

    private mutating func set(_ entryID: String, hidden: Bool) -> Bool {
        if entryID.hasPrefix("chat-") {
            let id = String(entryID.dropFirst("chat-".count))
            if hidden { hiddenChatIDs.insert(id) } else { hiddenChatIDs.remove(id) }
            return true
        }
        if entryID.hasPrefix("reaction-") {
            let id = String(entryID.dropFirst("reaction-".count))
            if hidden { hiddenReactionIDs.insert(id) } else { hiddenReactionIDs.remove(id) }
            return true
        }
        return false
    }

    private enum CodingKeys: String, CodingKey { case version, hiddenChatIDs, hiddenReactionIDs, reactionsOn, reactionsShown }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hiddenChatIDs = Set(try c.decodeIfPresent([String].self, forKey: .hiddenChatIDs) ?? [])
        hiddenReactionIDs = Set(try c.decodeIfPresent([String].self, forKey: .hiddenReactionIDs) ?? [])
        reactionsOn = try c.decodeIfPresent(Bool.self, forKey: .reactionsOn)
        reactionsShown = try c.decodeIfPresent(RoomShownReactions.self, forKey: .reactionsShown)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(1, forKey: .version)
        try c.encode(hiddenChatIDs.sorted(), forKey: .hiddenChatIDs)
        try c.encode(hiddenReactionIDs.sorted(), forKey: .hiddenReactionIDs)
        try c.encodeIfPresent(reactionsOn, forKey: .reactionsOn)
        try c.encodeIfPresent(reactionsShown, forKey: .reactionsShown)
    }
}

enum TimelineEditsStore {
    static func url(for recording: URL) -> URL {
        TakeFiles.url(.removals, for: recording)
    }

    static func encode(_ edits: TimelineEdits) -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? e.encode(edits)
    }

    static func decode(_ data: Data) -> TimelineEdits? { try? JSONDecoder().decode(TimelineEdits.self, from: data) }

    static func load(for recording: URL) -> TimelineEdits {
        (try? Data(contentsOf: url(for: recording))).flatMap(decode) ?? TimelineEdits()
    }

    /// No marks, no file.
    static func save(_ edits: TimelineEdits, for recording: URL) {
        let file = url(for: recording)
        if edits.isEmpty { try? FileManager.default.removeItem(at: file); return }
        if let data = encode(edits) { try? data.write(to: file, options: .atomic) }
    }
}
