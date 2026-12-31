// Rooms Sample (scripts/rooms-sample.sh): the rooms screens on sample data, with no engine in it, so it can
// open no camera, call or network and reads nobody's data. Click through it, or with `--shots <folder>` it
// draws every state in a real window, takes no focus, saves the pictures and quits.
import AppKit
import SwiftUI

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let arguments = CommandLine.arguments
    let shots: URL? = arguments.firstIndex(of: "--shots").flatMap { i in
        i + 1 < arguments.count ? URL(fileURLWithPath: arguments[i + 1], isDirectory: true) : nil
    }
    app.setActivationPolicy(shots == nil ? .regular : .accessory)
    let delegate = Delegate()
    app.delegate = delegate

    let store = SampleRoomStore()
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: RoomsLayout.window),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
    window.title = "Rooms Sample"
    window.appearance = NSAppearance(named: .aqua)   // the app's root says this to SwiftUI
    window.isReleasedWhenClosed = false
    RoomsOpening.shared.animates = shots == nil
    let host = NSHostingView(rootView: RoomsScreen(store: store)
        .roomsOpeningOverlay()
        .environment(\.roomsPerson, NSFullUserName())
        .ignoresSafeArea()
        // The app's own window setup (its title bar), so a picture here shows what the app shows.
        .background(RoomsWindowChrome())
        // A picture of the window cannot show glass, nor the window's own buttons.
        .environment(\.roomsSolid, shots != nil)
        .environment(\.roomsWindowDots, false))
    host.sizingOptions = []
    window.contentView = host
    window.setContentSize(RoomsLayout.window)
    window.contentMinSize = RoomsLayout.smallestWindow
    window.center()

    let menu = NSMenu()
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "Quit Rooms Sample", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let item = NSMenuItem()
    item.submenu = appMenu
    menu.addItem(item)
    app.mainMenu = menu

    if let shots {
        window.orderFrontRegardless()     // fully visible, and no focus taken
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
                var count = 0
                for name in SampleState.names {
                    store.show(name)
                    for dark in [false, true] {
                        window.appearance = NSAppearance(named: dark || store.prefersDark ? .darkAqua : .aqua)
                        try await Task.sleep(nanoseconds: 450_000_000)
                        host.layoutSubtreeIfNeeded()
                        // The whole window, title bar and buttons included: a system strip over the page would show.
                        let frame = host.superview ?? host
                        guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { exit(1) }
                        frame.cacheDisplay(in: frame.bounds, to: rep)
                        guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
                        try png.write(to: shots.appendingPathComponent(name + (dark ? "-dark" : "") + ".png"))
                        count += 1
                    }
                }
                print("Rooms Sample: \(count) pictures written to \(shots.path)")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
    } else {
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
    }
    app.run()
}
