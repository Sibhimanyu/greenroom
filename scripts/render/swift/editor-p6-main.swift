// Off-screen render of the P6 surfaces (docs/specs/editor-redesign.md R77 to R90): three takes of one staged session on one
// timeline, the join chips, the take switcher and the "Add a take..." list open, a joined take's and a marked clip's page,
// "Mark as a clip", and the Watch page's list with an edited version after its take. The real EditorViewModel loads the
// synthetic 48-minute take of editor-p2.sh (never a real recording); Take 2 and Take 3 are slides made by editor-p6.sh.
import SwiftUI
import AppKit
import AVFoundation

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments[1]
let media = ProcessInfo.processInfo.environment["MEDIA"] ?? "."
let made = ProcessInfo.processInfo.environment["P6_STAGE"] ?? "."
let root = URL(fileURLWithPath: "\(made)/recs")
setenv("P6_ROOT", root.path, 1)

func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

// MARK: the staged session on disk

let fm = FileManager.default
let session = root.appendingPathComponent("Reading class, Tuesday", isDirectory: true)
let take1 = session.appendingPathComponent("Reading class.mp4")
let take2 = session.appendingPathComponent("Take 2.mp4")
let take3 = session.appendingPathComponent("Take 3.mp4")
let edited = root.appendingPathComponent("Reading class, Tuesday \u{2013} Edited", isDirectory: true)
let editedTake = edited.appendingPathComponent("Take 1 (edited).mp4")

func day(_ hour: Int, _ minute: Int) -> Date {
    Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date(timeIntervalSinceNow: -86_400))!
}

func stageSession() {
    try? fm.removeItem(at: root)
    try! fm.createDirectory(at: session, withIntermediateDirectories: true)
    try! fm.createDirectory(at: edited, withIntermediateDirectories: true)
    try! fm.copyItem(at: URL(fileURLWithPath: "\(media)/take/Reading class.mp4"), to: take1)
    try! fm.copyItem(at: URL(fileURLWithPath: "\(media)/take/Reading class voices"),
                     to: session.appendingPathComponent("Reading class voices"))
    try! fm.copyItem(at: URL(fileURLWithPath: "\(made)/Take 2.mp4"), to: take2)
    try! fm.copyItem(at: URL(fileURLWithPath: "\(made)/Take 3.mp4"), to: take3)
    // Take 3 saved layers (its stretch reads "As recorded"); Take 2 saved none and no voices.
    let layers = LayerStore.folder(for: take3)
    try! fm.createDirectory(at: layers, withIntermediateDirectories: true)
    try! Data("{}".utf8).write(to: layers.appendingPathComponent(LayerStore.documentName))
    // Marks: two on Take 1, one on Take 2. Their clip files are named in session.json, as renaming on the Watch page does.
    let poem = SessionClip(startMs: 750_000, endMs: 880_000, markedAt: day(9, 41).addingTimeInterval(-2930 + 880))
    let priya = SessionClip(startMs: 1_610_000, endMs: 1_658_000, markedAt: day(9, 41).addingTimeInterval(-2930 + 1658))
    let homework = SessionClip(startMs: 300_000, endMs: 365_000, markedAt: day(10, 34).addingTimeInterval(-372 + 365))
    _ = SessionClipStore.save([poem, priya], for: take1)
    _ = SessionClipStore.save([homework], for: take2)
    var names: [String: String] = ["Take 3.mp4": "Homework review"]
    for (clip, take, name) in [(poem, take1, "Reading the poem"), (priya, take1, "Priya's answer"), (homework, take2, "Homework")] {
        let file = SessionClipExporter.exportURL(for: clip, from: take)
        try! fm.copyItem(at: take3, to: file)
        try! fm.setAttributes([.modificationDate: clip.markedAt], ofItemAtPath: file.path)
        names[file.lastPathComponent] = name
    }
    SessionMetadata(title: "Reading class, Tuesday", names: names).save(in: session)
    try! fm.setAttributes([.modificationDate: day(9, 41)], ofItemAtPath: take1.path)
    try! fm.setAttributes([.modificationDate: day(10, 34)], ofItemAtPath: take2.path)
    try! fm.setAttributes([.modificationDate: day(11, 2)], ofItemAtPath: take3.path)
    // An edit saved earlier from Take 1: its own session, linked back (R88).
    try! fm.copyItem(at: take3, to: editedTake)
    try! fm.setAttributes([.modificationDate: day(11, 20)], ofItemAtPath: editedTake.path)
    SessionMetadata(title: "Reading class, Tuesday \u{2013} Edited",
                    editedFrom: EditSource.of(take: take1, recordingsRoot: root)).save(in: edited)
}

