//
//  TakeVersionRules.swift
//  Greenroom
//
//  Versions of a take's edit as pure decisions (Foundation only; Tests/TakeVersionRulesTests.swift). Saving in the editor keeps
//  a frozen copy of the edit document as a VERSION, in `<take>.versions/` (`TakeVersionStore` is the disk). The folder is made
//  to be synced file by file (WorkDrive, iCloud) and edited from more than one Mac, so:
//
//    <id>.version.json   written once, never changed: format, id, created, author, parent, summary, the whole edit
//    <id>.meta.json      the name and note of a version (small, replaced whole; the newest `updated` wins)
//    <id>.deleted        a tombstone: the version is hidden, nothing is unlinked (removing the tombstone undoes it)
//
//  `<id>` is `20261218T101500Z-a1b2c3d4`: the creation time and eight random hex characters, so two Macs saving at the same
//  moment never write the same file. Version NUMBERS are only a display: the position in the list sorted by creation time.
//  There is no index file: the list is always built by reading the folder. A copy a sync tool made of a file ("x (1).json",
//  "x 2.json", "conflicted copy") is read as the version it holds, and ignored when it holds one we already have. A file that
//  is damaged, cut short or written by a newer Greenroom is listed as "This version can't be opened"; it never stops the others.
//  Inside a version, paths of files that live in the session folder (or beside it) are kept relative to it, with the absolute
//  path as the fallback.
//
//  Spec: editor-redesign R137 to R150
//

import Foundation

// MARK: - What a version says about itself

/// A few facts for the history list, taken when the version is made. Every field may be missing (a later version adds some).
struct VersionSummary: Codable, Equatable {
    /// The length of the video after the edits, seconds.
    var lengthSeconds: Double?
    var cuts: Int?
    var speedChanges: Int?
    /// Text, arrows and blurs drawn on the picture.
    var marks: Int?
    var joins: Int?
    /// Camera moves and other timed edits of the screen and camera.
    var cameraEdits: Int?
    var trimmed: Bool?
    var cropped: Bool?
    var music: Bool?
    var effects: Bool?
    var voiceMix: Bool?

    static func make(of d: TakeEditDocument, lengthSeconds: Double?) -> VersionSummary {
        func count(_ n: Int) -> Int? { n > 0 ? n : nil }
        func flag(_ b: Bool) -> Bool? { b ? true : nil }
        var s = VersionSummary()
        s.lengthSeconds = lengthSeconds
        s.cuts = count(d.cuts.count)
        s.speedChanges = count(d.speed.count)
        s.marks = count(d.annotations.count)
        s.joins = count(d.joins.count)
        s.cameraEdits = count(d.arrangement.edits.edits.count)
        s.trimmed = flag(d.trimStart > 0 || d.trimEnd != nil)
        s.cropped = flag(d.crop != nil)
        s.music = flag(d.music != nil)
        s.effects = flag(!d.effects.isEmpty)
        s.voiceMix = flag(d.voices != nil)
        return s
    }

    /// "4 min 12 s · 3 cuts · 2 marks": the parts that exist, in a fixed order.
    var line: String {
        var parts: [String] = []
        if let seconds = lengthSeconds { parts.append(VersionWords.length(seconds)) }
        func plural(_ n: Int?, _ one: String, _ many: String) {
            guard let n, n > 0 else { return }
            parts.append("\(n) \(n == 1 ? one : many)")
        }
        plural(cuts, "cut", "cuts")
        plural(speedChanges, "speed change", "speed changes")
        plural(marks, "mark", "marks")
        plural(joins, "joined take", "joined takes")
        plural(cameraEdits, "camera edit", "camera edits")
        if trimmed == true { parts.append("trimmed") }
        if cropped == true { parts.append("cropped") }
        if music == true { parts.append("music") }
        if effects == true { parts.append("effects") }
        if voiceMix == true { parts.append("voice mix") }
        return parts.joined(separator: " \u{B7} ")
    }
}

/// One saved version: what is in a `<id>.version.json`.
struct TakeVersion: Equatable, Identifiable {
    static let currentFormat = 1

