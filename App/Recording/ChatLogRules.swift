//
//  ChatLogRules.swift
//  Greenroom
//
//  The pure parts of "Save the chat" (docs/specs/recording-voices-and-chat.md
//  R8): one kept message, the readable line for it, the files it is written to
//  and how they are read back. Foundation only; the tests compile this file as
//  it is.
//

import Foundation

/// One chat message as a take keeps it.
struct ChatLogEntry: Codable, Equatable, Identifiable {
    var id: String
    /// The sender's display name ("You" for the owner).
    var sender: String
    var fromMe: Bool
    /// Went to one person, not everyone.
    var isPrivate: Bool
    /// For a private message you sent: the person it went to.
    var recipient: String?
    var text: String
    /// Names of attached files. The files themselves are not kept here.
    var files: [String]
    /// Wall time.
    var time: Date
    /// R8.2: milliseconds from the take's first frame, minus pauses.
    var positionMs: Int
}

enum ChatLogRules {
    /// R8.5: `m:ss`, or `h:mm:ss` from one hour.
    static func clock(ms: Int) -> String {
        let total = max(0, ms) / 1000
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// How a private message was sent, for a line or a row; nil for one to everyone.
    static func privateNote(_ entry: ChatLogEntry) -> String? {
        guard entry.isPrivate else { return nil }
        return entry.fromMe ? "privately to \(entry.recipient ?? "one person")" : "to you, privately"
    }

    /// Who said it, with how it was sent.
    static func who(_ entry: ChatLogEntry) -> String {
        privateNote(entry).map { "\(entry.sender) (\($0))" } ?? entry.sender
    }

    /// R8.5: one message as it reads in `chat.txt` (continuation lines indented to line up).
    static func line(_ entry: ChatLogEntry) -> String {
        let stamp = clock(ms: entry.positionMs)
        let head = "\(stamp)  "
        let name = who(entry)
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: String
        if entry.files.isEmpty {
            body = "\(name): \(text)"
        } else {
            let noun = entry.files.count == 1 ? "a file" : "\(entry.files.count) files"
            body = "\(name) sent \(noun): \(entry.files.joined(separator: ", "))"
            if !text.isEmpty { body += ". \(text)" }
        }
        let indent = String(repeating: " ", count: head.count)
        let rows = body.components(separatedBy: .newlines)
        return head + ([rows[0]] + rows.dropFirst().map { indent + $0 }).joined(separator: "\n")
    }

    /// The whole text file, in position order (ties keep arrival order).
    static func text(_ entries: [ChatLogEntry]) -> String {
        let ordered = entries.enumerated().sorted {
            $0.element.positionMs != $1.element.positionMs
                ? $0.element.positionMs < $1.element.positionMs : $0.offset < $1.offset
        }.map(\.element)
        return ordered.map(line).joined(separator: "\n") + (ordered.isEmpty ? "" : "\n")
    }
}

/// The three files of a take's chat, beside its MP4.
/// Rooms: what was written to one person stays between the two. It is not saved with a recording, and a file from
/// before that rule which holds such lines does not leave this Mac.
enum RoomPrivateLines {
    static func mayKeep(isPrivate: Bool, inRoom: Bool) -> Bool { !(isPrivate && inRoom) }

    static func holds(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        // Feedback is for the people who can edit: they read it from the service, never from a copy that was sent.
        if name == "crew.json" || name == "notes.jsonl" { return true }
        guard name.hasSuffix(".chat.json") || name.hasSuffix(".chat.txt") else { return false }
        // The text says what the list beside it does.
        guard let data = try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("json")),
              let lines = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return true }
        return lines.contains { $0["isPrivate"] as? Bool != false }
    }
}

enum ChatLogStore {
    static func textURL(for recording: URL) -> URL { TakeFiles.url(.chatText, for: recording) }
    static func jsonURL(for recording: URL) -> URL { TakeFiles.url(.chatJSON, for: recording) }
    static func linesURL(for recording: URL) -> URL { TakeFiles.url(.chatLines, for: recording) }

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

    /// R8.4: one entry as a line of the `.jsonl` (no newline inside).
    static func jsonLine(_ entry: ChatLogEntry) -> Data? { try? encoder().encode(entry) }

    /// R8.6: entries from `.jsonl` content; a line that does not decode is skipped.
    static func parseLines(_ data: Data) -> [ChatLogEntry] {
        let d = decoder()
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? d.decode(ChatLogEntry.self, from: Data($0)) }
    }

    static func encodeList(_ entries: [ChatLogEntry]) -> Data? {
        let e = encoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? e.encode(entries)
    }

    static func decodeList(_ data: Data) -> [ChatLogEntry]? { try? decoder().decode([ChatLogEntry].self, from: data) }

    /// Appends one entry to the `.jsonl`, creating it when needed.
    @discardableResult
    static func append(_ entry: ChatLogEntry, for recording: URL) -> Bool {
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

    /// R8.4: writes `.json` and `.txt` from what was kept and removes the `.jsonl`.
    /// Nothing is written when there are no entries (and a stray `.jsonl` goes).
    /// `entries` empty falls back to the `.jsonl` (a take that was cut short).
    static func finish(_ entries: [ChatLogEntry], for recording: URL) {
        var all = entries
        if all.isEmpty, let data = try? Data(contentsOf: linesURL(for: recording)) { all = parseLines(data) }
        TakeFiles.finishLog(lines: linesURL(for: recording)) {
            guard !all.isEmpty else { return true }
            try? ChatLogRules.text(all).write(to: textURL(for: recording), atomically: true, encoding: .utf8)
            guard let data = encodeList(all) else { return false }
            return (try? data.write(to: jsonURL(for: recording), options: .atomic)) != nil
        }
    }

    /// The take's kept chat, in position order; falls back to the `.jsonl` of a take that never finished.
    static func load(for recording: URL) -> [ChatLogEntry] {
        let list: [ChatLogEntry]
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
