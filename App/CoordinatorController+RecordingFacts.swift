//
//  CoordinatorController+RecordingFacts.swift
//  Greenroom
//
//  Reads the clips and the question log of the session's recording from the session folder, for the library save at End session
//  (docs/specs/session-timeline.md T3). The rules are in `RecordingFactsRules`.
//
import Foundation

extension CoordinatorController {

    /// The facts of the session's first recording (a session with several takes tells the web page about the first, which is the one the
    /// page's single video is most likely to be). Nil when nothing was recorded or nothing can be read.
    func recordingFactsForLibrary() -> [String: Any]? {
        guard let folder = sessionFolder,
              let names = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]) else { return nil }
        let takes = names.filter { ["mp4", "mov"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard let take = takes.first else { return nil }
        var clips = SessionClipStore.load(for: take)
        let known = Set(clips.map(\.id))
        clips += SessionClipStore.loadPending(in: folder).filter { !known.contains($0.id) }
        var events: [QuestionLogEvent] = []
        if let data = try? Data(contentsOf: QuestionLogStore.jsonURL(for: take)), let list = QuestionLogStore.decodeList(data) { events = list }
        else if let data = try? Data(contentsOf: QuestionLogStore.linesURL(for: take)) { events = QuestionLogStore.parseLines(data) }
        let began = RecordingFactsRules.startOfRecording(from: events)
            ?? (try? take.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        return RecordingFactsRules.facts(
            startedAt: began, lengthSeconds: nil,
            clips: clips.map { RecordingFactsRules.Clip(id: $0.id.uuidString, startMs: $0.startMs, endMs: $0.endMs, markedAt: $0.markedAt) },
            events: events)
    }
}