    var id: String
    var created: Date
    var author: String
    /// The version this one was made from (the latest one the editor knew of), if any.
    var parent: String?
    var summary: VersionSummary
    /// The frozen edit, with relative paths filled in (`VersionPaths.snapshot`).
    var edit: TakeEditDocument
    /// How this version's video would line up with the take clock (docs/specs/time-maps.md TM6); nil for a version saved before maps.
    var timeMap: TimeMap?
}

extension TakeVersion: Codable {
    private enum Key: String, CodingKey { case format, id, created, author, parent, summary, edit, timeMap }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        guard try c.decode(Int.self, forKey: .format) <= Self.currentFormat else {
            throw DecodingError.dataCorruptedError(forKey: .format, in: c, debugDescription: "newer format")
        }
        id = try c.decode(String.self, forKey: .id)
        guard let date = VersionTime.date(from: try c.decode(String.self, forKey: .created)) else {
            throw DecodingError.dataCorruptedError(forKey: .created, in: c, debugDescription: "date")
        }
        created = date
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        parent = try c.decodeIfPresent(String.self, forKey: .parent)
        summary = try c.decodeIfPresent(VersionSummary.self, forKey: .summary) ?? VersionSummary()
        edit = try c.decode(TakeEditDocument.self, forKey: .edit)
        timeMap = try c.decodeIfPresent(TimeMap.self, forKey: .timeMap)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(Self.currentFormat, forKey: .format)
        try c.encode(id, forKey: .id)
        try c.encode(VersionTime.string(from: created), forKey: .created)
        try c.encode(author, forKey: .author)
        try c.encodeIfPresent(parent, forKey: .parent)
        try c.encode(summary, forKey: .summary)
        try c.encode(edit, forKey: .edit)
        try c.encodeIfPresent(timeMap, forKey: .timeMap)
    }
}

/// The name and note someone gave a version: `<id>.meta.json`.
struct VersionMeta: Codable, Equatable {
    static let currentFormat = 1
    var format: Int? = VersionMeta.currentFormat
    var name: String?
    var note: String?
    var updated: String?

    var isEmpty: Bool { (name ?? "").isEmpty && (note ?? "").isEmpty }
}

/// The tombstone: `<id>.deleted`.
struct VersionTombstone: Codable, Equatable {
    var format: Int? = 1
    var deleted: String?
}

// MARK: - Time and ids

enum VersionTime {
    static func string(from date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static func date(from string: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: string) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: string)
    }
}

enum VersionID {
    /// `20261218T101500Z-a1b2c3d4`: 25 characters, only [0-9TZ-a-f], so it is a safe name on every file system.
    static let length = 25

    static func make(created: Date, random: UInt32 = UInt32.random(in: 0...UInt32.max)) -> String {
        stamp(created) + "-" + String(format: "%08x", random)
    }

    static func isValid(_ id: String) -> Bool {
        let chars = Array(id.utf8)
        guard chars.count == length else { return false }
        for (i, c) in chars.enumerated() {
            switch i {
            case 0..<8, 9..<15: guard (48...57).contains(c) else { return false }
            case 8: guard c == UInt8(ascii: "T") else { return false }
            case 15: guard c == UInt8(ascii: "Z") else { return false }
            case 16: guard c == UInt8(ascii: "-") else { return false }
            default: guard (48...57).contains(c) || (97...102).contains(c) else { return false }
            }
        }
        return true
    }

    /// The time written into an id (so a version whose file cannot be read still has a place in the list).
    static func date(of id: String) -> Date? {
        guard isValid(id) else { return nil }
        let s = Array(id)
        let text = "\(String(s[0..<4]))-\(String(s[4..<6]))-\(String(s[6..<8]))T\(String(s[9..<11])):\(String(s[11..<13])):\(String(s[13..<15]))Z"
        return VersionTime.date(from: text)
    }

    /// The id a file name begins with, if it begins with one.
    static func prefix(of name: String) -> String? {
        guard name.count >= length else { return nil }
        let head = String(name.prefix(length))
        return isValid(head) ? head : nil
    }

