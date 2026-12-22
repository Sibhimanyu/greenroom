//
//  QuestionLog.swift
//  Greenroom
//
//  The question log of a take (docs/specs/stage-questions.md Q2): what happened to audience questions and when, on the
//  recording's own clock (seconds from the first frame, pauses removed: the notes' and the chat's clock). A log of FACTS, never
//  a list of states, so nothing is lost when a question is shown twice, reopened, or still on screen when the recording stops.
//  The files sit beside the take like chat and reactions: a crash-safe `.questions.jsonl` (one line per event, appended as it
//  happens) and the final `.questions.json` (`{"version":1,"events":[...]}`) written when the take ends.
//  An edit is logged with the old and the new words. A private reply is logged as "a reply was sent" and never its words (Q2.7). Foundation only; the tests compile this file.
//

import Foundation

/// One thing that happened to one question.
struct QuestionLogEvent: Codable, Equatable {
    enum Kind: String, Codable, Equatable {
        case asked, shown, offScreen, answered, reopened, replied, edited, deleted, restored
    }

    /// Why a question left the screen.
    enum End: String, Codable, Equatable {
        case answered, hidden, replaced, deleted
    }

    /// Seconds into the recording, pauses removed.
    var t: Double
    /// ISO 8601 date and time of day it happened (the wall clock).
    var at: String
    var event: Kind
    /// The question's id.
    var id: String
    /// `asked` only: the words and the asker's name (empty for a question the host typed).
    var text: String?
    var name: String?
    /// Who did it: "Host", or a co-host's name. Absent when it is not known (the audience, or a change that came back from the service).
    var by: String?
    /// `offScreen` only.
    var end: End?
    /// `asked` and `shown` written when the recording began: the question was already there.
    var before: Bool?
    /// `edited` only: the words before this edit (`text` holds the new ones). The log keeps every version, so nothing is lost.
    var was: String?
}

/// The two files of a take's questions.
enum QuestionLogStore {
    static func jsonURL(for recording: URL) -> URL { TakeFiles.url(.questionsJSON, for: recording) }
    static func linesURL(for recording: URL) -> URL { TakeFiles.url(.questionsLines, for: recording) }

    static let version = 1

    private struct Document: Codable {
        var version: Int
        var events: [QuestionLogEvent]
    }

    private static func encoder(pretty: Bool = false) -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return e
    }

    /// One event as a line of the `.jsonl` (no newline inside).
    static func jsonLine(_ event: QuestionLogEvent) -> Data? { try? encoder().encode(event) }

    /// Events from `.jsonl` content; a line that does not decode (a torn last line after a crash) is skipped.
    static func parseLines(_ data: Data) -> [QuestionLogEvent] {
        let d = JSONDecoder()
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? d.decode(QuestionLogEvent.self, from: Data($0)) }
    }

    static func encodeList(_ events: [QuestionLogEvent]) -> Data? {
        try? encoder(pretty: true).encode(Document(version: version, events: events))
    }

    static func decodeList(_ data: Data) -> [QuestionLogEvent]? {
        (try? JSONDecoder().decode(Document.self, from: data))?.events
    }

    /// Appends one event to the `.jsonl`, creating it when needed.
    @discardableResult
    static func append(_ event: QuestionLogEvent, for recording: URL) -> Bool {
        guard var line = jsonLine(event) else { return false }
        line.append(UInt8(ascii: "\n"))
        let url = linesURL(for: recording)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            return (try? handle.write(contentsOf: line)) != nil
        }
        return (try? line.write(to: url, options: .atomic)) != nil
    }

    /// Writes `.questions.json` from what was kept and removes the `.jsonl`. Nothing is written without events (and a stray
    /// `.jsonl` goes). An empty `events` falls back to the `.jsonl` (a take that was cut short).
    static func finish(_ events: [QuestionLogEvent], for recording: URL) {
        var all = events
        if all.isEmpty, let data = try? Data(contentsOf: linesURL(for: recording)) { all = parseLines(data) }
        TakeFiles.finishLog(lines: linesURL(for: recording)) {
            guard !all.isEmpty else { return true }
            guard let data = encodeList(all) else { return false }
            return (try? data.write(to: jsonURL(for: recording), options: .atomic)) != nil
        }
    }

    /// The take's events in time order (ties keep their order); falls back to the `.jsonl` of a take that never finished.
    /// A take without the file has none (Q2.8).
    static func load(for recording: URL) -> [QuestionLogEvent] {
        let list: [QuestionLogEvent]
        if let data = try? Data(contentsOf: jsonURL(for: recording)), let decoded = decodeList(data) {
            list = decoded
        } else if let data = try? Data(contentsOf: linesURL(for: recording)) {
            list = parseLines(data)
        } else {
            list = []
        }
        return list.enumerated().sorted {
            $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset
        }.map(\.element)
    }
}
