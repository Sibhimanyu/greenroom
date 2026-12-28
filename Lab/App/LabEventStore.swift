//
//  LabEventStore.swift
//
//  The Lab event log on disk: the thin runner over `LabEventRules`, shaped like `ChatLogStore`
//  (App/Recording/ChatLogRules.swift) and `ReactionLogStore`: append a line live, write the final `.json` at
//  stop and remove the `.jsonl`, and read either back (the `.jsonl` of a take that never finished, too).
//
import Foundation

enum LabEventStore {
    /// Appends one event to `T.lab.jsonl`, creating it when needed. Safe to call from any queue.
    @discardableResult
    static func append(_ event: LabEvent, for take: URL) -> Bool {
        guard var line = LabEventRules.jsonLine(event) else { return false }
        line.append(UInt8(ascii: "\n"))
        let url = LabTakeFiles.url(.eventsLines, for: take)
        if !FileManager.default.fileExists(atPath: url.path) {
            return (try? line.write(to: url, options: .atomic)) != nil
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        return (try? handle.write(contentsOf: line)) != nil
    }

    /// Replaces the live `.jsonl` with `events` (an event was taken back).
    static func rewrite(_ events: [LabEvent], for take: URL) {
        var data = Data()
        for event in events {
            guard let line = LabEventRules.jsonLine(event) else { continue }
            data.append(line); data.append(UInt8(ascii: "\n"))
        }
        try? data.write(to: LabTakeFiles.url(.eventsLines, for: take), options: .atomic)
    }

    /// Writes `T.lab.json` from `events` (the `.jsonl` when none are given: a take cut short) and removes the
    /// `.jsonl`. With nothing at all, no file is written. Returns the events written.
    @discardableResult
    static func finish(_ events: [LabEvent], for take: URL) -> [LabEvent] {
        let fm = FileManager.default
        let lines = LabTakeFiles.url(.eventsLines, for: take)
        var all = events
        if all.isEmpty, let data = try? Data(contentsOf: lines) { all = LabEventRules.parseLines(data) }
        guard !all.isEmpty else { try? fm.removeItem(at: lines); return [] }
        // The live file goes only once the final one is on disk: a full disk must not cost both. `load` reads either.
        if let data = LabEventRules.encodeList(all),
           (try? data.write(to: LabTakeFiles.url(.eventsJSON, for: take), options: .atomic)) != nil { try? fm.removeItem(at: lines) }
        return LabEventRules.sorted(all)
    }

    /// The take's events in time order; falls back to the `.jsonl` of a take that never finished.
    static func load(for take: URL) -> [LabEvent] {
        if let data = try? Data(contentsOf: LabTakeFiles.url(.eventsJSON, for: take)),
           let list = LabEventRules.decodeList(data) { return LabEventRules.sorted(list) }
        if let data = try? Data(contentsOf: LabTakeFiles.url(.eventsLines, for: take)) {
            return LabEventRules.sorted(LabEventRules.parseLines(data))
        }
        return []
    }

    /// Adds derived events (tester.speech, found after the take) to the final file.
    @discardableResult
    static func add(_ extra: [LabEvent], for take: URL) -> Bool {
        let all = load(for: take) + extra
        guard let data = LabEventRules.encodeList(all) else { return false }
        return (try? data.write(to: LabTakeFiles.url(.eventsJSON, for: take), options: .atomic)) != nil
    }
}