    private static func stamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    static func versionFile(_ id: String) -> String { id + ".version.json" }
    static func metaFile(_ id: String) -> String { id + ".meta.json" }
    static func tombstoneFile(_ id: String) -> String { id + ".deleted" }
}

// MARK: - Reading one file

enum VersionRead: Equatable {
    case version(TakeVersion)
    /// The id and time are what could still be read from the file (nil: nothing).
    case cannotOpen(id: String?, created: Date?, reason: CannotOpen)

    enum CannotOpen: Equatable {
        /// Not JSON, cut short, or fields missing.
        case damaged
        /// Written by a newer Greenroom.
        case newerFormat
    }
}

enum VersionFileReader {
    private struct Header: Decodable {
        var format: Int?
        var id: String?
        var created: String?
    }

    static func read(_ data: Data) -> VersionRead {
        let header = try? JSONDecoder().decode(Header.self, from: data)
        let created = header?.created.flatMap(VersionTime.date(from:))
        if let format = header?.format, format > TakeVersion.currentFormat {
            return .cannotOpen(id: header?.id, created: created, reason: .newerFormat)
        }
        guard let version = try? JSONDecoder().decode(TakeVersion.self, from: data),
              version.edit.version <= TakeEditDocument.currentVersion else {
            // The edit itself may be from a newer Greenroom.
            let newerEdit = header?.format != nil && (try? JSONDecoder().decode(TakeVersion.self, from: data)) == nil
                && editIsNewer(data)
            return .cannotOpen(id: header?.id, created: created, reason: newerEdit ? .newerFormat : .damaged)
        }
        return .version(version)
    }

    private static func editIsNewer(_ data: Data) -> Bool {
        struct Probe: Decodable { struct E: Decodable { var version: Int? }; var edit: E? }
        guard let v = (try? JSONDecoder().decode(Probe.self, from: data))?.edit?.version else { return false }
        return v > TakeEditDocument.currentVersion
    }
}

// MARK: - The list

/// One file in the versions folder, as the scanner is given it (`data` nil: it could not be read).
struct VersionFile: Equatable {
    var name: String
    var data: Data?
}

/// One line of the history.
struct VersionEntry: Equatable, Identifiable {
    var id: String
    /// 1, 2, 3 by creation time, deleted ones included so a number never moves; nil when the version has no readable time.
    var number: Int?
    var created: Date?
    var author: String
    var name: String?
    var note: String?
    var summary: VersionSummary
    var isDeleted: Bool
    var deletedAt: Date?
    /// Nil: this version can't be opened (`cannotOpen` says why).
    var version: TakeVersion?
    var cannotOpen: VersionRead.CannotOpen?
    /// The file it was read from.
    var fileName: String

    var isReadable: Bool { version != nil }
}

