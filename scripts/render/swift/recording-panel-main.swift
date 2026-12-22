// Off-screen render of the Recording panel list (RecordingPanelView, studio-recording R53; the switcher rules R35) with sample data: a fake
// roster of four, one sharing; every picture a flat colour stand-in (never a real camera or person). The Meeting
// window's side column (dark, 400 pt, under its own "Studio" header), the popped-out window (narrow stacked,
// three columns, wide with the section beside), the Bar's floating glass panel, the key map overlay, and the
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
    st.library = ShotLibrary()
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



let shareShot: Shot = .shareAndCamera(personID: 13, corner: .bottomRight, widthFraction: 0.25)

/// The Meeting window's column: dark, its own native-style header, the Studio under it.
func saveColumn(_ st: RecordingPanelState, width: CGFloat, height: CGFloat, keyMap: Bool = false, _ name: String) {
    let model = RecordingPanelModel()
    model.state = st
    model.keyMapOpen = keyMap
    let feed = RecordingPreviewFeed()
    feed.picture = placeholder()
    let column = VStack(spacing: 0) {
        HStack {
            Text("Recording").font(.system(size: 14, weight: .semibold))
            Spacer()
            Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).frame(height: 44)
        Divider().opacity(0.5)
        RecordingPanelView(model: model, feed: feed, previews: store(st), style: .side, sideWidth: width).tint(Brand.green)
    }
    .frame(width: width, height: height)
    .background(MeetingTheme.window)
    render(column, size: NSSize(width: width, height: height), dark: true, name)
}

