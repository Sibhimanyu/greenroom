//
//  LayoutCamera.swift
//  Greenroom
//
//  The camera piece: its spot, size and shape (Square, Rounded, Circle, Cutout, Presenter), as the
//  floating bubble and Home's preview use it. App-wide (`MeetingSetupStore`): a workspace has no camera
//  (layouts-builder R50). The camera LOOK (background, removal, mirror) is global too.
//
//  Pure, and compiled by the test target as it is.
//
import Foundation

extension WebcamShape: Codable {}

struct LayoutCamera: Codable, Equatable {
    var shape: WebcamShape = .circle
    // The shipped defaults (StageLayout), so an old file reads as today's app.
    var widthFraction = 0.24
    var rightInset = 0.045
    var bottomInset = 0.06
    var cutoutHeightFraction = 0.5
    var cutoutRightInset = 0.02

    init() {}

    /// The default for what the owner makes new (R43): the Rounded shape, at the shipped spot and size.
    /// `init()` and decoding keep Circle, so a saved layout with no shape is not changed.
    static var rounded: LayoutCamera {
        var c = LayoutCamera()
        c.shape = .roundedRectangle
        return c
    }

    init(shape: WebcamShape, box: PresenceBox) {
        self.shape = shape
        widthFraction = box.widthFraction
        rightInset = box.rightInset
        bottomInset = box.bottomInset
        cutoutHeightFraction = box.cutoutHeightFraction
        cutoutRightInset = box.cutoutRightInset
    }

    private enum CodingKeys: String, CodingKey {
        case shape, widthFraction, rightInset, bottomInset, cutoutHeightFraction, cutoutRightInset
    }

    /// Every key is optional: a missing or unreadable one keeps today's default.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let raw = try? c.decodeIfPresent(String.self, forKey: .shape), let s = WebcamShape(rawValue: raw) { shape = s }
        func number(_ key: CodingKeys, _ fallback: Double) -> Double {
            (try? c.decodeIfPresent(Double.self, forKey: key)) ?? fallback
        }
        widthFraction = number(.widthFraction, widthFraction)
        rightInset = number(.rightInset, rightInset)
        bottomInset = number(.bottomInset, bottomInset)
        cutoutHeightFraction = number(.cutoutHeightFraction, cutoutHeightFraction)
        cutoutRightInset = number(.cutoutRightInset, cutoutRightInset)
    }

    /// Where the camera sits, in words ("bottom right"), for a layout's description. The insets are
    /// fractions from the right and bottom edges; a spot past the middle is on the other side.
    var cornerPhrase: String {
        let side = rightInset + widthFraction / 2 > 0.5 ? "left" : "right"
        let vertical = bottomInset > 0.5 ? "top" : "bottom"
        return "\(vertical) \(side)"
    }

    var box: PresenceBox {
        PresenceBox(widthFraction: widthFraction, rightInset: rightInset, bottomInset: bottomInset,
                    cutoutHeightFraction: cutoutHeightFraction, cutoutRightInset: cutoutRightInset,
                    isCutout: shape == .cutout)
    }

    /// The defaults keys the app's working copy of the camera piece lives under, in one place:
    /// `global(from:)` reads them and the coordinator's adoption keeps them out of its way.
    enum Key {
        static let shapeKey = "webcamShape"
        static let widthKey = "bubbleWidthFraction"
        static let rightInsetKey = "bubbleRightInset"
        static let bottomInsetKey = "bubbleBottomInset"
        static let cutoutHeightKey = "cutoutHeightFraction"
        static let cutoutRightInsetKey = "cutoutRightInset"
    }
    static let defaultsKeys = [Key.shapeKey, Key.widthKey, Key.rightInsetKey, Key.bottomInsetKey, Key.cutoutHeightKey, Key.cutoutRightInsetKey]
    static let shareDefaultsKey = "shareTarget"

    /// Today's global camera settings, straight from the defaults the app has always written.
    static func global(from defaults: UserDefaults) -> LayoutCamera {
        var c = LayoutCamera()
        c.shape = WebcamShape(rawValue: defaults.string(forKey: Key.shapeKey) ?? "") ?? c.shape
        func number(_ key: String, _ fallback: Double) -> Double { (defaults.object(forKey: key) as? Double) ?? fallback }
        c.widthFraction = number(Key.widthKey, c.widthFraction)
        c.rightInset = number(Key.rightInsetKey, c.rightInset)
        c.bottomInset = number(Key.bottomInsetKey, c.bottomInset)
        c.cutoutHeightFraction = number(Key.cutoutHeightKey, c.cutoutHeightFraction)
        c.cutoutRightInset = number(Key.cutoutRightInsetKey, c.cutoutRightInset)
        return c
    }

    /// Today's global share target. One app is no longer offered; it reads as the whole screen.
    static func globalShare(from defaults: UserDefaults) -> ShareTarget {
        var s = defaults.data(forKey: shareDefaultsKey).flatMap { try? JSONDecoder().decode(ShareTarget.self, from: $0) } ?? ShareTarget()
        if s.kind == .app { s.kind = .display }
        return s
    }
}

/// The camera look (R11). One setting for the whole app.
enum CameraLookRules {
    static let sameInEveryLayout = "Same in every workspace"

