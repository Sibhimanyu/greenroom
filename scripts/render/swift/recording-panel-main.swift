// Off-screen render of the Studio control room (RecordingPanelView, studio-recording R20) with sample
// data: a fake roster of four, one sharing, one tile live, a take running; every picture a
// flat colour stand-in (never a real camera or person). The old description: a fake
// roster of four, a plain grey stand-in for the program preview (never a real camera or
// person), Share + camera selected. Light and dark, plus a folded-choices variant while recording,
// and the Meeting window's side-panel version (the side column at its real 320 pt width, under
// the column's own "Studio" header, on a flat window-colour stand-in for the frost).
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
func state(live: Shot, recording: Bool) -> RecordingPanelState {
    var st = RecordingPanelState()
    st.shot = live
    st.people = people
    st.speakerName = "Ben Okafor"
    st.recording = recording
    let share = ShotTileRules.Share(sharerID: 13)
    st.tiles = ShotTileRules.tiles(others: people, owner: owner, share: share, recentSpeakers: [12, 11],
                                   live: live, corner: .bottomRight, widthFraction: 0.25)
    st.banner = ShotTileRules.banner(others: people, share: share, live: live, corner: .bottomRight, widthFraction: 0.25)
    return st
}

func store(_ st: RecordingPanelState) -> ShotPreviewStore {
    let previews = ShotPreviewStore()
    for (i, t) in st.tiles.enumerated() { previews.box(for: t.id).image = swatch(i, corner: t.cornerCamera.map { ($0.corner, $0.widthFraction) }) }
    return previews
}

