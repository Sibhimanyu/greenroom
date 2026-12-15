//
//  StageConsoleWindow.swift
//  Greenroom
//
//  The Stage console's window (docs/specs/stage-mode.md S10.7): one titled, resizable, non-activating panel (the shape of
//  the meeting window's: dark, full-size content) on the Mac's main display, its frame remembered. It is never in the
//  recording: Greenroom's own capture leaves the whole app out by filter, and `sharingType = .none` keeps other apps'
//  recorders from seeing it too. `RecordingChrome` shows and hides it from the take's state (`StageConsoleRules.surface`);
//  closing it with the window button tells `RecordingChrome`, which brings the pill back.
//
import AppKit
import SwiftUI

@MainActor
final class StageConsoleController {
    private static let frameKey = "stageConsole.frame"

    private var panel: NSPanel?
    private var observers: [NSObjectProtocol] = []
    private var closingByCode = false
    private weak var coordinator: CoordinatorController?

    /// The person closed the window with its own button (not the take ending).
    var onClosedByPerson: () -> Void = {}

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        let panel = self.panel ?? makePanel(coordinator: coordinator)
        guard !panel.isVisible else { return }
        let areas = NSScreen.screens.map(\.visibleFrame)
        let main = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let saved = UserDefaults.standard.string(forKey: Self.frameKey).map(NSRectFromString)
        panel.setFrame(StageConsoleRules.frame(saved: saved, main: main, displays: areas), display: true)
        coordinator.setProgramViewer(.console, present: true)
        panel.orderFrontRegardless()
    }

    /// The take ended, or the pill took over: out of sight, picture released.
    func hide() {
        guard let panel else { return }
        coordinator?.setProgramViewer(.console, present: false)
        if panel.isVisible { closingByCode = true; panel.close(); closingByCode = false }
    }

    func bringForward() { panel?.orderFrontRegardless() }

    private func makePanel(coordinator: CoordinatorController) -> NSPanel {
        let created = ConsolePanel(contentRect: NSRect(origin: .zero, size: StageConsoleRules.defaultSize),
                                   styleMask: [.titled, .closable, .resizable, .miniaturizable, .nonactivatingPanel, .fullSizeContentView],
                                   backing: .buffered, defer: false)
        created.title = StageConsoleRules.consoleTitle
        created.isReleasedWhenClosed = false
        created.hidesOnDeactivate = false
        created.appearance = NSAppearance(named: .darkAqua)
        created.titlebarAppearsTransparent = true
        created.titleVisibility = .hidden
        created.level = .normal
        created.animationBehavior = .none   // opens in place: Home's hand-off is the only motion
        created.collectionBehavior = [.managed, .fullScreenAuxiliary]
        created.minSize = StageConsoleRules.minSize
        created.sharingType = .none
        created.allowsToolTipsWhenApplicationIsInactive = true
        let host = NSHostingView(rootView: StageConsoleLive(coordinator: coordinator).tint(Brand.green))
        // The window's size is the person's; the content follows it, never the other way round.
        host.sizingOptions = []
        created.contentView = host
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: created, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.closingByCode else { return }
                self.coordinator?.setProgramViewer(.console, present: false)
                self.onClosedByPerson()
            }
        })
        for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: created, queue: .main) { [weak created] _ in
                MainActor.assumeIsolated {
                    guard let created, created.isVisible else { return }
                    UserDefaults.standard.set(NSStringFromRect(created.frame), forKey: Self.frameKey)
                }
            })
        }
        panel = created
        return created
    }

    private final class ConsolePanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
}
