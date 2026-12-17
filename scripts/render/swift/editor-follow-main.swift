// Off-screen render of Follow person: the inspector panel in each state and a cropped frame. See scripts/render/editor-follow.sh.
import SwiftUI
import AppKit
import CoreImage

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

@MainActor func write<V: View>(_ view: V, size: CGSize, dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = CGRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
    window.orderBack(nil)
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    hosting.layoutSubtreeIfNeeded()
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    window.orderOut(nil)
}

// MARK: The inspector

struct PanelSheet: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            FollowPanel(state: .off, reason: nil, onToggle: { _ in }, onCancel: {})
            FollowPanel(state: .choosing(count: 2), reason: nil, onToggle: { _ in }, onCancel: {})
            FollowPanel(state: .analysing(progress: 0.42), reason: nil, onToggle: { _ in }, onCancel: {})
            FollowPanel(state: .on, reason: nil, onToggle: { _ in }, onCancel: {})
            FollowPanel(state: .onWithGaps(lost: 2), reason: nil, onToggle: { _ in }, onCancel: {})
            FollowPanel(state: .off, reason: "Follow works on Camera 1.", onToggle: { _ in }, onCancel: {})
        }
        .padding(16)
    }
}

// MARK: A cropped frame

let W = 1280, H = 720
func nsColor(_ r: Int, _ g: Int, _ b: Int) -> NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }

/// A room: a bright projected slide on the right with a figure on it, the speaker (nearer, bigger) left of centre.
func cameraPicture() -> CGImage {
    let image = NSImage(size: CGSize(width: W, height: H))
    image.lockFocus()
    nsColor(52, 62, 70).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
    nsColor(236, 240, 246).setFill(); NSRect(x: 700, y: 330, width: 520, height: 300).fill()
    nsColor(60, 110, 200).setFill(); NSRect(x: 730, y: 350, width: 200, height: 40).fill()
    func figure(x: CGFloat, base: CGFloat, height: CGFloat, shirt: NSColor) {
        shirt.setFill(); NSBezierPath(roundedRect: NSRect(x: x - height * 0.13, y: base + height * 0.1, width: height * 0.26, height: height * 0.55), xRadius: 14, yRadius: 14).fill()
        nsColor(40, 44, 60).setFill(); NSRect(x: x - height * 0.1, y: base, width: height * 0.2, height: height * 0.12).fill()
        nsColor(224, 170, 130).setFill(); NSBezierPath(ovalIn: NSRect(x: x - height * 0.07, y: base + height * 0.68, width: height * 0.14, height: height * 0.17)).fill()
    }
    figure(x: 930, base: 360, height: 220, shirt: nsColor(150, 70, 90))
    figure(x: 420, base: 40, height: 600, shirt: nsColor(40, 120, 160))
    image.unlockFocus()
    var rect = CGRect(x: 0, y: 0, width: W, height: H)
    return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)!
}

let picture = cameraPicture()
let speaker = FollowDetection(box: FollowBox(x: 0.248, y: 0.1, w: 0.16, h: 0.86), appearance: [])
let ghost = FollowDetection(box: FollowBox(x: 0.692, y: 0.2, w: 0.07, h: 0.3), appearance: [])
let slide = BrightRegion(box: FollowBox(x: 0.547, y: 0.12, w: 0.406, h: 0.417), meanLuma: 0.93)
let screen = ScreenSample(aspect: 16.0 / 9, meanLuma: 0.85)
let offered = FollowRules.offered([speaker, ghost], movement: [0.2, 0.0], regions: [slide], screen: screen, cameraAspect: 16.0 / 9)
let aspect = 3.0 / 4
let src = (w: Double(W), h: Double(H))
let crop = FollowRules.crop(for: speaker.box, source: src, aspect: aspect, outputWidth: 540)
let cropped = FollowCropDrawing.apply(crop, to: CIImage(cgImage: picture), boxSize: CGSize(width: 270, height: 360))
let croppedImage = CIContext().createCGImage(cropped, from: cropped.extent)!

struct FrameSheet: View {
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text("The camera, whole. Green: offered. Red dashed: left out (on the slide). White: the crop.").font(.caption)
                ZStack(alignment: .topLeading) {
                    Image(decorative: picture, scale: 1).resizable().frame(width: 640, height: 360)
                    ForEach(0..<2, id: \.self) { i in
                        let p = i == 0 ? speaker : ghost
                        let on = offered.contains(p)
                        Rectangle().stroke(on ? Brand.green : Color.red, style: StrokeStyle(lineWidth: 2, dash: on ? [] : [5, 4]))
                            .frame(width: p.box.w * 640, height: p.box.h * 360).offset(x: p.box.x * 640, y: p.box.y * 360)
                    }
                    Rectangle().stroke(Color.white.opacity(0.9), lineWidth: 1.5)
                        .frame(width: crop.w * 640, height: crop.h * 360).offset(x: crop.x * 640, y: crop.y * 360)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("The crop in a 3:4 box").font(.caption)
                Image(decorative: croppedImage, scale: 1).resizable().frame(width: 270, height: 360)
            }
        }
        .padding(16)
    }
}

MainActor.assumeIsolated {
    write(PanelSheet(), size: CGSize(width: 320, height: 640), dark: false, "follow-inspector-light")
    write(PanelSheet(), size: CGSize(width: 320, height: 640), dark: true, "follow-inspector-dark")
    write(FrameSheet(), size: CGSize(width: 1000, height: 440), dark: false, "follow-cropped-frame")
}
