// Off-screen render of Settings > Studio as one calm page (studio-recording R38) with sample data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

let mac = CameraSource(id: "mac", name: "MacBook camera", kind: .builtIn)
let phone = CameraSource(id: "phone", name: "Sibhi\u{2019}s iPhone", kind: .continuity)
let desk = CameraSource(id: "desk", name: "Desk View", kind: .deskView)
let wifi = CameraSource(id: Camera2Rules.wifiPhoneUID, name: "Sibhi\u{2019}s iPhone (Wi-Fi)", kind: .phoneOverWiFi)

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
    var sources: [CameraSource]
    var slots: CameraSlots
    var library: ShotLibrary
    var startsHere: String = ShotBuiltIns.myStageID
    var meetingSees: String? = nil
    var secondInUse = true
    @State var chat: ChatOverlayStyle = .liveComments
    @State var start = false
    var body: some View {
        StudioPageContent(
            cards: CameraCardRules.cards(sources: sources, slots: slots), slots: slots,
            looks: LookGalleryRules.cards(library: library, startsHere: startsHere, meetingSees: meetingSees, secondCameraInUse: secondInUse, othersInMeeting: nil),
            library: library, chatStyle: $chat, startWithMeeting: $start,
            cameraPicture: { card in AnyView(SampleCamera(id: card.id)) },
            addPhone: {}, startsHereID: startsHere, meetingSeesID: meetingSees)
    }
}

struct SampleCamera: View {
    let id: String
    var body: some View {
        let v = id == "mac" ? 0 : (id == "phone" ? 1 : 2)
        SampleRoleArt(role: .activeSpeaker, variant: v)
    }
}

struct Sidebar: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(["General", "Devices", "Workspaces", "Studio", "Shortcuts", "Zoom", "YouTube", "Cues"], id: \.self) { n in
                Text(n).font(.system(size: 13)).padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(n == "Studio" ? Brand.green.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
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
        let size = CGSize(width: 1000, height: 1250)
        let base = lib([twoCameras(), talk(), interview()])
        // Two cameras in use, a third free; "Two angles" for the meeting.
        write(Window { Harness(sources: [mac, phone, desk], slots: CameraSlots(main: "mac", second: "phone"), library: base, meetingSees: "custom-two") },
              size: size, dark: dark, to: "two-cameras-\(tag)")
        // R39: a connected phone is one more card (second camera only), "Add a phone" ends the row.
        write(Window { Harness(sources: [mac, wifi], slots: CameraSlots(main: "mac", second: wifi.id), library: base, meetingSees: "custom-two") },
              size: size, dark: dark, to: "phone-card-\(tag)")
        // R40: Follow the speaker on a second-camera box.
        write(ShotEditorView(library: lib([twoCameras()]), live: .myStage, initialSelection: "custom-two", initialBox: "b")
                .noStrip().onClose {}.padding(20).frame(width: 900),
              size: CGSize(width: 900, height: 700), dark: dark, to: "editor-follow-\(tag)")
        // One camera: no "pick up to two"; the looks that need a second camera say so.
        write(Window { Harness(sources: [mac], slots: CameraSlots(main: "mac", second: nil), library: base, secondInUse: false) },
              size: CGSize(width: 1000, height: 1150), dark: dark, to: "one-camera-\(tag)")
        // No camera.
        write(Window { Harness(sources: [], slots: CameraSlots(main: nil, second: nil), library: base, secondInUse: false, chat: .off) },
              size: CGSize(width: 1000, height: 720), dark: dark, to: "no-camera-\(tag)")
        // Many looks (wraps).
        var many = [twoCameras(), talk(), interview()]
        for i in 1...9 { var d = talk(); d.id = "custom-m\(i)"; d.name = "Look \(i)"; many.append(d) }
        write(Window { Harness(sources: [mac, phone], slots: CameraSlots(main: "mac", second: "phone"), library: lib(many), startsHere: "custom-m3", chat: .window) },
              size: CGSize(width: 1000, height: 1700), dark: dark, to: "many-looks-\(tag)")
        // The moderation sheet.
        write(ChatModerationSheet(approveFirst: .constant(true), filterOn: .constant(true), words: ["spoiler", "refund"]),
              size: CGSize(width: 400, height: 380), dark: dark, to: "moderation-\(tag)")
        // The editor sheet: a main-camera box selected (camera look), and the chat box (placement).
        let shape = Binding.constant(WebcamShape.roundedRectangle)
        let look = EditorCameraLook(shape: shape, look: CameraLookModel(background: .constant(.blur), backgroundImage: .constant(""),
                                                                      removal: .constant(.automatic), mirror: .constant(true), chooseImage: {}))
        let editorLib = lib([talk()])
        write(ShotEditorView(library: editorLib, live: .myStage, initialSelection: "custom-talk", initialBox: "m")
                .noStrip().cameraLook(look).chatCorner(.constant(.bottomLeft)).onClose {}.padding(20).frame(width: 900),
              size: CGSize(width: 900, height: 760), dark: dark, to: "editor-camera-\(tag)")
        write(ShotEditorView(library: editorLib, live: .myStage, initialSelection: "custom-talk", initialBox: "c")
                .noStrip().cameraLook(look).chatCorner(.constant(.bottomLeft)).onClose {}.padding(20).frame(width: 900),
              size: CGSize(width: 900, height: 620), dark: dark, to: "editor-chat-\(tag)")
    }
}
