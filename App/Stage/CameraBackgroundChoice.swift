//
//  CameraBackgroundChoice.swift
//  Greenroom
//
//  The choices behind "what sits behind you". Foundation only, so the settings
//  file rules and their tests can use them; the drawing is in CameraEffects.swift.
//
import Foundation

/// What sits behind you in the bubble shapes. Cutout and Presenter have their
/// own removal (see `BackgroundRemoval`) and ignore this.
///
/// Upstream also has a `.cutout` case; Greenroom's Cutout is a webcam shape,
/// so it is not repeated here.
enum CameraBackground: String, CaseIterable, Identifiable {
    case normal = "Normal"
    case blur = "Blur"
    case image = "Image"

    var id: String { rawValue }

    /// The camera's choice for a room's word for it, whichever way it is spelled.
    init?(roomKind: String) {
        guard let found = Self.allCases.first(where: { $0.rawValue.lowercased() == roomKind.lowercased() }) else { return nil }
        self = found
    }
}

/// The bundled pictures, and the user's own is kept apart. The everyday app
/// offers the five Recorditor ships; Greenroom Rooms offers nine of its own
/// (`offered`). Both lists stay readable by both, so a choice saved in one is
/// never lost in the other.
///
/// A choice is stored as a short string so it travels in `StageConfiguration`
/// (which is Equatable) and in UserDefaults: a preset's `rawValue`, or
/// `custom-<stamp>` for the user's own file. The stamp changes every time a
/// new file is chosen, so the compositor sees a different value and reloads.
enum CameraBackgroundPreset: String, CaseIterable, Identifiable {
    case studio, sunset, ocean, forest, slate
    /// The file\u{2019}s own name, which the web shows its small copy by.
    case greenroom = "bg-greenroom", wood = "bg-wood", bookshelves = "bg-bookshelves", brick = "bg-brick"
    case terracotta = "bg-terracotta", garden = "bg-garden", plants = "bg-plants", meeting = "bg-meeting", blue = "bg-blue"

    var id: String { rawValue }

    static let everyday: [Self] = [.studio, .sunset, .ocean, .forest, .slate]
    static let rooms: [Self] = [.greenroom, .wood, .bookshelves, .brick, .terracotta, .garden, .plants, .meeting, .blue]

    static func offered(rooms isRooms: Bool) -> [Self] { isRooms ? rooms : everyday }
    /// What a picker lists here.
    static var offered: [Self] { offered(rooms: RoomsSurface.isOn) }

    /// Rooms has no tile for the everyday five: each is shown as the one of its own nearest to it.
    var inRooms: Self {
        switch self {
        case .studio: return .greenroom
        case .sunset: return .terracotta
        case .ocean: return .blue
        case .forest: return .plants
        case .slate: return .meeting
        default: return self
        }
    }

    /// The saved word as the picture to draw and the tile to tick. Anything else (the user's own, a room's
    /// picture) is left as it is. What is saved does not change.
    static func shown(_ choice: String, rooms: Bool = RoomsSurface.isOn) -> String {
        guard rooms, let preset = Self(rawValue: choice) else { return choice }
        return preset.inRooms.rawValue
    }

    var label: String {
        switch self {
        case .greenroom: return "Green room"
        case .wood: return "Wood wall"
        case .brick: return "Brick wall"
        case .terracotta: return "Terracotta wall"
        case .garden: return "Garden window"
        case .plants: return "Plant wall"
        case .meeting: return "Meeting room"
        case .blue: return "Blue room"
        case .bookshelves: return "Bookshelves"
        default: return rawValue.capitalized
        }
    }

    /// The bundled file (App/Stage/Backgrounds): `bg-1-studio.jpg` for the five, `bg-wood.jpg` for the others.
    var fileName: String {
        guard let index = Self.everyday.firstIndex(of: self) else { return rawValue }
        return "bg-\(index + 1)-\(rawValue)"
    }

    var url: URL? { Bundle.main.url(forResource: fileName, withExtension: "jpg") }

    static let defaultChoice = CameraBackgroundPreset.studio.rawValue

    /// `custom-<stamp>` names the user's own picture (a file on this Mac), not a preset.
    static func isCustomPicture(_ key: String) -> Bool { key.hasPrefix("custom") }
}
