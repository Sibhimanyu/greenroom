//
//  LabReportRules.swift
//
//  What the shareable session report holds (Export > Report...): the values the HTML is built from, the counts of the summary
//  strip, the moments by group and the tolerant reader of `Take N.transcript.json`. Pure: Foundation only; tested in
//  Lab/Tests/LabReportTests.swift. `LabReportCollect` fills it from disk, `LabReportHTML` draws it.
//
import Foundation

/// A picture inside the report, embedded as a data URI.
struct LabReportImage: Equatable {
    var mime = "image/jpeg"
    var data: Data
    var width: Int
    var height: Int
}

struct LabReportCounts: Equatable {
    var notes = 0
    var takeovers = 0
    var talkBacks = 0
    var problems = 0
    var clicks = 0

    /// The events of one machine (and the ones for everybody) when `device` is given, else all of them. Clicks and notes are
    /// the caller's: they are not events of this kind.
    static func of(_ events: [LabEvent], device: String? = nil) -> LabReportCounts {
        var c = LabReportCounts()
        for e in events where device.map({ LabEventRules.concerns(e, device: $0) }) ?? true {
            if e.kind == .controlStart { c.takeovers += 1 }
            if e.kind == .talkStart { c.talkBacks += 1 }
            if LabMomentGroup.of(e) == .problem { c.problems += 1 }
        }
        return c
    }
}

struct LabReportStill: Equatable {
    /// Whose screen.
    var label: String
    var image: LabReportImage
}

struct LabReportNote: Equatable {
    var ms: Int
    var text: String
    /// Whom the note was tagged to; nil for a note about the whole session.
    var tester: String?
    var stills: [LabReportStill] = []
    var mark: LabNoteMark? = nil
}

/// The notes under one tag; `tag` nil for the untagged ones.
struct LabReportNoteGroup: Equatable {
    var tag: LabTag?
    var name: String
    var notes: [LabReportNote]
}

struct LabReportMoment: Equatable {
    var ms: Int
    var text: String
}

struct LabReportMomentGroup: Equatable {
    var group: LabMomentGroup
    var moments: [LabReportMoment]
}

struct LabReportSegment: Equatable {
    var speaker: String
    var startMs: Int
    var endMs: Int?
    var text: String
}

struct LabReportMachine: Equatable {
    var tester: String
    var name: String
    var counts = LabReportCounts()
    var clickMap: LabReportImage?
    var pointerMap: LabReportImage?
    var moments: [LabReportMomentGroup] = []
}

struct LabReportTake: Equatable {
    var title: String
    /// "14:32", or "" when the take recorded no wall time.
    var time: String = ""
    var durationMs: Int = 0
    var counts = LabReportCounts()
    var notes: [LabReportNote] = []
    var machines: [LabReportMachine] = []
    var transcript: [LabReportSegment] = []

    /// By tag, in the tags' order, untagged notes last. A tag is called what its latest mark called it.
    var noteGroups: [LabReportNoteGroup] {
        var out: [LabReportNoteGroup] = LabTag.allCases.compactMap { tag in
            let found = notes.filter { $0.mark?.tag == tag }
            return found.last?.mark.map { LabReportNoteGroup(tag: tag, name: $0.name, notes: found) }
        }
        let rest = notes.filter { $0.mark == nil }
        if !rest.isEmpty { out.append(LabReportNoteGroup(tag: nil, name: "Untagged", notes: rest)) }
        return out
    }
}

struct LabReport: Equatable {
    var title: String
    var date: String
    var takes: [LabReportTake] = []

    /// "Ana (Lab Mac 1)", once each, in take order.
    var testers: [String] {
        var seen = Set<String>(), out: [String] = []
        for m in takes.flatMap(\.machines) {
            let line = m.tester == m.name ? m.name : "\(m.tester) (\(m.name))"
            if seen.insert(line).inserted { out.append(line) }
        }
        return out
    }

    var durationMs: Int { takes.reduce(0) { $0 + $1.durationMs } }
}

enum LabReportRules {
    /// "1 h 04 min", "12 min 05 s", "45 s".
    static func duration(_ ms: Int) -> String {
        let s = max(0, ms) / 1000
        if s >= 3600 { return String(format: "%d h %02d min", s / 3600, s / 60 % 60) }
        if s >= 60 { return String(format: "%d min %02d s", s / 60, s % 60) }
        return "\(s) s"
    }

    /// Moments by group, problems first. Notes have their own section and are left out, as is speech (the transcript's) and
    /// the take's own start and stop.
    static func momentGroups(events: [LabEvent], device: String, deviceNames: [String: String]) -> [LabReportMomentGroup] {
        let skipped: Set<LabEventKind> = [.testerSpeech, .recordingStart, .recordingStop]
        let mine = events.filter { LabEventRules.concerns($0, device: device) && !skipped.contains($0.kind) }
        let items = LabTimelineRules.items(events: mine, notes: [], deviceNames: deviceNames)
        return ([.problem, .control, .talk, .other] as [LabMomentGroup]).compactMap { group in
            let found = items.filter { $0.group == group && !$0.isNote }.map { LabReportMoment(ms: $0.ms, text: $0.text) }
            return found.isEmpty ? nil : LabReportMomentGroup(group: group, moments: found)
        }
    }

    // MARK: Transcript

    /// `Take N.transcript.json`: `{"segments": [...]}` or a bare list, each with `speaker`, `start`, `end`, `text`. `start` and
    /// `end` are seconds (`startMs` / `endMs` are milliseconds). A segment with no text or no start is left out; anything
    /// else that is not this shape gives no transcript. `names` turns a device id or folder name into the tester's label.
    static func transcript(_ data: Data, names: [String: String] = [:]) -> [LabReportSegment] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let list = (root as? [String: Any])?["segments"] as? [Any] ?? root as? [Any] ?? []
        return list.compactMap { raw -> LabReportSegment? in
            guard let s = raw as? [String: Any],
                  let text = (s["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  let start = milliseconds(s, "start") else { return nil }
            let said = (s["speaker"] as? String) ?? ""
            let speaker: String
            if let known = names[said] { speaker = known }
            else if ["control", "control room", "observer"].contains(said.lowercased()) { speaker = "Control room" }
            else { speaker = said.isEmpty ? "Speaker" : said }
            return LabReportSegment(speaker: speaker, startMs: start, endMs: milliseconds(s, "end"), text: text)
        }
        .sorted { $0.startMs < $1.startMs }
    }

    private static func milliseconds(_ s: [String: Any], _ key: String) -> Int? {
        func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
        let ms = number(s[key + "Ms"]) ?? number(s[key + "_ms"]) ?? number(s[key]).map { $0 * 1000 }
        guard let ms, ms.isFinite, ms >= 0, ms < 1e10 else { return nil }
        return Int(ms.rounded())
    }

    /// "Checkout test report.html", safe as a file name.
    static func fileName(title: String) -> String {
        let safe = title.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 }
        return String(safe) + " report.html"
    }
}
