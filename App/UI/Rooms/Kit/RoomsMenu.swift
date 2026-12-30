//
//  RoomsMenu.swift
//  Greenroom Rooms
//
//  The one menu of rooms: a white card inside the window, never a macOS menu. A button opens it with
//  `RoomsMenuButton`, a right click with `.roomsContextMenu`, anything else with `RoomsMenus.shared.show`.
//  The window holds it with `.roomsMenuHost()`, and draws only the menu opened in it. Arrows, Return, Escape
//  and typing a first letter work; Escape or the left arrow goes back from a pick row's choices first.
//  The card itself is RoomsMenuCard.swift.
//  Also here: `.roomsTip`, the small label under a button that has only an icon.
//

import AppKit
import SwiftUI

struct RoomsMenuRow: Identifiable {
    /// Never the title: two microphones can have the same name. A row that leads somewhere, or stays, keeps its own.
    var id = UUID().uuidString
    let title: String
    var icon: String? = nil
    /// Before the title, such as a person’s face.
    var leading: AnyView? = nil
    var isChosen: Bool? = nil
    /// Starts a new group, with a line above.
    var startsGroup = false
    /// Names the group this row starts.
    var heading: String? = nil
    var destructive = false
    /// Why it can't be chosen; shown under the title.
    var unavailable: String? = nil
    /// At the row's end, such as a microphone's level.
    var accessory: AnyView? = nil
    /// Stays at the foot while a long list scrolls above it, with the header held at the top. Put such rows last.
    var pinned = false
    /// A pick row's answer, on the right.
    var answer: String? = nil
    /// A switch: the press flips it and the menu stays.
    var isOn: Bool? = nil
    /// A row of segments; `title` is its caption.
    var segments: [RoomsSegments.Item]? = nil
    /// A tick that leaves the menu up.
    var stays = false
    /// Its choices are read only when they are opened.
    var lazy = false
    /// What is drawn of it, where the menu can change while it is up.
    var mark = ""
    var accessoryWidth: CGFloat = 48
    /// A pick row: these replace the menu's rows, in the same card. Boxed, so a trailing closure is always `action`.
    var choices: Choices? = nil
    var action: () -> Void = {}

    struct Choices { let rows: () -> [RoomsMenuRow] }

    /// Changes when the row would be drawn another way.
    var drawn: String {
        "\(title)|\(answer ?? "")|\(isChosen.map(String.init) ?? "")|\(isOn.map(String.init) ?? "")|\(mark)"
    }

    /// Every press there is, for VoiceOver's actions.
    static func spoken(_ rows: [RoomsMenuRow]) -> [(id: String, title: String, action: () -> Void)] {
        rows.flatMap { row -> [(id: String, title: String, action: () -> Void)] in
            if let segments = row.segments {
                return segments.map { ("\(row.id)-\($0.id)", "\(row.title): \($0.title)", $0.action) }
            }
            if let choices = row.choices {
                return row.lazy ? [] : choices.rows().map { ("\(row.id)-\($0.id)", "\(row.title): \($0.title)", $0.action) }
            }
            return [(row.id, row.title, row.action)]
        }
    }
}

@MainActor final class RoomsMenus: ObservableObject {
    static let shared = RoomsMenus()

    struct Open: Identifiable {
        let id = UUID()
        let name: String
        var header: [String] = []
        var rows: [RoomsMenuRow]
        /// The button that opened it, so it can be given new rows.
        var owner: UUID?
        /// The longest line\u{2019}s, over the menu and every page of it, so it does not jump.
        var width: CGFloat = 0
        /// What it hangs from, in the window's own coordinates.
        let anchor: CGRect
        /// The window it was opened in; the only one that draws it. nil (renders) draws in any.
        weak var window: NSWindow?
        var closed: () -> Void = {}
    }

    @Published private(set) var open: Open?
    /// The pick row whose choices are up; nil is the menu itself.
    @Published var page: String?

    func show(name: String, header: [String] = [], rows: [RoomsMenuRow], from anchor: CGRect,
              in window: NSWindow? = nil, owner: UUID? = nil, closed: @escaping () -> Void = {}) {
        guard !rows.isEmpty else { return }
        page = nil
        open = Open(name: name, header: header, rows: rows, owner: owner,
                    width: RoomsMenuMeasure.width(header: header, rows: rows), anchor: anchor,
                    window: window ?? NSApp.currentEvent?.window ?? NSApp.keyWindow ?? NSApp.mainWindow, closed: closed)
    }

    /// What it shows has changed under it.
    func refresh(owner: UUID, rows: [RoomsMenuRow], header: [String]? = nil) {
        guard var next = open, next.owner == owner else { return }
        guard !rows.isEmpty else { return close() }
        next.rows = rows
        if let header, header != next.header {
            next.header = header
            next.width = RoomsMenuMeasure.width(header: header, rows: rows)
        }
        if let page, !rows.contains(where: { $0.id == page && $0.choices != nil }) { self.page = nil }
        open = next
    }

    /// The rows on the card now.
    func shown(_ open: Open) -> [RoomsMenuRow] {
        guard let page, let row = open.rows.first(where: { $0.id == page }), let choices = row.choices else { return open.rows }
        return choices.rows()
    }

    func close() {
        let was = open
        open = nil
        page = nil
        was?.closed()
    }
}

/// A button whose press opens a rooms menu.
struct RoomsMenuButton<Label: View>: View {
    let name: String
    var header: [String] = []
    let rows: () -> [RoomsMenuRow]
    @ViewBuilder var label: () -> Label

