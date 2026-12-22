// Off-screen render of editing a meeting take's boxes (studio-recording R148.10, R148.11). Everything in the take is drawn
// here: flat figures, a drawn slide and made-up names. See scripts/render/meeting-edit.sh.
import SwiftUI
import AppKit
import AVFoundation

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments[1]
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gr-render-meeting-\(UUID().uuidString)/Weekly review")
let takeURL = folder.appendingPathComponent("Weekly review.mp4")
let seconds = 40.0

func spin(_ time: Double) { RunLoop.main.run(until: Date().addingTimeInterval(time)) }

// MARK: the synthetic take

func colour(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

/// A head and shoulders on a flat wall.
func figure(_ c: CGContext, _ w: CGFloat, _ h: CGFloat, wall: Int, shirt: Int) {
    c.setFillColor(colour(wall)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.setFillColor(colour(shirt)); c.fillEllipse(in: CGRect(x: w * 0.24, y: -h * 0.42, width: w * 0.52, height: h * 0.82))
    c.setFillColor(colour(0xC99A7A)); c.fillEllipse(in: CGRect(x: w * 0.38, y: h * 0.42, width: w * 0.24, height: h * 0.40))
}

/// A slide: a title bar, three lines and a chart of bars.
func slide(_ c: CGContext, _ w: CGFloat, _ h: CGFloat) {
    c.setFillColor(colour(0xF7F8FA)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.setFillColor(colour(0x1D2939)); c.fill(CGRect(x: w * 0.07, y: h * 0.78, width: w * 0.48, height: h * 0.08))
    c.setFillColor(colour(0x98A2B3))
    for i in 0..<3 { c.fill(CGRect(x: w * 0.07, y: h * (0.62 - Double(i) * 0.1), width: w * 0.34, height: h * 0.035)) }
    c.setFillColor(colour(0x5B8DEF))
    for (i, tall) in [0.22, 0.34, 0.3, 0.48].enumerated() {
        c.fill(CGRect(x: w * (0.52 + Double(i) * 0.1), y: h * 0.18, width: w * 0.065, height: h * tall))
    }
}

func movie(_ url: URL, _ w: Int, _ h: Int, fps: Double, _ draw: (CGContext, CGFloat, CGFloat) -> Void) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                       AVVideoWidthKey: w, AVVideoHeightKey: h])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
    let px = made!
    CVPixelBufferLockBaseAddress(px, [])
    let c = CGContext(data: CVPixelBufferGetBaseAddress(px), width: w, height: h, bitsPerComponent: 8,
                      bytesPerRow: CVPixelBufferGetBytesPerRow(px), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    draw(c, CGFloat(w), CGFloat(h))
    CVPixelBufferUnlockBaseAddress(px, [])
    for i in 0..<Int(seconds * fps) {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        adaptor.append(px, withPresentationTime: CMTime(seconds: Double(i) / fps, preferredTimescale: 600))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
    await writer.finishWriting()
}

let people: [(id: UInt32, name: String, wall: Int, shirt: Int)] = [
    (1, "Priya", 0xD9C7B0, 0x7A4E8C), (2, "Arun", 0xB7CBD6, 0x35607A), (3, "Meera", 0xCBD8C0, 0xA2553E), (4, "Priya", 0xD8C3C9, 0x3F6B57)]

func writeTake() async throws {
    let layers = LayerStore.folder(for: takeURL)
    try FileManager.default.createDirectory(at: layers, withIntermediateDirectories: true)
    try await movie(takeURL, 1280, 720, fps: 10) { c, w, h in slide(c, w, h) }
    try await movie(layers.appendingPathComponent("camera.mp4"), 1280, 720, fps: 10) { figure($0, $1, $2, wall: 0xC9CCD6, shirt: 0x2F4858) }
    for p in people {
        try await movie(layers.appendingPathComponent("person-\(p.id).mp4"), 1280, 720, fps: 1) { figure($0, $1, $2, wall: p.wall, shirt: p.shirt) }
    }
    try await movie(layers.appendingPathComponent("share.mp4"), 1280, 720, fps: 1) { slide($0, $1, $2) }

    var doc = LayerDocument(take: takeURL.lastPathComponent, canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
    doc.tracks.camera = LayerTrackInfo(file: "camera.mp4", codec: "h264", status: "ok", seconds: seconds)
    doc.tracks.people = people.map { PersonLayerTrack(id: $0.id, name: $0.name, info: LayerTrackInfo(file: "person-\($0.id).mp4", codec: "h264", status: "ok", seconds: seconds)) }
    doc.tracks.share = LayerTrackInfo(file: "share.mp4", codec: "h264", status: "ok", seconds: seconds)
    let whole: [String: LayerValue] = ["on": .bool(true), "x": .number(0), "y": .number(0), "width": .number(1280), "height": .number(720)]
    doc.events = people.map { LayerEvent(t: 0, type: MeetingLayerEvents.personName, fields: ["id": .number(Double($0.id)), "name": .string($0.name)]) }
    doc.events.append(LayerEvent(t: 0, type: MeetingLayerEvents.ownerName, fields: ["name": .string("Sam")]))
    doc.events += people.map { LayerEvent(t: 0, type: MeetingLayerEvents.person, fields: whole.merging(["id": .number(Double($0.id))]) { a, _ in a }) }
    doc.events.append(LayerEvent(t: 0, type: MeetingLayerEvents.share, fields: whole))
    _ = LayerStore.writeFinal(doc, in: layers)

    func box(_ role: ShotRole, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> ShotBox {
        ShotBox(role: role, rect: UnitRect(x: x, y: y, w: w, h: h), radius: 0.2, border: true, nameChip: role != .share)
    }
    let share = ShotDesign(id: "share", name: "Share", boxes: [
        box(.share, 0.02, 0.036, 0.96, 0.66), box(.activeSpeaker, 0.02, 0.73, 0.234, 0.234),
        box(.secondSpeaker, 0.263, 0.73, 0.234, 0.234), box(.myCamera, 0.746, 0.73, 0.234, 0.234)])
    let all = ShotDesign(id: "all", name: "Everyone", boxes: [box(.everyoneGrid, 0, 0, 1, 1)])
    let sources = DirectorSources(people: [2, 1, 3, 4], ownerCameraOn: true, shareOn: true, speaker: 2, recent: [1], everyone: [1, 2, 3, 4])
    func snap(_ design: ShotDesign) -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot.make(shot: Shot(design), sources: sources, settings: OverlaySettings(), cameraShape: .rounded)
    }
    let timeline = ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [
        ProgramLayoutEntry(t: 0, layout: snap(share)), ProgramLayoutEntry(t: 28, layout: snap(all))])
    try JSONEncoder().encode(timeline).write(to: ProgramLayoutStore.jsonURL(for: takeURL))
}

// MARK: the page

struct FakeToolbar: View {
    var body: some View {
        HStack {
            Image(systemName: "chevron.left").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text("Weekly review").font(.system(size: 13, weight: .semibold))
                Text("Meeting \u{00B7} made-up people").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }
}

/// The Show menu's choices as the menu lists them.
struct MenuCard: View {
    let choices: [SceneShowChoice]
    let selection: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Show menu").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 10)
            ForEach(choices) { choice in
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).opacity(choice.who == selection ? 1 : 0)
                    Text(choice.title).font(.system(size: 13))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).frame(height: 22)
            }
        }
        .padding(.vertical, 6)
        .frame(width: 190)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.15)))
        .shadow(radius: 12, y: 4)
    }
}