enum VersionScan {
    /// Builds the history from what is in the folder. Never throws; anything it cannot use is skipped or shown as unreadable.
    static func entries(from files: [VersionFile]) -> [VersionEntry] {
        var candidates: [String: (file: VersionFile, read: VersionRead)] = [:]
        var metas: [String: [VersionMeta]] = [:]
        var tombstones: [String: [Date?]] = [:]

        for file in files where !file.name.hasPrefix(".") {
            let name = file.name
            let id = VersionID.prefix(of: name)
            if let id, name.contains(".meta") {
                if let data = file.data, let meta = try? JSONDecoder().decode(VersionMeta.self, from: data) { metas[id, default: []].append(meta) }
            } else if let id, name.contains(".deleted") {
                let stone = file.data.flatMap { try? JSONDecoder().decode(VersionTombstone.self, from: $0) }
                tombstones[id, default: []].append(stone?.deleted.flatMap(VersionTime.date(from:)))
            } else if name.contains(".version"), name.contains(".json") {
                let read = file.data.map(VersionFileReader.read) ?? .cannotOpen(id: nil, created: nil, reason: .damaged)
                var key = id
                if case .version(let v) = read { key = v.id }
                else if case .cannotOpen(let found, _, _) = read, found.map(VersionID.isValid) == true { key = found }
                guard let key else { continue }
                if let existing = candidates[key] {
                    // A copy of a version we already have: the one with the proper name, and a readable one, stays.
                    if !prefer(new: (file, read), over: existing, id: key) { continue }
                }
                candidates[key] = (file, read)
            }
        }

        var entries: [VersionEntry] = []
        for (id, found) in candidates {
            let meta = metas[id]?.max { ($0.updated ?? "") < ($1.updated ?? "") }
            let stones = tombstones[id]
            var entry = VersionEntry(id: id, number: nil, created: VersionID.date(of: id), author: "",
                                     name: meta?.name.flatMap { $0.isEmpty ? nil : $0 }, note: meta?.note.flatMap { $0.isEmpty ? nil : $0 },
                                     summary: VersionSummary(), isDeleted: stones != nil, deletedAt: stones?.compactMap { $0 }.max(),
                                     version: nil, cannotOpen: nil, fileName: found.file.name)
            switch found.read {
            case .version(let v):
                entry.version = v
                entry.created = v.created
                entry.author = v.author
                entry.summary = v.summary
            case .cannotOpen(_, let created, let reason):
                entry.created = created ?? entry.created
                entry.cannotOpen = reason
            }
            entries.append(entry)
        }
        entries.sort { a, b in
            switch (a.created, b.created) {
            case let (x?, y?): return x != y ? x < y : a.id < b.id
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.id < b.id
            }
        }
        var next = 1
        for i in entries.indices where entries[i].created != nil {
            entries[i].number = next
            next += 1
        }
        return entries
    }

    private static func prefer(new: (file: VersionFile, read: VersionRead), over old: (file: VersionFile, read: VersionRead), id: String) -> Bool {
        func readable(_ r: VersionRead) -> Bool { if case .version = r { return true } else { return false } }
        if readable(new.read) != readable(old.read) { return readable(new.read) }
        let proper = VersionID.versionFile(id)
        if new.file.name == proper { return true }
        if old.file.name == proper { return false }
        return new.file.name < old.file.name
    }
}

// MARK: - Decisions

enum VersionRules {
    static let saveUpgradeNoteKey = "editor.saveVersionUpgradeNoteDismissed"
    static let saveUpgradeNote = "Save now keeps a version. Export makes the video file."
    static func showSaveUpgradeNote(alreadyDismissed: Bool, saveSucceeded: Bool) -> Bool {
        saveSucceeded && !alreadyDismissed
    }

    /// The version Watch plays when nobody picked one: the newest that can be opened and is not deleted. Nil: the original.
    static func latest(_ entries: [VersionEntry]) -> VersionEntry? {
        entries.last { $0.isReadable && !$0.isDeleted }
    }

    static func shown(_ entries: [VersionEntry]) -> [VersionEntry] { entries.filter { !$0.isDeleted } }
    static func deleted(_ entries: [VersionEntry]) -> [VersionEntry] { entries.filter(\.isDeleted) }

    /// What the person asked Watch to show.
    enum Choice: Equatable {
        /// The latest version, whatever it is now (a version that arrives from another Mac becomes it).
        case latest
        case original
        case version(String)
    }

    enum Showing: Equatable {
        case original
        case version(VersionEntry)

        var versionID: String? { if case .version(let e) = self { return e.id } else { return nil } }
    }

    /// A choice that no longer holds (the version was deleted, or cannot be opened) falls back to the latest.
    static func resolve(_ choice: Choice, in entries: [VersionEntry]) -> Showing {
        switch choice {
        case .original: return .original
        case .latest: return latest(entries).map(Showing.version) ?? .original
        case .version(let id):
            if let entry = entries.first(where: { $0.id == id && $0.isReadable && !$0.isDeleted }) { return .version(entry) }
            return latest(entries).map(Showing.version) ?? .original
        }
    }

