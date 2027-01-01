//
//  CameraShapeRules.swift
//  Greenroom
//
//  Your camera's shape in the recording (docs/specs/studio-recording.md, R60): Rounded, Circle or Cutout, where your
//  camera sits OVER something (the corner of Share + camera, a My camera box that overlaps a screen). Zoom's picture is
//  never shaped (R49). Pure and Foundation only; the tests compile this file as it is. The drawing is
//  `CameraShapeDrawing`, the use is `ShotDrawing`.
//
import Foundation

/// R60.1: the saved choice. Rounded is the standard look (R48.3), so it is the default and changes nothing.
enum RecordingCameraShape: String, CaseIterable, Identifiable, Codable {
    case rounded, circle, cutout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rounded: return "Rounded"
        case .circle: return "Circle"
        case .cutout: return "Cutout"
        }
    }

    /// One line under the tile, for the accessibility help.
    var detail: String {
        switch self {
        case .rounded: return "Your whole picture in a rounded frame."
        case .circle: return "Your face in a circle."
        case .cutout: return "Just you, with no background."
        }
    }
}

enum CameraShapeRules {
    static let rowTitle = "Your camera in the recording"
    static let rowCaption = "Used where your camera sits over your screen. Zoom always gets the plain picture."

    // MARK: When the shape applies (R60.4)

    /// A box is "over something" when it does not fill the frame and overlaps a box drawn behind it. A box that fills the
    /// frame, or sits on its own, stays the standard rectangle.
    static func isOver(_ rect: UnitRect, behind: [UnitRect]) -> Bool {
        let e = 0.002
        if rect.x <= e, rect.y <= e, rect.maxX >= 1 - e, rect.maxY >= 1 - e { return false }
        return behind.contains { other in
            let w = min(rect.maxX, other.maxX) - max(rect.x, other.x)
            let h = min(rect.maxY, other.maxY) - max(rect.y, other.y)
            return w > e && h > e
        }
    }

    /// The shape to draw. Only your own camera over something is shaped; a Cutout with a picture that has no person
    /// mask (not ready, failed, held out) is drawn Rounded for that frame (R60.2).
    static func effective(chosen: RecordingCameraShape, over: Bool, isMine: Bool = true, masksReady: Bool) -> RecordingCameraShape {
        guard over, isMine else { return .rounded }
        if chosen == .cutout, !masksReady { return .rounded }
        return chosen
    }

    /// R60.2, R60.6: the person mask is wanted only for Cutout.
    static func wantsPersonMask(_ shape: RecordingCameraShape) -> Bool { shape == .cutout }

    /// In an open room no picture is drawn in the camera shape (a layout\u{2019}s own cutout asks for itself), so only a
    /// recording reads the mask: one being got ready, counting down or running. Outside a room: as before.
    static func wantsPersonMask(_ shape: RecordingCameraShape, roomOpen: Bool, take: Bool) -> Bool {
        wantsPersonMask(shape) && (!roomOpen || take)
    }

    /// R60.6: Cutout alone (no Blur or Image behind you) is what starts segmentation just for the cutout.
    static func startsSegmentationForCutoutOnly(shape: RecordingCameraShape, backgroundOn: Bool) -> Bool {
        shape == .cutout && !backgroundOn
    }

    // MARK: Geometry (Core Image space, origin bottom left)

    /// Gap between two circles, as a fraction of a circle's side.
    static let pairGap = 0.06

