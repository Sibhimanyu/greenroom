//
//  RoomPictureRules.swift
//  Greenroom Rooms
//
//  A room's own pictures, for behind you and on the audience screen: the words, the keys and the choices that
//  follow from which files are there. Plain values; the files are `RoomPictureStore`'s.
//

import Foundation

/// One of a room's pictures, as a screen draws it.
struct RoomPictureItem: Equatable, Identifiable {
    var id: String
    var url: URL
}

/// What the layout editor is told of a picture it brought: its id (nil: it was not kept, `words` says why) and the
/// room's pictures now.
struct RoomPictureBrought: Equatable {
    var id: String? = nil
    var pictures: [RoomPictureItem] = []
    var words: String? = nil
}

/// Where a picture was asked for. `audienceNext`: the audience panel\u{2019}s shelf, which gets it ready while the screen is up.
enum RoomPicturePlace: Equatable { case behindMe, audience, audienceNext, card }

enum RoomPictureRules {
    /// What a room's picture is called, by its place (the first is 0).
    static func name(_ index: Int) -> String { "Picture \(index + 1)" }

    static let add = "Add a picture"
    /// The layout editor\u{2019}s.
    static let choose = "Choose a picture\u{2026}"
    static let change = "Change picture"
    static let unreadable = "That picture can\u{2019}t be read."
    static let noSpace = "Not enough space on this Mac for that picture."
    static let notSaved = "The picture could not be saved."
    static let full = "This room has its 12 pictures. Remove one first."
    static let goneBehind = "This room\u{2019}s background picture can\u{2019}t be read, so you are shown as you are."
    static let goneScreen = "This room\u{2019}s audience picture can\u{2019}t be read, so it is off."
    static let deleteLine = "Its pictures go with it."

    /// A picture behind you is chosen by this and its id: never "custom", which is the app's own one picture.
    static let keyStart = "roompic-"
    static func key(_ id: String) -> String { keyStart + id }
    static func id(ofKey key: String) -> String? {
        key.hasPrefix(keyStart) ? String(key.dropFirst(keyStart.count)) : nil
    }

    static func behind(_ setup: RoomSetup, is id: String) -> Bool {
        setup.background?.kind == "image" && setup.background?.picture == key(id)
    }

    /// The one for the audience screen: the ticked one, or the first while none was ticked. One that has gone
    /// gives none, never another in its place.
    static func forScreen(_ setup: RoomSetup, _ pictures: [RoomPictureItem]) -> String? {
        guard let id = setup.screenPicture else { return pictures.first?.id }
        return pictures.contains { $0.id == id } ? id : nil
    }

    static func inUse(_ id: String, _ setup: RoomSetup, _ pictures: [RoomPictureItem]) -> Bool {
        behind(setup, is: id) || (setup.audience.wanted.contains(.picture) && forScreen(setup, pictures) == id)
    }

    /// Picture goes up, taking off what it replaces.
    static func putUp(_ show: inout RoomAudienceShow) {
        guard !show.wanted.contains(.picture) else { return }
        show.wanted.subtract(RoomAudienceRules.pressed(.picture, takesOff: show.wanted))
        show.wanted.insert(.picture)
    }

    /// The choices that used `id` fall back: as you are, and the tile off.
    static func drop(_ id: String, from setup: inout RoomSetup, _ pictures: [RoomPictureItem]) {
        RoomOwnRules.dropPicture(key(id), in: &setup.ownLayouts)
        if behind(setup, is: id) { setup.background = RoomBackground() }
        if forScreen(setup, pictures) == id {
            setup.audience.wanted.remove(.picture)
            setup.screenPicture = nil
        }
    }

    /// The tile is on with none named: the one that is up is named, so it is that one or none from here on.
    static func remember(_ setup: inout RoomSetup, _ pictures: [RoomPictureItem]) {
        guard setup.audience.wanted.contains(.picture), setup.screenPicture == nil else { return }
        setup.screenPicture = pictures.first?.id
    }

    /// As a room opens: choices whose picture is gone fall back. What to say of it, once.
    static func settle(_ setup: inout RoomSetup, _ pictures: [RoomPictureItem]) -> String? {
        var said: [String] = []
        if setup.background?.kind == "image", let id = id(ofKey: setup.background?.picture ?? ""),
           !pictures.contains(where: { $0.id == id }) {
            setup.background = RoomBackground()
            said.append(goneBehind)
        }
        if let id = setup.screenPicture, !pictures.contains(where: { $0.id == id }) {
            setup.screenPicture = nil
            if setup.audience.wanted.remove(.picture) != nil { said.append(goneScreen) }
        }
        remember(&setup, pictures)
        return said.isEmpty ? nil : said.joined(separator: " ")
    }
}

/// Who looks at which of the room\u{2019}s two live pictures: the recorded one, or your own view. Only a picture somebody
/// can see is made.
struct RoomFeedDemand {
    private(set) var recorded = RoomPictureDemand()
    private(set) var mine = RoomPictureDemand()

    /// A picture came up, or the one up now shows the other feed.
    mutating func show(_ picture: UUID, mine own: Bool) {
        if own { recorded.gone(picture); mine.show(picture) } else { mine.gone(picture); recorded.show(picture) }
    }
    mutating func gone(_ picture: UUID) { recorded.gone(picture); mine.gone(picture) }
    mutating func saw(_ picture: UUID, _ on: Bool) { recorded.saw(picture, on); mine.saw(picture, on) }
    /// The sharing bar shows the recorded picture (a count down).
    var barUp: Bool {
        get { recorded.barUp }
        set { recorded.barUp = newValue }
    }
    var wanted: Bool { recorded.wanted || mine.wanted }

    /// Which feeds to attach while the program is watched from here. Watched with no picture known (the Stage console,
    /// or a room keeping the program up while its page changes): both, as before.
    var feeds: (recorded: Bool, mine: Bool) { wanted ? (recorded.wanted, mine.wanted) : (true, true) }
}
