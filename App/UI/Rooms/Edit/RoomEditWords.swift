//
//  RoomEditWords.swift
//  Greenroom Rooms
//
//  The words of one file for the editor: what writes them on this Mac, the process that does it, and the file
//  they are kept in beside the recording.
//

import Foundation
import Speech

/// What this Mac can write words down with, now.
enum RoomEditEngine {
    case ready(ScreenroomTranscriberSettings), ask(ScreenroomTranscriberSettings), none(String)

    static let speechOff = "Speech recognition is turned off for Greenroom. Turn it on in System Settings, under Privacy & Security."
    static let speechButton = "Open Settings"

    static func offersSpeechSettings(_ state: RoomEditWordsState) -> Bool { state == .none(speechOff) }

    static func here() -> RoomEditEngine {
        var settings = ScreenroomTranscriberSettings.load()
        if ScreenroomTranscriberSettings.resolvedModel() != nil, ScreenroomWhisper.resolvedBinary != nil {
            settings.engine = .whisper
            return .ready(settings)
        }
        settings.engine = .apple
        let can = ScreenroomTranscriber.isAvailable(locale: settings.language)
        guard can.ok else { return .none("This Mac can't write down what was said: \(can.reason ?? "no speech model").") }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .ready(settings)
        case .notDetermined: return .ask(settings)
        default: return .none(speechOff)
        }
    }
}

/// The transcriber's own process, ended when the editor is left.
final class RoomEditTranscriber: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false

    func started(_ process: Process) {
        lock.lock(); defer { lock.unlock() }
        if stopped { ScreenroomProcessReaper.stop(process) } else { self.process = process }
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        stopped = true
        if let process { ScreenroomProcessReaper.stop(process) }
    }
}

/// The words the editor wrote for a file, kept beside it.
struct RoomEditWordsFile: Codable {
    var words: [RoomEditWord]
    var verbatim: Bool

    /// The editor's own file; else what Analyse wrote, when the folder holds this recording alone.
    static func read(for file: URL) -> RoomEditWordsFile? {
        if let data = try? Data(contentsOf: TakeFiles.url(.roomsWords, for: file)),
           let kept = try? JSONDecoder().decode(RoomEditWordsFile.self, from: data) { return kept }
        let folder = file.deletingLastPathComponent()
        guard RoomRecordingFolder.recordings(in: folder).count == 1 else { return nil }
        let heard = ScreenroomTranscriber.loadWords(in: folder)
        guard !heard.isEmpty else { return nil }
        return RoomEditWordsFile(
            words: heard.map { RoomEditWord(text: $0.text, start: Double($0.atMs) / 1000, end: Double($0.endMs) / 1000) },
            verbatim: ScreenroomSpeechMetrics.load(in: folder)?.verbatim ?? false)
    }

    /// What the transcriber heard, as the editor keeps it: sounds it names in brackets are not words.
    static func heard(_ words: [ScreenroomSpokenWord]) -> [RoomEditWord] {
        words.filter { !$0.text.hasPrefix("[") && !$0.text.hasPrefix("(") }.map {
            RoomEditWord(text: $0.text.trimmingCharacters(in: .whitespaces), start: Double($0.atMs) / 1000,
                         end: Double($0.endMs) / 1000)
        }
    }

    func save(for file: URL) {
        try? JSONEncoder().encode(self).write(to: TakeFiles.url(.roomsWords, for: file), options: .atomic)
    }
}