struct Page: View {
    let size: CGSize
    let picture: NSImage
    var menu: (choices: [SceneShowChoice], selection: String?)?
    var body: some View {
        VStack(spacing: 0) {
            FakeToolbar()
            Divider()
            EditorPage(size: size) { Text("Transcript").padding() }
        }
        .environment(\.editorPictureStandIn, { size in
            // The stand-in is drawn over the video's own place, so the boxes are laid over it again here.
            AnyView(ZStack {
                Image(nsImage: picture).resizable()
                ViewerDirectLayer(containerSize: size)
            }.frame(width: size.width, height: size.height))
        })
        .overlay(alignment: .topTrailing) {
            if let menu { MenuCard(choices: menu.choices, selection: menu.selection).padding(.trailing, 350).padding(.top, 150) }
        }
    }
}

@MainActor
func frame(_ vm: EditorViewModel) async throws -> NSImage {
    var edit = TakeEditDocument()
    edit.arrangement = vm.takeCompose.arrangement
    let recipe = try await VersionRender.recipe(take: takeURL, edit: edit)
    let out = folder.appendingPathComponent("frame-\(UUID().uuidString).mp4")
    try await VideoExporter.export(recipe: recipe, to: out, hevc: false, maxHeight: nil, fileType: .mp4, onProgress: { _ in })
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: out))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let image = try await generator.image(at: CMTime(seconds: vm.playhead, preferredTimescale: 600)).image
    try? FileManager.default.removeItem(at: out)
    return NSImage(cgImage: image, size: .zero)
}

