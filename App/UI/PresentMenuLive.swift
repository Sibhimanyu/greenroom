//
//  PresentMenuLive.swift
//  Greenroom
//
//  The coordinator on one side and `PresentMenu` (pure, tested) on the other.
//  Every surface that offers Present (the control bar's Share cell, the
//  meeting window's Share button, the menu bar) calls `presentMenuEntries()`
//  when its menu opens, so the app and window lists are read then, not when the
//  surface was drawn.
//
//  Picking a target does what Home's SHARE chip does: it is one change to the Meeting
//  setup (saved into the active layout before a meeting, for this meeting during one),
//  and the setup tells the compositor, which applies it live (meeting-setup R2.5).
//  Only the display pick, which is not one of the three settings, still asks it itself.
//
import AppKit

extension CoordinatorController {

    /// The Present menu as it stands now: fresh app and window lists.
    func presentMenuEntries() -> [MenuEntry] {
        PresentMenu.entries(presentMenuState(), presentMenuActions())
    }

    func presentMenuState() -> PresentMenu.State {
        var s = PresentMenu.State()
        let target = shareTarget
        // A saved One app reads back as the whole screen, as Home's pop-out ticks it (R114.3: one reading of the target).
        s.kind = PresentMenu.Kind(rawValue: SharePopoutRules.readBack(target).kind.rawValue) ?? .display
        s.displayID = capturedDisplayChoice
        s.displays = DisplayResolver.connectedDisplays().map { .init(id: $0.id, title: $0.label) }
        var seen = Set<String>()
        s.windows = ShareTarget.windows().filter { seen.insert($0.key).inserted }.map { w in
            let base = w.title.isEmpty ? w.appName : "\(w.appName) \u{2013} \(w.title)"
            return .init(bundleID: w.bundleID, appName: w.appName, title: w.title,
                         label: base + w.placement.menuSuffix)
        }
        s.windowBundleID = target.appBundleID
        s.windowTitle = target.windowTitle
        s.zoomEndedIt = ownShareStatus.needsShareAgain
        s.delivery = ShareDeliveryRules.menuOffers(shareDeliveryState) ? shareDeliveryInUse : nil
        return s
    }

    func presentMenuActions() -> PresentMenu.Actions {
        var a = PresentMenu.Actions()
        a.pickKind = { [weak self] kind in
            guard let self, let k = ShareTarget.Kind(rawValue: kind.rawValue) else { return }
            var target = self.shareTarget
            target.kind = k
            self.shareTarget = target
        }
        a.setShared = { [weak self] on in
            guard let self else { return }
            if on, self.ownShareStatus.needsShareAgain { self.shareAgainAfterZoomEnded(); return }
            self.shareTarget = SharePopoutRules.settingShared(on, in: self.shareTarget)
        }
        a.pickDisplay = { [weak self] id in
            guard let self else { return }
            self.screenCaptureDisplayUUID = id
            var target = self.shareTarget
            target.kind = .display
            self.shareTarget = target
            // The display is not one of the three settings: the picture is asked for it here.
            self.requestShapeApply(rebuild: true)
        }
        a.pickWindow = { [weak self] w in
            guard let self else { return }
            var target = self.shareTarget
            target.kind = .window
            target.appBundleID = w.bundleID
            target.appName = w.appName
            target.windowTitle = w.title
            self.shareTarget = target
            self.bringSharedWindowForward(bundleID: w.bundleID, title: w.title)
        }
        // R69.4 applies it live: the pipeline sees the changed choice and swaps the video channel and the Zoom share.
        a.pickDelivery = { [weak self] d in self?.chooseShareDelivery(d) }
        return a
    }

    /// A window picked to share comes to the front, and macOS takes the person
    /// to the desktop (or full-screen space) it is on, so what the class sees
    /// is what they see (owner, 2026-11-16). The window is raised by its ID
    /// with Accessibility; without it, its app comes forward.
    func bringSharedWindowForward(_ window: ShareTarget.Window) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: window.bundleID).first,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        AppWindowManager.bringForward(app, windowID: window.id)
    }

    /// The same, from a menu that knows the window by app and title only.
    func bringSharedWindowForward(bundleID: String, title: String) {
        let key = ShareTarget.windowKey(bundleID: bundleID, title: title)
        guard let window = ShareTarget.windows().first(where: { $0.key == key }) else { return }
        bringSharedWindowForward(window)
    }
}
