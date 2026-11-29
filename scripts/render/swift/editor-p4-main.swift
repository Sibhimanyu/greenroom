// Off-screen render of the P4 surfaces (docs/specs/editor-redesign.md R55 to R66): the lanes with layer edits, the
// inspector for a picked stretch and for a selected layer edit, and the no-layers explanations. The real
// EditorViewModel loads a synthetic 48-minute meeting take (staged figures and slides, synthetic voices
// and music; never a real recording) and the real EditorPage is laid out at several page sizes. The window
// toolbar is a stand-in strip; the slide still stands in for the player (AVPlayerLayer draws nothing into a bitmap).
import SwiftUI
import AppKit
import AVFoundation

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments[1]
let media = ProcessInfo.processInfo.environment["MEDIA"] ?? "."
let takeURL = URL(fileURLWithPath: "\(media)/take/Reading class.mp4")
let musicURL = URL(fileURLWithPath: "\(media)/Calm piano.m4a")

func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

/// Which synthetic slide shows at a time (the schedule media/list.txt was built from).
func slide(at t: Double) -> Int {
    let plan: [(Int, Double)] = [(0, 120), (1, 420), (2, 360), (5, 240), (3, 300), (4, 540), (6, 300), (1, 240), (5, 300), (0, 60)]
    var acc = 0.0
    for (i, d) in plan { acc += d; if t < acc { return i } }
    return 0
}

struct FakeToolbar: View {
    var canSave: Bool
    @State private var mode = "Edit"
    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Color(nsColor: .systemRed)).frame(width: 12, height: 12)
                Circle().fill(Color(nsColor: .systemYellow)).frame(width: 12, height: 12)
                Circle().fill(Color(nsColor: .systemGreen)).frame(width: 12, height: 12)
            }
            Image(systemName: "chevron.left").foregroundStyle(.secondary).padding(.leading, 12)
            VStack(alignment: .leading, spacing: 0) {
                Text("Reading class, Tuesday").font(.system(size: 13, weight: .semibold))
                Text("Meeting \u{00B7} 28 Nov 2026 \u{00B7} 4 people").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            GreenroomSegmented("Mode", selection: $mode, options: ["Watch", "Edit"], toolbar: true) { Text($0) }
                .frame(width: 160)
            Spacer()
            HStack(spacing: 14) {
                Image(systemName: "arrow.uturn.backward")
                Image(systemName: "arrow.uturn.forward").foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).frame(height: 30)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            Text("Save").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(canSave ? Color.white : Color.secondary)
                .padding(.horizontal, 14).frame(height: 28)
                .background(Capsule().fill(canSave ? Brand.buttonFill : Color.primary.opacity(0.06)))
            Image(systemName: "sidebar.right").padding(.horizontal, 10).frame(height: 30)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }
}

@MainActor
func save(_ page: CGSize, canSave: Bool, dark: Bool, _ name: String, vm: EditorViewModel, wait: Double = 2) {
    let size = NSSize(width: page.width, height: page.height + 53)
    let root = Page(size: page, canSave: canSave)
        .background(Color(nsColor: .windowBackgroundColor))
        .environmentObject(vm).environment(\.colorScheme, dark ? .dark : .light)
    let hosting = NSHostingView(rootView: AnyView(root.frame(width: size.width, height: size.height)))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.backgroundColor = dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.95, alpha: 1)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    spin(wait)
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    print("wrote \(name)")
}



// MARK: staged layer state

/// A recorded scene: a bubble on a shared screen (as in Tests/LayerEditUIRulesTests.swift).
func scene(shape: WebcamShape = .circle, background: CameraBackground = .normal, alpha: String? = nil) -> LayerScene {
    let canvas = CGSize(width: 1920, height: 1080)
    var layout = StageLayout()
    layout.shape = shape
    var s = StageScene()
    s.layout = layout
    s.background = background
    var out = LayerScene(scene: s, contentRect: CGRect(origin: .zero, size: canvas),
                         cameraRect: CGRect(x: 1400, y: 560, width: 460, height: 460),
                         screenSize: CGSize(width: 1920, height: 1080), cameraSize: CGSize(width: 1280, height: 720),
                         whiteboardMode: false, marksPresent: false, canvas: canvas)
    if let alpha { out.alpha = alpha }
    return out
}

/// The take's recorded looks: a mask most of the time, none from 2000 s to 2160 s, a Rounded look from 700 s.
func staged() -> (index: LayerSceneIndex, edits: LayerEditSet) {
    var t = LayerTimeline()
    t.observe(scene(background: .blur, alpha: "backgroundEffect"), at: 0)
    t.observe(scene(shape: .roundedRectangle, background: .blur, alpha: "backgroundEffect"), at: 700)
    t.observe(scene(alpha: "none"), at: 2000)
    t.observe(scene(background: .blur, alpha: "backgroundEffect"), at: 2160)
    var set = LayerEditSet()
    set.add(.hideCamera(start: 840, end: 960))
    set.add(.blur(NormRect(x: 0.08, y: 0.14, width: 0.5, height: 0.34), strength: 0.7, start: 1560, end: 1800))
    set.add(.shape(.square, start: 1100, end: 1180))
    set.add(.background(.blur, start: 1900, end: 2300))
    set.add(.shape(.cutout, start: 2050, end: 2120))
    return (LayerSceneIndex(events: t.events), set)
}

