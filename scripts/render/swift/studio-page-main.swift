// Off-screen render of Settings > Studio as one calm page (studio-recording R38) with sample data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func twoCameras() -> ShotDesign {
    ShotDesign(id: "custom-two", name: "Two angles", boxes: [
        ShotBox(id: "a", role: .camera1, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 1)),
        ShotBox(id: "b", role: .camera2, rect: UnitRect(x: 0.5, y: 0, w: 0.5, h: 1))])
}
func talk() -> ShotDesign {
    ShotDesign(id: "custom-talk", name: "Talk and screen", boxes: [
        ShotBox(id: "s", role: .share, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
        ShotBox(id: "m", role: .camera1, rect: UnitRect(x: 0.74, y: 0.62, w: 0.24, h: 0.32), radius: 0.3, border: true),
        ShotBox(id: "c", role: .chat, rect: UnitRect(x: 0.03, y: 0.7, w: 0.4, h: 0.26))])
}
func interview() -> ShotDesign {
    ShotDesign(id: "custom-int", name: "Interview", boxes: [
        ShotBox(id: "s", role: .myScreen, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
        ShotBox(id: "a", role: .camera1, rect: UnitRect(x: 0.03, y: 0.62, w: 0.22, h: 0.32), radius: 0.3, border: true),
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
    @State var chat: ChatOverlayStyle = .liveComments
    @State var start = false
    init(library: ShotLibrary, selected: String = ShotBuiltIns.myStageID, meetingSees: String? = nil, secondInUse: Bool = false,
         box: String? = nil, on: Bool = true, chat: ChatOverlayStyle = .liveComments) {
        self.library = library; self.selected = selected; self.meetingSees = meetingSees; self.secondInUse = secondInUse; self.box = box
        _on = State(initialValue: on); _chat = State(initialValue: chat)
    }
    var body: some View {
        let shape = Binding.constant(WebcamShape.roundedRectangle)
        let look = EditorCameraLook(shape: shape, look: CameraLookModel(background: .constant(.blur), backgroundImage: .constant(""),
                                                                      removal: .constant(.automatic), mirror: .constant(true), chooseImage: {}))
        StudioPageContent(
            studioOn: $on, startWithMeeting: $start,
            looks: LookGalleryRules.cards(library: library, startsHere: selected, meetingSees: meetingSees, secondCameraInUse: secondInUse, othersInMeeting: nil),
            library: library, selectedID: selected, meetingSeesID: meetingSees,
            resetMessage: StudioSwitchRules.resetMessage(customCount: 3, editedCount: 0),
            editor: { id in AnyView(ShotEditorView(library: library, live: .myStage, initialSelection: id, initialBox: box)
                .inline().cameraLook(look).chatCorner(.constant(.bottomLeft)).chatStyle($chat, moderate: {})) })
    }
}

struct Sidebar: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(["General", "Devices", "Workspaces", "Scenes", "Shortcuts", "Zoom", "YouTube", "Cues"], id: \.self) { n in
                Text(n).font(.system(size: 13)).padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(n == "Scenes" ? Brand.green.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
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
        write(Window { Harness(library: base, meetingSees: "custom-two") },
              size: CGSize(width: 960, height: 1000), dark: dark, to: "scenes-\(tag)")
        // A custom scene selected with its Chat box: the chat style lives in the inspector.
        write(Window { Harness(library: base, selected: "custom-talk", secondInUse: true, box: "c") },
              size: CGSize(width: 960, height: 1050), dark: dark, to: "scene-chat-\(tag)")
        // Off: the strip and the editor are folded away, one line says what Off means.
        write(Window { Harness(library: base, on: false) },
              size: CGSize(width: 960, height: 300), dark: dark, to: "off-\(tag)")
        // More than nine scenes: the strip scrolls, scenes past the ninth have no key.
        var many = [twoCameras(), talk(), interview()]
        for i in 1...6 { var d = talk(); d.id = "custom-m\(i)"; d.name = "Scene \(i)"; many.append(d) }
        write(Window { Harness(library: lib(many), selected: "custom-m3") },
              size: CGSize(width: 960, height: 1000), dark: dark, to: "many-\(tag)")
        // Moderation sheet.
        write(ChatModerationSheet(approveFirst: .constant(true), filterOn: .constant(true), words: ["spoiler", "refund"]),
              size: CGSize(width: 400, height: 380), dark: dark, to: "moderation-\(tag)")
    }
}