    /// "Version 3 \u{B7} Latest", "Version 2", "Original recording".
    static func pickerLabel(_ showing: Showing, in entries: [VersionEntry]) -> String {
        switch showing {
        case .original: return "Original recording"
        case .version(let entry):
            let isLatest = latest(entries)?.id == entry.id
            return title(entry) + (isLatest ? " \u{B7} Latest" : "")
        }
    }

    static func title(_ entry: VersionEntry) -> String {
        entry.number.map { "Version \($0)" } ?? "Version"
    }

    /// The saved name or note, after the number: "Version 3 \u{B7} Final for YouTube".
    static func titleWithName(_ entry: VersionEntry) -> String {
        guard let name = entry.name, !name.isEmpty else { return title(entry) }
        return title(entry) + " \u{B7} " + name
    }

    /// "Unsaved changes": the working draft is not what the latest version holds. With no version yet, any edit is unsaved.
    static func hasUnsavedChanges(draft: TakeEditDocument, latest: TakeEditDocument?) -> Bool {
        guard let latest else { return !draft.isEmpty }
        return comparable(draft) != comparable(latest)
    }

    /// The edit alone: without what only says where a draft came from or how long a joined file is.
    static func comparable(_ document: TakeEditDocument) -> TakeEditDocument {
        var d = document
        d.baseVersion = nil
        d.joins = d.joins.map { var j = $0; j.duration = nil; return j }
        return d
    }

    // Saving over someone else (R157)

    static let newerAskTitle = "A newer version is there"
    static let saveAnyway = "Save Anyway"
    static let keepEditing = "Keep Editing"

    /// What to ask before saving, or nil. Asked when the latest version is someone else's and the draft was not started from it.
    /// A draft from before this was kept (`base` nil) is not asked about.
    static func askBeforeSave(base: String?, latest: VersionEntry?, me: String) -> String? {
        guard let base, let latest, latest.id != base, latest.author != me else { return nil }
        let who = latest.author.isEmpty ? "Someone" : latest.author
        return "\(who) saved \(title(latest)) after you started this edit. Your new version will not include those changes."
    }

    /// The version the new one is made from: the draft's own base; the latest when that is not known.
    static func parent(base: String?, latest: VersionEntry?) -> String? {
        guard let base else { return latest?.id }
        return base.isEmpty ? nil : base
    }

    /// What a draft says it started from when it is opened.
    static func baseOnOpen(_ draft: TakeEditDocument, latest: VersionEntry?) -> String? {
        draft.baseVersion ?? (draft.editingIsEmpty ? latest?.id ?? "" : nil)
    }

    // Deleting

    /// Deleting hides a version (a tombstone); the file stays, and "Undo" brings it back until it is purged.
    static let retentionDays = 30

    static func deleteTitle(_ entry: VersionEntry) -> String { "Delete \(titleWithName(entry))?" }

    static func deleteMessage(_ entry: VersionEntry, remaining: Int) -> String {
        remaining <= 1
            ? "This is the only version. Watch will play the original recording until you save another. You can undo this for \(retentionDays) days."
            : "Your recording and the other versions stay as they are. You can undo this for \(retentionDays) days."
    }

    /// Any version can be deleted; the last one leaves the original recording playing.
    static func canDelete(_ entry: VersionEntry) -> Bool { !entry.isDeleted }

    static func isPurgeable(deletedAt: Date?, now: Date) -> Bool {
        guard let deletedAt else { return false }
        return now.timeIntervalSince(deletedAt) > Double(retentionDays) * 86_400
    }

    // Restoring

    static let restoreAskTitle = "Replace your unsaved changes?"
    static let restoreAskMessage = "The working draft has changes that are not in any version. Restoring puts this version in their place. Save first to keep them."

    static func restoreNeedsAsk(hasUnsavedChanges: Bool) -> Bool { hasUnsavedChanges }

    // Words

    static let cannotOpenLine = "This version can't be opened"

    static func cannotOpenDetail(_ reason: VersionRead.CannotOpen?) -> String {
        reason == .newerFormat ? "It was saved by a newer Greenroom. Update the app to open it." : "Its file is damaged or still syncing."
    }

