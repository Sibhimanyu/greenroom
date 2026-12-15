//
//  ExitAskPanel.swift
//  Greenroom
//
//  The countdown question (Keep / confirm, draining fill) as a small floating glass card, for when no surface of the
//  session is up to draw it in place: Quit, or a shortcut, the menu bar or a co-host ending something while the
//  console or bar is away (`EndAskRules.placement`). The same `EndConfirmButtons` as every other surface; the question's
//  life (timeout, Esc, a click elsewhere) is `ExitAsker`'s, so this only draws and forwards the two answers.
//
import AppKit
import SwiftUI

struct ExitAskCard: View {
    @ObservedObject var coordinator: CoordinatorController

    var body: some View {
        HStack(spacing: 12) {
            Text(coordinator.exitAskTitle)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            if let alt = coordinator.exitAskAlternative {
                Button(action: { coordinator.shrinkFromExitAsk() }) {
                    Text(alt)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .help("Shrink the meeting window to the control bar. The meeting keeps going.")
            }
            EndConfirmButtons(keep: coordinator.exitAskKeep, confirm: coordinator.exitAskConfirm,
                              detail: coordinator.exitAskDetail, startedAt: coordinator.exitAskStartedAt,
                              timeout: coordinator.exitAskTimeout, height: 30,
                              onKeep: { coordinator.disarmExit() },
                              onConfirm: { coordinator.confirmExitAsk() })
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .greenroomGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(coordinator.exitAskTitle)
    }
}

@MainActor
final class ExitAskPanelController {
    static let shared = ExitAskPanelController()
    private var panel: NSPanel?

    func show(coordinator: CoordinatorController) {
        let host: NSHostingView<ExitAskCard>
        if let existing = panel?.contentView as? NSHostingView<ExitAskCard> {
            host = existing
        } else {
            host = NSHostingView(rootView: ExitAskCard(coordinator: coordinator))
            let made = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            made.isReleasedWhenClosed = false
            made.level = .statusBar
            made.isOpaque = false
            made.backgroundColor = .clear
            made.hasShadow = true
            made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            made.contentView = host
            panel = made
        }
        guard let panel else { return }
        let size = host.fittingSize
        panel.setFrame(NSRect(origin: origin(for: size), size: size), display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    /// Near the control bar when there is one, else centred under the menu bar where the island sits.
    private func origin(for size: NSSize) -> NSPoint {
        if let bar = MeetingControlBarController.currentFrame {
            let screen = NSScreen.screens.first { $0.frame.intersects(bar) } ?? NSScreen.main
            let area = screen?.visibleFrame ?? bar
            let x = min(max(bar.midX - size.width / 2, area.minX + 8), area.maxX - size.width - 8)
            let above = bar.maxY + 10
            let y = above + size.height <= area.maxY ? above : bar.minY - size.height - 10
            return NSPoint(x: x, y: y)
        }
        let screen = DisplayResolver.mainDisplayScreen() ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        return NSPoint(x: area.midX - size.width / 2, y: area.maxY - size.height - 24)
    }
}
