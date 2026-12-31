// Shared by the rooms-<letter> renders: draws each sample state off screen, light and dark, at the window's
// usual and smallest sizes. ROOMS_STATES (from rooms.sh) picks the states; else the caller's own list.
import AppKit
import SwiftUI

@MainActor enum RoomsRender {
    static func run(_ states: [String], sizes: [CGSize] = [RoomsLayout.window, RoomsLayout.smallestWindow],
                    draw: (SampleRoomStore) -> AnyView) {
        _ = NSApplication.shared
        // A render is built as a release is: the Rooms switch is set for it, before anything asks.
        UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
        NSApp.setActivationPolicy(.accessory)
        let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
        let asked = (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").split(separator: " ").map(String.init)
        for state in asked.isEmpty ? states : asked {
            guard SampleState.named(state) != nil else {
                FileHandle.standardError.write(Data("no sample state \(state)\n".utf8))
                exit(1)
            }
            let store = SampleRoomStore(state: state)
            for size in sizes {
                for dark in [false, true] {
                    let name = state + (dark ? "-dark" : "") + (size == RoomsLayout.window ? "" : "-small")
                    write(draw(store), size: size, dark: dark || store.prefersDark, to: out.appendingPathComponent(name + ".png"))
                }
            }
        }
    }

    static func write(_ view: AnyView, size: CGSize, dark: Bool, to url: URL) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        NSApp.appearance = appearance
        let host = NSHostingView(rootView: view
            .frame(width: size.width, height: size.height)
            .background(Brand.ground)
            .roomsBase()
            .environment(\.roomsSolid, true)
            .environment(\.roomsWindowDots, true)
            .environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        // One pixel a point, to lay beside the mockups' pictures.
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        do { try rep.representation(using: .png, properties: [:])!.write(to: url) }
        catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
    }
}