    static func savedMessage(_ entry: VersionEntry) -> String { "Saved as \(title(entry))" }
    static let alreadySaved = "Nothing new to save."

    /// A file name for an export: only [A-Za-z0-9._-], short.
    static func exportFileName(take: String, number: Int?, ext: String) -> String {
        let base = safeName(take, limit: 40)
        let tag = number.map { "-V\($0)" } ?? "-original"
        return "\(base)\(tag).\(ext)"
    }

    static func safeName(_ text: String, limit: Int) -> String {
        var out = ""
        var lastDash = false
        for scalar in text.unicodeScalars {
            let ok = (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122) || scalar == "." || scalar == "_" || scalar == "-"
            if ok { out.unicodeScalars.append(scalar); lastDash = false } else if !lastDash, !out.isEmpty { out.append("-"); lastDash = true }
        }
        while out.hasSuffix("-") || out.hasSuffix(".") { out.removeLast() }
        out = String(out.prefix(limit))
        return out.isEmpty ? "Recording" : out
    }
}

enum VersionWords {
    static func length(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return "\(h) h \(m) min" }
        if m > 0 { return s == 0 ? "\(m) min" : "\(m) min \(s) s" }
        return "\(s) s"
    }
}

// MARK: - Paths inside a version

/// Relative paths in a version: a file inside the session folder, or in a folder beside it (another session's take), is kept as
/// a path from the session folder; the absolute path stays as the fallback. Both are read back (`resolved`).
enum VersionPaths {
    static func relative(_ path: String, from folder: URL) -> String? {
        let base = folder.standardizedFileURL.pathComponents
        let target = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        if target.count > base.count, Array(target.prefix(base.count)) == base {
            return target.dropFirst(base.count).joined(separator: "/")
        }
        let parent = Array(base.dropLast())
        if parent.count > 1, target.count > parent.count + 1, Array(target.prefix(parent.count)) == parent {
            return (["..", ] + target.dropFirst(parent.count)).joined(separator: "/")
        }
        return nil
    }

    /// Nil for a path that tries to leave the allowed places (absolute, or more than one "..", or "..", in the middle).
    static func absolute(_ relative: String, from folder: URL) -> String? {
        guard !relative.hasPrefix("/"), !relative.isEmpty else { return nil }
        let parts = relative.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty, parts.dropFirst().allSatisfy({ $0 != ".." && $0 != "." }), parts.first != "." else { return nil }
        return URL(fileURLWithPath: relative, relativeTo: folder.standardizedFileURL).standardizedFileURL.path
    }

    /// What is written in a version: relative paths added where the file is in or beside the session folder.
    static func snapshot(_ document: TakeEditDocument, sessionFolder: URL) -> TakeEditDocument {
        var d = document
        d.baseVersion = nil   // a version's own `parent` says this
        d.joins = d.joins.map { var j = $0; j.relativePath = relative(j.path, from: sessionFolder); return j }
        if var m = d.music { m.relativePath = relative(m.path, from: sessionFolder); d.music = m }
        return d
    }

    /// What is read from a version: the relative path wins when the file is there, else the absolute one stands.
    static func resolved(_ document: TakeEditDocument, sessionFolder: URL,
                         exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> TakeEditDocument {
        func pick(path: String, relative rel: String?) -> String {
            if let rel, let abs = absolute(rel, from: sessionFolder), exists(abs) { return abs }
            return path
        }
        var d = document
        d.joins = d.joins.map { var j = $0; j.path = pick(path: j.path, relative: j.relativePath); j.relativePath = nil; return j }
        if var m = d.music { m.path = pick(path: m.path, relative: m.relativePath); m.relativePath = nil; d.music = m }
        return d
    }

    /// Paths a version still holds that are not relative (they depend on this Mac's folders).
    static func absoluteOnly(_ document: TakeEditDocument) -> [String] {
        document.joins.filter { $0.relativePath == nil }.map(\.path) + (document.music.flatMap { $0.relativePath == nil ? [$0.path] : nil } ?? [])
    }
}
