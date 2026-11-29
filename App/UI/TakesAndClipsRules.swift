//
//  TakesAndClipsRules.swift
//
//  The Watch page's one "Takes and clips" list as pure rules (Foundation
//  only, Tests/TakesAndClipsRulesTests.swift, docs/specs/editor-redesign.md
//  R7 to R13): takes in time order, each take's clips nested under it in time
//  order, an edited version listed after its source, which take a clip file
//  belongs to, the default names and the one rule for a typed name.
//
import Foundation

/// One video of a session, as plain values.
struct TakeClipItem: Equatable, Identifiable {
    enum Kind: Equatable { case take, clip }
    let id: URL
    var kind: Kind
    /// When it was recorded (a take), made or marked (a clip).
    var date: Date
    /// Seconds, once known.
    var length: Double?
    /// The time of day, as the row says it: "9:41 AM" for a take, "12:34" for a clip.
    var stamp: String
    /// The name someone typed, when there is one (already cleaned).
    var customName: String?
    /// A clip: the file name of the take it was cut from. Nil for a clip made
    /// from the clip buffer, which has no take.
    var clipOf: String?
    /// A take saved from the editor: the file name of the take it came from.
    var editedFrom: String?

    var fileName: String { id.lastPathComponent }
}

struct TakeClipRow: Identifiable, Equatable {
    let item: TakeClipItem
    /// 0 for a take, an edited version or a loose clip; 1 for a clip under its take.
    let depth: Int
    /// What the row says: the typed name, else the default.
    let name: String
    let isCustomName: Bool
    /// The line under the name: when it was recorded or saved. Nil for clips.
    let subtitle: String?
    var id: URL { item.id }
}

enum TakesAndClips {

    // MARK: Order

    /// Takes in time order; under each take its clips in time order, then its
    /// edited versions in time order. A clip with no take (or one whose take
    /// is gone) and an edit whose source is gone stand on their own, placed
    /// among the takes by their time.
    static func rows(_ items: [TakeClipItem]) -> [TakeClipRow] {
        func earlier(_ a: TakeClipItem, _ b: TakeClipItem) -> Bool {
            a.date != b.date ? a.date < b.date : a.fileName < b.fileName
        }
        let takes = items.filter { $0.kind == .take && $0.editedFrom == nil }.sorted(by: earlier)
        let takeNames = Set(takes.map(\.fileName))
        let loose = items.filter { item in
            switch item.kind {
            case .take: return item.editedFrom.map { !takeNames.contains($0) } ?? false
            case .clip: return item.clipOf.map { !takeNames.contains($0) } ?? true
            }
        }
        let top = (takes + loose).sorted(by: earlier)

        var number = 0
        var named: [String: String] = [:]   // file name -> the name shown, for "<name>, edited"
        var out: [TakeClipRow] = []

        func add(_ item: TakeClipItem, depth: Int, defaultName: String, subtitle: String?) {
            let name = item.customName ?? defaultName
            named[item.fileName] = name
            out.append(TakeClipRow(item: item, depth: depth, name: name,
                                   isCustomName: item.customName != nil, subtitle: subtitle))
        }

        for entry in top {
            switch entry.kind {
            case .clip:
                add(entry, depth: 0, defaultName: defaultClipName(stamp: entry.stamp), subtitle: nil)
            case .take where entry.editedFrom != nil:
                add(entry, depth: 0, defaultName: "Edited recording", subtitle: "Saved \(entry.stamp)")
            case .take:
                number += 1
                add(entry, depth: 0, defaultName: "Take \(number)", subtitle: entry.stamp)
                for clip in items.filter({ $0.kind == .clip && $0.clipOf == entry.fileName }).sorted(by: earlier) {
                    add(clip, depth: 1, defaultName: defaultClipName(stamp: clip.stamp), subtitle: nil)
                }
                for edit in items.filter({ $0.kind == .take && $0.editedFrom == entry.fileName }).sorted(by: earlier) {
                    let base = named[entry.fileName] ?? "Take \(number)"
                    add(edit, depth: 0, defaultName: "\(base), edited", subtitle: "Saved \(edit.stamp)")
                }
            }
        }
        return out
    }

    /// "Clip · 12:34".
    static func defaultClipName(stamp: String) -> String {
        stamp.isEmpty ? "Clip" : "Clip \u{00B7} \(stamp)"
    }

    // MARK: Which take a clip belongs to

    /// The take whose marks produced this clip file: the first take (in the
    /// order given, which is time order) that lists the file among the clip
    /// files its marks export to. Nil for a clip with no take.
    static func owner(ofClipFile fileName: String,
                      takes: [(take: String, clipFiles: [String])]) -> String? {
        takes.first { $0.clipFiles.contains(fileName) }?.take
    }

    // MARK: Names

    static let longestName = 80

    /// What a typed name becomes: trimmed, line breaks turned into spaces,
    /// cut at 80 characters. Nil when nothing is left, which means "go back
    /// to the default name". Two rows may share a name.
    static func cleanedName(_ typed: String) -> String? {
        let flat = typed.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !flat.isEmpty else { return nil }
        let cut = String(flat.prefix(longestName)).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? nil : cut
    }

