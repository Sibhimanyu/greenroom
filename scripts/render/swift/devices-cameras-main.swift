// Off-screen render of Settings > Devices > Camera (studio-recording R42.1) and Home's Camera pop-out lists (R45): sample data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

let mac = CameraSource(id: "mac", name: "MacBook Pro Camera", kind: .builtIn)
let usb = CameraSource(id: "usb", name: "Studio Display Camera", kind: .external)
let continuity = CameraSource(id: "iph", name: "Sibhi\u{2019}s iPhone Camera", kind: .continuity)
let wifi = CameraSource(id: Camera2Rules.wifiDeviceUID("A"), name: "Sibhi\u{2019}s iPhone (Wi-Fi)", kind: .phoneOverWiFi, detail: WifiLink.connected.title)
// R47: paired devices in each state (sample names only).
let ipad = CameraSource(id: Camera2Rules.wifiDeviceUID("B"), name: "Sibhi\u{2019}s iPad (Wi-Fi)", kind: .phoneOverWiFi, detail: WifiLink.ready.title)
let chrome = CameraSource(id: Camera2Rules.wifiDeviceUID("C"), name: "Chrome browser camera", kind: .phoneOverWiFi, detail: WifiLink.notConnected.title)
let android = CameraSource(id: Camera2Rules.wifiDeviceUID("D"), name: "Android (Wi-Fi)", kind: .phoneOverWiFi, detail: WifiLink.notConnected.title)

extension CameraSource { func with(detail: String) -> CameraSource { var c = self; c.detail = detail; return c } }

