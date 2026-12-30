//
//  LabNewbieDesktop.swift
//
//  What Newbie on This Mac (R54) asks of macOS, behind a protocol so that tests use a pretend desktop. The real one
//  lists apps and windows (owners and frames, never titles), brings an app to the front, hides and shows Lab and
//  watches the person's mouse. It needs no permission of Lab's own.
//
import AppKit

@MainActor
protocol LabNewbieDesktop: AnyObject {
    /// Running apps with windows of their own, without Lab, by name.
    func apps() -> [LabNewbieApp]
    func isRunning(_ app: LabNewbieApp) -> Bool
    var frontPID: Int32? { get }
    var ownPID: Int32 { get }
    /// On screen, front to back.
    func windows() -> [LabDesktopWindow]
    var screen: LabDesktopScreen { get }
    /// Brings the app to the front. `again`: asking nicely did not work, so it is opened through macOS.
    func activate(_ app: LabNewbieApp, again: Bool)
    func hideLab()
    func showLab()
    /// Since a key was last pressed on this Mac's keyboard.
    var secondsSinceKey: Double { get }
    /// Mouse moves, clicks and scrolls meant for other apps.
    func watchInput(_ handler: @escaping (LabPersonInput) -> Void)
    func stopWatching()
}

@MainActor
final class LabNewbieRealDesktop: LabNewbieDesktop {
    static let labBundlePrefix = "com.sibhimanyu.greenroom.lab"
    private var monitors: [Any] = []

    var ownPID: Int32 { ProcessInfo.processInfo.processIdentifier }

    func apps() -> [LabNewbieApp] {
        NSWorkspace.shared.runningApplications
            .filter {
                $0.activationPolicy == .regular && $0.processIdentifier != ownPID && !$0.isTerminated
                    && $0.bundleIdentifier?.hasPrefix(Self.labBundlePrefix) != true
                    && LabNewbieSafety.mayOffer($0.bundleIdentifier)
            }
            .map { LabNewbieApp(name: $0.localizedName ?? $0.bundleIdentifier ?? "App", bundleID: $0.bundleIdentifier, pid: $0.processIdentifier) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func running(_ app: LabNewbieApp) -> NSRunningApplication? {
        guard let found = NSRunningApplication(processIdentifier: app.pid), !found.isTerminated, found.bundleIdentifier == app.bundleID
        else { return nil }
        return found
    }

    func isRunning(_ app: LabNewbieApp) -> Bool { running(app) != nil }

    var frontPID: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    func windows() -> [LabDesktopWindow] {
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        var ids: [Int32: String?] = [:]
        return list.compactMap { w in
            guard let number = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int32,
                  let box = w[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: box)
            else { return nil }
            if ids[pid] == nil { ids[pid] = .some(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier) }
            return LabDesktopWindow(number: number, pid: pid, owner: w[kCGWindowOwnerName as String] as? String ?? "",
                                    bundleID: ids[pid] ?? nil, layer: w[kCGWindowLayer as String] as? Int ?? 0, bounds: bounds,
                                    alpha: w[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    /// The main display, which is the one This Mac's helper captures (no display choice there).
    var screen: LabDesktopScreen {
        let display = CGDisplayBounds(CGMainDisplayID())
        var visible = display
        // AppKit counts from the bottom of the primary screen, CoreGraphics from its top.
        if let primary = NSScreen.screens.first {
            let v = primary.visibleFrame
            visible = CGRect(x: v.minX, y: primary.frame.maxY - v.maxY, width: v.width, height: v.height)
        }
        return LabDesktopScreen(display: display, visible: visible, cursorLayer: Int(CGWindowLevelForKey(.cursorWindow)))
    }

    func activate(_ app: LabNewbieApp, again: Bool) {
        guard let found = running(app) else { return }
        if again, let url = found.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        } else {
            NSApp.yieldActivation(to: found)
            found.activate()
        }
    }

    func hideLab() { NSApp.hide(nil) }

    func showLab() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    var secondsSinceKey: Double { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) }

    func watchInput(_ handler: @escaping (LabPersonInput) -> Void) {
        stopWatching()
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .rightMouseDown,
                                           .otherMouseDown, .scrollWheel]
        // Global: only events on their way to other apps, so presses on Lab's card never arrive here.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
            let kind: LabPersonInput.Kind
            switch event.type {
            case .scrollWheel: kind = .scroll
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: kind = .click
            default: kind = .move
            }
            let cg = event.cgEvent
            let input = LabPersonInput(kind: kind, location: cg?.location ?? .zero,
                                       marker: cg?.getIntegerValueField(.eventSourceUserData) ?? 0,
                                       ms: Int(event.timestamp * 1000))
            MainActor.assumeIsolated { handler(input) }
        }) { monitors.append(monitor) }
    }

    func stopWatching() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}