/// The Bar's floating panel on a backdrop: glass stand-in, its own header.
func saveFloating(_ st: RecordingPanelState, dark: Bool, height: CGFloat? = nil, keyMap: Bool = false, _ name: String) {
    let model = RecordingPanelModel()
    model.state = st
    model.keyMapOpen = keyMap
    let feed = RecordingPreviewFeed()
    feed.picture = placeholder()
    let panel = RecordingPanelView(model: model, feed: feed, previews: store(st)).tint(Brand.green).frame(height: height ?? RecordingPanelRules.floatingPanelHeight)
    let pad: CGFloat = 28
    let backdrop = LinearGradient(colors: dark ? [Color(white: 0.16), Color(white: 0.26)] : [Color(white: 0.82), Color(white: 0.94)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
    let size = NSSize(width: RecordingPanelView.width + pad * 2, height: (height ?? RecordingPanelRules.floatingPanelHeight) + pad * 2)
    render(panel.padding(pad).frame(width: size.width, height: size.height, alignment: .top).background(backdrop),
           size: size, dark: dark, name)
}

func withChat(_ st: RecordingPanelState) -> RecordingPanelState {
    var st = st
    st.overlays = OverlaySettings(chatOn: true, reactionsChosen: true)
    return st
}

// The R53 shots: the side column and the popped-out window, recording, Share lined up.
saveColumn(withChat(state(live: .activeSpeaker, queued: shareShot, recording: true)), width: 400, height: 900, "panel-list-side")
saveColumn(withChat(state(live: .activeSpeaker, queued: shareShot, recording: true)), width: 900, height: 700, "panel-list-window")
saveColumn(state(live: .myStage, recording: false, sharing: false), width: 400, height: 760, "panel-list-side-idle")
var alone = state(live: .myStage, recording: true, sharing: false)
alone.tiles = ShotTileRules.tiles(others: [], owner: owner, share: nil, recentSpeakers: [], live: .myStage, corner: .bottomRight, widthFraction: 0.25)
saveColumn(alone, width: 400, height: 760, "panel-list-side-alone")
var off = state(live: .myStage, recording: true, sharing: false)
off.studioOn = false
off.tiles = []
saveColumn(off, width: 400, height: 560, "panel-list-side-off")
var recordTake = state(live: .myStage, recording: true, sharing: false)
recordTake.mode = .record
recordTake.tiles = ShotTileRules.tiles(others: [], owner: owner, share: nil, recentSpeakers: [], live: .myStage, corner: .bottomRight, widthFraction: 0.25, mode: .record)
saveColumn(recordTake, width: 400, height: 700, "panel-list-side-record-take")

// 1. Recording, Ben's camera on air, Ana's share lined up, chat on.
let queuedShare = withChat(state(live: .activeSpeaker, queued: shareShot, recording: true))
saveColumn(queuedShare, width: 400, height: 900, "side-recording-queued")
// 2. Not recording: neutral, "Recording starts on", "Starts here"; nothing lined up; overlays off.
saveColumn(state(live: .myStage, recording: false, sharing: false), width: 400, height: 760, "side-not-recording")
// 3. Paused: amber label, frozen clock.
var paused = state(live: .onePerson(11), queued: .everyone, recording: true)
paused.recordingPhase = .paused
saveColumn(paused, width: 400, height: 760, "side-paused")
// 4. Narrow (a popped-out window at 360): the monitors stack, Recording on top; Auto paused after a manual cut.
var narrow = state(live: .everyone, queued: .onePerson(12), recording: true)
narrow.auto = .paused
narrow.canGoBack = true
saveColumn(narrow, width: 360, height: 1000, "side-narrow-stacked")
// 5. Someone started sharing: banner, their shot lined up (the share is not live).
var banner = state(live: .activeSpeaker, queued: shareShot, recording: true)
banner.notice = SwitcherNotice(kind: .sharing, text: "Cy Tran started sharing \u{00B7} \u{23CE} to cut", until: 8)
banner.auto = .on
saveColumn(banner, width: 400, height: 760, "side-someone-started-sharing")
// 6. Key map overlay.
saveColumn(state(live: .activeSpeaker, recording: true), width: 400, height: 760, keyMap: true, "side-key-map")
// 7. Notices: the share ended and the recording cut back; Next cleared with a reason.
var ended = state(live: .activeSpeaker, recording: true, sharing: false)
ended.notice = SwitcherNotice(kind: .info, text: "Cy Tran stopped sharing \u{00B7} back to Active speaker", until: 8)
ended.auto = .on
saveColumn(ended, width: 400, height: 640, "side-share-ended")
var cleared = state(live: .myStage, recording: true, sharing: false)
cleared.notice = SwitcherNotice(kind: .info, text: "Ben Okafor left \u{00B7} Next cleared", until: 8)
saveColumn(cleared, width: 400, height: 640, "side-next-cleared")
// 8. Popped out: three columns at 700; the section beside the shots at 1100.
saveColumn(withChat(state(live: .activeSpeaker, queued: shareShot, recording: true)), width: 700, height: 820, "popped-three-columns")
saveColumn(withChat(state(live: .activeSpeaker, queued: shareShot, recording: true)), width: 1100, height: 820, "popped-wide")
// R141: Everyone on air, one hidden; then folded, and a big meeting with everyone hidden.
var everyone = state(live: .everyone, recording: true, sharing: false)
everyone.hidden = [12]
saveColumn(everyone, width: 400, height: 900, "side-in-everyone")
UserDefaults.standard.set(false, forKey: "studio.inEveryoneOpen")
saveColumn(everyone, width: 400, height: 760, "side-in-everyone-folded")
UserDefaults.standard.set(true, forKey: "studio.inEveryoneOpen")
var crowd = everyone
crowd.people = (1...100).map { PanelPerson(id: UInt32($0), name: "Person \($0)") }
crowd.hidden = Set(1...100)
saveColumn(crowd, width: 400, height: 900, "side-in-everyone-crowd")
saveColumn(everyone, width: 1100, height: 820, "popped-wide-in-everyone")
// 9. The section folded.
UserDefaults.standard.set(false, forKey: "studio.onRecordingOpen")
saveColumn(withChat(state(live: .activeSpeaker, recording: true)), width: 400, height: 700, "side-section-collapsed")
UserDefaults.standard.set(true, forKey: "studio.onRecordingOpen")
// 10. The Bar's floating panel.
saveFloating(withChat(state(live: .activeSpeaker, queued: shareShot, recording: true)), dark: true, height: 700, "floating-dark")
saveFloating(state(live: .myStage, recording: false, sharing: false), dark: false, height: 640, "floating-light-idle")

// The gear popover: chat, reactions and fades.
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
saveGear(OverlaySettings(chatOn: true, reactionsChosen: nil), dark: true, "gear-popover-dark")
