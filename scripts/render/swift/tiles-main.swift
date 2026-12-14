// Off-screen render for studio-recording R18 (scripts/render/tiles.sh). Sample data only: no app launch, no camera,
// no footage. The accessory activation policy never takes focus. The share pop-out and the Look section are the real
// views; the rest of the Camera pop-out is rebuilt from the same shared components.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

struct SampleRow: Identifiable { var id: String; var symbol: String }

struct DockRow: View {
    let sharing: Bool
    var autoRecord = true
    /// Sample workspace for the Workspace tile; nil is Arrange my windows off (R26.1).
    var workspace: String? = "Raj San Mode"
    /// R58.1: Record mode's dock: the camera tile is the Recording tile and there is no second one.
    var sessionMode: SessionMode = .meeting
    var body: some View {
        // The Look tile is gone: Camera, Mic, Share, Layout, Record, More (HomeDockRules.tiles).
        let share = SharePopoutRules.settingShared(sharing, in: ShareTarget())
        HStack(spacing: 2) {
            ForEach(HomeDockRules.tiles(session: sessionMode), id: \.rawValue) { tile in
                Button {} label: {
                    switch tile {
                    case .share:
                        DockFace(symbol: sharing ? VisibilitySymbol.share.name : VisibilitySymbol.shareNothing.name,
                                 value: ShareHintRules.tileLabel(kind: share.kind, appName: ""), lit: false, warn: false, meter: nil)
                    case .camera: DockFace(symbol: VisibilitySymbol.camera(.everyoneAndMe).name, value: "MacBook Pro", lit: false, warn: false, meter: nil)
                    case .microphone: DockFace(symbol: "mic", value: "Mic", lit: false, warn: false, meter: nil)
                    case .layout: DockFace(symbol: WorkspaceSwitchRules.dockSymbol(on: workspace != nil),
                                           value: WorkspaceSwitchRules.dockValue(name: workspace ?? "", on: workspace != nil),
                                           lit: false, warn: false, meter: nil)
                    case .record: DockFace(symbol: "rectangle.3.group", value: RecordLiteRules.tileLabel, lit: autoRecord, warn: false, meter: nil)
                    case .more: DockFace(symbol: "ellipsis", value: "More", lit: false, warn: false, meter: nil)
                    }
                }.buttonStyle(DockButtonStyle())
            }
        }
        .padding(6).frame(width: 470)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quinary.opacity(0.7)))
        .padding(16)
    }
}

struct SharePanel: View {
    let sharing: Bool
    var camera: CameraTileRules.State = .on
    /// R69.2: the "How everyone sees it" row (nil: not offered, as in Layouts).
    var delivery: ShareDelivery?
    static let start: ShareTarget = { var t = ShareTarget(); t.kind = .display; return t }()
    var body: some View {
        let share = SharePopoutRules.settingShared(sharing, in: Self.start)
        SharePopout(context: .thisMeeting, share: share, value: ShareHintRules.tileLabel(kind: share.kind, appName: ""),
                    windows: [], cameraState: camera, moreTitle: "More screen settings\u{2026}", more: {},
                    setupLine: "For this meeting", pickTile: { _ in }, setShared: { _ in }, pickWindow: { _ in },
                    setFollows: { _ in }, delivery: delivery)
    }
}

/// The Workspace pop-out (R26): the real WorkspacePopout with the built-in workspaces as sample data.
struct WorkspacePanel: View {
    var on = true
    var none = false
    var locked = false
    var body: some View {
        let real = none ? [] : WorkspaceSwitchRules.pickable(LayoutLibrary(templates: LayoutLibrary.starters()))
        let active = on ? real.first : nil
        WorkspacePopout(
            workspaces: real, activeID: active?.id, on: on, locked: locked,
            value: WorkspaceSwitchRules.dockValue(name: active?.name ?? "", on: on),
            art: DockHintVisual.layout(on ? active?.oneDisplay : nil, look: LayoutPieceLook.thumbnail),
            showsShowOnScreen: on, hasApps: on, look: LayoutPieceLook.thumbnail,
            turnOff: {}, pick: { _ in }, showOnScreen: {}, openApps: {}, more: {})
    }
}

