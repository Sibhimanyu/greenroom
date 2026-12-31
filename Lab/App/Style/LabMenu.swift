//
//  LabMenu.swift
//
//  The one menu of Lab: a white card inside the window, never a macOS menu or popover (copied from Greenroom Rooms and
//  cut to what Lab needs). `LabMenuButton` opens a list of `LabMenuRow`, `.labContextMenu` does on a right click,
//  `.labCardPopover` puts any view in the same card. No window has to be prepared: the card is laid over the window it
//  was opened in, for as long as it is up. One at a time; a press outside only closes it; arrows, Return, Escape and a
//  first letter work. While it is up it has the keyboard, so nothing typed, clicked or scrolled reaches a tester's
//  computer, and control takes the keyboard back when it closes. The card itself is LabMenuCard.swift.
//

import AppKit
import SwiftUI

@MainActor
final class LabMenus: ObservableObject {
    static let shared = LabMenus()

    enum Content {
        /// Read again while the card is up, so lists and states stay current.
        case rows(() -> [LabMenuRow])
        case view(() -> AnyView)
    }

    struct Open {
        let id = UUID()
        let name: String
        let content: Content
        /// What it hangs from, in the host's coordinates (top-left origin).
        let anchor: CGRect
        var above = false
        var owner: UUID?
        weak var window: NSWindow?
        var closed: () -> Void = {}
    }

    @Published private(set) var open: Open?
    /// The pages gone into, by row id.
    @Published var path: [String] = []
    @Published var lit: String?
    /// The last card was closed with Escape: what was typed in it is not wanted.
    private(set) var escaped = false

    private var host: NSView?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private weak var previous: NSResponder?
    /// The control capture view that had the tester's keyboard when the card came up.
    private weak var captured: LabControlKeyboard?
    private var swallowed = Set<UInt16>()

    /// A menu is up in `window`: its keys are the menu's alone.
    func isOpen(in window: NSWindow?) -> Bool { open != nil && window != nil && open?.window === window }

    /// `anchor` is in `view`'s own coordinates.
    func show(name: String, content: Content, from anchor: CGRect, of view: NSView, above: Bool = false, owner: UUID? = nil,
              closed: @escaping () -> Void = {}) {
        guard let window = view.window, let frame = window.contentView?.superview ?? window.contentView else { return }
        if case .rows(let rows) = content, rows().isEmpty { return }
        close()
        escaped = false
        let host = LabMenuHost(rootView: LabMenuLayer(menus: self))
        host.frame = frame.bounds
        host.autoresizingMask = [.width, .height]
        host.sizingOptions = []
        host.safeAreaRegions = []
        previous = window.firstResponder
        if let editor = previous as? NSTextView, editor.isFieldEditor { previous = editor.delegate as? NSResponder }
        captured = (window.firstResponder as? LabControlKeyboard).flatMap { $0.hasTesterKeyboard ? $0 : nil }
        frame.addSubview(host)
        self.host = host
        // Taking first responder is what takes the keyboard from the tester.
        window.makeFirstResponder(host)
        path = []
        lit = nil
        open = Open(name: name, content: content, anchor: view.convert(anchor, to: host), above: above, owner: owner,
                    window: window, closed: closed)
        watch(window)
        NSAccessibility.post(element: host, notification: .layoutChanged)
    }

    func close() {
        guard let was = open else { return }
        open = nil
        path = []
        lit = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        swallowed = []
        host?.removeFromSuperview()
        host = nil
        if let window = was.window {
            if let previous, (previous as? NSView).map({ $0.window === window }) ?? true { window.makeFirstResponder(previous) }
            captured?.takeKeyboardBack()
        }
        captured = nil
        was.closed()
    }

    func close(owner: UUID) { if open?.owner == owner { close() } }

