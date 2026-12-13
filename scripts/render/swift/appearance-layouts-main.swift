// Off-screen render of Settings -> Workspaces in light and dark (scripts/render/appearance.sh). Sample data only: no app launch,
// no camera, no screen capture. The accessory activation policy never takes focus.
import SwiftUI
import AppKit

struct Case {
    let file: String
    let starter: String
    let twoDisplays: Bool
    let select: (LayoutTemplate) -> UUID?
    let slot: LayoutSlot
    var addsSecond = false
    var width: CGFloat = 760
}

struct Host: View {
    @State var library: LayoutLibrary
    @State var restores = true
    @State var suggestions = true
    let c: Case
    let template: LayoutTemplate
    var body: some View { page.background(Color(nsColor: .windowBackgroundColor)) }
    @ViewBuilder var page: some View {
        let main = DisplayInfo(id: "main", displayID: 1, name: "Built-in Display", isMain: true, pixelWidth: 2880, pixelHeight: 1800)
        let second = DisplayInfo(id: "second", displayID: 2, name: "Studio Display", isMain: false, pixelWidth: 3840, pixelHeight: 2160)
        LayoutPageContent(
            library: $library, browserRestoresTabs: $restores, browserSearchSuggestions: $suggestions,
            apps: [AppInfo(bundleID: "com.apple.Safari", name: "Safari", url: nil),
                   AppInfo(bundleID: "com.apple.Notes", name: "Notes", url: nil)],
            displays: c.twoDisplays ? [main, second] : [main],
            mainSize: CGSize(width: 1440, height: 875),
            secondSize: { _ in c.twoDisplays ? CGSize(width: 1920, height: 1055) : nil },
            canMoveApps: true,
            openAccessibilitySettings: {}, showOnScreen: { _, _ in },
            opensOn: (selection: c.select(template), slot: c.slot))
        .frame(width: c.width)
    }
}

let outDir = CommandLine.arguments[1]
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let chatID: (LayoutTemplate) -> UUID? = { $0.oneDisplay.first { $0.kind.isChat }?.id }
let cases: [Case] = [
    Case(file: "layouts-tab", starter: LayoutLibrary.rajMode, twoDisplays: true, select: { _ in nil }, slot: .main),
    Case(file: "layouts-chat", starter: LayoutLibrary.rajMode, twoDisplays: true, select: chatID, slot: .main),
]

func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

for dark in [false, true] { for c in cases {
    var lib = LayoutLibrary(templates: LayoutLibrary.starters())
    let t = lib.templates.first { $0.starter == c.starter }!
    lib.select(t.id)
    if c.addsSecond {
        var h = t; h.addSecondDisplay(); lib.update(h)
    }
    if c.file == "7-hidden" {   // a piece that starts hidden, and the camera as Only me
        var h = t
        for i in h.oneDisplay.indices where h.oneDisplay[i].kind.view != nil { h.oneDisplay[i].kind = .view(h.oneDisplay[i].kind.view!, startsHidden: true) }
        lib.update(h)
    }
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: c.width, height: 1500),
                       styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: Host(library: lib, c: c, template: t))
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil)   // laid out, never raised, never key
    spin(1.2)
    host.layoutSubtreeIfNeeded()
    let fit = host.fittingSize.height
    if fit > 200 && fit < 1500 { win.setContentSize(NSSize(width: c.width, height: fit)); spin(0.5); host.layoutSubtreeIfNeeded() }
    let b = host.bounds
    let rep = host.bitmapImageRepForCachingDisplay(in: b)!
    let scaled = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2),
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    scaled.size = b.size
    _ = rep
    host.cacheDisplay(in: b, to: scaled)
    let png = scaled.representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: "\(outDir)/\(c.file)-\(dark ? "dark" : "light")-solid.png"))
    print("wrote \(c.file) \(Int(b.width))x\(Int(b.height))")
    win.orderOut(nil)
} }
