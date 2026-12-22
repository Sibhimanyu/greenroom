//
//  LabWindowReader.swift
//
//  The NSWindow a view is in, whether it can be seen (not closed, hidden, miniaturised or wholly covered) and when it
//  closes. SwiftUI says none of these for a window.
//
import AppKit
import SwiftUI

struct LabWindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?
    var visibility: ((Bool) -> Void)?
    var willClose: (() -> Void)?

    func makeNSView(context: Context) -> Reader { Reader() }

    func updateNSView(_ view: Reader, context: Context) {
        view.visibility = visibility
        view.willClose = willClose
        view.found = { w in if window !== w { window = w } }
    }

    static func dismantleNSView(_ view: Reader, coordinator: ()) { view.stop(); view.visibility?(false) }

    final class Reader: NSView {
        var visibility: ((Bool) -> Void)?
        var willClose: (() -> Void)?
        var found: ((NSWindow) -> Void)?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { visibility?(false); return }
            DispatchQueue.main.async { [weak self] in self?.found?(window); self?.report() }
            let center = NotificationCenter.default
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in self?.report() })
            }
            observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.visibility?(false)
                self?.willClose?()
            })
        }

        private func report() {
            guard let window else { return }
            visibility?(window.occlusionState.contains(.visible) && !window.isMiniaturized)
        }

        func stop() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
        }
    }
}
