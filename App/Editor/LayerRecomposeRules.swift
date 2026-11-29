//
//  LayerRecomposeRules.swift
//  Greenroom
//
//  The pure parts of "Edit from layers" (docs/specs/editor-layers.md): whether a take's layers can be
//  used, how a composition time becomes a time in the take, the scene in force at a time, how a recorded
//  scene becomes the stage's scene, where the plate is cropped, and what the camera layer's alpha means.
//  Foundation and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

// MARK: Finding the layers (R1)

/// A take's layers, checked and ready to read.
struct LayerSource: Equatable {
    var folder: URL
    var screen: URL
    var camera: URL
    /// The fallback's second file (`mask.mp4`); nil when `camera` is the alpha movie.
    var mask: URL?
    var canvas: CGSize
    var document: LayerDocument
}

enum LayerAvailability: Equatable {
    /// No layers folder: no Layers row.
    case none
    case usable(LayerSource)
    /// One plain line; the recording's own picture is used.
    case unavailable(String)

    var source: LayerSource? { if case .usable(let s) = self { return s }; return nil }
    var isUsable: Bool { source != nil }
}

enum LayerSourceRules {
    static let unreadableLine = "This take's layers could not be read, so the recording is used."
    static let versionLine = "This take's layers were saved by another version of Greenroom, so the recording is used."
    static let missingLine = "Some of this take's layer files are missing, so the recording is used."
    static let incompleteLine = "This take's layers are incomplete, so the recording is used."
    static let mismatchLine = "These layers are not for this recording, so the recording is used."

    /// R1.2, R1.3. `fileExists` is asked with a name inside the folder. `recordingSize` is the MP4's picture
    /// size (nil when not known yet: not checked).
    static func decide(folder: URL, folderExists: Bool, documentExists: Bool, document: LayerDocument?,
                       fileExists: (String) -> Bool, recordingSize: CGSize?) -> LayerAvailability {
        guard folderExists else { return .none }
        guard documentExists, let document else { return .unavailable(unreadableLine) }
        guard document.version == LayerRules.schemaVersion else { return .unavailable(versionLine) }
        guard let screen = document.tracks.screen, let camera = document.tracks.camera,
              screen.status == "ok", camera.status == "ok" else { return .unavailable(incompleteLine) }
        let mask = camera.maskFile
        guard fileExists(screen.file), fileExists(camera.file), mask.map(fileExists) ?? true else {
            return .unavailable(missingLine)
        }
        let canvas = CGSize(width: document.canvas.width, height: document.canvas.height)
        if let recordingSize, recordingSize != canvas { return .unavailable(mismatchLine) }
        return .usable(LayerSource(folder: folder,
                                   screen: folder.appendingPathComponent(screen.file),
                                   camera: folder.appendingPathComponent(camera.file),
                                   mask: mask.map { folder.appendingPathComponent($0) },
                                   canvas: canvas, document: document))
    }

    /// The disk version: reads `layers.json` and looks for the files.
    static func inspect(take: URL, recordingSize: CGSize?) -> LayerAvailability {
        let folder = LayerStore.folder(for: take)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue
        let documentExists = FileManager.default.fileExists(atPath: folder.appendingPathComponent(LayerStore.documentName).path)
        return decide(folder: folder, folderExists: exists, documentExists: documentExists,
                      document: exists ? LayerStore.readFinal(in: folder) : nil,
                      fileExists: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) },
                      recordingSize: recordingSize)
    }
}

// MARK: Time mapping (R4)

/// Composition time to recording time, through the kept pieces and the speed ranges.
struct LayerTimeMap: Equatable {
    /// One kept piece of the take (segment 0). `editedStart` is where it begins on the edited domain (every kept
    /// piece of every segment, end to end, before speed); `sourceStart` is where it reads the MP4, seconds.
    struct Piece: Equatable {
        var editedStart: Double
        var length: Double
        var sourceStart: Double
    }

