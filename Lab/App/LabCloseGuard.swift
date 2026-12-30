//
//  LabCloseGuard.swift
//
//  Close can be held to ask a question first: the window's close button and ⌘W go through `windowShouldClose`, which
//  SwiftUI does not offer. The window keeps its own delegate for everything else. And Skydive's question.
//
import AppKit
import SwiftUI

struct LabCloseGuard: NSViewRepresentable {
    /// True: do not close, ask.
    let blocked: () -> Bool
    let ask: () -> Void

    func makeNSView(context: Context) -> Holder { Holder() }

    func updateNSView(_ view: Holder, context: Context) {
        view.guarding.blocked = blocked
        view.guarding.ask = ask
        view.install()
    }

    static func dismantleNSView(_ view: Holder, coordinator: ()) { view.remove() }

    final class Holder: NSView {
        let guarding = LabCloseGuardDelegate()
        private weak var guarded: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // After SwiftUI has set the window's delegate.
            DispatchQueue.main.async { [weak self] in self?.install() }
        }

        func install() {
            guard let window, window.delegate !== guarding else { return }
            guarding.original = window.delegate
            window.delegate = guarding
            guarded = window
        }

        func remove() {
            if let guarded, guarded.delegate === guarding { guarded.delegate = guarding.original }
            guarded = nil
        }
    }
}

final class LabCloseGuardDelegate: NSObject, NSWindowDelegate {
    weak var original: NSWindowDelegate?
    var blocked: () -> Bool = { false }
    var ask: () -> Void = {}

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if blocked() { ask(); return false }
        return original?.windowShouldClose?(sender) ?? true
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? { original }
}

struct LabSkydiveCloseDialog: View {
    let machine: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        LabAskDialog(title: "Skydive is still running on \(machine).", message: "Closing stops it.",
                     confirm: "Stop and Close", destructive: true, cancel: cancel, action: confirm)
    }
}
