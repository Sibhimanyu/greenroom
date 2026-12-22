//
//  RoomDisplayNote.swift
//
//  R15.2: Home's note when the active layout puts a Projector on a second
//  display and that display is not usable. Pure (Foundation only) so it is
//  tested; it never blocks Start (Q10): the layout's main arrangement runs and
//  the Projector is skipped.
//
import Foundation

extension LayoutTemplate {
    /// The one place that reads where the Projector sits: on any extra display (R51).
    var putsRoomScreenOnSecondDisplay: Bool {
        extraDisplays.contains { $0.pieces.contains { $0.kind == .roomScreen } }
    }
}

enum RoomDisplayNote: Equatable {
    case connect
    case mirrored

    static let openDisplaysSettingsURL = "x-apple.systempreferences:com.apple.Displays-Settings.extension"
    static let hint = "Set the audience screen as an extended display (not mirrored) in System Settings → Displays."

    var text: String {
        switch self {
        case .connect: return "Connect the audience screen"
        case .mirrored: return "Your audience screen is mirrored. Set it to extended to use the audience screen."
        }
    }

    /// `connectedDisplays`: screens macOS reports (a mirror set counts once).
    /// `isMirrored`: some connected display is in a mirror set.
    static func note(for template: LayoutTemplate?, connectedDisplays: Int, isMirrored: Bool) -> RoomDisplayNote? {
        guard let template, template.putsRoomScreenOnSecondDisplay, connectedDisplays < 2 else { return nil }
        return isMirrored ? .mirrored : .connect
    }
}