struct DevicesSample: View {
    var sources: [CameraSource]
    var slots: CameraSlots
    var facingOn = false
    var notice: String? = nil
    var chosenAway: Set<String> = []
    var mode: CameraMode = .one
    var arrangement: CameraArrangement? = nil
    /// R59: Follow me on the first camera (sample).
    var follow = false
    @ViewBuilder var picture: some View {
        let usable = CameraModeRules.usable(CameraInUseRules.listable(sources, livePhoneIDs: [Camera2Rules.wifiDeviceUID("A"), Camera2Rules.wifiDeviceUID("B")]), inUse: [])
        let st = CameraModeRules.State(main: slots.main, second: slots.second ?? "", switchList: ["mac", "usb"], arrangement: arrangement)
        let pair = CameraModeRules.pair(mode: mode, state: st)
        let pick: (Int) -> CameraModeRules.Picker = { slot in
            let sel = slot == 0 ? pair.first : pair.second
            return CameraModeRules.picker(sources: usable, selected: sel, other: slot == 0 ? pair.second : pair.first, deviceOnly: mode == .auto, missingName: nil)
        }
        CameraPictureContent(modes: CameraModeRules.available(usable: usable, saved: mode), mode: mode, arrangement: arrangement,
                             first: pick(0), second: pick(1), fallback: nil, followFirst: follow,
                             look: CameraLookModel(background: .constant(.blur), backgroundImage: .constant("studio"), removal: .constant(.automatic),
                                                   mirror: .constant(false), chooseImage: {})) {
            FacingSwitchContent(dwell: .constant(2), transition: .constant(.cut),
                                reading: CameraReading(degrees: 12, threshold: 25, status: "Facing this camera", source: "MacBook Pro Camera"),
                                note: CameraCardRules.switchingLine(names: ["MacBook Pro Camera", "Studio Display Camera"]), liveDetail: { EmptyView() })
        }
    }
    var body: some View {
        Form {
            Section("Camera") {
                DevicesCameraContent(cards: CameraCardRules.cards(sources: sources, slots: slots), slots: slots, chosenAway: chosenAway, notice: notice,
                                     facingOn: facingOn, cutOrder: facingOn ? ["mac", "usb"] : []) {
                    picture
                }
            }
            Section("Microphone") { Text("(microphone rows)").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
    }
}

/// Home's Camera pop-out (R45): the real HomeCameraModeContent, fed what HomeCameraPanel would feed it from sample cameras.
struct HomePopSample: View {
    var sources: [CameraSource]
    var mode: CameraMode
    var state: CameraModeRules.State
    var off = false
    var notice: String? = nil
    var fallback: String? = nil
    var arrangement: CameraArrangement? = nil
    var recordMode = false
    var awayNote: String? = nil
    /// R58: Record mode's merged Recording tile (nil: the plain Camera pop-out).
    var recording: RecordingExtras? = nil
    var body: some View {
        let usable = CameraModeRules.usable(sources, inUse: CameraModeRules.inUse(mode: mode, state: state))
        let pair = CameraModeRules.pair(mode: mode, state: state)
        func pick(_ slot: Int) -> CameraModeRules.Picker {
            let sel = slot == 0 ? pair.first : pair.second
            return CameraModeRules.picker(sources: usable, selected: sel, other: slot == 0 ? pair.second : pair.first,
                                          deviceOnly: mode == .auto, missingName: "Studio Display Camera")
        }
        return HomeCameraModeContent(
            headerValue: CameraModeRules.headerValue(mode: mode, mainName: usable.first { $0.id == state.main }?.name, off: off),
            art: AnyView(Color.clear), off: off, noCameraNote: sources.isEmpty ? CameraModeRules.noCameraNote : nil,
            modes: CameraModeRules.available(usable: usable, saved: mode), mode: mode,
            rows: PhoneCameraRules.mainRows(usable, main: off ? nil : state.main),
            offersAddPhone: !sources.contains { $0.kind == .phoneOverWiFi },
            first: pick(0), second: pick(1), notice: notice, awayNote: awayNote, fallback: fallback,
            arrangement: arrangement, recordMode: recordMode,
            setMode: { _ in }, pickRow: { _ in }, pickFirst: { _ in }, pickSecond: { _ in },
            addPhone: {}, more: {}, recording: recording)
    }
}

struct Sidebar: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(["Workspaces", "Devices", "Recording", "Shortcuts", "Zoom"], id: \.self) { n in
                Text(n).font(.system(size: 13)).padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(n == "Devices" ? Brand.green.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            }
            Spacer()
        }.padding(10).frame(width: 190).background(Color.secondary.opacity(0.08))
    }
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
        func page<C: View>(_ c: C, h: CGFloat) -> some View { HStack(spacing: 0) { Sidebar(); c }.frame(width: 900, height: h) }
        write(page(DevicesSample(sources: [mac, usb, wifi], slots: CameraSlots(main: wifi.id, second: "mac"),
                                 notice: "Sibhi\u{2019}s iPhone (Wi-Fi) is connected and is your main camera again."), h: 420),
              size: CGSize(width: 900, height: 420), dark: dark, to: "devices-cameras-phone-main-\(tag)")
        write(page(DevicesSample(sources: [mac, usb, continuity, wifi], slots: CameraSlots(main: "mac", second: wifi.id), facingOn: true, mode: .auto), h: 900),
              size: CGSize(width: 900, height: 900), dark: dark, to: "devices-cameras-phone-second-facing-\(tag)")
        write(page(DevicesSample(sources: [mac, wifi, ipad, chrome, android], slots: CameraSlots(main: "mac", second: wifi.id),
                                 chosenAway: [chrome.id]), h: 470),
              size: CGSize(width: 900, height: 470), dark: dark, to: "devices-cameras-phone-states-\(tag)")
        write(page(DevicesSample(sources: [mac, usb, wifi, chrome], slots: CameraSlots(main: "mac", second: "usb"), mode: .two, arrangement: .corner, follow: true), h: 940),
              size: CGSize(width: 900, height: 940), dark: dark, to: "camera-picture-devices-two-\(tag)")
        write(page(DevicesSample(sources: [mac], slots: CameraSlots(main: "mac", second: nil)), h: 300),
              size: CGSize(width: 900, height: 300), dark: dark, to: "devices-cameras-one-\(tag)")
        write(page(DevicesSample(sources: [], slots: CameraSlots(main: nil, second: nil)), h: 280),
              size: CGSize(width: 900, height: 280), dark: dark, to: "devices-cameras-none-\(tag)")
        let deskA = CameraSource(id: "deskA", name: "MacBook Pro Desk View Camera", kind: .deskView)
        let deskB = CameraSource(id: "deskB", name: "Sibhi\u{2019}s iPhone Desk View Camera", kind: .deskView)
        // The owner's real list: five cameras saved in the switch list while auto-switch is off (R45.2).
        let all = [mac, usb, continuity, deskA, deskB, wifi]
        let saved = ["mac", "usb", "iph", "deskA", "deskB"]
        func st(main: String? = "mac", second: String = "", list: [String] = saved, arrangement: CameraArrangement? = nil) -> CameraModeRules.State {
            CameraModeRules.State(main: main, second: second, switchList: list, arrangement: arrangement)
        }
        @MainActor func pop<V: View>(_ v: V, name: String, h: CGFloat) {
            write(v.frame(width: 360).padding(10), size: CGSize(width: 380, height: h), dark: dark, to: name)
        }
        pop(HomePopSample(sources: all, mode: .one, state: st()), name: "camera-modes-one-\(tag)", h: 470)
        pop(HomePopSample(sources: all, mode: .two, state: st(second: "usb", arrangement: .sideBySide), arrangement: .sideBySide), name: "camera-modes-two-\(tag)", h: 400)
        pop(HomePopSample(sources: all, mode: .two, state: st(second: "usb", arrangement: .corner), arrangement: .corner),
            name: "camera-picture-home-two-meeting-\(tag)", h: 460)
        pop(HomePopSample(sources: all, mode: .two, state: st(second: "usb", arrangement: .corner), arrangement: .corner, recordMode: true),
            name: "camera-picture-home-two-record-\(tag)", h: 460)
        // R49.5: the saved phone is away: not listed, the stand-in is ticked, one quiet line says so.
        let away = CameraInUseRules.resolve(saved: wifi.id, sources: [mac, usb, wifi.with(detail: WifiLink.notConnected.title)], livePhoneIDs: [])
        pop(HomePopSample(sources: [mac, usb], mode: .one, state: st(main: "mac", list: ["mac"]), awayNote: away.awayNote),
            name: "camera-picture-phone-away-\(tag)", h: 300)
        pop(HomePopSample(sources: all, mode: .auto, state: st(list: ["mac", "usb"])), name: "camera-modes-auto-\(tag)", h: 560)
        pop(HomePopSample(sources: all, mode: .two, state: st(second: "gone", arrangement: .corner), notice: nil,
                          fallback: CameraPictureRules.sentence(.secondCameraOff), arrangement: .corner),
            name: "camera-modes-two-missing-\(tag)", h: 420)
        pop(HomePopSample(sources: all, mode: .two, state: st(main: nil), off: true), name: "camera-modes-off-\(tag)", h: 400)
        pop(HomePopSample(sources: [mac], mode: .one, state: st(list: ["mac"])), name: "camera-modes-onecam-\(tag)", h: 240)
        pop(HomePopSample(sources: [mac, wifi], mode: .one, state: st(list: ["mac"])), name: "camera-modes-phone-\(tag)", h: 300)
        pop(HomePopSample(sources: [], mode: .one, state: st(main: nil, list: [])), name: "camera-modes-none-\(tag)", h: 200)
        // R58: Record mode's one Recording tile (sample cameras and scene names only).
        func extras(_ scenes: RecordTileRules.SceneSection, selected: String = ShotBuiltIns.myStageID) -> RecordingExtras {
            RecordingExtras(scenes: scenes, selectedSceneID: selected, pickScene: { _ in }, openPanel: {}, showFolder: {})
        }
        var withScenes = ShotLibrary()
        withScenes.saved = [ShotDesign(id: "custom-talk", name: "Talk", boxes: [ShotBox(id: "a", role: .myScreen, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
                                                                              ShotBox(id: "b", role: .myCamera, rect: ShotStandard.cornerCamera)]),
                            ShotDesign(id: "custom-cam", name: "Camera only", boxes: [ShotBox(id: "c", role: .myCamera, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))])]
        let builtInsOnly = RecordTileRules.sceneSection(library: ShotLibrary(), studioOn: true, takeUp: false)
        let withCustom = RecordTileRules.sceneSection(library: withScenes, studioOn: true, takeUp: false)
        pop(HomePopSample(sources: [mac, usb], mode: .one, state: st(list: ["mac"]), recordMode: true, recording: extras(builtInsOnly)),
            name: "record-mode-tile-one-\(tag)", h: 440)
        pop(HomePopSample(sources: [mac, usb], mode: .two, state: st(second: "usb", arrangement: .corner), arrangement: .corner, recordMode: true,
                          recording: extras(builtInsOnly)), name: "record-mode-tile-two-\(tag)", h: 420)
        pop(HomePopSample(sources: [mac, usb], mode: .one, state: st(list: ["mac"]), recordMode: true, recording: extras(withCustom, selected: "custom-talk")),
            name: "record-mode-tile-scenes-\(tag)", h: 560)
        pop(HomePopSample(sources: [mac, usb], mode: .one, state: st(list: ["mac"]), recordMode: true,
                          recording: extras(RecordTileRules.sceneSection(library: withScenes, studioOn: false, takeUp: false))),
            name: "record-mode-tile-scenes-off-\(tag)", h: 460)
        pop(HomePopSample(sources: [mac, usb], mode: .one, state: st(list: ["mac"]), recordMode: true,
                          recording: extras(RecordTileRules.sceneSection(library: withScenes, studioOn: true, takeUp: true))),
            name: "record-mode-tile-take-running-\(tag)", h: 460)
        pop(HomePopSample(sources: [], mode: .one, state: st(main: nil, list: []), recordMode: true, recording: extras(withCustom)),
            name: "record-mode-tile-no-camera-\(tag)", h: 460)
        pop(HomePopSample(sources: [mac, usb], mode: .two, state: st(main: nil), off: true, recordMode: true, recording: extras(builtInsOnly)),
            name: "record-mode-tile-camera-off-\(tag)", h: 420)
        pop(HomePopSample(sources: [mac, usb], mode: .one, state: st(main: "mac", list: ["mac"]), recordMode: true, awayNote: away.awayNote,
                          recording: extras(builtInsOnly)), name: "record-mode-tile-phone-away-\(tag)", h: 440)
    }
}