    private func watch(_ window: NSWindow) {
        let centre = NotificationCenter.default
        for (name, object) in [(NSWindow.didResignKeyNotification, window as AnyObject?), (NSWindow.willCloseNotification, window),
                               (NSWindow.didResizeNotification, window), (NSApplication.didResignActiveNotification, nil)] {
            observers.append(centre.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.take(event) == true ? nil : event }
        }
    }

    /// True: the key was the menu's.
    private func take(_ event: NSEvent) -> Bool {
        guard let open, event.window === open.window else { return false }
        if event.type == .keyUp { return swallowed.remove(event.keyCode) != nil }
        // ⌘ chords are the menu bar's.
        guard !event.modifierFlags.contains(.command) else { return false }
        let used = key(code: event.keyCode, characters: event.charactersIgnoringModifiers ?? "")
        if used { swallowed.insert(event.keyCode) }
        return used
    }

    /// The rows on the card now: the page gone into, or the menu itself.
    func rows() -> [LabMenuRow] {
        guard case .rows(let root) = open?.content else { return [] }
        return path.reduce(root()) { rows, id in rows.first { $0.id == id }?.page?() ?? rows }
    }

    func back() {
        guard let last = path.popLast() else { return }
        lit = last
    }

    func pick(_ row: LabMenuRow) {
        guard row.pressable, row.level == nil else { return }
        if row.page != nil {
            path.append(row.id)
            lit = nil
            return
        }
        if row.isOn != nil || row.isStaying { return row.action() }
        close()
        row.action()
    }

    /// Escape goes back from a page first, then closes. A card that holds a view of its own keeps its other keys.
    @discardableResult
    func key(code: UInt16, characters: String) -> Bool {
        guard let open else { return false }
        if code == 53 {
            if path.isEmpty { escaped = true; close() } else { back() }
            return true
        }
        if case .view = open.content { return false }
        let rows = rows()
        let row = rows.first { $0.id == lit }
        switch code {
        case 48: close()                                                          // Tab
        case 125: lit = LabMenuRules.step(rows, from: lit, by: 1)                 // down
        case 126: lit = LabMenuRules.step(rows, from: lit, by: -1)                // up
        case 123:                                                                 // left
            if let level = row?.level { level.set(max(0, (level.value ?? 0) - 0.1), true) } else { back() }
        case 124:                                                                 // right
            if let level = row?.level { level.set(min(1, (level.value ?? 0) + 0.1), true) }
            else if let row, row.page != nil {
                pick(row)
                lit = LabMenuRules.step(self.rows(), from: nil, by: 1)
            }
        case 36, 76, 49:
            if let row {
                pick(row)
                if row.page != nil { lit = LabMenuRules.step(self.rows(), from: nil, by: 1) }
            }
        default:
            if let found = LabMenuRules.find(rows, from: lit, letter: characters) { lit = found }
        }
        return true
    }
}

/// A view that may hold a tester's keyboard (`LabControlCaptureView`).
@MainActor protocol LabControlKeyboard: NSView {
    var hasTesterKeyboard: Bool { get }
    func takeKeyboardBack()
}

/// The layer the card is drawn on, over the whole window.
private final class LabMenuHost: NSHostingView<LabMenuLayer> {
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // A right click outside only closes, like a left one. (A press or a scroll never reaches a sibling view.)
    override func rightMouseDown(with event: NSEvent) { LabMenus.shared.close() }
}

/// An invisible view behind a button, so the card knows where it hangs.
final class LabAnchorBox {
    weak var view: NSView?
}

struct LabAnchorReader: NSViewRepresentable {
    let box: LabAnchorBox

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) { box.view = view }

    final class Reader: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// A button whose press opens a Lab menu. Style it like any button.
struct LabMenuButton<Label: View>: View {
    let name: String
    var above = false
    /// Told when its own menu comes and goes, for a button that is otherwise shown only now and then.
    var opened: (Bool) -> Void = { _ in }
    let rows: () -> [LabMenuRow]
    @ViewBuilder var label: () -> Label

