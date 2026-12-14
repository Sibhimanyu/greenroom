// Off-screen render of Home's Meeting tab and the header (studio-recording R25), sample pictures only.
// The Recording tab is the program's own picture now (R62.1): see program-preview.sh.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

/// A drawn stand-in picture: a gradient with a tag. Never a real frame.
func sample(_ text: String, _ a: NSColor, _ b: NSColor, size: NSSize = NSSize(width: 640, height: 360)) -> NSImage {
    NSImage(size: size, flipped: false) { r in
        NSGradient(starting: a, ending: b)?.draw(in: r, angle: 35)
        let p = NSMutableParagraphStyle(); p.alignment = .center
        (text as NSString).draw(in: NSRect(x: 0, y: r.midY - 16, width: r.width, height: 32), withAttributes: [
            .font: NSFont.systemFont(ofSize: 26, weight: .bold), .foregroundColor: NSColor.white.withAlphaComponent(0.8), .paragraphStyle: p])
        return true
    }
}
let cameraImage = sample("sample camera", NSColor(srgbRed: 0.35, green: 0.45, blue: 0.62, alpha: 1), NSColor(srgbRed: 0.18, green: 0.22, blue: 0.34, alpha: 1))
/// R58.6 stand-in for the feed `CameraPictureDrawing` makes with two cameras: two sample halves in one 16:9 picture.
let twoCameraImage = NSImage(size: NSSize(width: 640, height: 360), flipped: false) { r in
    let a = sample("first camera", NSColor(srgbRed: 0.35, green: 0.45, blue: 0.62, alpha: 1), NSColor(srgbRed: 0.18, green: 0.22, blue: 0.34, alpha: 1), size: NSSize(width: 320, height: 360))
    let b = sample("second camera", NSColor(srgbRed: 0.62, green: 0.45, blue: 0.4, alpha: 1), NSColor(srgbRed: 0.34, green: 0.2, blue: 0.2, alpha: 1), size: NSSize(width: 320, height: 360))
    a.draw(in: NSRect(x: 0, y: 0, width: 320, height: 360)); b.draw(in: NSRect(x: 320, y: 0, width: 320, height: 360))
    return true
}
let screenImage = sample("sample screen", NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1), NSColor(srgbRed: 0.72, green: 0.78, blue: 0.9, alpha: 1), size: NSSize(width: 960, height: 600))

struct Case { let name: String; let mode: PreviewMode; var camera = PreviewCamera.live; var sharing = false; var screenReady = true
    var twoCameras = false }

let cases: [Case] = [
    Case(name: "meeting-camera", mode: .meeting),
    Case(name: "meeting-sharing", mode: .meeting, sharing: true),
    Case(name: "meeting-camera-off-sharing", mode: .meeting, camera: .videoOff, sharing: true),
    Case(name: "meeting-video-off", mode: .meeting, camera: .videoOff),
    Case(name: "meeting-no-camera", mode: .meeting, camera: .noDevice),
    Case(name: "meeting-no-permission", mode: .meeting, sharing: true, screenReady: false),
    Case(name: "meeting-two-cameras", mode: .meeting, twoCameras: true),
]

@MainActor func card(_ c: Case, width: CGFloat) -> some View {
    let inputs = PreviewModeRules.Inputs(camera: c.camera, sharing: c.sharing, screenReady: c.screenReady)
    let board = PreviewModeRules.meeting(inputs)
    let size = CGSize(width: width, height: width * 9 / 16 * 0.94)   // a card a little wider than 16:9, as Home's is
    return VStack(alignment: .leading, spacing: 6) {
        PreviewEyebrow(mode: .constant(c.mode)).frame(height: 22)
        ZStack {
            PreviewBoardView(board: board, camera: c.twoCameras ? twoCameraImage : cameraImage, screen: screenImage)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        Text(c.name).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
    }
    .frame(width: width)
}

@MainActor func write<V: View>(_ view: V, size: CGSize, dark: Bool, to file: String) {
    let host = NSHostingView(rootView: view.padding(16).background(Color(nsColor: .windowBackgroundColor)))
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
}

MainActor.assumeIsolated {
    let w: CGFloat = 480
    for (i, c) in cases.enumerated() { write(card(c, width: w), size: CGSize(width: w + 32, height: w * 9 / 16 * 0.94 + 32 + 40), dark: true, to: c.name) ; _ = i }
    // The header in light and dark, and at the narrowest card Home gives.
    write(card(cases[1], width: w), size: CGSize(width: w + 32, height: w * 9 / 16 * 0.94 + 72), dark: false, to: "header-light")
    write(card(cases[0], width: 300), size: CGSize(width: 332, height: 300 * 9 / 16 * 0.94 + 72), dark: true, to: "header-narrow")
}