/// Which slide shows: the 48-minute take's schedule, then the joined takes' own slides.
@MainActor func slide(at t: Double, vm: EditorViewModel) -> Int {
    if t >= vm.duration {
        return vm.playingMergeIndex.map { vm.mergeClips[$0].url == take2 ? 3 : 6 } ?? 3
    }
    let plan: [(Int, Double)] = [(0, 120), (1, 420), (2, 360), (5, 240), (3, 300), (4, 540), (6, 300), (1, 240), (5, 300), (0, 60)]
    var acc = 0.0
    for (i, d) in plan { acc += d; if t < acc { return i } }
    return 0
}

// MARK: the page

/// The window's toolbar as a strip, with the real take switcher under the title.
struct FakeToolbar: View {
    @EnvironmentObject var vm: EditorViewModel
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
                EditorTakeSwitcher(line: vm.takeLine ?? "", rows: vm.takeSwitchRows)
            }
            .frame(maxWidth: 280, alignment: .leading)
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
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14).frame(height: 28)
                .background(Capsule().fill(Brand.buttonFill))
            Image(systemName: "sidebar.right").padding(.horizontal, 10).frame(height: 30)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }
}

/// A popover drawn in place (the real one is an AppKit panel, which draws nothing into a bitmap).
struct DrawnPopover<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }
}

enum Open { case none, switcher, addTake }

struct Page: View {
    @EnvironmentObject var vm: EditorViewModel
    let size: CGSize
    let open: Open
    var body: some View {
        VStack(spacing: 0) {
            FakeToolbar()
            Divider()
            EditorPage(size: size) { Text("Transcript").padding() }
        }
        .overlay(alignment: .topLeading) {
            switch open {
            case .none: EmptyView()
            case .switcher:
                DrawnPopover { TakeSwitcherList(rows: vm.takeSwitchRows) }.offset(x: 96, y: 50)
            case .addTake:
                // Under the transport's "Add a take..." button.
                DrawnPopover { JoinListView() }.offset(x: 700, y: 53 + size.height * 0.555)
            }
        }
        .environment(\.editorPictureStandIn, { picture in
            AnyView(Image(nsImage: NSImage(contentsOfFile: "\(media)/slide-\(slide(at: vm.playhead, vm: vm)).png")!)
                .resizable().aspectRatio(contentMode: .fit)
                .frame(width: picture.width, height: picture.height))
        })
    }
}

@MainActor
func save(_ page: CGSize, dark: Bool, _ name: String, vm: EditorViewModel, open: Open = .none) {
    let size = NSSize(width: page.width, height: page.height + 53)
    let root = Page(size: page, open: open)
        .background(Color(nsColor: .windowBackgroundColor))
        .environmentObject(vm).environment(\.colorScheme, dark ? .dark : .light)
    let hosting = NSHostingView(rootView: AnyView(root.frame(width: size.width, height: size.height)))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.backgroundColor = dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.95, alpha: 1)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    spin(2)
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    print("wrote \(name)")
}

// MARK: the Watch page's list (R88)