    var pieces: [Piece]
    /// Speed ranges on the edited domain, in order and not overlapping (what `EditComposition.build` bakes in).
    var speed: [EditSpeedRange]
    /// Where the take's first picture sits on the MP4's own timeline (`firstVideoTime`).
    var videoStart: Double

    /// Undoes the speed ranges: the edited time that lands at final time `f`. The inverse of
    /// `EditTimeline.finalTime(fromEdited:ranges:)`, which only ever increases.
    func editedTime(fromFinal f: Double) -> Double {
        guard f > 0 else { return 0 }
        var saved = 0.0
        for range in speed {
            let finalStart = range.start - saved
            if f <= finalStart { break }
            let finalEnd = finalStart + (range.end - range.start) / range.factor
            if f < finalEnd { return range.start + (f - finalStart) * range.factor }
            saved += (range.end - range.start) * (1 - 1 / range.factor)
        }
        return f + saved
    }

    /// R4.1, R4.2, R4.4: nil inside a joined clip or past the last piece.
    func recordingTime(atFinal f: Double) -> Double? {
        let edited = editedTime(fromFinal: f)
        // The later piece owns a boundary: the last piece that starts at or before `edited`.
        guard let piece = pieces.last(where: { $0.editedStart <= edited + 1e-9 }),
              edited < piece.editedStart + piece.length + 1e-9 else { return nil }
        return max(0, piece.sourceStart + (edited - piece.editedStart) - videoStart)
    }

    /// The preview plays whole files, no speed, so its map is the file's own time (R4.3).
    static func whole(duration: Double, videoStart: Double) -> LayerTimeMap {
        LayerTimeMap(pieces: [Piece(editedStart: 0, length: duration, sourceStart: 0)], speed: [], videoStart: videoStart)
    }
}

// MARK: The scene at a time (R5.1, R5.2)

/// The scenes in force, folded once, so a frame's lookup is a binary search and not a replay of every event.
struct LayerSceneIndex {
    private var times: [Double] = []
    private var scenes: [LayerScene] = []

    /// The same fold as `LayerTimeline.scene(at:)` (the snapshot, then each change), done once in order.
    init(events: [LayerEvent]) {
        var values: [String: LayerValue]?
        func commit(_ t: Double) {
            guard let values, let data = try? JSONEncoder().encode(values),
                  let scene = try? JSONDecoder().decode(LayerScene.self, from: data) else { return }
            if let last = times.last, last == t { scenes[scenes.count - 1] = scene }
            else if scenes.last != scene { times.append(t); scenes.append(scene) }
        }
        let ordered = events.enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map(\.element)
        var index = 0
        while index < ordered.count {
            let t = ordered[index].t
            while index < ordered.count, ordered[index].t == t {
                let event = ordered[index]
                switch event.type {
                case "snapshot": values = event.fields
                case "scene":
                    if var v = values {
                        for (key, value) in event.fields { v[key] = value == .null ? nil : value }
                        values = v
                    }
                default: break
                }
                index += 1
            }
            commit(t)
        }
    }

    var isEmpty: Bool { scenes.isEmpty }

    /// The scenes in force as (start, scene), in time order: a scene holds until the next one starts. For stage 3's
    /// reports (where the take had a mask, docs/specs/editor-layers.md R13).
    var spans: [(start: Double, scene: LayerScene)] { zip(times, scenes).map { ($0, $1) } }

    /// An event is stamped with its tick's own time; the frame it changed is stamped at the nearest frame, up
    /// to half a frame (at 30 fps) away. A frame at `t` therefore takes the scene in force half a frame later,
    /// so the frame a change was made on shows the change (R5.5). Just under half a frame, so the next
    /// frame's change is never taken early.
    static let frameSlack = 1.0 / 60 - 0.0001

    /// R5.5: the scene a frame stamped `t` shows.
    func scene(forFrameAt t: Double) -> LayerScene? { scene(at: t + Self.frameSlack) }

