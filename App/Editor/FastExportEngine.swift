//
//  FastExportEngine.swift
//  Greenroom
//
//  The one writer every export goes through (Edit mode's Save, and `FinishedVideo` for clips, uploads and Screenroom): a hardware
//  reader to writer pass at the recorder's own encoder settings. Moved out of `VideoExporter.swift` unchanged so the finished-video
//  tests can compile it without the Edit mode effects.
//
import AVFoundation
import CoreImage
import Foundation

// MARK: - Fast export engine

/// Reader→writer export with the recorder's own encoder settings: hardware
/// HEVC/H.264 at EditorConfig.bitsPerPixel with a long GOP. AVAssetExportSession
/// with any videoComposition software-re-encodes at ~1× realtime and ~22Mbps;
/// this engine measured several times faster at a fraction of the size.
enum FastExportEngine {
    enum ExportError: LocalizedError {
        case noVideoTrack(String)
        case nothingToExport
        case sessionFailed

        var errorDescription: String? {
            switch self {
            case .noVideoTrack(let name): return "\(name) has no video track."
            case .nothingToExport: return "Everything is cut away \u{2014} nothing to export."
            case .sessionFailed: return "Could not create the export session."
            }
        }
    }

    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    static func render(asset: AVAsset,
                       videoComposition: AVVideoComposition?,
                       audioMix: AVAudioMix?,
                       audioPitch: AVAudioTimePitchAlgorithm = .timeDomain,
                       to outputURL: URL,
                       fileType: AVFileType,
                       hevc: Bool,
                       maxHeight: Int? = nil,
                       onProgress: @escaping (Double) -> Void) async throws {
        let duration = try await asset.load(.duration).seconds
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw ExportError.nothingToExport
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        var size = videoComposition?.renderSize ?? naturalSize
        size.width -= size.width.truncatingRemainder(dividingBy: 2)
        size.height -= size.height.truncatingRemainder(dividingBy: 2)
        // The size to write: the "For" choice's limit on the shorter side (R53). Frames are scaled on the way in.
        let target = SaveSizing.outputSize(width: size.width, height: size.height, maxHeight: maxHeight)
        let scaler: FrameScaler? = Int(size.width) == target.width && Int(size.height) == target.height
            ? nil : FrameScaler(width: target.width, height: target.height)
        let writtenSize = scaler == nil ? size : CGSize(width: target.width, height: target.height)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)

        let reader = try AVAssetReader(asset: asset)
        let videoOutput: AVAssetReaderOutput
        if let videoComposition {
            // BGRA here: Core Image handler compositions render in RGB.
            let compositionOutput = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks,
                                                                        videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
            compositionOutput.videoComposition = videoComposition
            videoOutput = compositionOutput
        } else {
            // No composition: stay in the decoder's native 4:2:0 so neither
            // the decoder nor the encoder pays for an RGB round-trip.
            videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ])
        }
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderAudioMixOutput?
        if !audioTracks.isEmpty {
            let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
            ])
            output.audioMix = audioMix
            output.audioTimePitchAlgorithm = audioPitch   // spectral only for speed edits
            output.alwaysCopiesSampleData = false
            reader.add(output)
            audioOutput = output
        }

        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        let bitrate = SaveSizing.bitrate(width: Int(writtenSize.width), height: Int(writtenSize.height), hevc: hevc)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : .h264,
            AVVideoWidthKey: Int(writtenSize.width),
            AVVideoHeightKey: Int(writtenSize.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                // 2s GOP, matching the recorder: exported files scrub fast.
                AVVideoMaxKeyFrameIntervalKey: 120,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)
        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audioInput = input
        }

        guard reader.startReading() else {
            throw reader.error ?? ExportError.sessionFailed
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw writer.error ?? ExportError.sessionFailed
        }
        writer.startSession(atSourceTime: .zero)

        let readerBox = Box(reader)
        let writerBox = Box(writer)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let group = DispatchGroup()

            group.enter()
            let videoQueue = DispatchQueue(label: "export.video")
            let videoPair = Box((videoOutput, videoInput))
            let scalerBox = Box(scaler)
            videoInput.requestMediaDataWhenReady(on: videoQueue) {
                let (output, input) = videoPair.value
                while input.isReadyForMoreMediaData {
                    if let sample = output.copyNextSampleBuffer() {
                        input.append(scalerBox.value?.scaled(sample) ?? sample)
                        if duration > 0 {
                            let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                            onProgress(min(0.98, t / duration))
                        }
                    } else {
                        input.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }

            if let audioOutput, let audioInput {
                group.enter()
                let audioQueue = DispatchQueue(label: "export.audio")
                let audioPair = Box((audioOutput, audioInput))
                audioInput.requestMediaDataWhenReady(on: audioQueue) {
                    let (output, input) = audioPair.value
                    while input.isReadyForMoreMediaData {
                        if let sample = output.copyNextSampleBuffer() {
                            input.append(sample)
                        } else {
                            input.markAsFinished()
                            group.leave()
                            return
                        }
                    }
                }
            }

            group.notify(queue: DispatchQueue(label: "export.finish")) {
                let reader = readerBox.value
                let writer = writerBox.value
                if reader.status == .failed {
                    writer.cancelWriting()
                    continuation.resume(throwing: reader.error
                        ?? ExportError.sessionFailed)
                    return
                }
                writer.finishWriting {
                    if writer.status == .completed {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: writer.error
                            ?? ExportError.sessionFailed)
                    }
                }
            }
        }
    }
}
