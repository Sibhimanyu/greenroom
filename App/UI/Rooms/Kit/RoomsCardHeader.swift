//
//  RoomsCardHeader.swift
//  Greenroom Rooms
//
//  The one side panel and the one popped-out window (plans/rooms/UI-RULES.md, 1 and 2). Every card beside the
//  picture is a `RoomSidePanel`: Back on a second page, the title or tabs on the left, then pop out (only where
//  the panel stays open while you work) and close, always last on the right. A popped-out window starts with a
//  `RoomWindowHeader`: put back, then close.
//

import SwiftUI

/// The pop-out button of a panel that stays open while you work. Once out, it is no longer beside the picture.
struct RoomPanelPopOut {
    let press: () -> Void
}

/// A button of the panel's own, left of pop out.
struct RoomPanelExtra {
    let icon: String
    let name: String
    var key: RoomKey? = nil
    let press: () -> Void
}

/// The whole card beside the picture.
struct RoomSidePanel<Content: View>: View {
    var title = ""
    /// Beside the title, such as how long the recording has run.
    var note: String? = nil
    /// A note that only counts something is grey; else red, as a recording\u{2019}s time.
    var noteIsQuiet = false
    var tabs: [RoomTab] = []
    var chosen: RoomTab = .people
    var onChoose: (RoomTab) -> Void = { _ in }
    var onBack: (() -> Void)? = nil
    var popOut: RoomPanelPopOut? = nil
    var extra: RoomPanelExtra? = nil
    /// Escape closes it, except while something else on the screen takes Escape.
    var escapes = true
    let onClose: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            RoomCardHeader(title: title, note: note, noteIsQuiet: noteIsQuiet, tabs: tabs, chosen: chosen, onChoose: onChoose, onBack: onBack,
                           popOut: popOut, extra: extra, onClose: onClose)
            content
        }
        .padding(RoomsSpace.x3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Brand.quiet)
        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .roomsOnCard()
        .background {
            if escapes {
                Button("Close", action: onClose).keyboardShortcut(.cancelAction)
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// The side panel's header. Only `RoomSidePanel` draws it (and the renders).
struct RoomCardHeader: View {
    var title = ""
    var note: String? = nil
    var noteIsQuiet = false
    /// With more than one, the tabs are the header and there is no title.
    var tabs: [RoomTab] = []
    var chosen: RoomTab = .people
    var onChoose: (RoomTab) -> Void = { _ in }
    var onBack: (() -> Void)? = nil
    var popOut: RoomPanelPopOut? = nil
    var extra: RoomPanelExtra? = nil
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: RoomsSpace.x1) {
            if let onBack { RoomPanelButton(icon: RoomsSymbol.back, name: "Back", action: onBack) }
            Group {
                if tabs.count > 1 {
                    // Three tabs do not fit the narrow card at full size: smaller, never cut.
                    ViewThatFits(in: .horizontal) {
                        tabRow(.heading, inset: 14, gap: RoomsSpace.x1)
                        tabRow(.body, inset: 10, gap: 0)
                        tabRow(.small, inset: 8, gap: 0)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: RoomsSpace.x2) {
                        Text(title).font(.rooms(.heading, weight: 640)).fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        if let note {
                            Text(note).font(.rooms(.small, .semibold)).foregroundStyle(noteIsQuiet ? Brand.muted : Brand.red).fixedSize()
                        }
                    }
                    .padding(.leading, onBack == nil ? 14 : 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let extra { RoomPanelButton(icon: extra.icon, name: extra.name, key: extra.key, action: extra.press) }
            if let popOut { RoomPanelButton.window(false, action: popOut.press) }
            RoomPanelButton(icon: RoomsSymbol.close, name: "Close", action: onClose)
        }
        .frame(minHeight: 44)
        .padding(.bottom, RoomsSpace.x2)
    }

    private func tabRow(_ size: RoomsTextSize, inset: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            ForEach(tabs, id: \.self) { tab in
                Button { onChoose(tab) } label: {
                    Text(tab.title).font(.rooms(size, .semibold)).fixedSize()
                        .padding(.horizontal, inset)
                        .frame(height: 38)
                        .foregroundStyle(tab == chosen ? Brand.ink : Brand.muted)
                        .background(tab == chosen ? Brand.surface : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == chosen ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// Back, pop out, put back and close: one size, one look, a short name under the pointer.
struct RoomPanelButton: View {
    let icon: String
    let name: String
    /// What shows under the pointer: white on a panel, sand on a white card.
    var hover = Brand.surface
    var key: RoomKey? = nil
    let action: () -> Void
    @Environment(\.roomsOnGlass) private var onGlass

    static func window(_ isOut: Bool, action: @escaping () -> Void) -> RoomPanelButton {
        RoomPanelButton(icon: isOut ? RoomsSymbol.putBack : RoomsSymbol.popOut, name: isOut ? "Put back" : "Pop out",
                        action: action)
    }

    var body: some View {
        Button(action: action) {
            RoomsIcon(icon).frame(width: 36, height: 34)
                // On glass, the pill's own backing: it looks like a button, and is not a clear part of the window.
                .background(onGlass ? Brand.surface.opacity(0.6) : Color.clear,
                            in: RoundedRectangle(cornerRadius: RoomsCorner.smallTile, style: .continuous))
        }
            .buttonStyle(RoomsHoverStyle(fill: hover))
            .accessibilityLabel(name)
            .roomsTip(name, key: key)
    }
}

/// The top of a popped-out window: what it is, put back, close. Close does not put it back. A window that can be
/// shown on your share has its pill left of the two (`RoomSeenCluster`).
struct RoomWindowHeader: View {
    let title: String
    var note: String? = nil
    /// Nil: a window with no panel to go back to.
    let putBack: (() -> Void)?
    let close: () -> Void
    /// A switch of the window's own, beside the title.
    var accessory: AnyView? = nil
    /// On a second page: back to the first, left of the title.
    var onBack: (() -> Void)? = nil
    /// A narrow window of pictures: the title goes before the count, the switch or a button is cut.
    var titleMayGo = false
    @Environment(\.roomsSeen) private var seen

    var body: some View {
        Group {
            if let seen, seen.look.pill != nil || seen.look.out {
                // Narrow: the count beside the title goes first, then the pill's words. Nothing is cut.
                ViewThatFits(in: .horizontal) {
                    row(seen, note: note, markOnly: false)
                    if note != nil && !titleMayGo { row(seen, note: nil, markOnly: false) }
                    // A warning keeps its words: there the title gives way.
                    if seen.look.pill == .stillShowing { row(seen, titled: false, note: titleMayGo ? note : nil, markOnly: false) }
                    row(seen, note: titleMayGo ? note : nil, markOnly: true)
                    if titleMayGo { row(seen, titled: false, note: note, markOnly: true) }
                }
            } else if titleMayGo {
                ViewThatFits(in: .horizontal) {
                    plain(titled: true)
                    plain(titled: false)
                }
            } else {
                plain(titled: true)
            }
        }
        .frame(height: 58)
    }

    private func plain(titled: Bool) -> some View {
        HStack(spacing: RoomsSpace.x1) {
            words(note, titled: titled)
            if let accessory { accessory.padding(.leading, RoomsSpace.x1) }
            Spacer(minLength: 0)
            if let putBack { RoomPanelButton.window(true, action: putBack) }
            RoomPanelButton(icon: RoomsSymbol.close, name: "Close", action: close)
        }
    }

    private func words(_ note: String?, titled: Bool = true) -> some View {
        HStack(spacing: RoomsSpace.x1) {
            if let onBack { RoomPanelButton(icon: RoomsSymbol.back, name: "Back", action: onBack) }
            HStack(alignment: .firstTextBaseline, spacing: RoomsSpace.x2) {
                if titled { Text(title).font(.rooms(.heading, weight: 640)).accessibilityAddTraits(.isHeader) }
                if let note { Text(note).font(.rooms(.small)).roomsQuietWords() }
            }
        }
        .lineLimit(1)
    }

    private func row(_ seen: RoomsSeen, titled: Bool = true, note: String?, markOnly: Bool) -> some View {
        let out = seen.look.out
        return HStack(spacing: 0) {
            if titled || (titleMayGo && note != nil) { words(note, titled: titled) }
            if titled || titleMayGo, let accessory { accessory.padding(.leading, RoomsSpace.x1) }
            Spacer(minLength: titled ? RoomsSpace.x1 : 0)
            // Out: its place is kept and nothing is drawn here, the sheet over the window draws it.
            RoomSeenCluster(state: seen.look.pill, markOnly: markOnly, press: seen.press, putBack: putBack, close: close)
                .opacity(out ? 0 : 1)
                .disabled(out)
                .allowsHitTesting(!out)
                .accessibilityHidden(out)
                .background(GeometryReader { space in
                    Color.clear.onChange(of: space.frame(in: .global), initial: true) { _, frame in
                        seen.placed(RoomSeenPlace(frame: frame, markOnly: markOnly, putBack: putBack, close: close))
                    }
                })
        }
    }
}

/// A window that opens as tall as its page is told how far off it is: more than nought, it has to grow by that
/// much; less, there is empty space under the page.
private struct RoomsFitWindowKey: EnvironmentKey {
    static let defaultValue: ((CGFloat) -> Void)? = nil
}

extension EnvironmentValues {
    var roomsFitWindow: ((CGFloat) -> Void)? {
        get { self[RoomsFitWindowKey.self] }
        set { self[RoomsFitWindowKey.self] = newValue }
    }
}
