//
//  LayerTimeline.swift
//  Greenroom
//
//  The layout timeline of a take (docs/specs/recording-layers.md R8, R9): what the
//  layout was doing at every moment, as a snapshot and then only the fields that
//  changed, with the coordinator's moments (camera state, layout switch, share,
//  pause) merged in by time. Times are seconds from the take's first frame, pauses
//  removed. Plain values only: the tests compile this file as it is.
//

import CoreGraphics
import CoreMedia
import Foundation

// MARK: Plain value types

struct LayerSize: Codable, Equatable {
    var width: Double
    var height: Double
    init(width: Double, height: Double) { self.width = width; self.height = height }
    init(_ size: CGSize) { self.init(width: Double(size.width), height: Double(size.height)) }
}

struct LayerRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    init(_ r: CGRect) {
        self.init(x: Double(r.minX), y: Double(r.minY), width: Double(r.width), height: Double(r.height))
    }
}

struct LayerPresenceBox: Codable, Equatable {
    var widthFraction: Double
    var rightInset: Double
    var bottomInset: Double
    var cutoutHeightFraction: Double
    var cutoutRightInset: Double
}

struct LayerFade: Codable, Equatable {
    var outgoing: Int
    var progress: Double
}

/// What the stage was drawing at one tick, with every enum written as its raw word.
struct LayerScene: Codable, Equatable {
    var shape: String
    var cameraShape: String
    var presenceBox: LayerPresenceBox
    var showsContent: Bool
    var showsCamera: Bool
    var mirrorsCamera: Bool
    var contentIsWholeDisplay: Bool
    var removal: String
    var background: String
    var backgroundImage: String
    var liveSlot: Int
    var fade: LayerFade?
    /// Where the screen was drawn in the composite, and the camera, canvas pixels, top-left origin.
    var contentRect: LayerRect?
    var cameraRect: LayerRect?
    /// Where the screen sits on the plate (the screen layer).
    var plateRect: LayerRect?
    var screenSourceSize: LayerSize?
    var cameraSourceSize: LayerSize?
    /// The part of the camera picture the look used (the round bubble crops to a centred square).
    var cameraSourceRect: LayerRect?
    var whiteboardMode: Bool
    var marksPresent: Bool
    /// What the camera layer's alpha holds: `cutout`, `backgroundEffect` or `none`.
    var alpha: String
}

extension LayerScene {
    /// Maps the stage's scene and what the renderer drew (R8.1). Pure: sizes in, words out.
    init(scene: StageScene, contentRect: CGRect?, cameraRect: CGRect?, screenSize: CGSize?, cameraSize: CGSize?,
         whiteboardMode: Bool, marksPresent: Bool, canvas: CGSize) {
        let layout = scene.layout
        let box = layout.presenceBox
        let alphaMode: String
        if layout.shape.usesChromaKey {
            alphaMode = scene.removal == .automatic ? "cutout" : "none"
        } else {
            alphaMode = scene.background != .normal ? "backgroundEffect" : "none"
        }
        var sourceRect: CGRect?
        if let cameraSize, cameraSize.width > 0, cameraSize.height > 0 {
            if layout.showsContent, layout.cameraShape.cropsToSquare {
                let side = min(cameraSize.width, cameraSize.height)
                sourceRect = CGRect(x: (cameraSize.width - side) / 2, y: (cameraSize.height - side) / 2,
                                    width: side, height: side)
            } else {
                sourceRect = CGRect(origin: .zero, size: cameraSize)
            }
        }
        func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
        self.init(
            shape: layout.shape.rawValue, cameraShape: layout.cameraShape.rawValue,
            presenceBox: LayerPresenceBox(widthFraction: box.widthFraction, rightInset: box.rightInset,
                                          bottomInset: box.bottomInset,
                                          cutoutHeightFraction: box.cutoutHeightFraction,
                                          cutoutRightInset: box.cutoutRightInset),
            showsContent: layout.showsContent, showsCamera: layout.showsCamera, mirrorsCamera: layout.mirrorsCamera,
            contentIsWholeDisplay: scene.contentIsWholeDisplay, removal: scene.removal.rawValue,
            background: scene.background.rawValue, backgroundImage: scene.backgroundImage,
            liveSlot: scene.liveSlot,
            fade: scene.fade.map { LayerFade(outgoing: $0.outgoing, progress: round1($0.progress)) },
            contentRect: contentRect.map(LayerRect.init), cameraRect: cameraRect.map(LayerRect.init),
            plateRect: LayerPlateGeometry.plateRect(sourceSize: screenSize, canvas: canvas).map(LayerRect.init),
            screenSourceSize: screenSize.map(LayerSize.init), cameraSourceSize: cameraSize.map(LayerSize.init),
            cameraSourceRect: sourceRect.map(LayerRect.init),
            whiteboardMode: whiteboardMode, marksPresent: marksPresent, alpha: alphaMode)
    }
}

