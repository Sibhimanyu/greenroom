//
//  RoomScreenChoice.swift
//  Greenroom
//
//  The Stage console's "Room screen" choice as pure decisions (docs/specs/stage-hop.md H1 to H12, owner 2026-12-18):
//  Presenter's laptop | This Mac | Hop device. The choice decides the presenter's flow, so there is never doubt:
//  - Presenter's laptop: the old guided flow (HDMI, extend, allow, share, full screen). The Projector is off. `caps.projector` false.
//  - This Mac or Hop device: the presenter is only asked to share (`caps.projector` true), ALWAYS, even while the place is not
//    showing right now (no display yet, the hop device not let in): then `caps.reason` says why and the page keeps its calm note.
//  Foundation only; the test target compiles this file as it is.
//
import Foundation

enum RoomScreenChoice {

    // MARK: The second display

    /// What the Mac knows about a screen for the room: a second display that is extended, none, or one that is mirrored.
    enum DisplayState: Equatable {
        case ready, none, mirrored
        init(displays: Int, mirrored: Bool) { self = displays >= 2 && !mirrored ? .ready : (mirrored ? .mirrored : .none) }
    }

    // MARK: What `caps` says to the presenter page

    /// `projector` and `reason` for `caps` (see `ProjectorStateRules.capsFacts` for the old two-input form).
    /// `open`: the Projector is showing (its window, or a paired hop device). `waiting`: its window lost its display (E2).
    static func capsFacts(place: HopRules.Place, open: Bool, display: DisplayState, waiting: Bool) -> (projector: Bool, reason: ProjectorStateRules.Reason?) {
        switch place {
        case .presenterLaptop:
            return (open, nil)   // off; a window opened by hand moves the place to This Mac first (`placeWhenWindowOpens`)
        case .thisMac:
            if open { return (true, nil) }
            return (true, display == .ready && !waiting ? .off : .noDisplay)
        case .hopDevice:
            return (true, open ? nil : .noDisplay)
        }
    }

    // MARK: The presenter's mode (docs/specs/stage-webrtc.md S29)

    /// Which flow the presenter page guides: `share` (only share; This Mac and Hop device) or `room` (the presenter's laptop drives the
    /// big screen). Decided by the choice alone, never by whether the Projector or the hop device is showing right now.
    enum Mode: String, Equatable { case share, room }
    static func mode(place: HopRules.Place) -> Mode { place == .presenterLaptop ? .room : .share }

    /// With the presenter's laptop chosen, a Projector window that opens (a layout, the Views menu) means the room screen is on this Mac.
    static func placeWhenWindowOpens(place: HopRules.Place, windowOpen: Bool) -> HopRules.Place {
        place == .presenterLaptop && windowOpen ? .thisMac : place
    }

    // MARK: The card

    /// The card's note under the choice (nil: nothing to say). `offersHop` is kept for callers; the card no longer shows a link (the radio covers it).
    struct CardNote: Equatable { var text: String; var offersHop: Bool }

    static let plugInLine = "No second screen found."
    static let extendLine = "Set the screen to extended, not mirrored."
    static let showingLine = "Showing on the audience screen."

    static func cardNote(place: HopRules.Place, display: DisplayState, windowOpen: Bool) -> CardNote? {
        guard place == .thisMac else { return nil }
        if windowOpen { return CardNote(text: showingLine, offersHop: false) }
        switch display {
        case .ready: return nil
        case .none: return CardNote(text: plugInLine, offersHop: true)
        case .mirrored: return CardNote(text: extendLine, offersHop: true)
        }
    }

    /// Whether choosing This Mac opens the Projector window now (a usable, extended second display is there).
    /// `roomPlaces`: an open room says which display, so nothing is opened here (on the first second display).
    static func opensOnChoosing(place: HopRules.Place, display: DisplayState, windowOpen: Bool,
                                roomPlaces: Bool = false) -> Bool {
        place == .thisMac && display == .ready && !windowOpen && !roomPlaces
    }

    // MARK: The bar

    static let prefix = "Audience screen"
    static let laptopHelp = "The presenter\u{2019}s laptop drives the audience screen. Change it in the Audience screen card."
    static let hopHelp = "The audience screen is a hop device. Change it in the Audience screen card."
    static let openHelp = "Shows just the screen, full frame, on the audience screen."
    static let closeHelp = "Closes the audience screen window."

    /// The bar's room screen words. A plain show / hide button only where there is something to press (This Mac with its
    /// display); otherwise a quiet status label (`isLabel`), never a faded dead button.
    static func bar(place: HopRules.Place, windowOpen: Bool, display: DisplayState, link: HopRules.Link, displayName: String? = nil) -> StageConsoleRules.ProjectorButton {
        switch place {
        case .presenterLaptop:
            return StageConsoleRules.ProjectorButton(title: "\(prefix): presenter\u{2019}s laptop", compactTitle: "\(prefix): laptop", lit: false,
                                                     enabled: false, help: laptopHelp, isLabel: true)
        case .hopDevice:
            return StageConsoleRules.ProjectorButton(title: HopRules.buttonTitle(link, compact: false), compactTitle: HopRules.buttonTitle(link, compact: true),
                                                     lit: link == .live, enabled: false, help: HopRules.statusLine(link) + ". " + hopHelp, isLabel: true)
        case .thisMac:
            if windowOpen {
                let trimmed = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = (trimmed?.isEmpty ?? true) ? nil : trimmed
                let full = name.map { "\(prefix): this Mac \u{00B7} on \u{00B7} \($0)" } ?? "\(prefix): this Mac \u{00B7} on"
                return StageConsoleRules.ProjectorButton(title: full, compactTitle: "\(prefix): on", lit: true, enabled: true, help: closeHelp)
            }
            switch display {
            case .ready:
                return StageConsoleRules.ProjectorButton(title: "\(prefix): this Mac \u{00B7} off", compactTitle: "\(prefix): off", lit: false, enabled: true, help: openHelp)
            case .none:
                return StageConsoleRules.ProjectorButton(title: "\(prefix): this Mac \u{00B7} no screen", compactTitle: "\(prefix): no screen", lit: false,
                                                         enabled: false, help: plugInLine + ".", isLabel: true)
            case .mirrored:
                return StageConsoleRules.ProjectorButton(title: "\(prefix): this Mac \u{00B7} mirrored", compactTitle: "\(prefix): mirrored", lit: false,
                                                         enabled: false, help: extendLine + ".", isLabel: true)
            }
        }
    }
}