func save(_ st: RecordingPanelState, dark: Bool, _ name: String) {
    let model = RecordingPanelModel()
    model.state = st
    let feed = RecordingPreviewFeed()
    feed.picture = placeholder()
    let panel = RecordingPanelView(model: model, feed: feed, previews: store(st)).tint(Brand.green)
    let pad: CGFloat = 28
    let backdrop = LinearGradient(colors: dark ? [Color(white: 0.16), Color(white: 0.26)] : [Color(white: 0.82), Color(white: 0.94)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
    let probe = NSHostingView(rootView: panel)
    let size = NSSize(width: RecordingPanelView.width + pad * 2, height: ceil(probe.fittingSize.height) + pad * 2)
    render(panel.padding(pad).frame(width: size.width, height: size.height, alignment: .top).background(backdrop),
           size: size, dark: dark, name)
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
    window.makeKey()
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    hosting.layoutSubtreeIfNeeded()
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    want!.performAsCurrentDrawingAppearance { hosting.cacheDisplay(in: hosting.bounds, to: rep) }
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    window.orderOut(nil)
}

final class OffscreenWindow: NSWindow { override var canBecomeKey: Bool { true } }


// A take running, Ben's camera on air (the banner is up: Cy is sharing).
let onAir = state(live: .onePerson(11), recording: true)
save(onAir, dark: false, "recording-panel-light")
save(onAir, dark: true, "recording-panel-dark")
// Not recording, on Share + Cy: no banner, the Share tile outlined.
let sharing = state(live: .shareAndCamera(personID: 13, corner: .bottomRight, widthFraction: 0.25), recording: false)
save(sharing, dark: false, "recording-panel-light-sharing-live")

func saveSide(_ st: RecordingPanelState, dark: Bool, height: CGFloat, _ name: String) {
    let model = RecordingPanelModel()
    model.state = st
    let feed = RecordingPreviewFeed()
    feed.picture = placeholder()
    let width = MeetingTheme.sidePanelWidth
    let column = VStack(spacing: 0) {
        HStack {
            Text("Studio").font(.system(size: 14, weight: .semibold))
            Spacer()
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).frame(height: 44)
        Divider().opacity(0.5)
        RecordingPanelView(model: model, feed: feed, previews: store(st), style: .side).tint(Brand.green)
    }
    .frame(width: width, height: height)
    .background(dark ? Color(white: 0.13) : Color(white: 0.95))
    render(column, size: NSSize(width: width, height: height), dark: dark, name)
}

saveSide(onAir, dark: false, height: 760, "side-panel-light")
saveSide(onAir, dark: true, height: 760, "side-panel-dark")
saveSide(sharing, dark: false, height: 760, "side-panel-light-sharing-live")

// The gear popover (R20.6, R21): the overlay choices, then the meeting switches. Chat Off folds the corner away;
// the second shows Live comments with a corner and reactions on.
func saveGear(_ overlays: OverlaySettings, dark: Bool, _ name: String) {
    var st = state(live: .myStage, recording: true)
    st.overlays = overlays
    let model = RecordingPanelModel()
    model.state = st
    let view = RecordingPanelView(model: model, feed: RecordingPreviewFeed(), previews: store(st))
    let content = view.switches.padding(14).frame(width: 300).background(dark ? Color(white: 0.16) : Color(nsColor: .windowBackgroundColor)).tint(Brand.green)
    let probe = NSHostingView(rootView: content)
    render(content, size: NSSize(width: 300, height: ceil(probe.fittingSize.height)), dark: dark, name)
}
saveGear(OverlaySettings(), dark: false, "gear-popover-chat-off-light")
saveGear(OverlaySettings(chatStyle: .liveComments, chatCorner: .bottomLeft, reactionsChosen: nil), dark: false, "gear-popover-live-comments-light")
saveGear(OverlaySettings(chatStyle: .window, chatCorner: .topRight, reactionsChosen: nil), dark: true, "gear-popover-chat-window-dark")


// Moderation (R22): Chat window on, Approve before showing, 3 waiting, 2 on the recording, 1 held by the filter
// (the owner's word "spoiler"). Fake names and messages only.
func moderated(heldOpen: Bool = false) -> RecordingPanelState {
    var st = onAir
    st.overlays = OverlaySettings(chatStyle: .window, chatCorner: .bottomLeft, reactionsChosen: nil, approveFirst: true,
                                  filterOn: true, ownerWords: ["spoiler", "plot twist"])
    st.chat = ChatStrip(
        waiting: [ChatRow(id: "w3", sender: "Dara Quinn", text: "Quick question about the schedule, are we done by five?"),
                  ChatRow(id: "w2", sender: "Ben Okafor", text: "Will the recording be shared with everyone afterwards?"),
                  ChatRow(id: "w1", sender: "Ana Ruiz", text: "Loved the demo! Can you show the pricing page again?")],
        shown: [ChatRow(id: "s2", sender: "Cy Tran", text: "Great point on the timeline."),
                ChatRow(id: "s1", sender: "Ana Ruiz", text: "Thanks for the walkthrough.")],
        held: [ChatRow(id: "h1", sender: "Ben Okafor", text: "Careful, that last slide is a spoiler for next week.")])
    return st
}
func saveModerated(_ st: RecordingPanelState, dark: Bool, heldOpen: Bool, _ name: String) {
    let model = RecordingPanelModel()
    model.state = st
    let feed = RecordingPreviewFeed()
    feed.picture = placeholder()
    let panel = RecordingPanelView(model: model, feed: feed, previews: store(st), heldStartsOpen: heldOpen).tint(Brand.green)
    let pad: CGFloat = 28
    let backdrop = LinearGradient(colors: dark ? [Color(white: 0.16), Color(white: 0.26)] : [Color(white: 0.82), Color(white: 0.94)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
    let probe = NSHostingView(rootView: panel)
    let size = NSSize(width: RecordingPanelView.width + pad * 2, height: ceil(probe.fittingSize.height) + pad * 2)
    render(panel.padding(pad).frame(width: size.width, height: size.height, alignment: .top).background(backdrop),
           size: size, dark: dark, name)
}
saveModerated(moderated(), dark: false, heldOpen: false, "moderation-light")
saveModerated(moderated(), dark: true, heldOpen: false, "moderation-dark")
saveModerated(moderated(), dark: false, heldOpen: true, "moderation-held-open-light")
// The gear with the moderation switches: Approve on, Filter on with the owner's words; and the filter off (its list folds away).
saveGear(moderated().overlays, dark: false, "moderation-gear-light")
saveGear(moderated().overlays, dark: true, "moderation-gear-dark")
var filterOff = moderated().overlays
filterOff.filterOn = false
saveGear(filterOff, dark: false, "moderation-gear-filter-off-light")
