// Off-screen render of the preview arranger (studio-recording R61.5): a flat sample 16:9 picture, never a real frame.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

let screen = ArrangeItem(id: "screen", title: "Screen", rect: UnitRect(x: 0, y: 0, w: 1, h: 1), isOnTop: false)
let cam1 = ArrangeItem(id: "cam1", title: "Camera 1", rect: UnitRect(x: 0.62, y: 0.58, w: 0.24, h: 0.36), isOnTop: true)
let cam2 = ArrangeItem(id: "cam2", title: "Camera 2", rect: UnitRect(x: 0.40, y: 0.58, w: 0.20, h: 0.36), isOnTop: true)
let items = [screen, cam2, cam1]

/// The flat sample picture: the pieces as plain coloured blocks, so the overlay is what you look at.
struct SamplePicture: View {
    var rects: [String: UnitRect]
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                ForEach(items) { it in
                    let r = rects[it.id] ?? it.rect
                    Rectangle().fill(it.id == "screen" ? Color(red: 0.72, green: 0.78, blue: 0.9)
                                     : (it.id == "cam1" ? Color(red: 0.35, green: 0.45, blue: 0.62) : Color(red: 0.62, green: 0.45, blue: 0.4)))
                        .frame(width: r.w * g.size.width, height: r.h * g.size.height)
                        .position(x: r.midX * g.size.width, y: r.midY * g.size.height)
                }
            }
        }
    }
}

struct Scene: View {
    var staged: PreviewArranger.Staged?
    var rects: [String: UnitRect] = [:]
    var body: some View {
        ZStack {
            SamplePicture(rects: rects)
            PreviewArranger(items: items, staged: staged, onChange: { _, _ in }, onCommit: { _, _ in })
        }
        .frame(width: 960, height: 540)
    }
}

@MainActor func write<V: View>(_ view: V, dark: Bool, to file: String) {
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(x: 0, y: 0, width: 960, height: 540)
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
    // Mid-drag: Camera 1 moved up and left, its left edge within reach of the centre line and its bottom of the bottom margin.
    let start = cam1.rect
    let origin = CGPoint(x: 0.5 + 0.004, y: 1 - ShotStandard.marginY - start.h - 0.006)
    let snap = ShotEditorRules.snapMove(start, toOrigin: origin, neighbours: [screen.rect, cam2.rect], threshold: 8.0 / 960)
    for dark in [false, true] {
        let tag = dark ? "dark" : "light"
        write(Scene(staged: nil), dark: dark, to: "preview-arranger-idle-\(tag)")
        write(Scene(staged: .init(hovered: "cam1")), dark: dark, to: "preview-arranger-hover-\(tag)")
        write(Scene(staged: .init(hovered: "cam1", rect: snap.rect, handle: nil, guidesX: snap.guidesX, guidesY: snap.guidesY),
                    rects: ["cam1": snap.rect]), dark: dark, to: "preview-arranger-drag-\(tag)")
    }
}
