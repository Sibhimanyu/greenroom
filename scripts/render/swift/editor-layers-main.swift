// Off-screen render of the editor's Layers row (docs/specs/editor-layers.md R1, R2): the switch off, on, and the
// disabled row with each one-line reason. Light and dark.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

struct Holder: View {
    @State var isOn: Bool
    let usable: Bool
    let line: String?
    var body: some View {
        EditorLayersContent(usable: usable, line: line, isOn: $isOn)
            .padding(20)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

func save(_ view: some View, _ dark: Bool, _ name: String) {
    let width: CGFloat = 860
    let hosting = NSHostingView(rootView: view.frame(width: width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.colorScheme, dark ? .dark : .light))
    let fitted = hosting.fittingSize
    hosting.frame = NSRect(origin: .zero, size: NSSize(width: width, height: fitted.height))
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    save(Holder(isOn: false, usable: true, line: nil), dark, "off-\(suffix)")
    save(Holder(isOn: true, usable: true, line: nil), dark, "on-\(suffix)")
    save(Holder(isOn: false, usable: false, line: "This take's layers could not be read, so the recording is used."), dark, "unreadable-\(suffix)")
    save(Holder(isOn: false, usable: false, line: "This take's layers were saved by another version of Greenroom, so the recording is used."), dark, "version-\(suffix)")
}
