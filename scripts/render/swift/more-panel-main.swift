// Off-screen render of Home's More pop-out (scripts/render/more-panel.sh), light and dark. The real view.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

func shoot<V: View>(_ v: V, _ file: String, dark: Bool) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 500, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor)))
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil)
    spin(0.8)
    let fit = host.fittingSize
    win.setContentSize(fit); spin(0.4); host.layoutSubtreeIfNeeded()
    let b = host.bounds
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = b.size
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    print("wrote \(file) \(Int(b.width))x\(Int(b.height))")
    win.orderOut(nil)
}

for dark in [false, true] {
    shoot(HomeMorePanel(openTab: { _ in }, setupGuide: {}, allSettings: {}), dark ? "more-dark" : "more-light", dark: dark)
}