/// The Camera pop-out (R18.8): the switch and the source list, rebuilt from the same shared components and the
/// real `CameraPanelRules`; the look is `StudioLookGroup` below.
struct CameraPanel: View {
    var cameraOff = false
    var noDevice = false
    var shareIsNothing = false
    var body: some View {
        let sw = CameraPanelRules.cameraSwitch(noDevice: noDevice, cameraOff: cameraOff)
        HomeTilePanel(title: "Camera", summary: "Your camera for the meeting and the recording.",
                      value: cameraOff ? "Off" : (noDevice ? "No camera found" : "MacBook Pro"),
                      art: DockHintVisual.camera(off: cameraOff), moreTitle: "More camera settings\u{2026}", onMore: {}) {
            VStack(alignment: .leading, spacing: 4) {
                HomeTileToggleRow(title: "Camera", isOn: .constant(sw.isOn)).disabled(!sw.enabled)
                if let note = sw.note {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if CameraPanelRules.showsSources(noDevice: noDevice, cameraOff: cameraOff) {
                HomeTileSection(title: "Cameras") {
                    let rows = [("MacBook Pro Camera", "laptopcomputer"), ("Studio Display Camera", "display")].map { SampleRow(id: $0.0, symbol: $0.1) }
                    HomeTileList(rows: rows, selected: { $0.id == rows[0].id }, pick: { _ in }) { row, keyed in
                        HomeTileListRow(symbol: row.symbol, title: row.id, selected: row.id == rows[0].id, keyFocused: keyed) {}
                    }
                }
            }
        }
    }
}

/// Settings > Studio's "Your camera in the recording" group (the real `HomeCameraLookSection` and rules).
struct StudioLookGroup: View {
    let sharing: Bool
    var shape: WebcamShape = .circle
    @State var mirror = true
    @State var background = CameraBackground.blur
    @State var image = CameraBackgroundPreset.defaultChoice
    @State var removal = BackgroundRemoval.automatic
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(StudioSettingsRules.cameraLookTitle).font(.headline)
            Collapsible(hidden: !StudioSettingsRules.showsCameraLook(sharing: sharing)) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(StudioSettingsRules.cameraLookCaption).font(.caption).foregroundStyle(.secondary)
                    Text("(look controls: Settings > Devices)").font(.caption).foregroundStyle(.secondary)
                    HomeTileToggleRow(title: CameraLookRules.mirrorTitle, isOn: $mirror)
                }
            }
            Collapsible(hidden: StudioSettingsRules.showsCameraLook(sharing: sharing)) {
                Text("Turn share on to choose how your camera looks in the recording. With share off it is the plain full frame.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16).frame(width: 360)
    }
}

func shoot<V: View>(_ v: V, _ file: String, dark: Bool) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 800, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
    let want = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor)))
    win.contentView = host
    win.appearance = want
    NSAppearance.current = want
    win.orderBack(nil)
    spin(0.8)
    host.layoutSubtreeIfNeeded()
    let fit = host.fittingSize
    win.setContentSize(fit); spin(0.5); host.layoutSubtreeIfNeeded()
    let b = host.bounds
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = b.size
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file)-\(dark ? "dark" : "light").png"))
    print("wrote \(file)-\(dark ? "dark" : "light") \(Int(b.width))x\(Int(b.height))")
    win.orderOut(nil)
}

/// The Recording pop-out (R24.7), rebuilt from the same shared components and rules as HomeRecordPanel (which is
/// coordinator-bound), with sample state.
struct RecordLitePanel: View {
    var autoRecord = true
    var shot = StartingShot.myStage
    var chat = false
    var sharing = false
    var body: some View {
        HomeTilePanel(title: "Record", summary: RecordLiteRules.summary(autoRecord: autoRecord, scene: shot.title),
                      value: RecordLiteRules.headerValue(scene: shot.title), art: DockHintVisual.record(withMeeting: autoRecord),
                      moreTitle: "More recording settings\u{2026}", onMore: {}) {
            HomeTileSection(title: "Starting shot") {
                HomeTileChoiceRow(
                    choices: StartingShot.allCases.map { HomeTileChoice(id: $0.rawValue, title: $0.title, symbol: $0.symbol, selected: $0 == shot) },
                    tileWidth: HomeTileMetrics.tileWidth(count: StartingShot.allCases.count), labelLines: 2, pick: { _ in })
            }
            VStack(alignment: .leading, spacing: 8) {
                HomeTileToggleRow(title: "Start recording with the meeting", isOn: .constant(autoRecord))
                HomeTileToggleRow(title: "Chat on the recording", isOn: .constant(chat))
                HomeTileToggleRow(title: "Reactions on the recording", isOn: .constant(chat))
            }
            HomeTileSection(title: "Saved in") {
                HStack(spacing: 8) {
                    Image(systemName: "folder").font(.system(size: 13)).foregroundStyle(.secondary)
                    Text("Documents/Greenroom").font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("Show in Finder").font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
                }
            }
        }
    }
}

