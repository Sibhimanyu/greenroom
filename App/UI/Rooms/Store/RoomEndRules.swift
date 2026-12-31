//
//  RoomEndRules.swift
//  Greenroom Rooms
//
//  End's words, and what a right click on the small G offers. Foundation only.
//

enum RoomEndRules {
    /// On a button, and in a sentence.
    static let button = "End", sentence = "End the room"

    enum GRow: CaseIterable {
        case open, stopSharing, end

        var title: String {
            switch self {
            case .open: return "Open the toolbar"
            case .stopSharing: return "Stop sharing"
            case .end: return "End\u{2026}"
            }
        }
    }

    static func gMenu(sharing: Bool) -> [GRow] { GRow.allCases.filter { sharing || $0 != .stopSharing } }
}
