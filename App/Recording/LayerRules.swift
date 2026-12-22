//
//  LayerRules.swift
//  Greenroom
//
//  The pure parts of "Save layers for editing" (docs/specs/recording-layers.md):
//  when layers run, where their files go, the encoder numbers, where the screen
//  plate sits, and what each tick's frame does (drop, repeat or encode). Foundation
//  and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

enum LayerRules {
    static let schemaVersion = 1
    /// R10.2: below this much free disk both layers stop and the MP4 carries on.
    static let minimumFreeBytes: Int64 = 2_000_000_000
    /// R10.2: how often the disk is looked at.
    static let diskCheckSeconds: Double = 5
    /// R10.3: pictures a layer may have waiting; the next one is dropped and counted.
    static let maxInFlight = 2

    /// R2.1, R2.2: a full take, the setting on, and a stage that can give layers.
    static func wantsLayers(setting: Bool, fullTake: Bool, hasLayerSource: Bool) -> Bool {
        setting && fullTake && hasLayerSource
    }

    static func isLowDisk(freeBytes: Int64?) -> Bool {
        guard let freeBytes else { return false }
        return freeBytes < minimumFreeBytes
    }

    /// R10.1: one sentence for the log; `layer` is "screen" or "camera".
    static func failureSentence(layer: String, reason: String) -> String {
        "The \(layer) layer stopped (\(reason)); the recording and the other files carry on."
    }

    static let lowDiskSentence = "The layers stopped because under 2 GB of disk is left; the recording carries on."
    static let lowDiskNotice = "Under 2 GB of disk is left, so the editing layers stopped. The recording carries on."
    static let failedNotice = "An editing layer stopped. The recording carries on."
    /// R148.6: said once a take, without names.
    static let peopleShedSentence = "This Mac is behind, so saving other people's pictures for editing is stopping, one at a time; the recording carries on."
    static let peopleShedNotice = "This Mac is busy, so it stopped saving some people's video for editing. The recording carries on."
}

/// Where a take's layers live (R3).
enum LayerStore {
    static let screenName = "screen.mp4"
    static let cameraAlphaName = "camera.mov"
    static let cameraName = "camera.mp4"
    static let maskName = "mask.mp4"
    /// Camera 2, raw (studio-recording R64.1): the same two formats as Camera 1.
    static let camera2AlphaName = "camera2.mov"
    static let camera2Name = "camera2.mp4"
    static let mask2Name = "mask2.mp4"
    static let documentName = "layers.json"
    static let liveName = "layers.jsonl"

    /// `Take.mp4` -> `Take layers/`, beside it.
    static func folder(for recording: URL) -> URL {
        TakeFiles.layersFolder(for: recording)
    }

    static func isLayersFolder(name: String) -> Bool { TakeFiles.isLayersFolder(name: name) }

    // MARK: The timeline on disk (R8.5, R9)

    private static func encoder(pretty: Bool) -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return e
    }

    /// One event as one line, appended as it happens. False when it could not be written.
    @discardableResult
    static func appendLine(_ event: LayerEvent, to url: URL) -> Bool {
        guard var line = try? encoder(pretty: false).encode(event) else { return false }
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return false }
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? handle.close() }
        do { try handle.seekToEnd(); try handle.write(contentsOf: line) } catch { return false }
        return true
    }

    /// R3 (crash-safe-recording): the first line of a live file, so a crash still leaves the canvas and frame rate.
    static func headerEvent(canvas: LayerSize, frameRate: Int) -> LayerEvent {
        LayerEvent(t: 0, type: "header", fields: ["canvasWidth": .number(canvas.width),
                                                  "canvasHeight": .number(canvas.height),
                                                  "frameRate": .number(Double(frameRate))])
    }

    /// The MP4's first frame, on the take's clock, once it is known.
    static func firstFrameEvent(seconds: Double) -> LayerEvent {
        LayerEvent(t: 0, type: "first", fields: ["pts": .number(seconds)])
    }

    /// The events of a live file, in the order they were written; lines that do not decode are skipped.
    static func readLines(_ url: URL) -> [LayerEvent] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(LayerEvent.self, from: Data($0.utf8)) }
    }

    /// Writes `layers.json` and removes `layers.jsonl`.
    @discardableResult
    static func writeFinal(_ document: LayerDocument, in folder: URL) -> Bool {
        guard let data = try? encoder(pretty: true).encode(document),
              (try? data.write(to: folder.appendingPathComponent(documentName), options: .atomic)) != nil else { return false }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(liveName))
        return true
    }

    static func readFinal(in folder: URL) -> LayerDocument? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(documentName)) else { return nil }
        return try? JSONDecoder().decode(LayerDocument.self, from: data)
    }
}

// MARK: Encoder numbers (R4.2, R5.1, R5.2)

struct LayerEncoderProfile: Equatable {
    enum Codec: String, Equatable { case hevc, hevcWithAlpha, h264 }

    var codec: Codec
    var fileName: String
    var averageBitrate: Int
    var peakBitrate: Int
    /// Crash safety, as `StageEncoderRules`: a keyframe at the start of every fragment.
    var keyframeSeconds: Double = StageEncoderRules.keyframeSeconds
    var fragmentSeconds: Double = StageEncoderRules.fragmentSeconds
    /// No B-frames, so every timestamp is a presentation timestamp.
    var allowsReordering = false
    /// Alpha is straight, not premultiplied, so the colour under a transparent pixel is kept.
    var straightAlpha = false
    var targetQualityForAlpha: Double = 0

