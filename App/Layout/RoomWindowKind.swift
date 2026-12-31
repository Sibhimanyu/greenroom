//
//  RoomWindowKind.swift
//  Greenroom Rooms
//
//  Every kind of window Rooms puts up, and the rules of each: one table (`rules`). A window is made with a kind
//  (`RoomsWindows`), and a kind without a row does not compile. Read by the sweepers: a display going
//  (`DisplayMonitor`), the window order (`WindowStackKeeper`), the frost (`RoomFrost`) and the share (`RoomShareSeen`).
//

import AppKit

enum RoomWindowKind: CaseIterable {
    /// The room window: SwiftUI's, so found by its scene identifier and not made by us.
    case room
    /// A popped-out panel with no pill: Feedback, Audience, Reactions, Recording.
    case panel
    /// A popped-out panel whose pill can show it on your share: Chat, People, Questions, Faces, Gallery.
    case sharedPanel
    case dialog
    /// The dimming over the room window behind a dialog.
    case dialogShade
    case mediaViewer
    case bar
    /// The clear windows the bar's shape change is drawn in.
    case barMorph
    /// The audience screen (the Projector).
    case audience
    case audienceCopy
    case screenNumber
    /// A screen of yours ("My screen"): an ordinary window that opens filling its display.
    case myScreen
    /// The honey edge over a window everyone sees.
    case shownEdge
    /// The buttons over a window everyone sees.
    case shownControls
    /// The menu under the menu bar icon.
    case menuCard
    /// The island's messages, over the menu bar. Made by the island, and added to the register.
    case island
    /// A window the everyday app makes that can be up while Rooms is: sign-in, notes, the board, the setup guide.
    /// Made there and added to the register, which leaves its looks as they are.
    case everyday
    /// The everyday notes bar, taking a room\u{2019}s notes. Added, as `everyday` is.
    case notes
    /// The whiteboard of a room. Added, as `everyday` is.
    case board

    var rules: RoomWindowRules {
        switch self {
        //                     placed by        level          presses    Spaces          brought order  share  frost
        case .room:          .init(.person, .normal, .whole, .asMacOS, true, true, false, true)
        case .panel:         .init(.person, .floating, .whole, .everywhere, true, false, false, true)
        case .sharedPanel:   .init(.person, .floating, .whole, .everywhere, true, false, true, true)
        case .dialog:        .init(.centred, .modal, .byPixels, .asMacOS, true, false, false, false)
        case .dialogShade:   .init(.anotherWindow, .normal, .through, .asMacOS, false, true, false, false)
        case .mediaViewer:   .init(.centred, .floating, .byPixels, .asMacOS, true, false, false, false)
        case .bar:           .init(.person, .statusBar, .byPixels, .everywhere, false, false, false, false)
        case .barMorph:      .init(.anotherWindow, .statusBar, .through, .everywhere, false, false, false, false)
        case .audience:      .init(.itsDisplay, .overMenuBar, .whole, .covering, false, false, false, false)
        case .audienceCopy:  .init(.itsDisplay, .overMenuBar, .through, .covering, false, false, false, false)
        case .screenNumber:  .init(.itsDisplay, .popUpMenu, .through, .asMacOS, false, false, false, false)
        case .myScreen:      .init(.person, .normal, .byPixels, .fullScreen, false, true, false, false)
        case .shownEdge:     .init(.anotherWindow, .ofTheOneUnder, .through, .ofTheOneUnder, false, false, false, false)
        case .shownControls: .init(.anotherWindow, .ofTheOneUnder, .whole, .ofTheOneUnder, false, false, false, false)
        case .menuCard:      .init(.anotherWindow, .popUpMenu, .byPixels, .everywhere, false, false, false, false)
        case .island:        .init(.itsDisplay, .asMade, .byPixels, .asMacOS, false, false, false, false)
        case .everyday:      .init(.person, .asMade, .byPixels, .asMacOS, true, true, false, false)
        case .notes, .board: .init(.person, .asMade, .byPixels, .asMacOS, true, true, false, false)
        }
    }
}

