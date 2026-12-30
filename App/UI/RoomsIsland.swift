//
//  RoomsIsland.swift
//
//  With the rooms interface on, the island's messages are drawn as a rooms card. The queue,
//  its timers and its answers stay in NotchStatusController.
//

import SwiftUI
import AppKit

struct RoomsIslandView: View {
    @ObservedObject var model: NotchStatusModel

    var body: some View {
        let words = RoomsIslandWords.from(model.content)
        VStack(spacing: 0) {
            if let words {
                RoomsNoticeCard(title: words.title, detail: words.detail, symbol: words.symbol,
                                warns: words.warns, buttons: words.choices.map(\.label)) { index in
                    press(words.choices[index].press)
                }
                .opacity(model.shown ? 1 : 0)
                .offset(y: model.shown || model.reduceMotion ? 0 : -12)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, RoomsSpace.x3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func press(_ press: RoomsIslandWords.Press) {
        switch press {
        case .cancelStart: model.onCancelStart?()
        case .retry: model.onAction?()
        case .close: model.onDismiss?()
        case .cancelCountdown: model.onCancelCountdown?()
        case .upload(let id): model.onUpload?(id)
        case .notNow(let id): model.onNotNow?(id)
        case .promptCancel(let id): model.onPromptCancel?(id)
        case .promptAlso(let id): model.onPromptAlso?(id)
        case .open(let id): model.onToastTap?(id)
        }
    }
}

/// Hangs the rooms menu below the menu bar icon, without bringing Greenroom forward.
@MainActor
enum RoomsStatusPanel {
    private static var panel: NSPanel?
    private static var monitors: [Any] = []

    static func toggle(below button: NSStatusBarButton, rows: [RoomsStatusRules.Row],
                       run: @escaping (RoomsStatusRules.Row) -> Void) {
        if panel != nil { return close() }
        guard let window = button.window else { return }
        let card = RoomsStatusCard(rows: rows.map { ($0.title, $0.icon) }) { index in
            close()
            run(rows[index])
        }
        let host = NSHostingView(rootView: card.padding(RoomsSpace.x6))
        let size = host.fittingSize
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = window.screen?.visibleFrame ?? .zero
        let x = min(max(anchor.midX - size.width / 2, visible.minX), visible.maxX - size.width)
        let made = RoomsWindows.make(RoomsPressPanel.self, .menuCard, contentRect: CGRect(x: x, y: anchor.minY - size.height + RoomsSpace.x4, width: size.width, height: size.height),
                                     styleMask: [.borderless, .nonactivatingPanel])
        made.title = "Rooms menu"
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = false
        made.contentView = host
        panel = made
        made.orderFrontRegardless()
        // The person opened a menu: it takes the keyboard, without bringing Greenroom forward, and Escape closes it.
        made.needsKeys("menu", true)
        if let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            guard event.keyCode == 53, event.window === panel else { return event }
            MainActor.assumeIsolated { close() }
            return nil
        }) { monitors.append(escape) }
        // A press anywhere else closes it.
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            MainActor.assumeIsolated { close() }
        }) { monitors.append(outside) }
        if let inside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { event in
            if event.window !== panel { close() }
            // The icon's own click has already closed the menu; letting it through would reopen it.
            return event.window === button.window ? nil : event
        }) { monitors.append(inside) }
    }

    static func close() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        panel?.orderOut(nil)
        panel = nil
    }
}
