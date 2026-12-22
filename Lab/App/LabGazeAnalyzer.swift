//
//  LabGazeAnalyzer.swift
//
//  EXPERIMENTAL (docs/specs/lab.md R44). After a take: reads the device's camera layer at about 10 frames a second, finds the face
//  with Vision (`VNDetectFaceLandmarksRequest`), turns the landmarks into features (`LabGazeRules.features`), fits the calibration
//  from the `gaze.calibration` dots, predicts a screen position for every frame and saves `Take N.<Device>.gaze.json`. Everything
//  runs on this Mac; no frame leaves it. A take with no calibration dots, or no camera layer, writes nothing.
//
import AVFoundation
import Foundation
import Vision

enum LabGazeAnalyzer {
    static let framesPerSecond = 10.0

    /// Features of the faces in `url`, one frame per 100 ms (`t` in ms from the file's start, which is the take's first frame).
    static func frames(of url: URL) async -> [LabGazeFrame] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        var out: [LabGazeFrame] = []
        var nextAt = 0.0
        while let sample = output.copyNextSampleBuffer() {
            let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard t >= nextAt, let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            nextAt = t + 1 / framesPerSecond - 0.02
            out.append(frame(pixels, atMs: Int((t * 1000).rounded())))
        }
        return out
    }

    static func frame(_ pixels: CVPixelBuffer, atMs t: Int) -> LabGazeFrame {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil,
              let face = (request.results ?? []).max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }),
              let landmarks = face.landmarks else { return LabGazeFrame(t: t, features: nil, confidence: 0) }
        func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] { region?.normalizedPoints ?? [] }
        let features = LabGazeRules.features(
            leftPupil: points(landmarks.leftPupil).first, leftEye: points(landmarks.leftEye),
            rightPupil: points(landmarks.rightPupil).first, rightEye: points(landmarks.rightEye),
            yaw: face.yaw?.doubleValue ?? 0, pitch: face.pitch?.doubleValue ?? 0, roll: face.roll?.doubleValue ?? 0, faceBox: face.boundingBox)
        return LabGazeFrame(t: t, features: features, confidence: Double(min(face.confidence, landmarks.confidence)))
    }

    /// Writes `Take N.<Device>.gaze.json`.
    static func write(_ file: LabGazeRules.File, device folderName: String, for take: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(file) { try? data.write(to: LabTakeFiles.gazeURL(device: folderName, for: take), options: .atomic) }
    }

    /// Makes `Take N.<Device>.gaze.json` for each device that has a camera file and calibration dots. `cameraFiles`: device id to
    /// (name in file names, camera file); `aspects`: device id to screen width over height.
    static func analyse(take: URL, cameraFiles: [String: (folderName: String, url: URL)], aspects: [String: Double]) async {
        let events = LabEventStore.load(for: take)
        for (device, camera) in cameraFiles {
            let dots = LabGazeRules.dots(from: events.filter { $0.device == device })
            guard !dots.isEmpty, FileManager.default.fileExists(atPath: camera.url.path) else { continue }
            let result = LabGazeRules.estimate(frames: await frames(of: camera.url), dots: dots, aspect: aspects[device] ?? 16.0 / 9)
            write(LabGazeRules.file(result), device: camera.folderName, for: take)
        }
    }
}
