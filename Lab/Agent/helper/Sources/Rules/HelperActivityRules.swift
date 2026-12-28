//
//  HelperActivityRules.swift
//
//  The pure rules of `activity.event` (PROTOCOL.md 6.24): what an element is called and what may be said about it,
//  when an answer is too old to believe, one question at a time, and when the tester has gone quiet.
//
//  The privacy rule is built in: `AccessibleNode` has no way to read a value, selected text or a window's content,
//  and a name is taken only for things one presses or opens (and a field's label).
//
import CoreGraphics
import Foundation

/// One element of an accessibility tree, as much of it as may be looked at.
protocol AccessibleNode {
    var role: String? { get }
    var subrole: String? { get }
    /// `AXIdentifier`: the program's own name for it (a menu item's action).
    var identifier: String? { get }
    var title: String? { get }
    /// `AXDescription`: the label of something without a written title.
    var label: String? { get }
    /// The text of the label element beside it (`AXTitleUIElement`), only if that is plain static text.
    var titleElementText: String? { get }
    var enabled: Bool? { get }
    /// In global points, top-left origin.
    var frame: CGRect? { get }
    var parent: AccessibleNode? { get }
    /// A tab with its own close button holds a document or a page, and is named after it.
    var hasCloseButton: Bool { get }
}

struct ElementDescription: Equatable {
    var role: String
    var name: String
    var ctx: String
    var active: Bool
    var frame: CGRect?
}

enum ElementRules {
    static let maxName = 60
    /// Longer than this is text, not a name.
    static let maxText = 120
    private static let maxDepth = 16
    /// How far up a label or picture inside a button or link may sit.
    private static let actionDepth = 4

    /// Pressed or opened, so named.
    private static let pressed: Set<String> = ["button", "link", "menuitem", "tab", "checkbox", "radio"]
    /// Named by their label only.
    private static let fields: Set<String> = ["textbox", "combobox"]
    /// Clickable but never named: rows hold content, and a slider is its value.
    private static let unnamed: Set<String> = ["slider", "listitem", "treeitem"]
    private static var clickable: Set<String> { pressed.union(fields).union(unnamed) }

