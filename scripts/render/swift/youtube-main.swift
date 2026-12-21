// Off-screen render of Settings -> YouTube and the upload sheet, per account state. Staged data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

@MainActor func shoot<V: View>(_ v: V, _ file: String, dark: Bool, width: CGFloat, height: CGFloat) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: width, height: height), styleMask: [.titled],
                       backing: .buffered, defer: false)
    let host = NSHostingView(rootView: v.frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)))
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil); spin(1.2)
    host.layoutSubtreeIfNeeded()
    let b = host.bounds
    let rep = host.bitmapImageRepForCachingDisplay(in: b)!
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    print("wrote \(file)")
    win.orderOut(nil)
}

/// A made-up channel picture: a flat disc with initials, written next to the renders.
func sampleAvatar() -> String {
    let size = NSSize(width: 88, height: 88)
    let image = NSImage(size: size, flipped: false) { rect in
        NSColor(srgbRed: 0.18, green: 0.38, blue: 0.09, alpha: 1).setFill()
        NSBezierPath(ovalIn: rect).fill()
        let text = NSAttributedString(string: "SC", attributes: [
            .font: NSFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: NSColor.white])
        let t = text.size()
        text.draw(at: NSPoint(x: (rect.width - t.width) / 2, y: (rect.height - t.height) / 2))
        return true
    }
    let path = "\(outDir)/sample-avatar.png"
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    return URL(fileURLWithPath: path).absoluteString
}

struct Settings: View {
    var page: YouTubeServerRules.Page
    var message: String? = nil
    @State var mode: YouTubeUploadMode = .ask
    @State var privacy = "unlisted"
    @State var kids: Bool? = false

    init(signedIn: Bool = true, channels: [YouTubeConnectedChannel] = [], own: Bool = false, problem: YouTubeAppProblem? = nil,
         connecting: Bool = false, notice: Bool = false, message: String? = nil, mode: YouTubeUploadMode = .ask, kids: Bool? = false) {
        page = YouTubeServerRules.page(.init(
            signedIn: signedIn,
            listing: YouTubeListing(configured: true, channels: channels, ownApp: own, clientIdTail: "\u{2026}a1b2c3", problem: problem),
            connecting: connecting, defaultID: channels.first?.id ?? "", notice: notice))
        self.message = message
        _mode = State(initialValue: mode); _kids = State(initialValue: kids)
    }

    var body: some View {
        YouTubePageContent(uploadMode: $mode, privacy: $privacy, madeForKids: $kids, page: page, message: message, uploading: false)
    }
}

func sheet(channels: [YouTubeConnectedChannel], signedIn: Bool = true, kids: Bool?) -> some View {
    let draft = YouTubeUploadDraft(file: URL(fileURLWithPath: "/tmp/sample.mp4"),
                                   title: "Year 8 Science \u{00B7} 26 Nov 2026",
                                   description: "Recorded with Greenroom on 26 November 2026.")
    let page = YouTubeServerRules.page(.init(
        signedIn: signedIn,
        listing: YouTubeListing(configured: true, channels: channels, ownApp: false, clientIdTail: "", problem: nil),
        defaultID: channels.first?.id ?? ""))
    return YouTubeUploadSheetContent(draft: draft, privacy: "unlisted", madeForKids: kids, page: page,
                                     channel: channels.first?.channel, uploading: false, channels: channels,
                                     signIn: {}, connect: {}, upload: { _ in }, openStudio: { _, _ in }, cancel: {})
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
}

MainActor.assumeIsolated {
    let avatar = sampleAvatar()
    let one = [YouTubeConnectedChannel(id: "c1", name: "Sample Classroom", avatarURL: avatar)]
    let two = one + [YouTubeConnectedChannel(id: "c2", name: "Sample Talks", avatarURL: avatar)]
    for dark in [false, true] {
        let tag = dark ? "dark" : "light"
        let w: CGFloat = 640, h: CGFloat = 860
        shoot(Settings(signedIn: false), "settings-1-signed-out-\(tag)", dark: dark, width: w, height: h)
        shoot(Settings(), "settings-2-no-channel-\(tag)", dark: dark, width: w, height: h)
        shoot(Settings(channels: one), "settings-3-connected-\(tag)", dark: dark, width: w, height: h)
        shoot(Settings(channels: two, own: true), "settings-4-own-app-two-channels-\(tag)", dark: dark, width: w, height: h)
        shoot(Settings(channels: [YouTubeConnectedChannel(id: "c1", name: "Sample Classroom", avatarURL: avatar, needsReconnect: true)]),
              "settings-5-reconnect-\(tag)", dark: dark, width: w, height: h)
        shoot(Settings(channels: one, own: true, problem: .ownAppBroken), "settings-6-own-app-broken-\(tag)", dark: dark, width: w, height: h)
        shoot(Settings(channels: one, problem: .greenroomAppBroken), "settings-7-greenroom-app-broken-\(tag)", dark: dark, width: w, height: h)
        shoot(Settings(connecting: true), "settings-8-waiting-for-google-\(tag)", dark: dark, width: w, height: h)
        shoot(Settings(signedIn: false, notice: true), "settings-9-migration-notice-\(tag)", dark: dark, width: w, height: h)
        shoot(Settings(channels: one, mode: .automatic, kids: nil), "settings-10-automatic-needs-answer-\(tag)", dark: dark, width: w, height: 960)

        let sw: CGFloat = 540, sh: CGFloat = 640
        shoot(sheet(channels: one, kids: nil), "sheet-1-connected-needs-answer-\(tag)", dark: dark, width: sw, height: sh)
        shoot(sheet(channels: two, kids: false), "sheet-2-two-channels-ready-\(tag)", dark: dark, width: sw, height: sh)
        shoot(sheet(channels: [], signedIn: false, kids: nil), "sheet-3-signed-out-\(tag)", dark: dark, width: sw, height: sh)
        shoot(sheet(channels: [], kids: nil), "sheet-4-no-channel-\(tag)", dark: dark, width: sw, height: sh)
    }
}
