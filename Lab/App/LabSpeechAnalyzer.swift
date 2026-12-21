//
//  LabSpeechAnalyzer.swift
//
//  After a take: reads each tester's voice file, finds the stretches where they were talking
//  (`LabSpeechRules`, which uses Greenroom's `SpeechActivity`) and adds `tester.speech` events to the take's log
//  (docs/specs/lab.md R27). The file is mono 48 kHz AAC that starts at the take's first frame, so a span's time in
//  the file is its time on the take clock.
//
import AVFoundation
import Foundation

enum LabSpeechAnalyzer {
    /// Mono float samples of an audio file at 48 kHz (empty when it cannot be read).
    static func samples(of url: URL) async -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                                       AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        var out: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / 4)
            chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
            out.append(contentsOf: chunk)
        }
        return out
    }

    /// Adds the speech events of every tester in `take`'s voices folder to its log. `micFiles`: device id to file name.
    static func analyse(take: URL, micFiles: [String: String]) async {
        let folder = LabTakeFiles.voicesFolder(for: take)
        var events = LabEventStore.load(for: take)
        for (device, file) in micFiles {
            let url = folder.appendingPathComponent(file)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let spans = LabSpeechRules.spans(samples: await samples(of: url))
            events = LabSpeechRules.replacing(events, device: device, with: LabSpeechRules.events(device: device, spans: spans))
        }
        if let data = LabEventRules.encodeList(events) {
            try? data.write(to: LabTakeFiles.url(.eventsJSON, for: take), options: .atomic)
        }
    }
}