    @State private var frame = CGRect.zero
    @FocusState private var focused: Bool
    @State private var place = RoomsWindowBox()
    @State private var owner = UUID()
    @ObservedObject private var menus = RoomsMenus.shared

    var body: some View {
        Button {
            menus.show(name: name, header: header, rows: rows(), from: frame, in: place.window, owner: owner) { focused = true }
        } label: { label() }
        .buttonStyle(.plain)
        .focused($focused)
        .background(GeometryReader { space in
            Color.clear.onChange(of: space.frame(in: .global), initial: true) { _, new in frame = new }
        })
        .background(RoomsWindowReader(box: place))
        .onChange(of: menus.open?.owner == owner ? rows().map(\.drawn) : []) { _, _ in menus.refresh(owner: owner, rows: rows()) }
        .accessibilityHint("Opens a menu")
    }
}

extension View {
    /// Right click (or Control click) opens a rooms menu at the pointer.
    func roomsContextMenu(name: String, rows: @escaping () -> [RoomsMenuRow]) -> some View {
        overlay(RoomsRightClick { point, window in
            RoomsMenus.shared.show(name: name, rows: rows(), from: CGRect(origin: point, size: .zero), in: window)
        }.accessibilityHidden(true))
        .accessibilityActions { ForEach(RoomsMenuRow.spoken(rows()), id: \.id) { Button($0.title, action: $0.action) } }
    }

    /// The window's place for menus and labels: over everything, never past its edges.
    func roomsMenuHost() -> some View { 
        overlayPreferenceValue(RoomsTipKey.self) { RoomsTipLayer(tip: $0) }
            .overlay(RoomsSuggestionsLayer()).overlay(RoomsMenuLayer())
    }

    /// A small label under a button that shows only an icon. `key` adds the one that works anywhere;
    /// `onlyWithKey` is for a button that already says its name.
    func roomsTip(_ text: String, above: Bool = false, key: RoomKey? = nil, onlyWithKey: Bool = false) -> some View {
        modifier(RoomsTip(text: text, above: above, key: key, onlyWithKey: onlyWithKey))
    }
}

/// The window a view is in, kept without redrawing anything.
final class RoomsWindowBox {
    weak var window: NSWindow?
}

struct RoomsWindowReader: NSViewRepresentable {
    let box: RoomsWindowBox

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) {
        view.box = box
        if let window = view.window { box.window = window }
    }

    final class Reader: NSView {
        var box: RoomsWindowBox?
        override func viewDidMoveToWindow() { box?.window = window }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Whether a key press is for something drawn in `window`. A panel that does not take the keyboard hears it
/// from whichever window has it.
func roomsKeyIsFor(_ event: NSEvent, window: NSWindow?) -> Bool {
    guard let window, window.isKeyWindow || window.canBecomeKey else { return true }
    return event.window === window
}

/// Takes right clicks only; everything else goes to what is under it.
struct RoomsRightClick: NSViewRepresentable {
    let pressed: (CGPoint, NSWindow?) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.pressed = pressed }

    final class Catcher: NSView {
        var pressed: (CGPoint, NSWindow?) -> Void = { _, _ in }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let right = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return right ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { report(event) }
        override func mouseDown(with event: NSEvent) { report(event) }

        private func report(_ event: NSEvent) {
            guard let content = window?.contentView else { return }
            pressed(CGPoint(x: event.locationInWindow.x, y: content.bounds.height - event.locationInWindow.y), window)
        }
    }
}

private struct RoomsTip: ViewModifier {
    let text: String
    let above: Bool
    let key: RoomKey?
    let onlyWithKey: Bool
    @Environment(\.roomsKeys) private var keys
    @State private var shown = false
    @State private var waiting: Task<Void, Never>?

    private var words: String {
        if let glyphs = key.flatMap({ keys[$0] }), !text.isEmpty { return "\(text)  \(glyphs)" }
        return onlyWithKey ? "" : text
    }

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                waiting?.cancel()
                guard inside else { shown = false; return }
                waiting = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    if !Task.isCancelled { shown = true }
                }
            }
            // Drawn by the window, over everything: drawn here, the next panel along would cover it.
            .transformAnchorPreference(key: RoomsTipKey.self, value: .bounds) { tip, bounds in
                if shown && !words.isEmpty { tip = RoomsTipShown(text: words, above: above, bounds: bounds) }
            }
    }
}

private struct RoomsTipShown {
    let text: String
    let above: Bool
    let bounds: Anchor<CGRect>
}

private struct RoomsTipKey: PreferenceKey {
    static let defaultValue: RoomsTipShown? = nil
    static func reduce(value: inout RoomsTipShown?, nextValue: () -> RoomsTipShown?) { value = nextValue() ?? value }
}

private struct RoomsTipLayer: View {
    let tip: RoomsTipShown?

    var body: some View {
        GeometryReader { space in
            if let tip {
                RoomsTipPlace(button: space[tip.bounds], above: tip.above) {
                    Text(tip.text).font(.rooms(.small, .semibold)).foregroundStyle(Brand.onAct)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Brand.ink, in: Capsule())
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Six points from the button, centred on it, and never past the window\u{2019}s sides.
private struct RoomsTipPlace: Layout {
    let button: CGRect
    let above: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for label in subviews {
            let size = label.sizeThatFits(.unspecified)
            let x = max(4, min(button.midX - size.width / 2, bounds.width - size.width - 4))
            let y = above ? button.minY - size.height - 6 : button.maxY + 6
            label.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: .unspecified)
        }
    }
}
