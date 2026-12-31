//
//  RoomListToast.swift
//  Greenroom Rooms
//
//  The one short message at the bottom of the rooms page: which one shows, what can be done about it, and whether
//  it leaves by itself. Pure; `Kit/RoomsToast.swift` draws it. Tests: `Tests/RoomListToastTests.swift`.
//

import Foundation

struct RoomListToast: Equatable {
    enum Kind: CaseIterable, Equatable { case saved, deleted, message, closing }
    /// The one thing to do about it, beside closing it.
    enum Press: Equatable { case watch, showFile(String), bringBack(UUID), say, retryClosing }

    static let notSaved = "Your rooms couldn\u{2019}t be saved. Check that this Mac has free space."
    /// How long one stays that needs no answer.
    static let seconds: TimeInterval = 8

    var kind: Kind
    var text: String
    var press: Press? = nil
    /// It needs an answer: it stays until closed, and a newer one does not take its place.
    var stays = false
    /// The button's words, for `.say`.
    var words: String? = nil
    var id: String { "\(kind) \(text)" }

    var button: String? {
        switch press {
        case .watch: return "Watch"
        case .showFile: return "Show in Finder"
        case .bringBack: return "Bring back"
        case .say: return words
        case .retryClosing: return "Try again"
        case nil: return nil
        }
    }

    static func of(_ kind: Kind, in list: RoomsList) -> RoomListToast? {
        switch kind {
        case .saved:
            guard let words = list.savedWords else { return nil }
            let press: Press? = list.savedFailed ? list.savedShowID.map(Press.showFile) : .watch
            return RoomListToast(kind: kind, text: words, press: press, stays: list.savedFailed)
        case .deleted:
            guard let gone = list.justDeleted else { return nil }
            return RoomListToast(kind: kind, text: "\(gone.name) was deleted.", press: .bringBack(gone.id))
        case .closing:
            // It waits only when the room would not close; else it goes when the work behind is done.
            guard let words = list.closing else { return nil }
            return RoomListToast(kind: kind, text: words, press: list.closingStuck ? .retryClosing : nil, stays: true)
        case .message:
            guard let words = list.message else { return nil }
            return RoomListToast(kind: kind, text: words, stays: words == notSaved || words == turningOff)
        }
    }

    /// The one that shows. Older ones are put away as a new one comes (`replaced`); of two that came together,
    /// the one that needs an answer, then the deleted room with its way back.
    static func current(_ list: RoomsList) -> RoomListToast? {
        let all = [Kind.deleted, .saved, .message, .closing].compactMap { of($0, in: list) }
        return all.first(where: \.stays) ?? all.first
    }

    static let turningOff = "Turning the link off\u{2026}"

    /// On Recordings, Watch and under the Send card, where neither the room's line nor the list is seen.
    static func elsewhere(page: RoomsPage, sending: Bool, room: RoomToast?, list: String?) -> RoomListToast? {
        // A question with two answers waits for the room.
        guard sending || page == .recordings || page == .watch, room?.second == nil,
              let words = room?.text ?? list else { return nil }
        var toast = RoomListToast(kind: .message, text: words, stays: words == turningOff || words == notSaved)
        if let room, room.button != "OK" { (toast.press, toast.words) = (.say, room.button) }
        return toast
    }

    /// The ones a new message takes the place of: here before, unchanged, and not waiting for an answer.
    static func replaced(_ old: RoomsList, _ new: RoomsList) -> [Kind] {
        let came = Kind.allCases.filter { kind in of(kind, in: new).map { $0.id != of(kind, in: old)?.id } ?? false }
        guard !came.isEmpty else { return [] }
        return Kind.allCases.filter { kind in !came.contains(kind) && of(kind, in: new)?.stays == false }
    }
}
