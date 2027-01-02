//
//  RoomAudienceNext.swift
//  Greenroom Rooms
//
//  Next for the audience screen (plans/rooms/briefs/jan-2-audience-next.md): while the screen is up, a layout or a
//  picture is got ready and taken, as in the Recording panel (`RoomNext`). Pure: what is chosen, its rules, what the
//  panel is given and what the panel can ask for. Nothing of it is saved with the room.
//

import Foundation

struct RoomAudienceChoice: Equatable, RoomNextChoice {
    var layout: RoomAudienceLayout
    /// Got ready: the picture picked in the shelf, else nil (whichever is up). On the screen: the one up.
    var picture: String? = nil
    /// On the screen only: an own layout as it was before the editor saved over it. The saved one is another thing.
    var old = false

    func shows(_ asked: RoomAudienceChoice) -> Bool {
        !old && layout == asked.layout && (asked.picture == nil || asked.picture == picture)
    }

    func why(_ title: String) -> String {
        if picture != nil { return Self.pictureGone }
        switch layout {
        case .own: return "That layout was deleted"
        case .recording: return "There is no separate recording now"
        default: return Self.pictureGone
        }
    }

    static let pictureGone = "That picture was removed"

    /// Whether it can still be shown. A missing share or person is no reason: their places are kept on the screen.
    static func can(_ choice: RoomAudienceChoice, own: [RoomOwnLayout], pictures: [String], separate: Bool) -> Bool {
        if choice.old { return false }
        if let picture = choice.picture { return pictures.contains(picture) && can(choice.layout, own: own, pictures: pictures, separate: separate) }
        return can(choice.layout, own: own, pictures: pictures, separate: separate)
    }

    private static func can(_ layout: RoomAudienceLayout, own: [RoomOwnLayout], pictures: [String], separate: Bool) -> Bool {
        switch layout {
        case .own(let id): return own.contains { $0.id == id }
        case .recording: return separate
        case .parts(let parts): return !parts.contains(.picture) || !pictures.isEmpty
        case .room, .auto: return true
        }
    }

    /// A picture picked in the shelf, as the screen would take it: the layout is the one up with the picture in it.
    static func picked(_ id: String, over show: RoomAudienceShow) -> RoomAudienceChoice {
        var after = show
        if after.pick == nil { RoomPictureRules.putUp(&after) }
        return RoomAudienceChoice(layout: after.layout, picture: id)
    }
}

/// What the panel draws of the audience screen\u{2019}s Next.
struct RoomAudienceNextShown: Equatable {
    /// The screen is up, here or on a presenter\u{2019}s laptop.
    var live = false
    var ready: RoomAudienceChoice?
    var title = ""
    var blocked: String?
    var canGoBack = false
    var gone: String?
}

/// Next of the audience screen and the layout the screen keeps as it was. Held by the live room, never saved.
struct RoomAudienceStaging: Equatable {
    private(set) var next = RoomNext<RoomAudienceChoice>()
    /// An own layout as the screen still shows it, after the editor saved over it.
    private(set) var held: RoomOwnLayout?

    /// What is on the screen now. `picture`: the one that is up.
    func on(_ layout: RoomAudienceLayout, picture: String?) -> RoomNext<RoomAudienceChoice>.On {
        .layout(RoomAudienceChoice(layout: layout, picture: picture, old: held.map { layout == .own($0.id) } ?? false))
    }

    /// A press on a layout or a picture. Returns what to put up now; nil: the screen is not touched.
    mutating func press(_ choice: RoomAudienceChoice, title: String, on: RoomNext<RoomAudienceChoice>.On,
                        live: Bool) -> RoomAudienceChoice? {
        guard live else {
            self = RoomAudienceStaging()
            return choice
        }
        return took(next.press(choice, title: title, on: on, recording: true))
    }

    /// The editor\u{2019}s Save: got ready, never taken by it.
    mutating func stage(_ choice: RoomAudienceChoice, title: String, on: RoomNext<RoomAudienceChoice>.On,
                        live: Bool) -> RoomAudienceChoice? {
        guard live else {
            self = RoomAudienceStaging()
            return choice
        }
        return took(next.stage(choice, title: title, on: on, live: true))
    }

    mutating func take(on: RoomNext<RoomAudienceChoice>.On) -> RoomAudienceChoice? { took(next.take(on: on)) }
    mutating func goBack() -> RoomAudienceChoice? { took(next.goBack()) }
    mutating func clear() { next.clear() }

    /// Called before the editor saves over `old`: kept on the screen only where the screen shows it now.
    mutating func keep(_ old: RoomOwnLayout, title: String, layout: RoomAudienceLayout, picture: String?, live: Bool) -> Bool {
        guard live, layout == .own(old.id) else { return false }
        // Saved over twice before it was taken: the screen still has the first.
        if held?.id != old.id { held = old }
        let now = on(layout, picture: picture)
        next.renamed(now)
        _ = next.stage(RoomAudienceChoice(layout: layout), title: title, on: now, live: true)
        return true
    }

