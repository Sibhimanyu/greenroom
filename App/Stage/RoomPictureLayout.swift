//
//  RoomPictureLayout.swift
//  Greenroom Rooms
//
//  "Participants see" (day 29): what a shared screen reaches people as. Screen and camera is a share with your
//  camera beside it; One picture is your screen with you in it, as your video, with no share started. One
//  picture has a layout: the recording\u{2019}s (nil), a ready-made one, or one made for it (`own:<id>`). Each is a
//  `RoomOwnLayout`, so the editor, the drawings and the program treat them as they do every other.
//
//  Pure: Foundation and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

enum RoomPictureLayout {
    /// The word of a ready-made one, as a room keeps it. Nil in a room: the recording\u{2019}s.
    enum Preset: String, CaseIterable {
        case cutout, corner, beside, column, screenOnly

        /// The three the app offers. The others are still drawn for a room that has one, and listed there only.
        static let offered: [Preset] = [.cutout, .corner, .beside]
        static func listed(chosen: String?) -> [Preset] {
            allCases.filter { offered.contains($0) || $0.rawValue == chosen }
        }

        var title: String {
            switch self {
            case .cutout: return "You cut out"
            case .corner: return "You in the corner"
            case .beside: return "You beside it"
            case .column: return "You large"
            case .screenOnly: return "Screen only"
            }
        }

        /// Back to front, in shares of the picture.
        var parts: [RoomLayoutPart] {
            func part(_ role: RoomLayoutRole, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                      _ shape: LayerShape = .rounded, whole: Bool? = nil) -> RoomLayoutPart {
                RoomLayoutPart(id: "\(rawValue)-\(role.rawValue)", role: role, rect: UnitRect(x: x, y: y, w: w, h: h),
                               shape: shape, whole: whole)
            }
            let whole = part(.screen, 0, 0, 1, 1, .rectangle)
            switch self {
            // You without your background, standing on the foot of the picture in front of the screen.
            case .cutout: return [whole, part(.me, 0.56, 0.4, 0.44, 0.6, .cutout)]
            // A circle: its box is as wide as it is tall in pixels.
            case .corner: return [whole, part(.me, 0.83, 0.70, 0.151875, 0.27, .circle)]
            case .beside: return [part(.screen, 0.02, 0.12, 0.72, 0.76), part(.me, 0.755, 0.36, 0.225, 0.28)]
            case .column: return [part(.screen, 0.02, 0.18, 0.62, 0.64), part(.me, 0.66, 0.04, 0.32, 0.92)]
            case .screenOnly: return [whole]
            }
        }

        var layout: RoomOwnLayout { RoomOwnLayout(id: "picture-\(rawValue)", name: title, parts: parts) }
    }

    static let same = "Same as recording"
    /// How a card for the web says "Same as recording".
    static let sameWord = "recording"
    static let screenAndCamera = "Screen and camera"
    static let onePicture = "One picture"
    static let heading = "Participants see"
    static let layoutHeading = "Layout"
    /// Where the call takes your video small (`RoomScreenFacts.callVideoSmall`).
    static let blurryTitle = "Text may look blurry."
    static let blurryLine = "Zoom is limiting your video."
    static var blurry: String { "\(blurryTitle) \(blurryLine)" }

    /// The word for one of the room\u{2019}s own.
    static func word(own id: String) -> String { "own:\(id)" }
    static func ownID(_ word: String?) -> String? {
        guard let word, word.hasPrefix("own:") else { return nil }
        return String(word.dropFirst(4))
    }

    /// What is drawn. Nil: the recording\u{2019}s picture, also for a word this build does not know or a layout that is gone.
    static func layout(_ word: String?, own: [RoomOwnLayout]) -> RoomOwnLayout? {
        if let id = ownID(word) { return own.first { $0.id == id } }
        return word.flatMap(Preset.init(rawValue:))?.layout
    }

    static func title(_ word: String?, own: [RoomOwnLayout]) -> String {
        layout(word, own: own)?.name ?? same
    }

    /// "One picture, you beside it".
    static func line(onePicture on: Bool, layout word: String?, own: [RoomOwnLayout]) -> String {
        guard on else { return screenAndCamera }
        guard let made = layout(word, own: own) else { return onePicture }
        let name = ownID(word) == nil ? made.name.prefix(1).lowercased() + made.name.dropFirst() : made.name[...]
        return "\(onePicture), \(name)"
    }

    /// The camera is off: the screen still goes, without you. What is left fills the picture when it is the screen alone.
    static func withoutMe(_ layout: RoomOwnLayout) -> RoomOwnLayout {
        var out = layout
        out.parts.removeAll { $0.known == .me }
        if out.parts.count == 1, out.parts[0].known == .screen {
            out.parts[0].rect = UnitRect(x: 0, y: 0, w: 1, h: 1)
            out.parts[0].shape = LayerShape.rectangle.rawValue
        }
        return out
    }

    /// The editor\u{2019}s parts for this picture, participants last: they would see themselves twice.
    static let roles: [RoomLayoutRole] = [.screen, .me, .second, .picture, .question, .everyone]
}

/// What the program is told while One picture is on and a screen of yours is shared.
struct RoomOnePictureChoice: Equatable {
    /// Nil: the recording\u{2019}s picture.
    var layout: RoomOwnLayout?
}

/// The open room\u{2019}s choice, as the engine holds it.
struct RoomPeopleSee: Equatable {
    var onePicture = false
    var layout: String?
    var own: [RoomOwnLayout] = []
}

/// Turning from one way to the other while you share in a call: what was up stays until the other is, so people
/// never see a moment with neither.
struct RoomPictureTurn: Equatable {
    /// How long the old way may stay up while the new one comes.
    static let overlap: TimeInterval = 1.5
    /// Turned to One picture: the share stays up until then at the latest.
    var holdsShareUntil: TimeInterval?
    /// Turned back to a share: the video keeps the picture until then.
    var lingersUntil: TimeInterval?

    mutating func turned(onePicture: Bool, inCall: Bool, sharing: Bool, now: TimeInterval) {
        holdsShareUntil = nil
        lingersUntil = nil
        guard inCall && sharing else { return }
        if onePicture { holdsShareUntil = now + Self.overlap } else { lingersUntil = now + Self.overlap }
    }

    /// Whether the share that One picture would stop now stays a moment more.
    func holdsShare(videoStopped: Bool, videoCarriesPicture: Bool, now: TimeInterval) -> Bool {
        guard let until = holdsShareUntil, now < until else { return false }
        // With your video stopped the picture never goes out: nothing to wait for.
        return !videoStopped && !videoCarriesPicture
    }
}