struct MicBars: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MicBarView(face: .listening, deviceName: "MacBook Pro Microphone", level: 0.45, peak: 0.62)
            MicBarView(face: .listening, deviceName: "MacBook Pro Microphone", level: 0.97, peak: 0.97)
            MicBarView(face: .listening, deviceName: "MacBook Pro Microphone", level: 0, peak: 0)
            MicBarView(face: .muted, deviceName: "MacBook Pro Microphone")
            MicBarView(face: .named, deviceName: "Yeti Stereo Microphone")
            MicBarView(face: .needsPermission, deviceName: "MacBook Pro Microphone")
            MicBarView(face: .noMicrophone, deviceName: "")
        }
        .padding(16).frame(width: 360)
    }
}

for dark in [false, true] {
    // Spec: studio-recording R27 (sample levels only; no microphone is opened)
    shoot(MicBars(), "mic-bar", dark: dark)
    // Spec: studio-recording R24.7 (the lite Recording pop-out and its dock tile)
    shoot(RecordLitePanel(), "record-panel-auto", dark: dark)
    shoot(RecordLitePanel(autoRecord: false, shot: .shareAndCamera, chat: true, sharing: true), "record-panel-manual-share-chat", dark: dark)
    shoot(DockRow(sharing: true, autoRecord: false), "dock-recording-off", dark: dark)
    shoot(DockRow(sharing: true), "dock-share-on", dark: dark)
    shoot(DockRow(sharing: false), "dock-share-off", dark: dark)
    // Spec: studio-recording R26 (the Workspace tile and its pop-out: on, off, none saved, a meeting running)
    shoot(DockRow(sharing: true, workspace: nil), "dock-workspace-off", dark: dark)
    shoot(DockRow(sharing: true, sessionMode: .record), "dock-record-mode", dark: dark)
    shoot(DockRow(sharing: false, sessionMode: .record), "dock-record-mode-share-off", dark: dark)
    shoot(WorkspacePanel(), "workspace-panel-on", dark: dark)
    shoot(WorkspacePanel(on: false), "workspace-panel-off", dark: dark)
    shoot(WorkspacePanel(on: false, none: true), "workspace-panel-none-saved", dark: dark)
    shoot(WorkspacePanel(locked: true), "workspace-panel-meeting", dark: dark)
    shoot(SharePanel(sharing: true), "share-panel-on", dark: dark)
    shoot(SharePanel(sharing: false), "share-panel-off", dark: dark)
    // Spec: studio-recording R69.2 (How everyone sees it: As a share / In my video; hidden while nothing is shared)
    shoot(SharePanel(sharing: true, delivery: .asShare), "share-panel-delivery-as-share", dark: dark)
    shoot(SharePanel(sharing: true, delivery: .inMyVideo), "share-panel-delivery-in-my-video", dark: dark)
    shoot(SharePanel(sharing: false, delivery: .inMyVideo), "share-panel-delivery-share-off", dark: dark)
    // R29.4: the separate-channels toggle is gone from the share pop-out; the panel above is the whole of it.
    shoot(SharePanel(sharing: true, camera: .noDevice), "share-panel-no-camera", dark: dark)
    shoot(CameraPanel(), "camera-panel-on", dark: dark)
    shoot(CameraPanel(cameraOff: true), "camera-panel-off", dark: dark)
    shoot(CameraPanel(noDevice: true), "camera-panel-no-camera", dark: dark)
    shoot(CameraPanel(shareIsNothing: true), "camera-panel-share-off", dark: dark)
    shoot(StudioLookGroup(sharing: true), "studio-look-share-on", dark: dark)
    shoot(StudioLookGroup(sharing: true, shape: .cutout), "studio-look-share-on-cutout", dark: dark)
    shoot(StudioLookGroup(sharing: false), "studio-look-share-off", dark: dark)
}
