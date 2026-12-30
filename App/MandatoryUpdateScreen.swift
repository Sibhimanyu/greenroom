import AppKit
import SwiftUI

/// A separate window keeps the update prompt available even when the main window was closed.
@MainActor
final class MandatoryUpdateScreen {
    static let shared = MandatoryUpdateScreen()
    private var window: NSWindow?
    private var monitor: Any?
    private var update: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var existingWindows = Set<Int>()
    private var checking = false
    private var allowingUpdaterWindows = false
    var isBlocking: Bool { window != nil }

    func start(update: @escaping () -> Void) {
        guard observers.isEmpty else { return }
        self.update = update
        observers.append(NotificationCenter.default.addObserver(forName: MandatoryUpdateRules.required, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.show() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.recheck() }
        })
    }

    private func show() {
        guard window == nil else { window?.makeKeyAndOrderFront(nil); return }
        existingWindows = Set(NSApp.windows.map(\.windowNumber))
        let frame = NSApp.mainWindow?.frame ?? NSRect(x: 0, y: 0, width: 760, height: 500)
        let panel = NSPanel(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Greenroom"
        panel.level = .modalPanel
        panel.isReleasedWhenClosed = false
        RoomsWindows.add(panel, .everyday)
        panel.contentView = NSHostingView(rootView: MandatoryUpdateView(update: { [weak self] in
            guard let self else { return }
            // Sparkle's own new windows remain usable while all existing app windows stay blocked.
            self.allowingUpdaterWindows = true
            self.window?.level = .normal
            self.update?()
        }, quit: { NSApp.terminate(nil) }))
        window = panel
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { [weak self, weak panel] event in
            guard let self, let panel, self.window != nil else { return event }
            if event.window === panel { return event }
            if self.allowingUpdaterWindows, let number = event.window?.windowNumber, !self.existingWindows.contains(number) { return event }
            return nil
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func recheck() async {
        guard window != nil, !checking, let url = URL(string: QuestionsRules.serviceOrigin + "/api/mac-version") else { return }
        checking = true
        defer { checking = false }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        window?.close(); window = nil
        allowingUpdaterWindows = false
    }
}

private struct MandatoryUpdateView: View {
    let update: () -> Void
    let quit: () -> Void
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "arrow.down.app").font(.system(size: 42)).foregroundStyle(Brand.green)
            Text("Update Greenroom to continue").font(.title.bold())
            Text("Install the latest version to keep using Greenroom.").foregroundStyle(.secondary)
            HStack {
                Button("Quit", action: quit)
                Button("Update", action: update).buttonStyle(.borderedProminent)
            }.padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}
