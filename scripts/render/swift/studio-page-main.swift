// Off-screen render of Settings > Studio as one calm page (studio-recording R38) with sample data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

/// R49.2: a scene saved before the camera picture (a main-camera box and a second-camera box) comes out with ONE "My camera" box.
func twoCameras() -> ShotDesign {
    let json = #"{"id":"custom-two","name":"Two angles","boxes":[{"id":"a","role":"camera1","rect":{"x":0,"y":0,"w":0.5,"h":1},"radius":0,"border":false,"fit":"fill","nameChip":false},{"id":"b","role":"camera2","rect":{"x":0.5,"y":0,"w":0.5,"h":1},"radius":0,"border":false,"fit":"fill","nameChip":false}],"background":{"kind":"colour","colour":"ink"},"locked":false}"#
    return try! JSONDecoder().decode(ShotDesign.self, from: Data(json.utf8))
}
func talk() -> ShotDesign {
    ShotDesign(id: "custom-talk", name: "Talk and screen", boxes: [
        ShotBox(id: "s", role: .share, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
        ShotBox(id: "m", role: .myCamera, rect: UnitRect(x: 0.74, y: 0.62, w: 0.24, h: 0.32), radius: 0.3, border: true),
        ShotBox(id: "c", role: .chat, rect: UnitRect(x: 0.03, y: 0.7, w: 0.4, h: 0.26))])
}
func interview() -> ShotDesign {
    ShotDesign(id: "custom-int", name: "Interview", boxes: [
        ShotBox(id: "s", role: .myScreen, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
        ShotBox(id: "a", role: .myCamera, rect: UnitRect(x: 0.03, y: 0.62, w: 0.22, h: 0.32), radius: 0.3, border: true),
        ShotBox(id: "b", role: .activeSpeaker, rect: UnitRect(x: 0.75, y: 0.62, w: 0.22, h: 0.32), radius: 0.3, border: true)])
}

func lib(_ extra: [ShotDesign]) -> ShotLibrary { var l = ShotLibrary(); for d in extra { l.save(d) }; return l }

struct Harness: View {
    var library: ShotLibrary
    var selected: String = ShotBuiltIns.myStageID
    var meetingSees: String? = nil
    var secondInUse = false
    var box: String? = nil
    @State var on = true
    @State var chat = true
    @State var reactions = true
    @State var start = false
    @State var shape: RecordingCameraShape = .rounded
    init(library: ShotLibrary, selected: String = ShotBuiltIns.myStageID, meetingSees: String? = nil, secondInUse: Bool = false,
         box: String? = nil, on: Bool = true, chat: Bool = true, shape: RecordingCameraShape = .rounded) {
        _shape = State(initialValue: shape)
        self.library = library; self.selected = selected; self.meetingSees = meetingSees; self.secondInUse = secondInUse; self.box = box
        _on = State(initialValue: on); _chat = State(initialValue: chat)
    }
    var body: some View {
        StudioPageContent(
            studioOn: $on, startWithMeeting: $start, chatOn: $chat, reactionsOn: $reactions, cameraShape: $shape,
            looks: LookGalleryRules.cards(library: library, startsHere: selected, othersInMeeting: nil),
            library: library, selectedID: selected,
            resetMessage: StudioSwitchRules.resetMessage(customCount: 3, editedCount: 0),
            editor: { id in AnyView(ShotEditorView(library: library, live: .myStage, initialSelection: id, initialBox: box)
                .inline()) })
    }
}

struct Sidebar: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(["General", "Devices", "Workspaces", "Recording", "Shortcuts", "Zoom", "YouTube", "Cues"], id: \.self) { n in
                Text(n).font(.system(size: 13)).padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(n == "Recording" ? Brand.green.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            }
            Spacer()
        }.padding(10).frame(width: 190).background(Color.secondary.opacity(0.08))
    }
}

struct Window<C: View>: View {
    @ViewBuilder var content: C
    var body: some View { HStack(spacing: 0) { Sidebar(); content } }
}

@MainActor func write<V: View>(_ view: V, size: CGSize, dark: Bool, to file: String) {
    let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
}

MainActor.assumeIsolated {
    for dark in [false, true] {
        let tag = dark ? "dark" : "light"
        let base = lib([twoCameras(), talk(), interview()])
        // The page: My stage selected (its editor inline), the strip with keys, one scene for the meeting.
        write(Window { Harness(library: base) },
              size: CGSize(width: 960, height: 1000), dark: dark, to: "scenes-\(tag)")
        // R48: a custom scene with its camera box selected (Shows and Delete under the canvas), and the same with none.
        write(Window { Harness(library: base, selected: "custom-talk") },
              size: CGSize(width: 960, height: 1050), dark: dark, to: "scene-none-\(tag)")
        write(Window { Harness(library: base, selected: "custom-talk", box: "m") },
              size: CGSize(width: 960, height: 1050), dark: dark, to: "scene-chat-\(tag)")
        // Off: the strip and the editor are folded away, one line says what Off means.
        write(Window { Harness(library: base, on: false) },
              size: CGSize(width: 960, height: 300), dark: dark, to: "off-\(tag)")
        // More than nine scenes: the strip scrolls, scenes past the ninth have no key.
        var many = [twoCameras(), talk(), interview()]
        for i in 1...6 { var d = talk(); d.id = "custom-m\(i)"; d.name = "Scene \(i)"; many.append(d) }
        write(Window { Harness(library: lib(many), selected: "custom-m3") },
              size: CGSize(width: 960, height: 1000), dark: dark, to: "many-\(tag)")
        // R60.5: the "Your camera in the recording" row, each shape chosen (scenes off folds the strip away so the row shows whole).
        for shape in RecordingCameraShape.allCases {
            write(Window { Harness(library: base, on: false, shape: shape) },
                  size: CGSize(width: 960, height: 620), dark: dark, to: "camera-shape-\(shape.rawValue)-\(tag)")
        }
        // R60.7: a scene card with My camera over a screen shows the chosen shape.
        write(Window { Harness(library: base, shape: .circle) }, size: CGSize(width: 960, height: 1000), dark: dark, to: "camera-shape-cards-circle-\(tag)")
        // Moderation sheet.
        write(ChatModerationSheet(approveFirst: .constant(true), filterOn: .constant(true), words: ["spoiler", "refund"]),
              size: CGSize(width: 400, height: 380), dark: dark, to: "moderation-\(tag)")
    }
}