struct WatchCard: View {
    let rows: [TakeClipRow]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("TAKES AND CLIPS")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Brand.text)
            SessionTakesList(rows: rows, playing: take1)
        }
        .padding(16)
        .frame(width: 320, height: 470, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

@MainActor
func saveCard(_ rows: [TakeClipRow], dark: Bool) {
    let hosting = NSHostingView(rootView: WatchCard(rows: rows).environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = NSRect(origin: .zero, size: NSSize(width: 360, height: 510))
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    spin(0.4)
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/8-watch-list-\(dark ? "dark" : "light").png"))
    print("wrote watch list")
}

/// The Watch list as RecordingsView builds it: this session's takes and clips, plus the edit found in its own folder.
@MainActor func watchRows() -> [TakeClipRow] {
    let sources = EditorTakesLoader.session(around: take1)
    let owners = [take1, take2, take3].map { take in
        (take: take.lastPathComponent, clipFiles: SessionClipStore.load(for: take).map(SessionClipExporter.clipFileName))
    }
    let names = SessionMetadata.load(in: session).names ?? [:]
    let lengths: [String: Double] = ["Reading class.mp4": 2930, "Take 2.mp4": 372, "Take 3.mp4": 65]
    var items = sources.map { s in
        TakeClipItem(id: s.url, kind: s.kind == .clip ? .clip : .take, date: s.date,
                     length: lengths[s.url.lastPathComponent] ?? 65,
                     stamp: s.kind == .clip ? TakesAndClips.clipStamp(fromFileName: s.url.lastPathComponent) : s.stamp,
                     customName: names[s.url.lastPathComponent],
                     clipOf: s.kind == .clip ? TakesAndClips.owner(ofClipFile: s.url.lastPathComponent, takes: owners) : nil,
                     editedFrom: nil)
    }
    let link = SessionMetadata.load(in: edited).editedFrom!
    items += EditedVersions.items(forFolder: session.lastPathComponent,
                                  among: [.init(url: editedTake, date: day(11, 20), length: 2407, customName: nil, source: link)],
                                  stamp: { $0.formatted(date: .omitted, time: .shortened) })
    return TakesAndClips.rows(items)
}

func makeSource() -> LayerSource {
    let folder = URL(fileURLWithPath: "/tmp/none layers")
    let doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
    return LayerSource(folder: folder, screen: folder, camera: folder, mask: nil,
                       canvas: CGSize(width: 1920, height: 1080), document: doc)
}

MainActor.assumeIsolated {
    stageSession()
    let vm = EditorViewModel()
    var loaded = false
    Task { @MainActor in await vm.load(url: take1); loaded = true }
    while !loaded { spin(0.1) }
    spin(4)
    print("loaded: \(vm.hasVideo) duration \(vm.duration) voices \(vm.voices.entries.count) session \(vm.sessionSources.map(\.name))")
    // The first take's layers, staged on: its Screen and Camera lanes show, with one hide and one blur.
    var edits = LayerEditSet()
    edits.add(.hideCamera(start: 840, end: 960))
    edits.add(.blur(NormRect(x: 0.08, y: 0.14, width: 0.5, height: 0.34), strength: 0.7, start: 1560, end: 1800))
    vm.layers.stageForRender(.usable(makeSource()), on: true, edits: edits, videoStart: 0)
    vm.voices.setLanesOpen(true)
    vm.trimStart = 38
    vm.addCut(start: 1290, end: 1530)
    vm.dismissSelections()

    let full = CGSize(width: 1512, height: 930)
    @MainActor func shoot(_ name: String, open: Open = .none) {
        spin(1)
        for dark in [false, true] { save(full, dark: dark, "\(name)-\(dark ? "dark" : "light")", vm: vm, open: open) }
    }

    // 1. "Add a take..." on the one take: this session first (its clips under their takes), Add all, other recordings.
    vm.seek(to: 900)
    shoot("1-add-a-take", open: .addTake)

    // 2. Three takes on one timeline: chips at the joins, Take 2 hatched (no layers, no voices), meeting sound.
    vm.addTakes([take2, take3])
    while vm.mergeClips.count < 2 { spin(0.1) }
    spin(3)
    vm.dismissSelections()
    vm.seek(to: 3000)
    shoot("2-three-takes")

    // 3. A joined take selected: its page (In this edit, What this take has, Take out of this edit).
    vm.selectJoin(index: 0)
    vm.seek(to: 3000)
    shoot("3-joined-take")

    // 4. The take switcher open under the title.
    vm.dismissSelections()
    shoot("4-switcher-open", open: .switcher)

    // 5. A marked clip on the Clips row clicked: its page (Save as its own video, Remove this stretch).
    if let homework = vm.placedMarks.first(where: { $0.label == "Homework" }) {
        vm.selectMarkedClip(id: homework.id)
        vm.seek(to: homework.start)
    }
    shoot("5-marked-clip")

    // 6. A picked stretch inside Take 2: Mark as a clip offered; 6b. one over the join: the reason.
    vm.dismissSelections()
    vm.selection = (vm.duration + 60)...(vm.duration + 120)
    shoot("6-mark-as-clip")
    vm.selection = (vm.duration - 40)...(vm.duration + 40)
    shoot("6b-mark-over-a-join")

    // 7. The Add a take list with two takes in the edit.
    vm.dismissSelections()
    shoot("7-add-a-take-joined", open: .addTake)

    // 8. The Watch page's list: the edit saved from Take 1 right after it.
    let rows = watchRows()
    print("watch rows: \(rows.map(\.name))")
    for dark in [false, true] { saveCard(rows, dark: dark) }
    exit(0)
}
