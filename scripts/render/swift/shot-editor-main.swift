// Off-screen render of the shot editor (studio-recording R33.7) with sample data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func custom() -> ShotDesign {
    ShotDesign(id: "custom-talk", name: "Talk and screen", boxes: [
        ShotBox(id: "s", role: .share, rect: UnitRect(x: 0.03, y: 0.06, w: 0.68, h: 0.68)),
        ShotBox(id: "a", role: .activeSpeaker, rect: UnitRect(x: 0.74, y: 0.06, w: 0.24, h: 0.24), radius: 0.3, border: true, nameChip: true),
        ShotBox(id: "b", role: .secondSpeaker, rect: UnitRect(x: 0.74, y: 0.34, w: 0.24, h: 0.24), radius: 0.3, border: true, nameChip: true),
        ShotBox(id: "c", role: .chat, rect: UnitRect(x: 0.03, y: 0.78, w: 0.5, h: 0.2)),
        ShotBox(id: "m", role: .myCamera, rect: UnitRect(x: 0.74, y: 0.62, w: 0.24, h: 0.24), radius: 1, border: true),
    ])
}

var libraryCustom: ShotLibrary { var l = ShotLibrary(); l.save(custom()); return l }
var libraryEdited: ShotLibrary {
    var l = libraryCustom
    var e = ShotBuiltIns.design("everyone")!
    e.boxes[0].rect = UnitRect(x: 0.05, y: 0.05, w: 0.9, h: 0.9); e.boxes[0].radius = 0.2; e.boxes[0].border = true
    e.background = ShotBackground(kind: .colour, colour: .body)
    l.save(e)
    return l
}

struct Page: View {
    let editor: ShotEditorView
    var body: some View {
        Form { Section("Shots") { editor } }
            .formStyle(.grouped).scrollContentBackground(.hidden)
            .frame(width: 780)
    }
}

struct Shot1: Identifiable { let id: String; let page: AnyView }

@MainActor func write<V: View>(_ view: V, size: CGSize, dark: Bool, to file: String) {
    let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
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
    for dark in [false, true] {
        let tag = dark ? "dark" : "light"
        // A custom shot, one box selected, live on the recording.
        write(Page(editor: ShotEditorView(library: libraryCustom, live: .design(custom()), initialSelection: "custom-talk", initialBox: "a")),
              size: CGSize(width: 780, height: 760), dark: dark, to: "custom-selected-\(tag)")
        // The canvas inspector with nothing selected.
        write(Page(editor: ShotEditorView(library: libraryCustom, live: .myStage, initialSelection: "custom-talk")),
              size: CGSize(width: 780, height: 760), dark: dark, to: "custom-canvas-\(tag)")
        // A built-in that was edited: Everyone with a rounded, bordered grid on a slate canvas.
        write(Page(editor: ShotEditorView(library: libraryEdited, live: .myStage, initialSelection: "everyone", initialBox: "everyone-1")),
              size: CGSize(width: 780, height: 760), dark: dark, to: "builtin-edited-\(tag)")
        // Nothing yet: the plain library, the first built-in.
        write(Page(editor: ShotEditorView(library: ShotLibrary(), live: .myStage)),
              size: CGSize(width: 780, height: 760), dark: dark, to: "plain-\(tag)")
    }
}
