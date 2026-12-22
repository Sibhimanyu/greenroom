// Off-screen render of the setup guide's YouTube step, per state. Staged data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

@MainActor func shoot<V: View>(_ v: V, _ file: String, dark: Bool, width: CGFloat = 632, height: CGFloat) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: width, height: height), styleMask: [.titled],
                       backing: .buffered, defer: false)
    let host = NSHostingView(rootView: v.padding(24).frame(width: width, height: height, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor)))
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil); spin(1.0)
    host.layoutSubtreeIfNeeded()
    let b = host.bounds
    let rep = host.bitmapImageRepForCachingDisplay(in: b)!
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    print("wrote \(file)")
    win.orderOut(nil)
}

func sampleAvatar() -> String {
    let image = NSImage(size: NSSize(width: 88, height: 88), flipped: false) { rect in
        NSColor(srgbRed: 0.18, green: 0.38, blue: 0.09, alpha: 1).setFill()
        NSBezierPath(ovalIn: rect).fill()
        let text = NSAttributedString(string: "SC", attributes: [
            .font: NSFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: NSColor.white])
        let t = text.size()
        text.draw(at: NSPoint(x: (rect.width - t.width) / 2, y: (rect.height - t.height) / 2))
        return true
    }
    let path = "\(outDir)/sample-avatar.png"
    try! NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: path))
    return URL(fileURLWithPath: path).absoluteString
}

struct Guide: View {
    var page: YouTubeServerRules.Page
    var openCard: YouTubeGuideCard? = nil
    @State var clientID = ""
    @State var secret = ""
    @State var mode: YouTubeUploadMode = .ask
    @State var kids: Bool? = nil
    @State var jump: YouTubeGuideSpot? = nil

    init(signedIn: Bool = false, channels: [YouTubeConnectedChannel] = [], own: Bool = false,
         mode: YouTubeUploadMode = .ask, kids: Bool? = nil, jumpTo: YouTubeGuideSpot? = nil, openCard: YouTubeGuideCard? = nil) {
        self.openCard = openCard
        page = YouTubeServerRules.page(.init(
            signedIn: signedIn,
            listing: signedIn ? YouTubeListing(configured: true, channels: channels, ownApp: own, clientIdTail: "\u{2026}a1b2c3", problem: nil) : nil))
        _mode = State(initialValue: mode); _kids = State(initialValue: kids)
        _jump = State(initialValue: jumpTo)
    }

    var body: some View {
        YouTubeGuideStep(clientID: $clientID, clientSecret: $secret, uploadMode: $mode,
                         madeForKids: $kids, page: page, jump: $jump, initiallyOpen: openCard)
    }
}

MainActor.assumeIsolated {
    let channel = YouTubeConnectedChannel(id: "c1", name: "Sample Classroom", avatarURL: sampleAvatar())
    for dark in [false, true] {
        let tag = dark ? "dark" : "light"
        shoot(Guide(), "guide-1-signed-out-\(tag)", dark: dark, height: 640)
        shoot(Guide(signedIn: true), "guide-2-no-channel-\(tag)", dark: dark, height: 640)
        shoot(Guide(signedIn: true, channels: [channel]), "guide-3-connected-\(tag)", dark: dark, height: 640)
        shoot(Guide(signedIn: true, channels: [channel], openCard: .account),
              "guide-3b-connected-open-\(tag)", dark: dark, height: 900)
        shoot(Guide(signedIn: true, jumpTo: .ownApp), "guide-4-own-app-\(tag)", dark: dark, height: 900)
        shoot(Guide(signedIn: true, channels: [channel], mode: .automatic, kids: nil),
              "guide-5-upload-automatically-\(tag)", dark: dark, height: 640)
    }
}