    /// Every tab of a web browser is named after its page, the ones behind too.
    static let browsers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev",
        "com.google.Chrome.canary", "org.chromium.Chromium", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "company.thebrowser.Browser",
    ]

    /// Menus whose items are pages, documents and windows by name.
    private static let contentMenus: Set<String> = ["history", "bookmarks", "window", "tab", "tabs"]
    private static let contentActions: Set<String> = ["makeKeyAndOrderFront:", "_openRecentDocument:"]

    /// The words on the wire (PROTOCOL.md 6.24, the same as the Windows helper's).
    static func word(role: String?, subrole: String?) -> String {
        if subrole == "AXTabButton" { return "tab" }
        if subrole == "AXSwitch" || subrole == "AXToggle" { return "checkbox" }
        if subrole == "AXOutlineRow" { return "treeitem" }
        switch role {
        case "AXButton", "AXMenuButton", "AXDisclosureTriangle", "AXDockItem": return "button"
        case "AXLink": return "link"
        case "AXMenuItem", "AXMenuBarItem": return "menuitem"
        case "AXCheckBox": return "checkbox"
        case "AXRadioButton": return "radio"
        case "AXPopUpButton", "AXComboBox": return "combobox"
        case "AXTextField", "AXTextArea": return "textbox"
        case "AXSlider", "AXIncrementor": return "slider"
        case "AXStaticText", "AXHeading": return "text"
        case "AXImage": return "image"
        case "AXRow", "AXCell": return "listitem"
        case "AXWebArea": return "document"
        default: return "other"
        }
    }

    private static func chain(_ node: AccessibleNode) -> [AccessibleNode] {
        var out = [node]
        while out.count < maxDepth, let up = out.last?.parent { out.append(up) }
        return out
    }

    /// `windowTitles`: all the app's window titles, read only to keep them out of names. Never sent.
    static func describe(_ node: AccessibleNode, bundleID: String = "", windowTitles: () -> [String]) -> ElementDescription {
        let nodes = chain(node)
        if let secure = nodes.first(where: { $0.subrole == "AXSecureTextField" }) {
            return ElementDescription(role: "textbox", name: "", ctx: "", active: secure.enabled != false, frame: secure.frame)
        }
        let acting = nodes.prefix(actionDepth).first { clickable.contains(word(role: $0.role, subrole: $0.subrole)) }
        let target = acting ?? node
        let role = word(role: target.role, subrole: target.subrole)
        let menu = nodes.first(where: { $0.role == "AXMenuBarItem" })?.title ?? ""
        // The element's own window; a menu or the Dock has none, and a menu item or a tab may be named after another one.
        func titles() -> [String] {
            let own = nodes.filter { $0.role == "AXWindow" || $0.role == "AXSheet" }.compactMap(\.title)
            return own.isEmpty || role == "menuitem" || role == "tab" ? own + windowTitles() : own
        }
        var name = name(of: target, role: role, above: nodes, menu: menu)
        if !name.isEmpty, role == "tab" && (target.hasCloseButton || browsers.contains(bundleID)) || isWindowTitle(name, titles()) { name = "" }
        return ElementDescription(role: role, name: String(name.prefix(maxName)),
                                  ctx: role == "menuitem" && target.role != "AXMenuBarItem" ? String(clean(menu).prefix(maxName)) : "",
                                  active: acting != nil && target.enabled != false, frame: target.frame)
    }

    /// The whole name, before it is compared with titles and cut.
    private static func name(of node: AccessibleNode, role: String, above: [AccessibleNode], menu: String) -> String {
        let candidates: [String?]
        if fields.contains(role) {
            // Never the title: a pop-up button's title is what is chosen in it.
            candidates = [node.label, node.titleElementText]
        } else if pressed.contains(role) {
            candidates = [node.title, node.label, node.titleElementText]
        } else {
            return ""
        }
        // A Dock item that is not an application is a window or a file, by name.
        if node.role == "AXDockItem", node.subrole != "AXApplicationDockItem" { return "" }
        let name = clean(candidates.compactMap { $0 }.first { !clean($0).isEmpty } ?? "")
        guard !name.isEmpty else { return "" }
        if node.role == "AXMenuItem" {
            if let id = node.identifier, contentActions.contains(id) { return "" }
            if contentMenus.contains(menu.lowercased()) { return "" }
            if above.dropFirst().contains(where: { $0.role == "AXMenuItem" && ($0.title ?? "").hasPrefix("Open Recent") }) { return "" }
        }
        return name
    }

    /// The window's title, or part of it, whatever the case.
    static func isWindowTitle(_ name: String, _ titles: [String]) -> Bool {
        titles.contains { clean($0).range(of: name, options: .caseInsensitive) != nil }
    }

    /// One line. Empty for what has several lines or is too long to be a name.
    static func clean(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= maxText, !text.contains(where: \.isNewline) else { return "" }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// An app as `activity.event` names it.
struct FrontApp: Equatable {
    var pid: Int32
    var name: String
    var bundleID: String
}

/// One window on screen, front to back. No titles.
struct ScreenWindow: Equatable {
    var id: UInt32
    var pid: Int32
    var layer: Int
    var bounds: CGRect
}

struct WindowSnapshot: Equatable {
    var front: Int32?
    var windows: [ScreenWindow]

    /// The frontmost window at a point that is not one of the helper's own.
    func window(at point: CGPoint, excluding pid: Int32) -> ScreenWindow? {
        windows.first { $0.pid != pid && $0.bounds.contains(point) }
    }
    func window(of pid: Int32, at point: CGPoint) -> ScreenWindow? { windows.first { $0.pid == pid && $0.bounds.contains(point) } }
    func mainWindow(of pid: Int32) -> ScreenWindow? { windows.first { $0.pid == pid && $0.layer == 0 } }
}

enum ActivityRules {
    /// The accessibility tree gets this long for one click.
    static let askSeconds = 0.25
    static let idleSeconds = 10.0
    /// A click this far outside an element's frame is not on it.
    private static let slack: CGFloat = 2

    /// Did the app or the window change between the click and the answer? Coming to the front because of the click
    /// itself is not a change.
    static func changed(from before: WindowSnapshot, to after: WindowSnapshot, at point: CGPoint, app: Int32) -> Bool {
        let clicked = before.window(of: app, at: point)?.id
        if after.window(of: app, at: point)?.id != clicked { return true }
        if let main = after.mainWindow(of: app)?.id, main != before.mainWindow(of: app)?.id, main != clicked { return true }
        return after.front != before.front && after.front != app
    }

    /// The `element` event, or nil when the element is not where the click was (never guess). `display` is the captured one.
    static func element(t: UInt64, app: FrontApp, element: ElementDescription, click: CGPoint, display: CGRect) -> HostActivity? {
        guard let at = HelperInputRules.unitPoint(global: click, display: display) else { return nil }
        var box: [Double]?
        if let frame = element.frame, frame.width > 0, frame.height > 0 {
            guard frame.insetBy(dx: -slack, dy: -slack).contains(click) else { return nil }
            let seen = frame.intersection(display)
            box = [round4((seen.minX - display.minX) / display.width), round4((seen.minY - display.minY) / display.height),
                   round4(seen.width / display.width), round4(seen.height / display.height)]
        }
        return HostActivity(t: t, kind: "element", app: app.name, id: app.bundleID, role: element.role, name: element.name, ctx: element.ctx,
                            box: box, click: [round4(at.x), round4(at.y)], active: element.active)
    }

    static func round4(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }
}

/// One question at a time; of those that wait, only the newest is kept.
struct NewestWins<Item> {
    private(set) var busy = false
    private var waiting: Item?

    /// The item to start now, if any.
    mutating func offer(_ item: Item) -> Item? {
        guard busy else { busy = true; return item }
        waiting = item
        return nil
    }

    /// The running one is done: the next to start.
    mutating func finished() -> Item? {
        let next = waiting
        waiting = nil
        busy = next != nil
        return next
    }
}

/// `idle` on after `after` seconds without the tester's mouse or keys, off at the first one. Host-clock seconds.
struct IdleTracker: Equatable {
    var after = ActivityRules.idleSeconds
    private(set) var idle = false
    private var last: Double

    init(now: Double, after: Double = ActivityRules.idleSeconds) { last = now; self.after = after }

    /// The time `idle` ended, if this input ended it.
    mutating func input(at t: Double) -> Double? {
        last = max(last, t)
        guard idle else { return nil }
        idle = false
        return t
    }

    /// The time `idle` began, if it just did.
    mutating func tick(now: Double) -> Double? {
        guard !idle, now - last >= after else { return nil }
        idle = true
        return last + after
    }
}