    /// Mirror my camera (R11.4): the toggle flips the owner's camera bubble on their screen, like a
    /// mirror, in every layout and in Only me. The meeting's picture (Stage) and Greenroom's
    /// recordings are never flipped. Other apps' screen recordings may show the flipped bubble.
    static func mirrorsBubble(mirror: Bool) -> Bool { mirror }
    static let mirrorTitle = "Mirror my camera"
    static let mirrorHelp = "Flips your camera on your screen only. The meeting and Greenroom\u{2019}s recordings always see you the right way round."
    static let stageMirrors = false
    static let recordingsMirror = false

    /// Normal / Blur / Image are for the bubble shapes. Cutout and Presenter take the background away themselves.
    static func showsBackground(shape: WebcamShape) -> Bool { !shape.usesChromaKey }
    static func showsRemoval(shape: WebcamShape) -> Bool { shape.usesChromaKey }

    /// The folded group's one line, so a closed group still says what is set.
    static func summary(shape: WebcamShape, backgroundName: String, removal: BackgroundRemoval, mirror: Bool) -> String {
        let first = showsRemoval(shape: shape)
            ? (removal == .automatic ? "Automatic removal" : "Green screen")
            : backgroundName
        return "\(first) \u{00B7} \(mirror ? "Mirror on" : "Mirror off")"
    }
}

/// A place the camera can be put with one tap.
enum PlacementSpot: Hashable {
    case topLeft, topRight, bottomLeft, bottom, bottomRight
    var isRight: Bool { self == .topRight || self == .bottomRight }
    var isBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
    var label: String {
        switch self {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottom: return "Bottom centre"
        case .bottomRight: return "Bottom right"
        }
    }
    /// Where the dot sits on the little screen, 0...1.
    var point: CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: 0, y: 0)
        case .topRight: return CGPoint(x: 1, y: 0)
        case .bottomLeft: return CGPoint(x: 0, y: 1)
        case .bottom: return CGPoint(x: 0.5, y: 1)
        case .bottomRight: return CGPoint(x: 1, y: 1)
        }
    }
}

/// The corner picker and Reset for the camera piece (R11). Pure.
enum CameraPlacementRules {
    /// A camera is 16:9 until the shape crops it square.
    private static let cameraAspect = 16.0 / 9.0

    /// Presenter rebuilds the whole scene rather than placing a source: nothing to size or place.
    static func isAdjustable(shape: WebcamShape) -> Bool { shape != .presenterLarge }

    static func spots(for shape: WebcamShape) -> [PlacementSpot] {
        shape == .cutout ? [.bottomLeft, .bottom, .bottomRight] : [.topLeft, .topRight, .bottomLeft, .bottomRight]
    }

    /// The camera put at a spot, with the margins a fresh install uses. `canvasAspect` is the
    /// canvas's width over height.
    static func placing(_ camera: LayoutCamera, at spot: PlacementSpot, canvasAspect: Double) -> LayoutCamera {
        let shipped = LayoutCamera()
        var next = camera
        if camera.shape == .cutout {
            let width = camera.cutoutHeightFraction * cameraAspect / canvasAspect   // a share of the canvas width
            switch spot {
            case .bottomLeft: next.cutoutRightInset = 1 - width - shipped.cutoutRightInset
            case .bottom: next.cutoutRightInset = (1 - width) / 2
            default: next.cutoutRightInset = shipped.cutoutRightInset
            }
            next.cutoutRightInset = max(0, next.cutoutRightInset)
        } else {
            let aspect = camera.shape.cropsToSquare ? 1 : cameraAspect
            let height = camera.widthFraction * canvasAspect / aspect                // a share of the canvas height
            next.rightInset = spot.isRight ? shipped.rightInset : 1 - camera.widthFraction - shipped.rightInset
            next.bottomInset = spot.isBottom ? shipped.bottomInset : 1 - height - shipped.bottomInset
            next.rightInset = max(0, next.rightInset)
            next.bottomInset = max(0, next.bottomInset)
        }
        return next
    }

    /// The spot the camera is on, or nil when it has been dragged in between.
    static func currentSpot(of camera: LayoutCamera, canvasAspect: Double) -> PlacementSpot? {
        spots(for: camera.shape).first { spot in
            let goal = placing(camera, at: spot, canvasAspect: canvasAspect)
            return camera.shape == .cutout
                ? abs(goal.cutoutRightInset - camera.cutoutRightInset) < 0.01
                : abs(goal.rightInset - camera.rightInset) < 0.01 && abs(goal.bottomInset - camera.bottomInset) < 0.01
        }
    }

    /// Is the size and spot of the shape on screen still where the app shipped it?
    static func isAtDefault(_ camera: LayoutCamera) -> Bool { reset(camera) == camera }

    /// Back to the shipped size and spot of the shape on screen. The shape is kept; so are the
    /// numbers of the shapes not on screen.
    static func reset(_ camera: LayoutCamera) -> LayoutCamera {
        let shipped = LayoutCamera()
        var next = camera
        if camera.shape == .cutout {
            next.cutoutHeightFraction = shipped.cutoutHeightFraction
            next.cutoutRightInset = shipped.cutoutRightInset
        } else {
            next.widthFraction = shipped.widthFraction
            next.rightInset = shipped.rightInset
            next.bottomInset = shipped.bottomInset
        }
        return next
    }
}
