// Off-screen render for studio-recording R69 (scripts/render/share-delivery.sh). Sample data only: no app launch, no camera,
// no footage. The real Share pop-out with the "How everyone sees it" row, and Home's preview header with its merged label.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

struct SharePanel: View {
    let sharing: Bool
    var delivery: ShareDelivery?
    var record = false
    static let start: ShareTarget = { var t = ShareTarget(); t.kind = .display; return t }()
    var body: some View {
        let share = SharePopoutRules.settingShared(sharing, in: Self.start)
        SharePopout(context: .thisMeeting, sessionMode: record ? .record : .meeting, share: share,
                    value: delivery == .inMyVideo && sharing ? ShareDeliveryRules.chipValue : ShareHintRules.tileLabel(kind: share.kind, appName: ""),
                    windows: [], moreTitle: "More screen settings\u{2026}", more: {},
                    setupLine: "For this meeting", pickTile: { _ in }, setShared: { _ in }, pickWindow: { _ in },
                    setFollows: { _ in }, delivery: delivery)
    }
}

/// Home's preview header: the Meeting / Recording switch, in both choices (R106: In my video keeps the switch).
struct Header: View {
    var meetingSeesProgram = false
    var body: some View {
        PreviewEyebrow(mode: .constant(.meeting), meetingSeesProgram: meetingSeesProgram).frame(width: 420, height: 22).padding(12)
    }
}

func shoot<V: View>(_ v: V, _ file: String, dark: Bool) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 800, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    let want = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor)))
    win.contentView = host
    win.appearance = want
    NSAppearance.current = want
    win.orderBack(nil)
    spin(0.8)
    host.layoutSubtreeIfNeeded()
    let fit = host.fittingSize
    win.setContentSize(fit); spin(0.5); host.layoutSubtreeIfNeeded()
    let b = host.bounds
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = b.size
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file)-\(dark ? "dark" : "light").png"))
    print("wrote \(file)-\(dark ? "dark" : "light") \(Int(b.width))x\(Int(b.height))")
    win.orderOut(nil)
}

for dark in [false, true] {
    // Spec: studio-recording R69.2
    shoot(SharePanel(sharing: true, delivery: .asShare), "share-delivery-as-share", dark: dark)
    shoot(SharePanel(sharing: true, delivery: .inMyVideo), "share-delivery-in-my-video", dark: dark)
    shoot(SharePanel(sharing: false, delivery: .inMyVideo), "share-delivery-share-off", dark: dark)
    shoot(SharePanel(sharing: true, delivery: .inMyVideo, record: true), "share-delivery-record-mode", dark: dark)
    // Spec: studio-recording R69.3
    shoot(Header(), "preview-header-switch", dark: dark)
    shoot(Header(meetingSeesProgram: true), "preview-header-in-my-video", dark: dark)
}
