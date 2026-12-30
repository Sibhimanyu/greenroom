//
//  RoomEditSources.swift
//  Greenroom Rooms
//
//  What the editor reads from a recording: how loud it is (the strip, and where nobody speaks), who is loudest
//  when (from the separate voices, for names and "Whoever talks"), the words, and the questions and marks.
//  Reads only.
//

import AVFoundation
import Foundation

struct RoomEditSound: Equatable {
    /// One level every `step` seconds, dBFS.
    var levels: [Float] = []
    var step: Double { Double(SpeechActivity.frameMs) / 1000 }

    var voiced: [ClosedRange<Double>] {
        SpeechActivity.voiced(levels, threshold: SpeechActivity.threshold(floorFrom: levels))
            .map { Double($0.lowerBound) / 1000...Double($0.upperBound) / 1000 }
    }
}

enum RoomEditSources {
    /// The first sound track, read through once.
    static func sound(of file: URL) async -> RoomEditSound {
        let asset = AVURLAsset(url: file)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return RoomEditSound() }
        // Leaving the editor cancels this: a detached task does not hear that by itself.
        let work = Task.detached(priority: .userInitiated) { () -> RoomEditSound in
            let rate = 16_000.0
            guard let reader = try? AVAssetReader(asset: asset) else { return RoomEditSound() }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { return RoomEditSound() }
            var levels: [Float] = []
            var waiting: [Float] = []
            let step = Int(rate) * SpeechActivity.frameMs / 1000
            while !Task.isCancelled, let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
                if Task.isCancelled { break }
                var floats = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
                floats.withUnsafeMutableBytes { bytes in
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
                }
                waiting += floats
                let whole = waiting.count / step * step
                levels += SpeechActivity.levels(Array(waiting[0..<whole]), sampleRate: rate)
                waiting.removeFirst(whole)
            }
            return RoomEditSound(levels: levels)
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    /// The take's separate voices, by who: "you" or "person.<id>", with their names.
    static func voices(of take: URL, cast: RoomEditCast) async -> [(who: String, name: String, sound: RoomEditSound)] {
        let folder = VoiceStore.folder(for: take)
        var out: [(who: String, name: String, sound: RoomEditSound)] = []
        for entry in VoiceStore.load(for: take) {
            let person = cast.people.first { $0.id == entry.userID }
            let who = person.map { "person.\($0.id)" } ?? (entry.beside == true ? "phone" : (out.contains { $0.who == "you" } ? "person.\(entry.userID)" : "you"))
            out.append((who, person?.name ?? entry.name, await sound(of: folder.appendingPathComponent(entry.file))))
        }
        return out
    }

    /// Each word to whoever was loudest while it was said.
    static func named(_ words: [RoomEditWord], by voices: [(who: String, name: String, sound: RoomEditSound)]) -> [RoomEditWord] {
        guard !voices.isEmpty else { return words }
        return words.map { word in
            var word = word
            var best: (String, Float) = ("", -45)
            for voice in voices {
                let i = max(0, Int(word.start / voice.sound.step)), j = max(i + 1, Int(word.end / voice.sound.step))
                let loud = voice.sound.levels.dropFirst(i).prefix(j - i).max() ?? -120
                if loud > best.1 { best = (voice.name, loud) }
            }
            word.speaker = best.0.isEmpty ? nil : best.0
            return word
        }
    }

    struct Asked: Equatable {
        var at: Double
        var name: String
        var text: String
    }

    /// The questions that were shown, at the moment they were.
    static func questions(of take: URL) -> [Asked] {
        let events = QuestionLogStore.load(for: take)
        var words: [String: (String, String)] = [:]
        var out: [Asked] = []
        var seen = Set<String>()
        for event in events {
            if let text = event.text, event.event == .asked || event.event == .edited {
                words[event.id] = (event.name ?? words[event.id]?.0 ?? "", text)
            }
            if event.event == .shown, !seen.contains(event.id), let known = words[event.id] {
                seen.insert(event.id)
                out.append(Asked(at: event.t, name: known.0, text: known.1))
            }
        }
        return out
    }
}
