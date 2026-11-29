// Off-screen render of the Watch page's one "Takes and clips" list
// (docs/specs/editor-redesign.md R7 to R14): takes in time order, clips nested under
// their take, an edited version after its take, a typed name, and a row in rename.
// Light and dark.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + Double(minute) * 60) }
func url(_ name: String) -> URL { URL(fileURLWithPath: "/s/\(name)") }
func take(_ name: String, _ minute: Int, _ stamp: String, _ length: Double, custom: String? = nil, editedFrom: String? = nil) -> TakeClipItem {
    TakeClipItem(id: url(name), kind: .take, date: at(minute), length: length, stamp: stamp,
                 customName: custom, clipOf: nil, editedFrom: editedFrom)
}
func clip(_ name: String, _ minute: Int, _ stamp: String, _ length: Double, of take: String?, custom: String? = nil) -> TakeClipItem {
    TakeClipItem(id: url(name), kind: .clip, date: at(minute), length: length, stamp: stamp,
                 customName: custom, clipOf: take, editedFrom: nil)
}

let items = [
    take("a.mp4", 0, "9:41 AM", 2930),
    clip("c1.mp4", 10, "12:34", 130, of: "a.mp4", custom: "Reading the poem"),
    clip("c2.mp4", 20, "12:51", 48, of: "a.mp4", custom: "Priya's answer"),
    take("a-edit.mp4", 50, "11:20 AM", 2407, editedFrom: "a.mp4"),
    take("b.mp4", 60, "10:34 AM", 372),
    clip("c3.mp4", 70, "12:34", 65, of: "b.mp4"),
]
let rows = TakesAndClips.rows(items)

struct Card: View {
    let playing: URL
    var renaming: URL?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TAKES AND CLIPS")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Brand.text)
            SessionTakesList(rows: rows, playing: playing, exportable: [url("a.mp4")], initialRenaming: renaming)
        }
        .padding(16)
        .frame(width: 320, height: 420, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

func save(_ view: some View, _ dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
    let size = NSSize(width: 360, height: 460)
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    save(Card(playing: url("a.mp4")), dark, "list-\(suffix)")
    save(Card(playing: url("c2.mp4")), dark, "list-clip-playing-\(suffix)")
    save(Card(playing: url("a.mp4"), renaming: url("b.mp4")), dark, "list-rename-\(suffix)")
}
