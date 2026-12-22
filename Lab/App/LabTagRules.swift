//
//  LabTagRules.swift
//
//  Quick moment tags: one key marks "this moment" while a take runs. A mark is a note in `notes.jsonl` (on the take clock,
//  like any note) with two extra keys, `tag` (the slot) and `tagName` (what the slot was called then), so a shared take
//  keeps its words after a rename. Readers that do not know them skip them; old notes have neither. Here: the tags, their
//  names, which keys mark, which machines a mark is about, and the undo window. Foundation only; tested.
//
import Foundation

enum LabTag: String, Codable, CaseIterable, Hashable {
    case confused, bug, quote, delight
    /// 0: a moment worth coming back to, with no tag.
    case moment

    /// The four the observer can rename, in key order (1 to 4).
    static let named: [LabTag] = [.confused, .bug, .quote, .delight]

    var defaultName: String {
        switch self {
        case .confused: return "Confused"
        case .bug: return "Bug"
        case .quote: return "Quote"
        case .delight: return "Delight"
        case .moment: return "Moment"
        }
    }

    var symbol: String {
        switch self {
        case .confused: return "questionmark.circle.fill"
        case .bug: return "ladybug.fill"
        case .quote: return "quote.bubble.fill"
        case .delight: return "heart.fill"
        case .moment: return "bookmark.fill"
        }
    }

    /// What is typed to make this mark, as shown in the menu.
    var keyLabel: String {
        if let i = Self.named.firstIndex(of: self) { return "\(i + 1)" }
        return "0"
    }
}

/// The tag on one note.
struct LabNoteMark: Equatable, Hashable {
    var tag: LabTag
    var name: String

    /// The line for a mark: its words after the name, or the name alone.
    func line(_ words: String) -> String {
        if tag == .moment { return words.isEmpty ? "Marked moment" : words }
        return words.isEmpty ? name : "\(name): \(words)"
    }
}

/// Which machines the keys mean: the focused window's one, or the grid with what is selected in it.
enum LabMarkScope: Equatable {
    case machine(String)
    case grid(Set<String>)
}

enum LabTagRules {
    static let maxNameLength = 20
    /// How long a mark can be undone.
    static let undoSeconds: TimeInterval = 5

    static func canUndo(markedAt: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(markedAt)
        return age >= 0 && age <= undoSeconds
    }

    /// The mark a key press means. nil: not ours (let it through). Keys mark only while a take runs and no text field has
    /// the cursor; 1 to 4 bare, 0 for an untagged moment.
    static func key(characters: String, command: Bool, otherModifiers: Bool, recording: Bool, typing: Bool) -> LabTag? {
        guard recording, !typing, !otherModifiers else { return nil }
        if command { return nil }                       // ⌘M stays Minimize
        if characters == "0" { return .moment }   // M is Listen in a machine window
        guard characters.count == 1, let n = Int(characters), (1...LabTag.named.count).contains(n) else { return nil }
        return LabTag.named[n - 1]
    }

    /// The recorded machines a mark is about, in the take's order. A window means its machine; the grid means the selected
    /// ones, or every recorded one with nothing selected. Empty: what was meant is not being recorded.
    static func targets(_ scope: LabMarkScope, recorded: [String]) -> [String] {
        switch scope {
        case .machine(let id): return recorded.filter { $0 == id }
        case .grid(let selected): return selected.isEmpty ? recorded : recorded.filter(selected.contains)
        }
    }

    /// The notes to write: one about nobody in particular when the mark is about everyone, else one for each machine.
    static func noteDevices(targets: [String], recorded: [String]) -> [String?] {
        if targets.count > 1 && targets.count == recorded.count { return [nil] }
        return targets.map { $0 }
    }

    /// "Lab-01", "all machines" or "2 machines".
    static func who(targets: [String], recorded: [String], labels: [String: String]) -> String {
        if targets.count == 1 { return labels[targets[0]] ?? "1 machine" }
        return targets.count == recorded.count ? "all machines" : "\(targets.count) machines"
    }