@MainActor
func save(_ vm: EditorViewModel, _ name: String, menu: (choices: [SceneShowChoice], selection: String?)? = nil, width: CGFloat = 1440) {
    var picture: NSImage?
    Task { @MainActor in
        do { picture = try await frame(vm) } catch { print("frame failed: \(error)"); exit(1) }
    }
    while picture == nil { spin(0.1) }
    for dark in [false, true] {
        let page = CGSize(width: width, height: 960)
        let size = NSSize(width: page.width, height: page.height + 53)
        let root = Page(size: page, picture: picture!, menu: menu)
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
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name)-\(dark ? "dark" : "light").png"))
        print("wrote \(name)-\(dark ? "dark" : "light")")
    }
}

MainActor.assumeIsolated {
    var made = false
    Task { @MainActor in
        do { try await writeTake() } catch { print("take failed: \(error)"); exit(1) }
        made = true
    }
    while !made { spin(0.1) }
    let vm = EditorViewModel()
    var loaded = false
    Task { @MainActor in await vm.load(url: takeURL); loaded = true }
    while !loaded { spin(0.1) }
    spin(3)
    guard vm.takeCompose.plan?.meeting == true, vm.takeCompose.isOn else {
        print("not composable: \(vm.takeCompose.unavailableLine ?? "?")"); exit(1)
    }

    // A box just selected, as recorded.
    vm.seek(to: 6); spin(1)
    vm.selectLayer(.activeSpeaker)
    save(vm, "0-speaker-selected")

    // The speaker's box moved, someone else shown in it, the second speaker's hidden.
    vm.commitCameraMove(NormRect(x: 0.04, y: 0.08, width: 0.3, height: 0.3), piece: .activeSpeaker)
    vm.setBoxShows(.activeSpeaker, "person.3")
    vm.setBoxHidden(.secondSpeaker, true)
    vm.selectLayer(.activeSpeaker)
    save(vm, "1-speaker-moved-shows", menu: (vm.showChoices(.activeSpeaker), vm.boxShows(.activeSpeaker)))

    // Everyone, with one person left out.
    vm.dismissSelections()
    vm.seek(to: 32); spin(1)
    vm.selectLayer(.everyone)
    vm.setPerson("person.2", inEveryone: false)
    save(vm, "2-everyone-left-out")

    // Nothing selected: the list of edits.
    vm.dismissSelections()
    save(vm, "3-edits-list")

    // A change picked on the lane.
    vm.seek(to: 8); spin(0.5)
    if let show = vm.takeCompose.edits.edits.first(where: { $0.kind == .showInBox }) { vm.selectLayerEdit(id: show.id) }
    save(vm, "4-show-block", width: 1180)
    try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    exit(0)
}
