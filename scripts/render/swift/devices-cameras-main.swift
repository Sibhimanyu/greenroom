// Off-screen render of Settings > Devices > Camera (studio-recording R42.1) and Home's Camera pop-out lists (R42.6): sample data only.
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

struct DevicesSample: View {
    var sources: [CameraSource]
    var slots: CameraSlots
    var facingOn = false
    var notice: String? = nil
    var chosenAway: Set<String> = []
    var body: some View {
        Form {
            Section("Camera") {
                DevicesCameraContent(cards: CameraCardRules.cards(sources: sources, slots: slots), slots: slots, chosenAway: chosenAway, notice: notice,
                                     facingOn: facingOn, cutOrder: facingOn ? ["mac", "usb"] : []) {
                    if PhoneCameraRules.showsFacingSwitch(sources: sources) {
                        FacingSwitchContent(enabled: .constant(facingOn), dwell: .constant(2), transition: .constant(.cut),
                                            reading: CameraReading(degrees: 12, threshold: 25, status: "Facing this camera", source: "MacBook Pro Camera"),
                                            note: CameraCardRules.switchingLine(names: ["MacBook Pro Camera", "Studio Display Camera"]), liveDetail: { EmptyView() })
                    }
                }
            }
            Section("Microphone") { Text("(microphone rows)").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
    }
}

/// Home's Camera pop-out lists, rebuilt from the real shell and rows (the coordinator-bound body is not compiled here).
struct HomePopSample: View {
    var sources: [CameraSource]
    var main: String?
    var second: String?
    var meetingSees: String? = nil
    var notice: String? = nil
    var cameraOn = true
    var body: some View {
        let mainRows = PhoneCameraRules.mainRows(sources, main: main)
        let secondRows = PhoneCameraRules.secondRows(sources, main: main, second: second)
        HomeTilePanel(title: "Camera", summary: "Your camera for the meeting and the recording.",
                      value: cameraOn ? (sources.first { $0.id == main }?.name ?? "No camera found") : "Off",
                      art: AnyView(Color.clear), moreTitle: "More camera settings\u{2026}", onMore: {}) {
            HomeTileToggleRow(title: "Camera", isOn: .constant(cameraOn), help: "Off: you join with your video off.")
            HomeTileDependents(hidden: !cameraOn) {
                HomeTileSection(title: PhoneCameraRules.showsSecondSection(sources: sources, main: main, savedSecond: "") ? "Main camera" : "Cameras") {
                    VStack(spacing: 2) {
                        ForEach(mainRows) { r in HomeTileListRow(symbol: r.kind?.symbol ?? "nosign", title: r.name, detail: nil, selected: r.selected) {} }
                    }
                }
                HomeTileDependents(hidden: !PhoneCameraRules.showsSecondSection(sources: sources, main: main, savedSecond: "")) {
                    HomeTileSection(title: "Second camera") {
                        VStack(spacing: 2) {
                            ForEach(secondRows) { r in HomeTileListRow(symbol: r.kind?.symbol ?? "nosign", title: r.name, detail: nil, selected: r.selected) {} }
                        }
                        if let notice { Text(notice).font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                if let line = PhoneCameraRules.meetingSeesLine(lookName: meetingSees) {
                    Text(line).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if PhoneCameraRules.showsFacingSwitch(sources: sources) {
                    HomeTileToggleRow(title: "Switch to the camera you\u{2019}re facing", isOn: .constant(false), help: nil)
                }
            }
        }
    }
}

struct Sidebar: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(["General", "Devices", "Workspaces", "Scenes", "Shortcuts"], id: \.self) { n in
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
        write(page(DevicesSample(sources: [mac, usb, continuity, wifi], slots: CameraSlots(main: "mac", second: wifi.id), facingOn: true), h: 780),
              size: CGSize(width: 900, height: 780), dark: dark, to: "devices-cameras-phone-second-facing-\(tag)")
        write(page(DevicesSample(sources: [mac, wifi, ipad, chrome, android], slots: CameraSlots(main: "mac", second: wifi.id),
                                 chosenAway: [chrome.id]), h: 470),
              size: CGSize(width: 900, height: 470), dark: dark, to: "devices-cameras-phone-states-\(tag)")
        write(page(DevicesSample(sources: [mac], slots: CameraSlots(main: "mac", second: nil)), h: 300),
              size: CGSize(width: 900, height: 300), dark: dark, to: "devices-cameras-one-\(tag)")
        write(page(DevicesSample(sources: [], slots: CameraSlots(main: nil, second: nil)), h: 280),
              size: CGSize(width: 900, height: 280), dark: dark, to: "devices-cameras-none-\(tag)")
        let size = CGSize(width: 380, height: 640)
        write(HomePopSample(sources: [mac, usb, continuity, wifi], main: "mac", second: wifi.id, meetingSees: "Two cameras").frame(width: 360).padding(10),
              size: size, dark: dark, to: "home-camera-phone-\(tag)")
        write(HomePopSample(sources: [mac], main: "mac", second: nil).frame(width: 360).padding(10),
              size: CGSize(width: 380, height: 420), dark: dark, to: "home-camera-one-\(tag)")
        write(HomePopSample(sources: [mac, usb], main: "mac", second: nil, cameraOn: false).frame(width: 360).padding(10),
              size: CGSize(width: 380, height: 300), dark: dark, to: "home-camera-off-\(tag)")
    }
}