    /// The scene in force at `t` (an event at exactly `t` applies); nil before the snapshot.
    func scene(at t: Double) -> LayerScene? {
        var low = 0, high = times.count
        while low < high {
            let mid = (low + high) / 2
            if times[mid] <= t { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : scenes[low - 1]
    }
}

// MARK: The recorded scene as the stage's scene (R5.3, R5.4)

enum LayerSceneMapping {
    static func stageScene(from scene: LayerScene) -> StageScene {
        var layout = StageLayout()
        layout.shape = WebcamShape(rawValue: scene.shape) ?? .circle
        layout.widthFraction = scene.presenceBox.widthFraction
        layout.rightInset = scene.presenceBox.rightInset
        layout.bottomInset = scene.presenceBox.bottomInset
        layout.cutoutHeightFraction = scene.presenceBox.cutoutHeightFraction
        layout.cutoutRightInset = scene.presenceBox.cutoutRightInset
        layout.showsContent = scene.showsContent
        layout.showsCamera = scene.showsCamera
        layout.mirrorsCamera = scene.mirrorsCamera
        var out = StageScene()
        out.layout = layout
        out.contentIsWholeDisplay = scene.contentIsWholeDisplay
        out.removal = BackgroundRemoval(rawValue: scene.removal) ?? .automatic
        out.liveSlot = 0                                  // the layers hold the live camera only
        out.background = CameraBackground(rawValue: scene.background) ?? .normal
        out.backgroundImage = scene.backgroundImage
        out.fade = nil                                    // a crossfade rebuilds as a cut
        return out
    }
}

// MARK: Plate and camera pictures (R6.2, R6.4)

enum LayerPlateCrop {
    /// Where the screen is on the plate, as a Core Image rect (bottom-left origin) in whole pixels, clamped to
    /// the plate. Nil when there is no screen on it.
    static func cropRect(plateRect: LayerRect?, plateSize: CGSize) -> CGRect? {
        guard let plateRect, plateRect.width > 0, plateRect.height > 0 else { return nil }
        let minX = max(0, plateRect.x.rounded()), maxX = min(Double(plateSize.width), (plateRect.x + plateRect.width).rounded())
        let minY = max(0, plateRect.y.rounded()), maxY = min(Double(plateSize.height), (plateRect.y + plateRect.height).rounded())
        guard maxX - minX >= 1, maxY - minY >= 1 else { return nil }
        return CGRect(x: minX, y: Double(plateSize.height) - maxY, width: maxX - minX, height: maxY - minY)
    }
}

enum LayerCameraCrop {
    /// The part of a camera file's frame that is the camera's own picture: centred, at the recorded size
    /// (stage 1 wrote a frame of another size centred and never scaled). Nil: the whole frame.
    static func rect(file: CGSize, recorded: LayerSize?) -> CGRect? {
        guard let recorded, recorded.width >= 1, recorded.height >= 1 else { return nil }
        let w = min(Double(file.width), recorded.width.rounded()), h = min(Double(file.height), recorded.height.rounded())
        guard w < Double(file.width) || h < Double(file.height) else { return nil }
        return CGRect(x: ((Double(file.width) - w) / 2).rounded(.down), y: ((Double(file.height) - h) / 2).rounded(.down),
                      width: w, height: h)
    }
}

// MARK: What the camera layer's alpha means (R6.3)

enum LayerCameraUse: Equatable {
    /// Not in the picture.
    case absent
    /// The raw picture only.
    case raw
    /// Colour times alpha, over clear.
    case cutout
    /// Blur or an Image behind the person; alpha is the mask.
    case backgroundEffect

    static func decide(alpha: String, showsCamera: Bool) -> LayerCameraUse {
        guard showsCamera else { return .absent }
        switch alpha {
        case "cutout": return .cutout
        case "backgroundEffect": return .backgroundEffect
        default: return .raw
        }
    }

    /// One colour channel premultiplied by alpha, as `CIBlendWithMask` over clear does for 8-bit values.
    static func premultiplied(_ channel: UInt8, alpha: UInt8) -> UInt8 {
        UInt8((Int(channel) * Int(alpha) + 127) / 255)
    }
}