extension RoomWindowKind {
    /// Put away the moment its room is closed (`RoomsWindows.roomGone`). The rest are the app\u{2019}s: the room window,
    /// which shows Home, its messages over the menu bar, and the windows that have nothing to do with a room.
    var goesWithRoom: Bool {
        switch self {
        case .room, .island, .everyday: false
        case .panel, .sharedPanel, .dialog, .dialogShade, .mediaViewer, .bar, .barMorph, .audience, .audienceCopy,
             .screenNumber, .myScreen, .shownEdge, .shownControls, .menuCard, .notes, .board: true
        }
    }

    /// Not shown while its room is closing, whatever asks: a late message, a guest, a beat, a timer. A question, the
    /// menu under the menu bar icon and a recording\u{2019}s picture are still the app\u{2019}s to put up.
    var waitsOutAClosing: Bool {
        goesWithRoom && ![.dialog, .dialogShade, .mediaViewer, .menuCard].contains(self)
    }
}

/// One row of the table.
struct RoomWindowRules: Equatable {
    /// Who says where it is.
    enum Placed { case person, itsDisplay, anotherWindow, centred }

    enum Level {
        case normal, belowNormal, floating, statusBar, modal, popUpMenu
        /// Over the menu bar, its icons and the Dock: a display that is the audience\u{2019}s.
        case overMenuBar
        /// Added to the register, not made by it: its maker's.
        case asMade
        /// Whatever the window it sits on has: its owner sets it.
        case ofTheOneUnder

        var value: NSWindow.Level? {
            switch self {
            case .normal: .normal
            case .belowNormal: NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
            case .floating: .floating
            case .statusBar: .statusBar
            case .modal: .modalPanel
            case .popUpMenu: .popUpMenu
            case .overMenuBar: RoomWindowRules.audience
            case .ofTheOneUnder, .asMade: nil
            }
        }
    }

    enum Presses {
        /// Shows nothing to press: every press goes through.
        case through
        /// As macOS does when nothing is said: a press goes through where the window draws nothing.
        case byPixels
        /// Said outright: the whole window takes them, also where it is see-through (frost).
        case whole
    }

    enum Spaces {
        case asMacOS, everywhere, behind, covering, fullScreen, ofTheOneUnder

        var value: NSWindow.CollectionBehavior? {
            switch self {
            case .asMacOS, .ofTheOneUnder: nil
            case .everywhere: [.canJoinAllSpaces, .fullScreenAuxiliary]
            case .behind: [.canJoinAllSpaces, .stationary, .ignoresCycle]
            case .covering: [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            case .fullScreen: [.fullScreenPrimary, .managed]
            }
        }
    }

    let placed: Placed
    let level: Level
    let presses: Presses
    let spaces: Spaces
    /// Moved onto a display that is there when its own goes. The others are put up again, or taken down, by their owner.
    let broughtBack: Bool
    /// Its place in the stack of ordinary windows is remembered and put back.
    let keepsOrder: Bool
    /// May be let into a share of your screen.
    let mayBeShared: Bool
    /// Glass while you share your screen.
    let frosts: Bool

    init(_ placed: Placed, _ level: Level, _ presses: Presses, _ spaces: Spaces, _ broughtBack: Bool,
         _ keepsOrder: Bool, _ mayBeShared: Bool, _ frosts: Bool) {
        self.placed = placed
        self.level = level
        self.presses = presses
        self.spaces = spaces
        self.broughtBack = broughtBack
        self.keepsOrder = keepsOrder
        self.mayBeShared = mayBeShared
        self.frosts = frosts
    }

    /// Above the menu bar and its icons (which are one over it), under the island.
    static let audience = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
    static let island = NSWindow.Level(rawValue: audience.rawValue + 1)

    /// The room window put in front of a picture, with no screen free. The audience\u{2019}s windows step down under it.
    static let raisedRoom = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
}
