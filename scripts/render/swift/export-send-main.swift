// Off-screen render of the Export sheet's "Send the render to the session" switch. Sample values only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

struct Demo: View {
    var offer: String?
    var sendOn = false
    @State private var name = "Intro to cells, week 3 (edited)"
    @State private var choice: SaveFor? = .sharing
    @State private var format: ExportFormat = .mp4
    @State private var size: ExportQuality = .fullHD
    @State private var byHand = false
    @State private var send = false
    var body: some View {
        ExportOptionsContent(length: "40:07", name: $name, choice: $choice, format: $format, size: $size,
                             estimate: "1.1 GB", byHand: $byHand, sendOffer: offer,
                             sendToSession: Binding(get: { sendOn || send }, set: { send = $0 }))
    }
}

func save<V: View>(_ view: V, _ dark: Bool, _ name: String) {
    let size = NSSize(width: 430, height: 470)
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

MainActor.assumeIsolated {
    for dark in [false, true] {
        let s = dark ? "dark" : "light"
        save(Demo(offer: nil), dark, "export-1-no-offer-\(s)")
        save(Demo(offer: "Intro to cells, week 3"), dark, "export-2-switch-off-\(s)")
        save(Demo(offer: "Intro to cells, week 3", sendOn: true), dark, "export-3-switch-on-\(s)")
    }
}