    @State private var anchor = LabAnchorBox()
    @State private var owner = UUID()
    @FocusState private var focused: Bool
    @ObservedObject private var menus = LabMenus.shared

    var body: some View {
        Button {
            guard let view = anchor.view else { return }
            opened(true)
            menus.show(name: name, content: .rows(rows), from: view.bounds, of: view, above: above, owner: owner) {
                opened(false)
                focused = true
            }
        } label: { label() }
        .focused($focused)
        .background(LabAnchorReader(box: anchor))
        .accessibilityValue(menus.open?.owner == owner ? "expanded" : "collapsed")
        .accessibilityHint("Opens a menu")
    }
}

/// A pill that says the chosen value and opens the choices: what a pop-up picker was.
struct LabPickButton<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var size: LabPillStyle.Size = .small

    var body: some View {
        LabMenuButton(name: title, rows: {
            options.map { option in
                .choice(option.title, id: "\(option.value)", chosen: option.value == selection) { selection = option.value }
            }
        }) {
            LabMenuLabel(title: options.first { $0.value == selection }?.title ?? title)
        }
        .buttonStyle(.labPill(.quiet, size))
        .fixedSize()
        .accessibilityLabel("\(title): \(options.first { $0.value == selection }?.title ?? "")")
    }
}

extension View {
    /// Right click (or Control click) opens a Lab menu at the pointer. VoiceOver has it as "Show menu".
    func labContextMenu(name: String, rows: @escaping () -> [LabMenuRow]) -> some View {
        modifier(LabContextMenu(name: name, rows: rows))
    }

    /// Any view in the menu's card, hanging from this one: what `.popover` was.
    func labCardPopover<Card: View>(isPresented: Binding<Bool>, name: String = "", above: Bool = false,
                                    @ViewBuilder content: @escaping () -> Card) -> some View {
        modifier(LabCardPopover(isPresented: isPresented, name: name, above: above, card: content))
    }
}

private struct LabContextMenu: ViewModifier {
    let name: String
    let rows: () -> [LabMenuRow]
    @State private var anchor = LabAnchorBox()

    func body(content: Content) -> some View {
        content
            .background(LabAnchorReader(box: anchor))
            .overlay(LabRightClick { point, view in
                LabMenus.shared.show(name: name, content: .rows(rows), from: CGRect(origin: point, size: .zero), of: view)
            }.accessibilityHidden(true))
            .accessibilityAction(named: "Show menu") {
                guard let view = anchor.view else { return }
                LabMenus.shared.show(name: name, content: .rows(rows), from: view.bounds, of: view)
            }
    }
}

/// Takes right clicks only; everything else goes to what is under it.
private struct LabRightClick: NSViewRepresentable {
    let pressed: (CGPoint, NSView) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.pressed = pressed }

    final class Catcher: NSView {
        var pressed: (CGPoint, NSView) -> Void = { _, _ in }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let right = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return right ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { report(event) }
        override func mouseDown(with event: NSEvent) { report(event) }

        private func report(_ event: NSEvent) { pressed(convert(event.locationInWindow, from: nil), self) }
    }
}

private struct LabCardPopover<Card: View>: ViewModifier {
    @Binding var isPresented: Bool
    let name: String
    let above: Bool
    let card: () -> Card

    @State private var anchor = LabAnchorBox()
    @State private var owner = UUID()
    /// Handed to the card, so what was in the window's environment (Settings, open window) still works in it.
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        content
            .background(LabAnchorReader(box: anchor))
            .onChange(of: isPresented) { _, on in
                guard on else { return LabMenus.shared.close(owner: owner) }
                guard let view = anchor.view, view.window != nil else { isPresented = false; return }
                let values = environment
                LabMenus.shared.show(name: name, content: .view { AnyView(card().environment(\.self, values)) },
                                     from: view.bounds, of: view, above: above, owner: owner) { isPresented = false }
            }
            .onDisappear { LabMenus.shared.close(owner: owner) }
    }
}
