// Off-screen render of the P5 surfaces (docs/specs/editor-redesign.md R67 to R76): the camera mid-drag with snap guides,
// diamonds on the Camera lane, the inspector for a camera change, a selected blur box with handles. The real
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
func save(_ page: CGSize, canSave: Bool, dark: Bool, _ name: String, vm: EditorViewModel, wait: Double = 2, staged: NormRect? = nil) {
    let size = NSSize(width: page.width, height: page.height + 53)
    let root = Page(size: page, canSave: canSave)
        .background(Color(nsColor: .windowBackgroundColor))
        .environmentObject(vm).environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.viewerStagedDrag, staged)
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

/// The take's recorded looks (a mask throughout) and the layer edits: a blur, a hide, and the camera changes (a Jump to the
/// top left at 10:00, a Glide to the bottom left at 20:00 over 0.8 s, a Jump back to the top right at 30:00).
func staged() -> (index: LayerSceneIndex, edits: LayerEditSet) {
    var t = LayerTimeline()
    t.observe(scene(background: .blur, alpha: "backgroundEffect"), at: 0)
    var set = LayerEditSet()
    set.add(.hideCamera(start: 840, end: 960))
    set.add(.blur(NormRect(x: 0.08, y: 0.14, width: 0.5, height: 0.34), strength: 0.7, start: 1560, end: 1800))
    let takeEnd = 2900.0
    let tl = NormRect(x: 0.045, y: 0.06, width: 0.24, height: 0.427)
    let bl = NormRect(x: 0.045, y: 0.513, width: 0.24, height: 0.427)
    let tr = NormRect(x: 0.715, y: 0.06, width: 0.24, height: 0.427)
    let rec = NormRect(x: 0.715, y: 0.513, width: 0.24, height: 0.427)
    set = CameraChanges.placing(tl, at: 600, glide: false, from: rec, in: set, takeEnd: takeEnd).set
    set = CameraChanges.placing(bl, at: 1200, glide: true, duration: 0.8, from: tl, in: set, takeEnd: takeEnd).set
    set = CameraChanges.placing(tr, at: 1800, glide: false, from: bl, in: set, takeEnd: takeEnd).set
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

/// A staged picture: the screen plate, the camera bubble where the real rules put it at the playhead (so the viewer's
/// ring sits on it) unless a hide edit covers it, and the soft patch a screen blur gives. The real frames are checked by
/// scripts/rebuild-layers.sh, not here.
struct StandIn: View {
    @EnvironmentObject var vm: EditorViewModel
    let picture: CGSize
    let slideNumber: Int
    var body: some View {
        let t = vm.playhead - vm.layers.videoStart
        let active = vm.layers.activeSource != nil ? vm.layers.edits.active(at: t) : []
        let hidden = active.contains { $0.kind == .hideCamera }
        let rect = vm.cameraInfo?.rect ?? NormRect(x: 0.715, y: 0.513, width: 0.24, height: 0.427)
        ZStack(alignment: .topLeading) {
            Image(nsImage: NSImage(contentsOfFile: "\(media)/plate-\(slideNumber).png")!)
                .resizable().aspectRatio(contentMode: .fill)
            ForEach(active.filter { $0.kind == .blurRegion }) { edit in
                if let r = edit.region {
                    Rectangle().fill(Color.gray.opacity(0.55))
                        .frame(width: r.width * picture.width, height: r.height * picture.height)
                        .offset(x: r.x * picture.width, y: r.y * picture.height)
                }
            }
            if !hidden {
                Image(nsImage: NSImage(contentsOfFile: "\(media)/camera.png")!)
                    .resizable().clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 3))
                    .frame(width: rect.width * picture.width, height: rect.width * picture.width)
                    .offset(x: rect.x * picture.width, y: rect.y * picture.height)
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

    stage(on: true, .usable(makeSource()))
    let changes = CameraChanges.changes(in: vm.layers.edits)

    // 1. The camera mid-drag near the top right spot at 31:00 (after the last change): snap guides, dashed spots, the label.
    vm.seek(to: 1860)
    vm.cameraBoxSelected = true
    vm.viewerHasFocus = true
    vm.objectWillChange.send()
    @MainActor func shootStaged(_ name: String, _ box: NormRect) {
        spin(1)
        for dark in [false, true] {
            save(full, canSave: true, dark: dark, "\(name)-\(dark ? "dark" : "light")", vm: vm, staged: box)
        }
    }
    // 8 points off the top right spot, in canvas fractions.
    shootStaged("1-camera-mid-drag", NormRect(x: 0.715 - 0.012, y: 0.06 + 0.012, width: 0.24, height: 0.427))

    // 2. The camera selected (ring and handles), the playhead on the Glide's diamond: lanes with diamonds, inspector page (Glide).
    vm.dismissSelections()
    vm.selectLayerEdit(id: changes[1].id)
    shoot("2-camera-change-glide")

    // 3. A Jump selected: the inspector's page for it.
    vm.dismissSelections()
    vm.selectLayerEdit(id: changes[0].id)
    shoot("3-camera-change-jump")

    // 4. A selected blur box with its eight handles.
    vm.dismissSelections()
    vm.seek(to: 1600)
    vm.selectLayerEdit(id: vm.layers.edits.edits[1].id)
    vm.viewerHasFocus = true
    shoot("4-blur-box-handles")

    // 5. The mark pill over a light picture (the white slide): legible.
    vm.dismissSelections()
    vm.seek(to: 300)
    shoot("5-mark-pill-light-picture")

    // 6. A cropped picture (the right 60 percent kept): the camera and a blur box map through the crop.
    vm.cropRect = CGRect(x: 0.4, y: 0, width: 0.6, height: 1)
    vm.dismissSelections()
    vm.seek(to: 1860)
    vm.selectCameraBox()
    shoot("6-cropped-camera")
    vm.seek(to: 1600)
    vm.selectLayerEdit(id: vm.layers.edits.edits[1].id)
    shoot("6b-cropped-blur")
    exit(0)
}