    /// R60.2/R60.3: the squares the circles sit in. One: the box's shorter side, centred. Two: side by side, as large as
    /// the box lets them be, the pair centred.
    static func circleRects(in box: CGRect, count: Int) -> [CGRect] {
        guard count > 0 else { return [] }
        if count == 1 {
            let side = min(box.width, box.height)
            return [CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)]
        }
        let side = min(box.width / (2 + pairGap), box.height)
        let gap = side * pairGap
        let total = 2 * side + gap
        let x = box.midX - total / 2, y = box.midY - side / 2
        return [CGRect(x: x, y: y, width: side, height: side), CGRect(x: x + side + gap, y: y, width: side, height: side)]
    }

    /// R60.3: where each cutout person goes: the whole box, or its two halves.
    static func cutoutRects(in box: CGRect, count: Int) -> [CGRect] {
        guard count > 0 else { return [] }
        if count == 1 { return [box] }
        let w = box.width / 2
        return [CGRect(x: box.minX, y: box.minY, width: w, height: box.height),
                CGRect(x: box.minX + w, y: box.minY, width: w, height: box.height)]
    }

    /// R60.2: head and shoulders fill the corner: the picture is drawn this much larger than its slot, from the bottom
    /// centre, so the shoulders meet the bottom edge and the head stays inside.
    static let cutoutZoom = 1.25

    /// R60.2: a person cut out near the bottom of the picture stands on the bottom edge, not on a line floating above it:
    /// the box moves down to the edge when it is within 6% of the picture's height of it (Core Image: the bottom is `minY`).
    static func cutoutBox(_ box: CGRect, in canvas: CGRect) -> CGRect {
        guard box.minY - canvas.minY <= canvas.height * 0.06 else { return box }
        return CGRect(x: box.minX, y: canvas.minY, width: box.width, height: box.height)
    }

    /// R84: the one geometry of a camera's shape, Core Image space. Where each picture of the camera is drawn inside its box:
    /// Rounded is the box, Circle its circle squares, Cutout its halves after the snap to the bottom edge. `CameraShapeDrawing`
    /// draws into exactly these, and the preview's arranger outlines exactly these (`ShotOutlineRules`), so the outline you drag
    /// is where the picture is. A cutout's person is drawn inside its slot (`zoomedSlot` is cropped to it), never outside.
    static func slots(_ shape: RecordingCameraShape, in box: CGRect, canvas: CGRect, count: Int) -> [CGRect] {
        guard count > 0 else { return [] }
        switch shape {
        case .rounded: return [box]
        case .circle: return circleRects(in: box, count: count)
        case .cutout: return cutoutRects(in: cutoutBox(box, in: canvas), count: count)
        }
    }

    /// Greenroom Rooms: all of the camera's height in the slot, standing on its foot, centred. The sides alone go over,
    /// for the slot to crop. It depends on the camera's size only, never on where the person is, so nothing breathes.
    static func wholeHeight(_ picture: CGSize, in slot: CGRect) -> CGRect {
        guard picture.height > 0 else { return slot }
        let w = picture.width * slot.height / picture.height
        return CGRect(x: slot.midX - w / 2, y: slot.minY, width: w, height: slot.height)
    }

    /// The slot enlarged by `cutoutZoom` about its bottom centre (Core Image: the bottom is `minY`).
    static func zoomedSlot(_ slot: CGRect) -> CGRect {
        let w = slot.width * cutoutZoom, h = slot.height * cutoutZoom
        return CGRect(x: slot.midX - w / 2, y: slot.minY, width: w, height: h)
    }
}

// MARK: Holding the last good mask (R60.2)

/// A value that may go missing for a moment: the last good one is kept for `holdSeconds`, then it is gone, so a mask that
/// fails for one frame never flickers the shape, and one that stays gone falls back to Rounded.
struct HeldValue<Value> {
    static var holdSeconds: TimeInterval { 0.5 }
    private var value: Value?
    private var at: TimeInterval = 0

    mutating func resolve(_ fresh: Value?, now: TimeInterval) -> Value? {
        if let fresh { value = fresh; at = now; return fresh }
        guard let value, now - at <= Self.holdSeconds else { value = nil; return nil }
        return value
    }
}

// MARK: Cost (R60.6)

/// The average cost of the segmentation that runs only for the cutout, reported once per `window` frames.
struct SegmentationCostMeter {
    static let window = 120
    private var total: TimeInterval = 0
    private var count = 0

    /// Adds one frame's seconds; returns the average in milliseconds when the window is full (and starts again).
    mutating func add(_ seconds: TimeInterval) -> Double? {
        total += seconds; count += 1
        guard count >= Self.window else { return nil }
        let average = total / Double(count) * 1000
        total = 0; count = 0
        return average
    }

    private var saidAt: TimeInterval?
    /// Whether an average is to be written now: the first, then no sooner than `every` seconds after the last.
    mutating func due(now: TimeInterval, every: TimeInterval) -> Bool {
        if let saidAt, now - saidAt < every { return false }
        saidAt = now
        return true
    }

    mutating func reset() { total = 0; count = 0; saidAt = nil }
}
