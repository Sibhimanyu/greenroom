//
//  LabTranscriber.swift
//
//  One voice file to words with times, with Apple's SpeechAnalyzer on this Mac. The speech module is Greenroom's
//  (`Transcriber.makeTranscriber`, App/Cues), so the model asked about by `ModelAssets` is the one that runs.
//  Greenroom's `Transcriber.start` streams text without times, so Lab reads the results itself.
//
import AVFoundation
import Foundation
import Speech

@available(macOS 26.0, *)
enum LabTranscriber {
    /// `progress` is 0...1 through this file.
    static func words(in url: URL, locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws -> [ScreenroomSpokenWord] {
        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        guard file.length > 0, seconds > 0 else { return [] }
        let transcriber = Transcriber.makeTranscriber(locale: locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .utility, modelRetention: .whileInUse))
        // Listening before the audio goes in, or the first result can be lost.
        let reader = Task(priority: .utility) { () throws -> [ScreenroomSpokenWord] in
            var words: [ScreenroomSpokenWord] = []
            for try await result in transcriber.results {
                progress(min(1, max(0, result.range.end.seconds / seconds)))
                guard result.isFinal else { continue }
                for run in result.text.runs {
                    let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    if let time = run.audioTimeRange, time.start.isNumeric, time.duration.isNumeric {
                        words.append(.init(text: text, atMs: Int(time.start.seconds * 1000), durationMs: Int(time.duration.seconds * 1000)))
                    } else if !words.isEmpty {
                        words[words.count - 1].text += text   // punctuation with no time of its own
                    }
                }
            }
            return words
        }
        return try await withTaskCancellationHandler {
            do {
                if let last = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                let words = try await reader.value
                try Task.checkCancellation()
                return words
            } catch {
                await analyzer.cancelAndFinishNow()
                reader.cancel()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}