// MARK: Events

/// A JSON value, so an event can hold "only the fields that changed" without a type per event.
enum LayerValue: Codable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([LayerValue])
    case object([String: LayerValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([LayerValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: LayerValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

/// `{ t, type, ...fields }`.
struct LayerEvent: Codable, Equatable {
    var t: Double
    var type: String
    var fields: [String: LayerValue]

    init(t: Double, type: String, fields: [String: LayerValue] = [:]) {
        self.t = t; self.type = type; self.fields = fields
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        t = try c.decode(Double.self, forKey: Key("t"))
        type = try c.decode(String.self, forKey: Key("type"))
        var rest: [String: LayerValue] = [:]
        for key in c.allKeys where key.stringValue != "t" && key.stringValue != "type" {
            rest[key.stringValue] = try c.decode(LayerValue.self, forKey: key)
        }
        fields = rest
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(t, forKey: Key("t"))
        try c.encode(type, forKey: Key("type"))
        for (name, value) in fields where name != "t" && name != "type" { try c.encode(value, forKey: Key(name)) }
    }
}

// MARK: The timeline

/// Not thread safe: `TakeLayers` guards it with a lock.
struct LayerTimeline {
    private(set) var events: [LayerEvent] = []
    private var last: LayerScene?

    init() {}

    /// A tick's time in the take: its mapped timestamp minus the first frame's (R7.3).
    static func time(mapped: CMTime, first: CMTime) -> Double { max(0, CMTimeSubtract(mapped, first).seconds) }

    /// R8.1, R8.2: the scene at time `t`. The first call is the snapshot (always at 0, always first);
    /// after that an event holds only the fields that changed, and nothing is written when none did.
    @discardableResult
    mutating func observe(_ scene: LayerScene, at t: Double) -> LayerEvent? {
        guard let previous = last else {
            last = scene
            let event = LayerEvent(t: 0, type: "snapshot", fields: Self.values(of: scene))
            events.insert(event, at: 0)
            return event
        }
        guard scene != previous else { return nil }
        last = scene
        let old = Self.values(of: previous), new = Self.values(of: scene)
        var changed: [String: LayerValue] = [:]
        for key in Set(old.keys).union(new.keys) where old[key] != new[key] { changed[key] = new[key] ?? .null }
        return insert(LayerEvent(t: t, type: "scene", fields: changed))
    }

    /// R8.3: a moment from the coordinator. Kept in time order; equal times keep arrival order.
    @discardableResult
    mutating func add(type: String, fields: [String: LayerValue], at t: Double) -> LayerEvent {
        insert(LayerEvent(t: max(0, t), type: type, fields: fields))
    }

    private mutating func insert(_ event: LayerEvent) -> LayerEvent {
        var index = events.count
        while index > 0, events[index - 1].t > event.t { index -= 1 }
        // The snapshot, when there is one, stays first.
        if index == 0, events.first?.type == "snapshot" { index = 1 }
        events.insert(event, at: index)
        return event
    }

    /// R8.4: the full scene in force at `t`, from the snapshot and the changes up to it.
    func scene(at t: Double) -> LayerScene? {
        var values: [String: LayerValue]?
        for event in events where event.t <= t {
            switch event.type {
            case "snapshot": values = event.fields
            case "scene":
                guard var v = values else { continue }
                for (key, value) in event.fields { v[key] = value == .null ? nil : value }
                values = v
            default: break
            }
        }
        guard let values, let data = try? JSONEncoder().encode(values) else { return nil }
        return try? JSONDecoder().decode(LayerScene.self, from: data)
    }

    private static func values(of scene: LayerScene) -> [String: LayerValue] {
        guard let data = try? JSONEncoder().encode(scene),
              let values = try? JSONDecoder().decode([String: LayerValue].self, from: data) else { return [:] }
        return values
    }
}

// MARK: The file (R9)

struct LayerTrackInfo: Codable, Equatable {
    var file: String
    var codec: String
    var alpha: Bool?
    var size: LayerSize?
    var frames: Int?
    var repeated: Int?
    var dropped: Int?
    /// `ok`, `short` (stopped part way; good up to `seconds`), `failed` or `off`.
    var status: String
    var reason: String?
    /// The fallback's second file.
    var maskFile: String?
    /// Seconds from the take's first frame to this file's first frame (studio-recording R64.1). Absent in older files: 0.
    var startOffset: Double?
    /// How far into the take this file goes. Absent in older files.
    var seconds: Double?

    init(file: String, codec: String, alpha: Bool? = nil, size: LayerSize? = nil, frames: Int? = nil,
         repeated: Int? = nil, dropped: Int? = nil, status: String, reason: String? = nil, maskFile: String? = nil,
         startOffset: Double? = nil, seconds: Double? = nil) {
        self.startOffset = startOffset
        self.seconds = seconds
        self.file = file; self.codec = codec; self.alpha = alpha; self.size = size; self.frames = frames
        self.repeated = repeated; self.dropped = dropped; self.status = status; self.reason = reason
        self.maskFile = maskFile
    }
}

struct LayerTracks: Codable, Equatable {
    var screen: LayerTrackInfo?
    var camera: LayerTrackInfo?
    /// The second camera, raw, when the take used two (studio-recording R64.1). Absent in older files.
    var camera2: LayerTrackInfo?
    /// R148: the other people in a meeting, one file each, and the screen someone else shared. Absent in older files.
    var people: [PersonLayerTrack]?
    var share: LayerTrackInfo?
}

/// R148: one other person's file. `id` is Zoom's id, the number in a layout box's `person(<id>)`.
struct PersonLayerTrack: Codable, Equatable {
    var id: UInt32
    var name: String
    var info: LayerTrackInfo
}

/// R148: the event words of a meeting take's layers and their fields; the writer and the composer both read them here.
enum MeetingLayerEvents {
    /// `id`, `on`, and with `on` the picture's rectangle in the file: `x`, `y`, `width`, `height` (pixels, top-left origin).
    static let person = "person"
    /// `on` and the rectangle, as `person`.
    static let share = "zoomShare"
    /// `id`, `name`.
    static let personName = "personName"
    /// `name`.
    static let ownerName = "ownerName"

    static let personSize = LayerSize(width: 1280, height: 720)
    static let shareFile = "share.mp4"
    static func personFile(_ id: UInt32) -> String { "person-\(id).mp4" }
}

struct LayerDocument: Codable, Equatable {
    var version = LayerRules.schemaVersion
    var take: String
    var canvas: LayerSize
    var frameRate: Int
    var clock = "seconds from the take's first frame, pauses removed"
    var firstFramePTS: Double
    var tracks = LayerTracks()
    var events: [LayerEvent] = []

    init(take: String, canvas: LayerSize, frameRate: Int, firstFramePTS: Double) {
        self.take = take; self.canvas = canvas; self.frameRate = frameRate; self.firstFramePTS = firstFramePTS
    }
}
