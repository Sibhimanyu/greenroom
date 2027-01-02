//
//  DisplayTiles.swift
//  Greenroom Rooms
//
//  The screens one display can be, as tiles, and the card that says which one a display is. The question card, the
//  Displays panel and Room settings all use these.
//

import ColorSync
import SwiftUI

/// A plugged-in display\u{2019}s shape, width over height, by the id it is remembered by. Nil: it is not here.
@MainActor enum RoomDisplayShape {
    static var of: (String) -> CGFloat? = { id in
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[key] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return false }
            return CFUUIDCreateString(nil, uuid) as String == id
        }
        return screen.flatMap { $0.frame.height > 0 ? $0.frame.width / $0.frame.height : nil }
    }
}

/// What a display shows, in small and true.
struct RoomShowDrawing: View {
    let show: DisplayShow
    let own: [RoomOwnLayout]
    /// The recording\u{2019}s layout, drawn where the audience sees what is recorded.
    var recorded: [RoomRecordingViewRules.Tile]? = nil
    /// The id of the picture that is up.
    var picture: String? = nil

    var body: some View {
        Group {
            switch show {
            case .audience(let word):
                let layout = RoomAudienceLayout(word: word) ?? .room
                sixteenNine(layout == .recording ? recorded ?? RoomAudienceLayouts.tiles(parts: [.recording])
                            : RoomAudienceLayouts.tiles(for: layout, own: own, picture: picture))
            case .mine(let pieces, let id):
                if let layout = own.first(where: { $0.id == id }) {
                    sixteenNine(RoomRecordingViewRules.card(layout, mine: true).tiles)
                } else {
                    RoomScreenDrawing(second: pieces)
                }
            case .nothing:
                Brand.quietDeep.aspectRatio(16.0 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }

    private func sixteenNine(_ tiles: [RoomRecordingViewRules.Tile]) -> some View {
        RoomsLayoutDrawing(tiles: tiles)
            .aspectRatio(16.0 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
    }
}

/// The room\u{2019}s screens as tiles, with Nothing. A press on one is the whole answer.
struct RoomDisplayTiles: View {
    let setup: RoomSetup
    var current: RoomScreenRole? = nil
    var columns = 3
    var recorded: [RoomRecordingViewRules.Tile]? = nil
    var picture: String? = nil
    let pick: (RoomScreenRole) -> Void

    var body: some View {
        RoomsTileGrid(tiles: RoomDisplayOptions.screens(setup, current: current).map(tile), columns: columns)
    }

    private func tile(_ option: RoomDisplayOption) -> RoomsTile {
        RoomsTile(id: option.id, title: option.title, chosen: option.chosen,
                  spoken: [option.title, RoomDisplaysRules.who(option.show)].compactMap { $0 }.joined(separator: ", "),
                  drawing: AnyView(RoomShowDrawing(show: option.show, own: setup.ownLayouts, recorded: recorded,
                                                   picture: picture))) {
            pick(option.role)
        }
    }
}

struct RoomDisplayRow: View {
    let card: RoomDisplayCard
    let screens: [RoomMyScreen]
    /// "Not plugged in": only where that is known.
    var saysAway = true
    let change: () -> Void
    /// Nil for one that is here.
    var forget: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: RoomsSpace.x2) {
            if let number = card.number {
                RoomsDisplayMark(number: number, side: 28)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(RoomDisplaysRules.mark(number))
            }
            words
            changeButton
            if forget != nil { more }
        }
        .modifier(RoomDisplayPlate(name: card.name))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(card.name).font(.rooms(.body, .semibold)).lineLimit(2).truncationMode(.middle)
            Text(RoomDisplaysRules.screenTitle(card.show, card.role, in: screens))
                .font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1).truncationMode(.middle)
            if saysAway {
                Text(RoomDisplaysRules.notHere).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var changeButton: some View {
        QuietButton(RoomDisplaysRules.change, size: .small, spoken: "\(RoomDisplaysRules.change), \(card.name)",
                    action: change)
    }

    private var more: some View {
        RoomsMenuButton(name: "More for \(card.name)", rows: {
            [RoomsMenuRow(title: RoomDisplaysRules.forget, destructive: true, action: { forget?() })]
        }) {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .accessibilityLabel("More for \(card.name)")
    }
}

struct RoomDisplayName: View {
    let name: String
    var icon = "display"

    var body: some View {
        HStack(spacing: RoomsSpace.x2) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(name).font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.middle)
        }
    }
}

/// The white plate of one display.
struct RoomDisplayPlate: ViewModifier {
    let name: String

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(RoomsSpace.x3)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            // The card is the panel\u{2019}s colour of white: its buttons take the quiet fill, so they are seen as buttons.
            .environment(\.roomsOnCard, false)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(name)
    }
}

/// Forget asks first, in the rooms dialog. Later, so the menu that was pressed has gone.
@MainActor enum RoomDisplayForget {
    static func ask(_ name: String, then: @escaping () -> Void) {
        DispatchQueue.main.async {
            if RoomAskFirst.forgetDisplay(name).prompt.run() == 0 { then() }
        }
    }
}
