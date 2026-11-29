// Off-screen render of the P3 surfaces (docs/specs/editor-redesign.md R43 to R54): shortcut sheet, Save sheet, and the
// page with splits. The real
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


/// A sheet's content on a solid sheet-coloured panel, as it sits in a window.
@MainActor
func saveSheet<V: View>(_ view: V, dark: Bool, _ name: String) {
    let root = view
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
    let hosting = NSHostingView(rootView: AnyView(root))
    let size = hosting.fittingSize
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    spin(1)
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    print("wrote \(name) \(Int(size.width))x\(Int(size.height))")
}

struct SaveSheetDemo: View {
    @State var name = "Reading class, Tuesday (edited)"
    @State var choice: SaveFor?
    @State var format: ExportFormat = .mp4
    @State var size: ExportQuality = .fullHD
    @State var byHand: Bool
    let estimate: String?
    init(choice: SaveFor?, format: ExportFormat = .mp4, size: ExportQuality = .fullHD, byHand: Bool = false, estimate: String?) {
        _choice = State(initialValue: choice); _format = State(initialValue: format)
        _size = State(initialValue: size); _byHand = State(initialValue: byHand); self.estimate = estimate
    }
    var body: some View {
        // The same mapping the editor uses: choosing a For sets the format and size.
        ExportOptionsContent(length: "40:07", name: $name,
                             choice: Binding(get: { SaveFor.matching(hevc: format.isHEVC, mov: format == .mov, maxHeight: size.maxHeight) },
                                             set: { if let c = $0 { format = c.hevc ? .mp4HEVC : .mp4; size = .matching(maxHeight: c.maxHeight) } }),
                             format: $format, size: $size, estimate: estimate, byHand: $byHand)
    }
}

MainActor.assumeIsolated {
    for dark in [false, true] {
        let tag = dark ? "dark" : "light"
        saveSheet(EditorShortcutSheet(), dark: dark, "1-shortcuts-\(tag)")
        saveSheet(SaveSheetDemo(choice: .sharing, estimate: SaveWords.size(bytes: 1_100_000_000)), dark: dark, "2-save-sharing-\(tag)")
    }
    // The other choices and the disclosure, light only.
    saveSheet(SaveSheetDemo(choice: .bestQuality, size: .original, estimate: SaveWords.size(bytes: 2_400_000_000)), dark: false, "3-save-best-light")
    saveSheet(SaveSheetDemo(choice: .smallFile, format: .mp4HEVC, size: .hd, estimate: SaveWords.size(bytes: 450_000_000)), dark: false, "4-save-small-light")
    saveSheet(SaveSheetDemo(choice: nil, format: .mov, size: .original, byHand: true, estimate: SaveWords.size(bytes: 2_400_000_000)), dark: true, "5-save-by-hand-open-dark")
    saveSheet(SaveSheetDemo(choice: .sharing, byHand: true, estimate: SaveWords.size(bytes: 1_100_000_000)), dark: false, "6-save-sharing-open-light")

    // The page with splits and a piece picked with X.
    let vm = EditorViewModel()
    var loaded = false
    Task { @MainActor in await vm.load(url: takeURL); loaded = true }
    while !loaded { spin(0.1) }
    spin(4)
    vm.trimStart = 38
    vm.trimEnd = vm.duration - 70
    vm.addCut(start: 1290, end: 1530)
    vm.dismissSelections()
    for t in [420.0, 900, 1700, 2300] { vm.seek(to: t); vm.splitAtPlayhead() }
    vm.seek(to: 1100)
    vm.pickPieceAtPlayhead()
    print("splits \(vm.splits) picked \(String(describing: vm.selection))")
    spin(1)
    let full = CGSize(width: 1512, height: 930)
    for dark in [false, true] {
        save(full, canSave: true, dark: dark, "7-page-splits-\(dark ? "dark" : "light")", vm: vm)
    }
    exit(0)
}
