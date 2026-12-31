//
//  RoomSessionsReport.swift
//  Greenroom Rooms
//
//  An old feedback report in a session folder, read and never written: from the analysis as it was saved, made into
//  words by the same code that wrote `report.md`, else that file. Test-compiled.
//

import Foundation

enum RoomReports {

    static func has(_ folder: URL) -> Bool {
        [ScreenroomAnalysis.url(in: folder), ScreenroomReport.url(in: folder)]
            .contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Nil when neither file can be read. `recording`: the one asked from, for its questions.
    static func read(_ folder: URL, recording: URL?, name: String) -> RoomReport? {
        let lines = RoomReport.lines(markdown(folder, recording: recording, name: name) ?? "")
        return lines.isEmpty ? nil : RoomReport(name: name, lines: lines)
    }

    private static func markdown(_ folder: URL, recording: URL?, name: String) -> String? {
        guard let analysis = ScreenroomAnalysis.load(in: folder) else {
            return try? String(contentsOf: ScreenroomReport.url(in: folder), encoding: .utf8)
        }
        let metrics = ScreenroomSpeechMetrics.load(in: folder)
        let scoring = ScreenroomScoring.load(in: folder)
        let dated = (recording ?? folder).resourceValuesDate
        let questions = recording.map {
            QuestionTrack.read(QuestionLogStore.load(for: $0), takeEnd: Double(metrics?.durationMs ?? 0) / 1000)
        } ?? QuestionTrack()
        return ScreenroomReport.markdown(presenter: name, presentedAt: dated,
                                         notes: ScreenroomNotesFile.load(in: folder),
                                         scoring: (scoring?.markedCount ?? 0) > 0 ? scoring : nil,
                                         analysis: analysis, metrics: metrics,
                                         presence: ScreenroomPresence.load(in: folder),
                                         questions: questions, for: .evaluator)
    }
}

private extension URL {
    var resourceValuesDate: Date {
        let values = try? resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate ?? Date()
    }
}