    // MARK: Keyboard

    /// The row an arrow key moves to: one step, stopping at the ends. With no
    /// row picked, down picks the first and up the last.
    static func moved(in rows: [TakeClipRow], from current: URL?, by step: Int) -> URL? {
        guard !rows.isEmpty else { return nil }
        guard let current, let index = rows.firstIndex(where: { $0.id == current }) else {
            return step >= 0 ? rows.first?.id : rows.last?.id
        }
        return rows[min(rows.count - 1, max(0, index + step))].id
    }
}

// MARK: - Names kept in session.json

/// The `names` table of a session (file name to the name someone typed): one
/// place to set a name and one to forget it (R11, R12).
enum TakeNames {
    /// The table with `typed` applied to `file`: a cleaned name is stored, an
    /// empty one removes the entry (back to the default). Nil when nothing is
    /// left, so a session with no names writes no `names` key.
    static func setting(_ typed: String, for file: String, in names: [String: String]?) -> [String: String]? {
        var table = names ?? [:]
        if let name = TakesAndClips.cleanedName(typed) { table[file] = name } else { table[file] = nil }
        return table.isEmpty ? nil : table
    }

    /// A take or clip went to the Trash: its name goes with it.
    static func removing(_ file: String, from names: [String: String]?) -> [String: String]? {
        guard var table = names else { return nil }
        table[file] = nil
        return table.isEmpty ? nil : table
    }
}

// MARK: - The rename field

enum TakeRename {
    enum Outcome: Equatable {
        /// Nothing to write: the name is as it was.
        case unchanged
        /// Write this; nil goes back to the default name.
        case set(String?)
    }

    /// What losing focus or Return does with the field's text. `current` is
    /// the custom name now stored, nil when the row shows its default.
    static func commit(draft: String, current: String?) -> Outcome {
        let cleaned = TakesAndClips.cleanedName(draft)
        return cleaned == current ? .unchanged : .set(cleaned)
    }

    /// What the field starts with: the name as the row shows it.
    static func initialDraft(shownName: String) -> String { shownName }

    enum ListKey: Equatable { case previous, next, rename }

    /// The list's keys (R10): Up and Down move, Return renames. While a name
    /// is being typed the field has every key.
    static func listKey(keyCode: UInt16, renaming: Bool) -> ListKey? {
        guard !renaming else { return nil }
        switch keyCode {
        case 126: return .previous
        case 125: return .next
        case 36, 76: return .rename
        default: return nil
        }
    }
}

extension TakesAndClips {
    /// The time part of a clip's file name as a clock: "Clip 12-34-56 (5 min).mp4"
    /// gives "12:34:56 (5 min)". Anything else gives its name without the prefix and extension.
    static func clipStamp(fromFileName fileName: String) -> String {
        var name = (fileName as NSString).deletingPathExtension
        if name.hasPrefix("Clip ") { name.removeFirst("Clip ".count) }
        let parts = name.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parts.first else { return name }
        let pieces = first.split(separator: "-")
        guard pieces.count == 3, pieces.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isNumber) }) else { return name }
        let clock = pieces.joined(separator: ":")
        return parts.count > 1 ? "\(clock) \(parts[1])" : clock
    }
}

// MARK: - The link from an edited save back to its take (editor-redesign R88)

/// Which take an edited save came from: the source session's folder name and the take's file name. Written into
/// the new session's `session.json` (`editedFrom`) when the editor saves, so the source session's list can show
/// the edited version right after its take.
struct EditSource: Codable, Equatable {
    var folder: String
    var file: String

    /// The link for a take that sits in a session folder directly under the recordings folder; nil for a loose
    /// file or one from elsewhere (nothing to list it under).
    static func of(take: URL, recordingsRoot: URL) -> EditSource? {
        let parent = take.deletingLastPathComponent().standardizedFileURL
        guard parent.deletingLastPathComponent().standardizedFileURL.path == recordingsRoot.standardizedFileURL.path
        else { return nil }
        return EditSource(folder: parent.lastPathComponent, file: take.lastPathComponent)
    }
}

enum EditedVersions {
    /// A saved edit somewhere in the recordings folder: its video, and where it came from.
    struct Candidate: Equatable {
        var url: URL
        var date: Date
        var length: Double?
        var customName: String?
        var source: EditSource
    }

    /// The edited versions of this session's takes, as list items: each is a take whose `editedFrom` is the take's
    /// file name, so `TakesAndClips.rows` puts it right after its take (or on its own when that take is gone).
    static func items(forFolder folderName: String, among candidates: [Candidate], stamp: (Date) -> String) -> [TakeClipItem] {
        candidates.filter { $0.source.folder == folderName }.map { edit in
            TakeClipItem(id: edit.url, kind: .take, date: edit.date, length: edit.length, stamp: stamp(edit.date),
                         customName: edit.customName, clipOf: nil, editedFrom: edit.source.file)
        }
    }
}