    /// `kVTCompressionPropertyKey_DataRateLimits`: bytes allowed in a window of seconds.
    var dataRateLimit: (bytes: Int, seconds: Int) { (peakBitrate / 8, 1) }
}

enum LayerCameraFormat: Equatable {
    /// One `camera.mov`, HEVC with alpha.
    case alphaMovie
    /// `camera.mp4` (the raw picture) and `mask.mp4` (the mask in the luma).
    case splitMovies
}

enum LayerEncoderRules {
    static let screen = LayerEncoderProfile(codec: .hevc, fileName: LayerStore.screenName,
                                            averageBitrate: 4_000_000, peakBitrate: 8_000_000)
    static let camera = LayerEncoderProfile(codec: .hevcWithAlpha, fileName: LayerStore.cameraAlphaName,
                                            averageBitrate: 5_000_000, peakBitrate: 8_000_000,
                                            straightAlpha: true, targetQualityForAlpha: 0.8)
    static let cameraPlain = LayerEncoderProfile(codec: .h264, fileName: LayerStore.cameraName,
                                                 averageBitrate: 5_000_000, peakBitrate: 8_000_000)
    static let mask = LayerEncoderProfile(codec: .h264, fileName: LayerStore.maskName,
                                          averageBitrate: 1_500_000, peakBitrate: 3_000_000)

    /// R148.2: one other person, 1280x720. Zoom sends at most 720p, usually less, as a stream of about 1.5 Mbps or
    /// below, so this keeps what there is; ten people are then about 7 GB an hour at the very most.
    static func person(_ id: UInt32) -> LayerEncoderProfile {
        LayerEncoderProfile(codec: .hevc, fileName: MeetingLayerEvents.personFile(id),
                            averageBitrate: personBitrate, peakBitrate: 3_000_000)
    }
    static let personBitrate = 1_500_000
    /// The screen someone else shares: the screen layer's numbers.
    static let share = LayerEncoderProfile(codec: .hevc, fileName: MeetingLayerEvents.shareFile,
                                           averageBitrate: 4_000_000, peakBitrate: 8_000_000)

    /// R5.2: the alpha movie needs a hardware session and straight alpha; otherwise two plain movies.
    static func cameraFormat(hardwareAlpha: Bool, straightAlphaKept: Bool) -> LayerCameraFormat {
        hardwareAlpha && straightAlphaKept ? .alphaMovie : .splitMovies
    }
}

// MARK: The plate (R4.1)

enum LayerPlateGeometry {
    /// Where the shared screen sits on the plate: aspect-fit in the whole canvas, margin 0, whatever the
    /// layout. Nil without a source. Rounded to a thousandth so the file says what the maths said.
    static func plateRect(sourceSize: CGSize?, canvas: CGSize) -> CGRect? {
        guard let sourceSize, sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        guard let r = StageFrame.contentRect(shareKind: .wholeScreen, sourceAspect: sourceSize.width / sourceSize.height,
                                             presenter: false, output: canvas) else { return nil }
        func round3(_ v: CGFloat) -> CGFloat { (v * 1000).rounded() / 1000 }
        return CGRect(x: round3(r.minX), y: round3(r.minY), width: round3(r.width), height: round3(r.height))
    }

    /// Composite pixels per plate pixel for the same picture (1 when the plate is empty).
    static func scale(plate: CGRect, content: CGRect) -> Double {
        plate.width > 0 ? Double(content.width / plate.width) : 1
    }
}

// MARK: The frame gate (R4.3, R5.4, R6, R7, R10.3)

enum LayerFrameGate {
    enum Reason: Equatable { case paused, noFirstFrame, beforeFirstFrame, busy }
    enum Decision: Equatable { case drop(Reason), reuse, encode }

    /// What a layer does with a tick. `mapped` is the tick's time after the take's pauses (nil inside a
    /// pause), `first` the MP4's first frame on the same clock, `unchanged` whether the input is the same
    /// as the last encoded one, `haveLast` whether there is a last encoded picture to repeat.
    static func decide(mapped: Double?, first: Double?, inFlight: Int, unchanged: Bool, haveLast: Bool) -> Decision {
        guard let mapped else { return .drop(.paused) }
        guard let first else { return .drop(.noFirstFrame) }
        if mapped < first { return .drop(.beforeFirstFrame) }
        if inFlight >= LayerRules.maxInFlight { return .drop(.busy) }
        return unchanged && haveLast ? .reuse : .encode
    }

    enum CameraAlpha: Equatable {
        /// The mask the look used.
        case mask
        /// 255 everywhere: the look uses no mask.
        case opaque
        /// 0 everywhere: nothing of the camera.
        case transparent
    }

    /// R6.1: the camera out of the picture (Only me, Off) writes no camera pixels at all.
    static func blanksCamera(showsCamera: Bool) -> Bool { !showsCamera }

    static func cameraAlpha(showsCamera: Bool, hasPixels: Bool, alphaMode: String, hasMask: Bool) -> CameraAlpha {
        if blanksCamera(showsCamera: showsCamera) || !hasPixels { return .transparent }
        if alphaMode == "none" { return .opaque }
        return hasMask ? .mask : .transparent
    }
}
