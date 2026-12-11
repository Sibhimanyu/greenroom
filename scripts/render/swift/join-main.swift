// Off-screen render of Home's action row with "Join a meeting" and the Join panel in its states.
// Sample values only (a made-up meeting number); nothing calls Zoom.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

/// Home's row as HomeView lays it out: the Start capsule, then the quiet action (496pt column).
struct ActionRow: View {
    var joinDisabled = false
    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "play.fill")
                Text("Start Meeting")
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(Capsule().fill(Brand.buttonFill))
            HomeJoinAction(height: 32, disabled: joinDisabled) {}
        }
        .frame(width: 496)
        .padding(24)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct PanelCase: View {
    @State var link: String
    @State var passcode = ""
    var body: some View {
        JoinMeetingContent(link: $link, passcode: $passcode, onCancel: {}, onJoin: {})
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func shoot<V: View>(_ v: V, _ file: String, dark: Bool) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: v)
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
    shoot(ActionRow(), "home-action-\(tag)", dark: dark)
    shoot(ActionRow(joinDisabled: true), "home-action-live-\(tag)", dark: dark)
    shoot(PanelCase(link: ""), "sheet-empty-\(tag)", dark: dark)
    shoot(PanelCase(link: "hello there"), "sheet-bad-link-\(tag)", dark: dark)
    shoot(PanelCase(link: "812 3456 7890"), "sheet-number-\(tag)", dark: dark)
    shoot(PanelCase(link: "https://example.zoom.us/j/81234567890?pwd=sample"), "sheet-link-\(tag)", dark: dark)
}
