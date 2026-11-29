// Off-screen render of the whole editor page (docs/specs/editor-redesign.md R31 to R40). The real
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
            AnyView(ZStack {
                Image(nsImage: NSImage(contentsOfFile: "\(media)/slide-\(slide(at: vm.playhead)).png")!)
                    .resizable().aspectRatio(contentMode: .fit)
                AnnotationPreviewOverlay(containerSize: picture)
            })
        })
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

MainActor.assumeIsolated {
    let vm = EditorViewModel()
    var loaded = false
    Task { @MainActor in await vm.load(url: takeURL); loaded = true }
    while !loaded { spin(0.1) }
    spin(4) // waveforms, first thumbnails
    print("loaded: \(vm.hasVideo) duration \(vm.duration) voices \(vm.voices.entries.count)")

    let full = CGSize(width: 1512, height: 930)     // a 1512x982 screen, under its 52 pt toolbar
    let laptop = CGSize(width: 1180, height: 708)   // the page minimum, 1180x760
    let wide = CGSize(width: 1920, height: 1000)
    let huge = CGSize(width: 2560, height: 1350)
    let both = [false, true]

    @MainActor func shoot(_ tag: String, sizes: [(String, CGSize)], canSave: Bool, schemes: [Bool] = both) {
        for (sizeName, size) in sizes {
            for dark in schemes {
                save(size, canSave: canSave, dark: dark, "\(tag)-\(sizeName)-\(dark ? "dark" : "light")", vm: vm)
            }
        }
    }
    let two = [("full", full), ("laptop", laptop)]

    // A typical session of edits on a 48-minute meeting.
    vm.trimStart = 38
    vm.trimEnd = vm.duration - 70
    vm.addCut(start: 1290, end: 1530)
    vm.addCut(start: 2280, end: 2340)
    vm.applySpeed(factor: 2, from: 1930, to: 2160)
    vm.beginAnnotationPlacement(.blur)
    vm.placeAnnotation(rect: CGRect(x: 0.06, y: 0.27, width: 0.42, height: 0.42))
    vm.setAnnotationRange(id: vm.annotations[0].id, start: 1560, end: 1800)
    vm.setOverlayAudio(url: musicURL)
    spin(1)
    vm.dismissSelections()
    vm.seek(to: 900)

    shoot("1-nothing", sizes: two, canSave: true)

    vm.selection = 820...1010
    shoot("2-range", sizes: two, canSave: true)

    vm.selectAnnotation(id: vm.annotations[0].id)
    vm.seek(to: 1620)
    shoot("3-blur", sizes: two, canSave: true)

    vm.selectMusic()
    vm.seek(to: 900)
    shoot("4-music", sizes: two, canSave: true)

    // The other subjects, full size only.
    vm.selectVoice(file: vm.voices.entries[1].file)
    shoot("5-voice", sizes: [("full", full)], canSave: true, schemes: [false])
    vm.selectCut(id: vm.cuts[0].id)
    shoot("6-cut", sizes: [("full", full)], canSave: true, schemes: [false])
    vm.selectSpeed(id: vm.speedSegments[0].id)
    shoot("7-speed", sizes: [("full", full)], canSave: true, schemes: [false])
    vm.dismissSelections()
    vm.selection = 820...1010
    vm.speedPanelOpen = true
    shoot("8-range-speed-open", sizes: [("full", full)], canSave: true, schemes: [false])
    vm.speedPanelOpen = false

    // Fluid at large sizes: no gap beside the inspector.
    vm.dismissSelections()
    shoot("9-nothing", sizes: [("1920", wide), ("2560", huge)], canSave: true)
    vm.selection = 820...1010
    shoot("9-range", sizes: [("1920", wide), ("2560", huge)], canSave: true, schemes: [false])
    exit(0)
}
