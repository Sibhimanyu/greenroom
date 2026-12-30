//
//  HelperActivityProbe.swift
//
//  The real `ActivityProbe`: NSWorkspace for the app in front, the window list (numbers, owners and rectangles only,
//  no titles, so no Screen Recording is needed for it) and the Accessibility API for what was clicked.
//
//  Nothing is changed in the apps asked: `AXManualAccessibility` / `AXEnhancedUserInterface` are NOT set, because apps
//  that see them behave differently in front of the tester (editors switch to a screen-reader mode, windows stop
//  animating). Electron and Chromium apps whose tree is off therefore answer with their window or a group and no name.
//
//  Needs a window server and Accessibility: untested by the build.
//
import AppKit
import ApplicationServices

final class RealActivityProbe: ActivityProbe {
    let ownPID = getpid()
    private var observer: NSObjectProtocol?

    var canAsk: Bool { AXIsProcessTrusted() }

    func frontApp() -> FrontApp? { NSWorkspace.shared.frontmostApplication.map(Self.describe) }

    private static func describe(_ app: NSRunningApplication) -> FrontApp {
        FrontApp(pid: app.processIdentifier, name: app.localizedName ?? "", bundleID: app.bundleIdentifier ?? "")
    }

    func watchFrontApp(_ handler: ((FrontApp) -> Void)?) {
        let center = NSWorkspace.shared.notificationCenter
        if let observer { center.removeObserver(observer) }
        observer = handler.map { handler in
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { note in
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { handler(Self.describe(app)) }
            }
        }
    }

    func snapshot() -> WindowSnapshot {
        WindowSnapshot(front: NSWorkspace.shared.frontmostApplication?.processIdentifier, windows: Self.windows())
    }

    /// Front to back: numbers, owners and rectangles only.
    static func windows() -> [ScreenWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info -> ScreenWindow? in
            guard let id = info[kCGWindowNumber as String] as? UInt32, let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: dictionary),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return ScreenWindow(id: id, pid: pid, layer: info[kCGWindowLayer as String] as? Int ?? 0, bounds: bounds)
        }
    }

    func element(at point: CGPoint, in snapshot: WindowSnapshot, seconds: Double) -> ElementAnswer? {
        let ax = AXAsk(until: ProcessInfo.processInfo.systemUptime + seconds)
        defer { ax.restoreTimeout() }
        // What macOS itself has under the point. Should that be the helper's own overlay, ask the app behind it.
        var hit = ax.hit(ax.systemWide, at: point)
        if hit == nil || hit.map({ ax.pid(of: $0) }) == ownPID {
            let behind = snapshot.window(at: point, excluding: ownPID)?.pid ?? snapshot.front
            hit = behind.flatMap { ax.hit(AXUIElementCreateApplication($0), at: point) }
        }
        guard let hit else { return nil }
        // The app at the top of the tree, not the process that drew the element (web content has its own).
        var top = hit
        for _ in 0..<32 { guard let up = ax.parent(top) else { break }; top = up }
        let pid = ax.pid(of: top)
        guard pid > 0, pid != ownPID, let running = NSRunningApplication(processIdentifier: pid), !ax.expired else { return nil }
        let element = ElementRules.describe(AXNode(element: hit, ax: ax), bundleID: running.bundleIdentifier ?? "") { ax.windowTitles(of: pid) }
        guard !ax.expired else { return nil }     // a half-read element is not reported
        return ElementAnswer(app: Self.describe(running), element: element)
    }
}

/// The calls of one question, all inside one deadline.
private final class AXAsk {
    let until: Double
    let systemWide = AXUIElementCreateSystemWide()
    private(set) var expired = false

    init(until: Double) { self.until = until }

    /// On the system-wide element the timeout is this process's; 0 puts the default back.
    func restoreTimeout() { AXUIElementSetMessagingTimeout(systemWide, 0) }

    private func inTime() -> Bool {
        let left = until - ProcessInfo.processInfo.systemUptime
        guard left > 0.001 else { expired = true; return false }
        AXUIElementSetMessagingTimeout(systemWide, Float(left))
        return true
    }

    func hit(_ root: AXUIElement, at point: CGPoint) -> AXUIElement? {
        var out: AXUIElement?
        guard inTime(), AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &out) == .success else { return nil }
        return out
    }

    func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var out: CFTypeRef?
        guard inTime(), AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success else { return nil }
        return out
    }

    func string(_ element: AXUIElement, _ name: String) -> String? { value(element, name) as? String }

    func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = value(element, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] { value(element, name) as? [AXUIElement] ?? [] }

    func parent(_ e: AXUIElement) -> AXUIElement? { element(e, kAXParentAttribute) }

    func pid(of element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : 0
    }

    func windowTitles(of pid: pid_t) -> [String] {
        elements(AXUIElementCreateApplication(pid), kAXWindowsAttribute).compactMap { string($0, kAXTitleAttribute) }
    }
}

/// Reads only what `AccessibleNode` names; never a value, but for the static text that labels something.
private struct AXNode: AccessibleNode {
    let element: AXUIElement
    let ax: AXAsk

    var role: String? { ax.string(element, kAXRoleAttribute) }
    var subrole: String? { ax.string(element, kAXSubroleAttribute) }
    var identifier: String? { ax.string(element, kAXIdentifierAttribute) }
    var title: String? { ax.string(element, kAXTitleAttribute) }
    var label: String? { ax.string(element, kAXDescriptionAttribute) }
    var titleElementText: String? {
        guard let title = ax.element(element, kAXTitleUIElementAttribute), ax.string(title, kAXRoleAttribute) == kAXStaticTextRole else { return nil }
        return ax.string(title, kAXValueAttribute)
    }
    var enabled: Bool? { ax.value(element, kAXEnabledAttribute) as? Bool }
    var frame: CGRect? {
        guard let p = ax.value(element, kAXPositionAttribute), let s = ax.value(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
    var parent: AccessibleNode? { ax.parent(element).map { AXNode(element: $0, ax: ax) } }
    var hasCloseButton: Bool {
        ax.elements(element, kAXChildrenAttribute).prefix(8).contains { ax.string($0, kAXRoleAttribute) == kAXButtonRole }
    }
}
