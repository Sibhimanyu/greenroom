//
//  LabGazeAnalyzer.swift
//
//  EXPERIMENTAL gaze (docs/specs/lab.md R44): the camera. `see` turns one picture into what the gaze needs (Vision's face
//  landmarks, then the normalised face crop, `LabGazeGeometry.swift`). After a take, `analyse` reads the device's camera
//  layer at about 10 frames a second, runs the appearance model (H14) on every face, calibrates on what the calibration saw
//  (`LabGazeCapture`, or the take's own `gaze.calibration` dots) and writes `Take N.<Device>.gaze.json` when it is complete.
//  Everything runs on this Mac; no frame leaves it.
//
import AVFoundation
import Foundation
import VideoToolbox
import Vision

/// What one after-take pass needs for one machine.
struct LabGazeJob: Equatable {
    var take: URL
    /// The device's id (in the event log) and its name in file names.
    var device: String
    var folderName: String
    var camera: URL
    var aspect: Double
    /// What the live calibration saw; nil for a take calibrated from its own dots.
    var capture: LabGazeCapture?
}

enum LabGazeAnalyzer {
    static let framesPerSecond = 10.0

    // MARK: One picture

    static func see(_ pixels: CVPixelBuffer, atMs t: Int) -> LabGazeSeen {
        let landmarksRequest = VNDetectFaceLandmarksRequest()
        // The landmarks request gives no head pose (all zeros): the rectangles request does, for the basic method.
        let poseRequest = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up, options: [:])
        let nothing = LabGazeSeen(frame: LabGazeFrame(t: t, features: nil, confidence: 0), hasFace: false)
        guard (try? handler.perform([landmarksRequest])) != nil,
              let face = largest(landmarksRequest.results), let landmarks = face.landmarks else { return nothing }
        // Asked for on its own, so the landmarks are what they are without it.
        try? handler.perform([poseRequest])
        let posed = largest(poseRequest.results)
        func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] { region?.normalizedPoints ?? [] }
        let features = LabGazeRules.features(
            leftPupil: points(landmarks.leftPupil).first, leftEye: points(landmarks.leftEye),
            rightPupil: points(landmarks.rightPupil).first, rightEye: points(landmarks.rightEye),
            yaw: posed?.yaw?.doubleValue ?? 0, pitch: posed?.pitch?.doubleValue ?? 0, roll: posed?.roll?.doubleValue ?? 0, faceBox: face.boundingBox)
        let confidence = Double(min(face.confidence, landmarks.confidence))
        return LabGazeSeen(frame: LabGazeFrame(t: t, features: features, confidence: confidence),
                           face: normalisedFace(pixels, landmarks: landmarks), hasFace: true)
    }

    private static func largest(_ faces: [VNFaceObservation]?) -> VNFaceObservation? {
        faces?.max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }
    }

    /// The face as the appearance model wants it, nil with closed eyes or a head pose that does not fit.
    static func normalisedFace(_ pixels: CVPixelBuffer, landmarks: VNFaceLandmarks2D) -> LabGazeFace? {
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        func points(_ region: VNFaceLandmarkRegion2D?) -> [SIMD2<Double>] {
            (region?.pointsInImage(imageSize: CGSize(width: width, height: height)) ?? [])
                .map { SIMD2(Double($0.x), Double(height) - Double($0.y)) }
        }
        let eyes = [points(landmarks.leftEye), points(landmarks.rightEye)]
        guard !LabGazeGeometry.eyesClosed(eyes), let six = LabGazeGeometry.six(eyes: eyes, nose: points(landmarks.nose)) else { return nil }
        let camera = LabGazeCamera.assumed(width: width, height: height)
        guard let pose = LabGazeGeometry.pose(points: six, camera: camera), pose.misfit <= LabGazeGeometry.largestMisfit,
              LabGazeGeometry.distanceRange.contains(LabGazeGeometry.length(pose.translation)),
              let normal = LabGazeGeometry.normalise(pose: pose, camera: camera),
              let crop = crop(pixels, homography: normal.homography) else { return nil }
        return LabGazeFace(crop: crop, rotation: normal.rotation, centre: normal.centre)
    }

    static func crop(_ pixels: CVPixelBuffer, homography: LabMat3) -> [UInt8]? {
        guard let bgra = bgra(pixels) else { return nil }
        CVPixelBufferLockBaseAddress(bgra, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(bgra, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(bgra) else { return nil }
        return LabGazeGeometry.warp(bgra: base.assumingMemoryBound(to: UInt8.self), width: CVPixelBufferGetWidth(bgra),
                                    height: CVPixelBufferGetHeight(bgra), bytesPerRow: CVPixelBufferGetBytesPerRow(bgra), homography: homography)
    }

    /// A decoded camera picture is usually YCbCr; the crop is read from BGRA.
    private static func bgra(_ pixels: CVPixelBuffer) -> CVPixelBuffer? {
        if CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA { return pixels }
        var session: VTPixelTransferSession?
        var out: CVPixelBuffer?
        guard VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session) == noErr, let session,
              CVPixelBufferCreate(nil, CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels), kCVPixelFormatType_32BGRA,
                                  [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary, &out) == kCVReturnSuccess,
              let out, VTPixelTransferSessionTransferImage(session, from: pixels, to: out) == noErr else { return nil }
        return out
    }

    // MARK: After a take

    /// Calls `each` for the pictures of `url`, about one per 100 ms (`t` in ms from the file's start, which is the take's
    /// first frame). `wait` is awaited before each, so the pass can stand still while a take is recording.
    static func read(_ url: URL, wait: () async throws -> Void = {}, progress: (Double) -> Void = { _ in },
                     each: (CVPixelBuffer, Int) throws -> Void) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return }
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var nextAt = 0.0
        while let sample = output.copyNextSampleBuffer() {
            let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard t >= nextAt, let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            nextAt = t + 1 / framesPerSecond - 0.02
            try Task.checkCancellation()
            try await wait()
            try autoreleasepool { try each(pixels, Int((t * 1000).rounded())) }
            if duration > 0 { progress(min(1, t / duration)) }
        }
        // A file that stopped being readable part way is not a finished pass.
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    }

    /// The gaze of a whole camera file, or nil when the take was never calibrated. `see` is Vision unless a test says.
    static func gaze(_ job: LabGazeJob, net: LabGazeNet?, wait: () async throws -> Void = {}, progress: (Double) -> Void = { _ in },
                     see: (CVPixelBuffer, Int) -> LabGazeSeen = { LabGazeAnalyzer.see($0, atMs: $1) }) async throws -> LabGazeRules.File? {
        let dots = job.capture?.dots ?? LabGazeRules.dots(from: LabEventStore.load(for: job.take).filter { $0.device == job.device })
        guard !dots.isEmpty else { return nil }
        var observations: [LabGazeObservation] = []
        try await read(job.camera, wait: wait, progress: progress) { pixels, t in
            observations.append(try LabGazeObservation(see(pixels, t), net: net))
        }
        return try file(observations, dots: dots, job: job, net: net)
    }

    /// The calibration and the file, from the take's observations.
    static func file(_ observations: [LabGazeObservation], dots: [LabGazeDot], job: LabGazeJob, net: LabGazeNet?) throws -> LabGazeRules.File {
        let seen = try job.capture?.frames.map { try LabGazeObservation($0, net: net) }
        if let net {
            if let made = LabGazeCalibration.appearance(seen ?? observations, dots: dots, aspect: job.aspect, method: net.method,
                                                        spread: seen == nil ? [] : observations) {
                let samples = LabGazeFixation.filter(observations.compactMap { made.predict($0) })
                return LabGazeRules.file(shifted(samples, byMs: made.delayMs), calibration: made, model: net.modelName)
            }
        }
        guard let made = LabGazeCalibration.basic(seen ?? observations, dots: dots, aspect: job.aspect) else {
            return LabGazeRules.file([], calibration: nil)
        }
        return LabGazeRules.file(LabGazeRules.smooth(observations.compactMap { made.predict($0) }), calibration: made)
    }

    /// A camera that runs `ms` behind shows at t what the eyes did at t − ms.
    static func shifted(_ samples: [LabGazeSample], byMs ms: Int) -> [LabGazeSample] {
        guard ms != 0 else { return samples }
        return samples.compactMap { s in
            guard s.t >= ms else { return nil }
            var s = s
            s.t -= ms
            return s
        }
    }

    static func existing(device folderName: String, for take: URL) -> LabGazeRules.File? {
        (try? Data(contentsOf: LabTakeFiles.gazeURL(device: folderName, for: take)))
            .flatMap { try? JSONDecoder().decode(LabGazeRules.File.self, from: $0) }
    }

    /// Writes `Take N.<Device>.gaze.json`.
    static func write(_ file: LabGazeRules.File, device folderName: String, for take: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(file) { try? data.write(to: LabTakeFiles.gazeURL(device: folderName, for: take), options: .atomic) }
    }
}