    /// The pill's words.
    static func pill(_ mark: LabNoteMark, who: String, ms: Int) -> String {
        let s = max(0, ms) / 1000
        let time = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
        let what = mark.tag == .moment ? "Marked moment" : "Marked: \(mark.name)"
        return "\(what) \u{00B7} \(who) \u{00B7} \(time)"
    }

    /// A typed name as it is kept: one line, not too long; empty means the default.
    static func cleanedName(_ typed: String, for tag: LabTag) -> String {
        let t = typed.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? tag.defaultName : String(t.prefix(maxNameLength)).trimmingCharacters(in: .whitespaces)
    }

    static func name(of tag: LabTag, in stored: [String: String]) -> String {
        tag == .moment ? tag.defaultName : cleanedName(stored[tag.rawValue] ?? "", for: tag)
    }
}

/// `notes.jsonl` with tags. The lines are `ScreenroomNote`s with two more keys; `ScreenroomNotesFile` still reads them.
enum LabNotesFile {
    private struct Line: Encodable {
        let note: ScreenroomNote
        let mark: LabNoteMark
        enum Keys: String, CodingKey { case tag, tagName }
        func encode(to encoder: Encoder) throws {
            try note.encode(to: encoder)
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(mark.tag.rawValue, forKey: .tag)
            try c.encode(mark.name, forKey: .tagName)
        }
    }

    private struct Tagged: Decodable {
        var id: UUID
        var tag: String?
        var tagName: String?
    }

    /// Appends one note, with its tag when it has one.
    @discardableResult
    static func append(_ note: ScreenroomNote, mark: LabNoteMark?, in folder: URL) -> Bool {
        guard let mark else { return ScreenroomNotesFile.append(note, in: folder) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard var line = try? encoder.encode(Line(note: note, mark: mark)) else { return false }
        line.append(0x0A)
        let file = ScreenroomNotesFile.url(in: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) { return (try? line.write(to: file, options: .atomic)) != nil }
        guard let handle = try? FileHandle(forWritingTo: file) else { return false }
        defer { try? handle.close() }
        guard (try? handle.seekToEnd()) != nil else { return false }
        return (try? handle.write(contentsOf: line)) != nil
    }

    /// The tags, by note id. A tag this build does not know is left out; the note stays.
    static func marks(in folder: URL) -> [UUID: LabNoteMark] {
        var out: [UUID: LabNoteMark] = [:]
        for line in lines(in: folder) {
            guard let t = try? JSONDecoder().decode(Tagged.self, from: Data(line.utf8)),
                  let tag = t.tag.flatMap(LabTag.init(rawValue:)) else { continue }
            out[t.id] = LabNoteMark(tag: tag, name: t.tagName ?? tag.defaultName)
        }
        return out
    }

    /// Takes notes out (Undo). Every other line is kept exactly as it was.
    static func remove(_ ids: Set<UUID>, in folder: URL) {
        rewrite(in: folder) { id, line in ids.contains(id) ? nil : line }
    }

    /// Gives a mark its words.
    static func setText(_ text: String, of ids: Set<UUID>, in folder: URL) {
        rewrite(in: folder) { id, line in
            guard ids.contains(id), var object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return line }
            object["text"] = text
            let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
            return data.map { String(decoding: $0, as: UTF8.self) } ?? line
        }
    }

    private static func lines(in folder: URL) -> [String] {
        ((try? String(contentsOf: ScreenroomNotesFile.url(in: folder), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private static func rewrite(in folder: URL, _ change: (UUID, String) -> String?) {
        let kept = lines(in: folder).compactMap { line -> String? in
            guard let t = try? JSONDecoder().decode(Tagged.self, from: Data(line.utf8)) else { return line }
            return change(t.id, line)
        }
        try? kept.map { $0 + "\n" }.joined().write(to: ScreenroomNotesFile.url(in: folder), atomically: true, encoding: .utf8)
    }
}
