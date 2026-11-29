//
//  WindowSeenReader.swift
//  Greenroom
//
//  Tells SwiftUI whether the window hosting a view is actually seen by the person
//  (`HomePreviewRules.windowSeen`). onDisappear does not fire when a window is
//  covered, minimised, on another Space or its app hidden; these notifications do.
//
import AppKit
import SwiftUI

struct WindowSeenReader: NSViewRepresentable {
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Probe {
        let v = Probe()
        v.onChange = onChange
        return v
    }

    func updateNSView(_ v: Probe, context: Context) { v.onChange = onChange }

    final class Probe: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private var tokens: [NSObjectProtocol] = []
        /// Registered on NSWorkspace's own centre, so it must be removed there.
        private var spaceToken: NSObjectProtocol?
        private var last: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeObservers()
            guard let window else { return }
            let nc = NotificationCenter.default
            let names: [Notification.Name] = [
                NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification, NSWindow.didChangeScreenNotification,
            ]
            for name in names {
                tokens.append(nc.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
            }
            for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                tokens.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
            }
            spaceToken = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        private func report() {
            guard let window else { return }
            let seen = HomePreviewRules.windowSeen(
                isVisible: window.isVisible, isMiniaturized: window.isMiniaturized,
                occlusionVisible: window.occlusionState.contains(.visible),
                onActiveSpace: window.isOnActiveSpace, appHidden: NSApp.isHidden)
            guard seen != last else { return }
            last = seen
            onChange(seen)
        }

        private func removeObservers() {
            tokens.forEach { NotificationCenter.default.removeObserver($0) }
            tokens = []
            if let spaceToken { NSWorkspace.shared.notificationCenter.removeObserver(spaceToken) }
            spaceToken = nil
        }

        deinit {
            tokens.forEach { NotificationCenter.default.removeObserver($0) }
            if let spaceToken { NSWorkspace.shared.notificationCenter.removeObserver(spaceToken) }
        }
    }
}
