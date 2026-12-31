//
//  RoomsStyle.swift
//  Greenroom Rooms
//
//  Type, spacing, corners, sizes and movement for the rooms screens (plans/rooms/PLAN.md, "The design system";
//  plans/rooms/app.css). Colours are tokens of `Brand`; no screen names a colour or a point size of its own.
//

import SwiftUI

/// The only type sizes on these screens. Nothing is smaller than 13.
enum RoomsTextSize: CGFloat {
    case count = 190   // the countdown on the picture
    case display = 52   // the greeting
    case displayShort = 44   // the greeting in a short window
    case title = 34
    case page = 30      // a page's or a card's heading
    case sheet = 24     // a sheet's or message's heading
    case large = 22     // a section's heading, the next question
    case input = 18     // the new room's name
    case heading = 16   // names, headings in a panel
    case body = 15.5  // rows
    case small = 14   // second lines and small buttons; nothing is smaller than 13
}

enum RoomsSpace {
    static let x1: CGFloat = 4, x2: CGFloat = 8, x3: CGFloat = 12, x4: CGFloat = 16, x5: CGFloat = 20
    static let x6: CGFloat = 24, x8: CGFloat = 32, x12: CGFloat = 48, x16: CGFloat = 64
}

enum RoomsCorner {
    static let tag: CGFloat = 10
    static let smallTile: CGFloat = 12
    static let tile: CGFloat = 20       // a choice on a honey card
    static let control: CGFloat = 18    // the name field
    static let roomSmall: CGFloat = 24  // room cards
    static let panel: CGFloat = 32      // the hero, the picture, panels and cards beside it
}

/// The layout that never moves.
enum RoomsLayout {
    static let window = CGSize(width: 1180, height: 760)
    static let smallestWindow = CGSize(width: 900, height: 600)
    /// Below this the people panel becomes a button on the picture that opens it over the right side.
    static let narrowBelow: CGFloat = 1040
    static let titleBar: CGFloat = 68
    static let edge: CGFloat = 20          // the room's left and right margin
    static let pageEdge: CGFloat = 32      // the list pages' margin
    static let gap: CGFloat = 16           // picture to panel
    static let picture = CGSize(width: 844, height: 475)
    static let panelMax: CGFloat = 368
}

/// One movement for opening a room, changing layout and folding; a short fade with Reduce Motion.
enum RoomsMotion {
    static func animation(reduceMotion: Bool) -> Animation {
        .easeInOut(duration: reduceMotion ? 0.15 : 0.25)
    }

    /// The room turning into the bar and back: one spring (`RoomMorphSpring`) this long, with no bounce.
    static let morph = 0.38
    /// The same with Reduce Motion: only a fade.
    static let morphFade = 0.15
    /// The picture giving way to what has arrived under it.
    static let morphHandover = 0.08
    /// The corners of the room window, which the shape starts from.
    static let windowCorner: CGFloat = 16
}

// MARK: - Environment

private struct RoomsSolidKey: EnvironmentKey { static let defaultValue = false }
private struct RoomsDotsKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Floating things draw as plain surfaces: off-screen renders and window pictures cannot show glass.
    var roomsSolid: Bool {
        get { self[RoomsSolidKey.self] }
        set { self[RoomsSolidKey.self] = newValue }
    }
    /// Draw the three window dots, where the window has none of its own (renders and pictures).
    var roomsWindowDots: Bool {
        get { self[RoomsDotsKey.self] }
        set { self[RoomsDotsKey.self] = newValue }
    }
}

// MARK: - Modifiers

private struct RoomsAnimated<V: Equatable>: ViewModifier {
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.animation(RoomsMotion.animation(reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// The type and ink every rooms screen starts from. Light, whatever macOS is.
    func roomsBase() -> some View {
        font(.rooms(.body)).foregroundStyle(Brand.ink).environment(\.colorScheme, .light)
            .environment(\.inRooms, true)
    }
    /// A large heading: tight, and a little heavier than words.
    func roomsHeading(_ size: RoomsTextSize) -> some View {
        font(.rooms(size, weight: 600)).tracking(-size.rawValue * 0.03)
    }
    /// Movement for a change of `value` (a layout, a page, a panel).
    func roomsAnimation<V: Equatable>(_ value: V) -> some View { modifier(RoomsAnimated(value: value)) }
    /// A plain panel: surface with a hairline.
    func roomsPanel(corner: CGFloat = RoomsCorner.panel) -> some View {
        background(Brand.surface, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Brand.line, lineWidth: 1))
    }
}

extension Font {
    /// Mona Sans (RoomsAssets).
    static func rooms(_ size: RoomsTextSize, _ weight: Font.Weight = .regular) -> Font {
        let value: CGFloat
        switch weight {
        case .medium: value = 520
        case .semibold: value = 600
        case .bold: value = 680
        case .heavy, .black: value = 750
        default: value = 450
        }
        return rooms(size, weight: value)
    }
    /// A weight on the font's own scale, 200 to 900.
    static func rooms(_ size: RoomsTextSize, weight: CGFloat) -> Font {
        Font(RoomsFont.named(size.rawValue, weight: weight) as CTFont)
    }
}

extension RoomTint {
    var color: Color {
        switch self {
        case .sage: return Brand.sage
        case .honey: return Brand.honey
        case .terracotta: return Brand.terracotta
        case .oat: return Brand.oat
        case .wheat: return Brand.wheat
        }
    }
    var spokenName: String { rawValue.capitalized }
}
