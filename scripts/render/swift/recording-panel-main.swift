// Off-screen render of the recording panel (RecordingPanelView) with sample data: a fake
// roster of four, a plain grey stand-in for the program preview (never a real camera or
// person), Share + camera selected. Light and dark, plus a folded-choices variant while recording,
// and the Meeting window's side-panel version (the side column at its real 320 pt width, under
// the column's own "Shots" header, on a flat window-colour stand-in for the frost).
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

func save(_ state: RecordingPanelState, dark: Bool, _ name: String) {
    let model = RecordingPanelModel()
    model.state = state
    let feed = RecordingPreviewFeed()
    feed.picture = placeholder()
    let panel = RecordingPanelView(model: model, feed: feed).tint(Brand.green)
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

var shareCamera = RecordingPanelState()
shareCamera.shot = .shareAndCamera(personID: 11, corner: .topRight, widthFraction: 0.25)
shareCamera.choices = RecordingPanelRules.choices(ShotChoices(), showing: shareCamera.shot)
shareCamera.people = people
shareCamera.speakerName = "Ben Okafor"
save(shareCamera, dark: false, "recording-panel-light")
save(shareCamera, dark: true, "recording-panel-dark")

var everyone = shareCamera
everyone.shot = .everyone
everyone.recording = true
everyone.sendToMeeting = true
everyone.fades = false
save(everyone, dark: true, "recording-panel-dark-everyone-rec")

var side = shareCamera
side.shot = .sideBySide(11, 13)
side.choices = RecordingPanelRules.choices(ShotChoices(), showing: side.shot)
save(side, dark: false, "recording-panel-light-side-by-side")

// The side panel (R14.6): the column's header (title and close, as MeetingRootView draws them)
// over RecordingPanelView(style: .side) at MeetingTheme.sidePanelWidth.
func saveSide(_ state: RecordingPanelState, dark: Bool, height: CGFloat, _ name: String) {
    let model = RecordingPanelModel()
    model.state = state
    let feed = RecordingPreviewFeed()
    feed.picture = placeholder()
    let width = MeetingTheme.sidePanelWidth
    let column = VStack(spacing: 0) {
        HStack {
            Text("Shots").font(.system(size: 14, weight: .semibold))
            Spacer()
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).frame(height: 44)
        Divider().opacity(0.5)
        RecordingPanelView(model: model, feed: feed, style: .side).tint(Brand.green)
    }
    .frame(width: width, height: height)
    .background(dark ? Color(white: 0.13) : Color(white: 0.95))
    render(column, size: NSSize(width: width, height: height), dark: dark, name)
}

saveSide(shareCamera, dark: false, height: 760, "side-panel-light")
saveSide(shareCamera, dark: true, height: 760, "side-panel-dark")
saveSide(everyone, dark: true, height: 560, "side-panel-dark-everyone-rec")
saveSide(side, dark: false, height: 760, "side-panel-light-side-by-side")