    /// The room as it is now.
    mutating func update(live: Bool, layout: RoomAudienceLayout, picture: String?, own: [RoomOwnLayout],
                         pictures: [String], separate: Bool, now: TimeInterval) {
        // Up no longer, or deleted: nothing is kept of it.
        if let held, layout != .own(held.id) || !own.contains(where: { $0.id == held.id }) { self.held = nil }
        // Off: what was got ready stays for when it is up again.
        guard live else { return }
        next.update(recording: true, on: on(layout, picture: picture), now: now) {
            RoomAudienceChoice.can($0, own: own, pictures: pictures, separate: separate)
        }
    }

    func shown(live: Bool) -> RoomAudienceNextShown {
        guard live else { return RoomAudienceNextShown() }
        return RoomAudienceNextShown(live: true, ready: next.ready, title: next.ready == nil ? "" : next.readyTitle,
                                     blocked: next.blocked, canGoBack: next.canGoBack, gone: next.gone)
    }

    private mutating func took(_ to: RoomNext<RoomAudienceChoice>.On?) -> RoomAudienceChoice? {
        guard case .layout(let choice)? = to else { return nil }
        held = nil
        return choice
    }
}

/// The words the Recording panel\u{2019}s heading and hints have, for this screen.
enum RoomAudienceNextWords {
    static let live = "On the audience screen"
    static let picture = "On the audience screen"
    static let hint = "Press one to get it ready. Press twice to switch at once."
}

struct RoomAudienceActions {
    /// System Settings, at Displays.
    var openDisplaySettings: () -> Void = {}
    /// A tile: on, or off again.
    var press: (RoomAudiencePart) -> Void = { _ in }
    /// On the screen at once: "Use the room", "Use on the audience screen too", Room settings.
    var choose: (RoomAudienceLayout) -> Void = { _ in }
    /// A layout tile in the audience panel or Displays: chooses, gets ready, switches or clears Next.
    var pressLayout: (RoomAudienceLayout) -> Void = { _ in }
    /// The same for a picture picked in the shelf there.
    var pressPicture: (String) -> Void = { _ in }
    var takeNext: () -> Void = {}
    var goBack: () -> Void = {}
    var clearNext: () -> Void = {}
    /// The editor saved a layout for this screen: ready in Next, or up at once with the screen off.
    var stage: (RoomAudienceLayout) -> Void = { _ in }
    /// Said before the editor saves over a layout: while the screen shows it, it stays as it was until taken.
    var keepLayout: (RoomOwnLayout) -> Void = { _ in }
    /// What was got ready, put up: the picture first where one was picked.
    var put: (RoomAudienceChoice) -> Void = { _ in }
    /// The editor saved one, or one was made: "Saved: …" with the button for the other side.
    var savedLayout: (RoomOwnLayout, _ fromAudience: Bool) -> Void = { _, _ in }
    var blank: () -> Void = {}
    /// The join card over whatever the audience screen shows, and off it again.
    var setJoinCard: (Bool) -> Void = { _ in }
    var takeOffChat: (String) -> Void = { _ in }
    var showChat: (String) -> Void = { _ in }
    var turnOn: (String) -> Void = { _ in }
    var turnOff: () -> Void = {}
    var pieces: ([SecondPiece], String?) -> Void = { _, _ in }
    var openCard: () -> Void = {}
    var closeCard: () -> Void = {}
    /// The question closed by hand without an answer: it waits behind the pill.
    var dismissQuestion: () -> Void = {}
    /// A display shows this, and the room remembers it. For one that is not here it changes what is remembered.
    var showOn: (String, DisplayShow) -> Void = { _, _ in }
    /// Not this visit; what is remembered stays.
    var displayNotNow: (String) -> Void = { _ in }
    /// Ask me later: the pill stays.
    var displayLater: () -> Void = {}
    var pickDisplay: (String?) -> Void = { _ in }
    var forgetDisplay: (String) -> Void = { _ in }
    var mineWindow: (String, RoomMineWindowPress) -> Void = { _, _ in }
    /// A display is this screen, and the room remembers it. A screen of yours is on one display at a time.
    var give: (String, RoomScreenRole) -> Void = { _, _ in }
    /// One of your screens is named, laid out, added or removed.
    var editScreen: (RoomScreenEdit) -> Void = { _ in }
    /// Day 13. A presenter\u{2019}s laptop for the audience screen; nil is My Mac, and Cancel.
    var useLaptop: (Int?) -> Void = { _ in }
    var remindLaptop: () -> Void = {}
    /// "Turn it off" while a laptop is showing it.
    var turnOffLaptop: () -> Void = {}
    var cableYes: () -> Void = {}
    var cableNotNow: () -> Void = {}
}
