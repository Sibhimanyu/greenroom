// Off-screen render of the scan-to-join sheet: sample values only (a made-up address and code).
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func shoot<V: View>(_ v: V, _ file: String, dark: Bool) {
    // A sheet's own surface: the window background.
    let framed = v.background(Color(nsColor: .windowBackgroundColor))
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 740, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: framed)
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil)
    spin(0.8)
    win.setContentSize(host.fittingSize); spin(0.6); host.layoutSubtreeIfNeeded()
    win.setContentSize(host.fittingSize); spin(0.3)
    let b = host.bounds
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = b.size
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    print("wrote \(file) \(Int(b.width))x\(Int(b.height))")
    win.orderOut(nil)
}

for dark in [false, true] {
    let tag = dark ? "dark" : "light"
    shoot(ScanToJoinSheet.samplePhone(), "phone-waiting-\(tag)", dark: dark)
    shoot(ScanToJoinSheet.samplePhone(status: .connected(name: "Sibhi\u{2019}s iPhone")), "phone-connected-\(tag)", dark: dark)
    shoot(ScanToJoinSheet.samplePhone(status: .problem("The Mac\u{2019}s firewall is blocking the phone. Open System Settings \u{2192} Network \u{2192} Firewall \u{2192} Options, set Greenroom to Allow incoming connections.")), "phone-problem-\(tag)", dark: dark)
    shoot(ScanToJoinSheet.sampleCoHost(), "cohost-\(tag)", dark: dark)
}
