// Off-screen render of the camera work (studio-recording R36), SAMPLE data only, flat colour stand-ins, never a real
// frame: Home Camera pop-out with two cameras, Settings > Studio with the Camera 2 and Meeting camera rows, and the
// Studio panel in Record mode (floating), light and dark.
// gear popovers.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

let people = [PanelPerson(id: 11, name: "Ana Ruiz"), PanelPerson(id: 12, name: "Ben Okafor"),
              PanelPerson(id: 13, name: "Cy Tran"), PanelPerson(id: 14, name: "Dara Quinn")]

/// A flat grey 16:9 picture with a lighter inset: obviously a placeholder.
func placeholder() -> NSImage {
    let size = NSSize(width: 640, height: 360)
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor(white: 0.42, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
    NSColor(white: 0.55, alpha: 1).setFill(); NSRect(x: 40, y: 40, width: 430, height: 280).fill()
    NSColor(white: 0.68, alpha: 1).setFill(); NSRect(x: 490, y: 220, width: 110, height: 100).fill()
    image.unlockFocus()
    return image
}

/// A flat colour 16:9 stand-in for a tile's picture, a different hue per tile.
func swatch(_ i: Int, corner: (Corner, Double)? = nil) -> CGImage {
    let size = NSSize(width: 320, height: 180)
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor(hue: CGFloat(i % 9) / 9, saturation: 0.25, brightness: 0.5, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
    NSColor(white: 1, alpha: 0.18).setFill(); NSRect(x: 40, y: 30, width: 150, height: 100).fill()
    // A Share + camera tile: the corner camera at the program's own rectangle (R32.3), rounded and framed
    // like ShotDrawing.framed, as a flat stand-in (never a real face).
    if let (c, f) = corner {
        let r = DirectorRules.cornerCameraRect(corner: c, widthFraction: f)
        let k = size.width / DirectorRules.programSize.width
        let box = NSRect(x: r.minX * k, y: size.height - r.maxY * k, width: r.width * k, height: r.height * k)
        let path = NSBezierPath(roundedRect: box, xRadius: 14 * k, yRadius: 14 * k)
        NSColor(hue: 0.08, saturation: 0.5, brightness: 0.8, alpha: 1).setFill(); path.fill()
        NSColor(white: 1, alpha: 0.85).setStroke(); path.lineWidth = max(1, 3 * k); path.stroke()
    }
    image.unlockFocus()
    return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
}

let owner = PanelPerson(id: SpeakerDwell.owner, name: "Sam (you)")

/// Four participants; Cy (13) shares; `live` is the shot on air; `recording` a take running.
func state(live: Shot, queued: Shot? = nil, recording: Bool, sharing: Bool = true) -> RecordingPanelState {
    var st = RecordingPanelState()
    st.shot = live
    st.people = people
    st.ownerName = "Sam (you)"
    st.speakerName = "Ben Okafor"
    st.recordingPhase = recording ? .recording : .idle
    st.elapsed = recording ? 724 : nil
    let share = sharing ? ShotTileRules.Share(sharerID: 13) : nil
    st.tiles = ShotTileRules.tiles(others: people, owner: owner, share: share, recentSpeakers: [12, 11],
                                   live: live, queued: queued, corner: .bottomRight, widthFraction: 0.25)
    return st
}

func store(_ st: RecordingPanelState) -> ShotPreviewStore {
    let previews = ShotPreviewStore()
    for (i, t) in st.tiles.enumerated() { previews.box(for: t.id).image = swatch(i, corner: t.cornerCamera.map { ($0.corner, $0.widthFraction) }) }
    return previews
}

/// Draws a view into a PNG through a real (off-screen, never shown) key-capable window, so semantic
/// colours resolve in its appearance and the switches draw as in an active window.
func render<V: View>(_ view: V, size: NSSize, dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = OffscreenWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    let want = NSAppearance(named: dark ? .darkAqua : .aqua)
    NSAppearance.current = want
    window.appearance = want
    window.contentView = hosting
    window.orderBack(nil)
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    hosting.layoutSubtreeIfNeeded()
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    want!.performAsCurrentDrawingAppearance { hosting.cacheDisplay(in: hosting.bounds, to: rep) }
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    window.orderOut(nil)
}

final class OffscreenWindow: NSWindow { override var canBecomeKey: Bool { true } }

// MARK: Record-mode Studio

func recordState(sharing: Bool, recording: Bool) -> RecordingPanelState {
    var st = RecordingPanelState()
    st.shot = .myStage
    st.ownerName = "Sam (you)"
    st.mode = .record
    st.recordingPhase = recording ? .recording : .idle
    st.elapsed = recording ? 312 : nil
    st.tiles = ShotTileRules.tiles(others: [], owner: owner, share: sharing ? .init(sharerID: owner.id) : nil, recentSpeakers: [],
                                   live: .myStage, queued: nil, corner: .bottomRight, widthFraction: 0.25, mode: .record)
    return st
}

let out = outDir
func save<V: View>(_ v: V, _ size: NSSize, dark: Bool, _ name: String) { render(v.padding(16).background(Color(nsColor: .windowBackgroundColor)), size: size, dark: dark, name) }

for dark in [false, true] {
    let tag = dark ? "dark" : "light"
    for (sharing, rec, name) in [(true, true, "rec-sharing"), (false, false, "idle-camera-only")] {
        let st = recordState(sharing: sharing, recording: rec)
        let model = RecordingPanelModel()
        model.state = st
        let feed = RecordingPreviewFeed()
        feed.picture = placeholder()
        let h = RecordingPanelRules.floatingPanelHeight
        let panel = RecordingPanelView(model: model, feed: feed, previews: store(st), heldStartsOpen: true).tint(Brand.green).frame(height: h)
        let backdrop = LinearGradient(colors: dark ? [Color(white: 0.16), Color(white: 0.26)] : [Color(white: 0.82), Color(white: 0.94)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
        let size = NSSize(width: RecordingPanelView.width + 56, height: h + 56)
        render(panel.padding(28).frame(width: size.width, height: size.height, alignment: .top).background(backdrop),
               size: size, dark: dark, "record-studio-\(name)-\(tag)")
    }
}