func makeSource() -> LayerSource {
    let folder = URL(fileURLWithPath: "/tmp/none layers")
    let doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
    return LayerSource(folder: folder, screen: folder, camera: folder, mask: nil,
                       canvas: CGSize(width: 1920, height: 1080), document: doc)
}

struct Page: View {
    @EnvironmentObject var vm: EditorViewModel
    let size: CGSize
    let canSave: Bool
    var body: some View {
        VStack(spacing: 0) {
            FakeToolbar(canSave: canSave)
            Divider()
            EditorPage(size: size) { Text("Transcript").padding() }
        }
        .environment(\.editorPictureStandIn, { picture in
            AnyView(StandIn(picture: picture, slideNumber: slide(at: vm.playhead)))
        })
    }
}

/// A staged picture: the screen plate, the camera bubble unless a hide edit covers the playhead, and the soft
/// patch a screen blur gives. The real frames are checked by scripts/rebuild-layers.sh, not here.
struct StandIn: View {
    @EnvironmentObject var vm: EditorViewModel
    let picture: CGSize
    let slideNumber: Int
    var body: some View {
        let t = vm.playhead - vm.layers.videoStart
        let active = vm.layers.activeSource != nil ? vm.layers.edits.active(at: t) : []
        let hidden = active.contains { $0.kind == .hideCamera }
        ZStack(alignment: .topLeading) {
            Image(nsImage: NSImage(contentsOfFile: "\(media)/plate-\(slideNumber).png")!)
                .resizable().aspectRatio(contentMode: .fill)
            ForEach(active.filter { $0.kind == .blurRegion }) { edit in
                if let r = edit.region {
                    Rectangle().fill(.ultraThinMaterial)
                        .overlay(Image(nsImage: NSImage(contentsOfFile: "\(media)/plate-\(slideNumber).png")!)
                            .resizable().aspectRatio(contentMode: .fill).blur(radius: 18).opacity(0.0))
                        .frame(width: r.width * picture.width, height: r.height * picture.height)
                        .overlay(Rectangle().fill(Color.gray.opacity(0.55)))
                        .offset(x: r.x * picture.width, y: r.y * picture.height)
                }
            }
            if !hidden {
                Image(nsImage: NSImage(contentsOfFile: "\(media)/camera.png")!)
                    .resizable().clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 3))
                    .frame(width: picture.width * 0.155, height: picture.width * 0.155)
                    .offset(x: picture.width * 0.82, y: picture.height * 0.66)
            }
        }
        .frame(width: picture.width, height: picture.height)
        .clipped()
    }
}


MainActor.assumeIsolated {
    let vm = EditorViewModel()
    var loaded = false
    Task { @MainActor in await vm.load(url: takeURL); loaded = true }
    while !loaded { spin(0.1) }
    spin(4)
    vm.trimStart = 38
    vm.trimEnd = vm.duration - 70
    vm.addCut(start: 1290, end: 1530)
    vm.dismissSelections()
    let full = CGSize(width: 1512, height: 930)
    let (index, edits) = staged()
    @MainActor func stage(on: Bool, _ availability: LayerAvailability) {
        vm.layers.stageForRender(availability, on: on, edits: on ? edits : LayerEditSet(), sceneIndex: index, videoStart: 0)
        vm.dismissSelections()
        vm.objectWillChange.send()
    }
    @MainActor func shoot(_ name: String) {
        spin(1)
        for dark in [false, true] { save(full, canSave: true, dark: dark, "\(name)-\(dark ? "dark" : "light")", vm: vm) }
    }

    // 1. The lanes: nothing selected, the playhead on the hidden camera.
    stage(on: true, .usable(makeSource()))
    vm.seek(to: 900)
    shoot("1-lanes")

    // 2. A picked stretch (14:00 to 16:20): the screen and camera actions.
    vm.seek(to: 1400)
    vm.selection = 1380...1520
    shoot("2-pick-actions")

    // 2b. A picked stretch over the stretch that had no person cut-out (2000 to 2160 s): Cutout and Background are off with the reason.
    vm.selection = 2010...2150
    vm.seek(to: 2050)
    shoot("2b-pick-no-cutout")

    // 3. A selected camera edit (hidden), and 4. a selected blur.
    vm.dismissSelections()
    vm.seek(to: 900)
    vm.selectLayerEdit(id: vm.layers.edits.edits[0].id)
    shoot("3-camera-edit-hidden")
    vm.seek(to: 1600)
    vm.selectLayerEdit(id: vm.layers.edits.edits[1].id)
    shoot("4-blur-edit")
    vm.dismissSelections()
    vm.seek(to: 2060)
    vm.selectLayerEdit(id: vm.layers.edits.edits[4].id)
    shoot("4b-shape-edit-partial")

    // 5. The explanations: no layers with the take; layers that cannot be read; layers there but not in use.
    stage(on: false, .none)
    vm.seek(to: 900)
    shoot("5-no-layers")
    stage(on: false, .unavailable(LayerSourceRules.missingLine))
    vm.selection = 1380...1520
    shoot("6-unusable-pick")
    stage(on: false, .usable(makeSource()))
    vm.selection = 1380...1520
    shoot("7-usable-off-pick")
    exit(0)
}
