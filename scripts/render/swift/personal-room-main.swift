// Off-screen render of the Personal room sheet (PersonalRoomSettingsContent) in its states,
// light and dark. Sample data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

struct Case: View {
    let loading: Bool
    let loaded: Bool
    @State var waitingRoom: Bool
    let current: Bool
    let message: String?
    var body: some View {
        PersonalRoomSettingsContent(numberText: "354 247 1135", loading: loading, waitingRoom: $waitingRoom,
                                    message: message, saving: false, loaded: loaded,
                                    changed: waitingRoom != current, onCancel: {}, onSave: {})
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func shoot<V: View>(_ v: V, _ file: String, dark: Bool) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: v)
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil)
    spin(0.8)
    win.setContentSize(host.fittingSize); spin(0.4); host.layoutSubtreeIfNeeded()
    let b = host.bounds
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = b.size
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    print("wrote \(file) \(Int(b.width))x\(Int(b.height))")
    win.orderOut(nil)
}

for dark in [false, true] {
    let tag = dark ? "dark" : "light"
    shoot(Case(loading: true, loaded: false, waitingRoom: false, current: false, message: nil), "room-loading-\(tag)", dark: dark)
    shoot(Case(loading: false, loaded: true, waitingRoom: true, current: true, message: nil), "room-on-\(tag)", dark: dark)
    shoot(Case(loading: false, loaded: true, waitingRoom: false, current: false, message: nil), "room-off-\(tag)", dark: dark)
    shoot(Case(loading: false, loaded: true, waitingRoom: true, current: true,
                message: PersonalRoomSettingsRules.sentence(.keptOnNeedsPasscode)), "room-kept-needs-passcode-\(tag)", dark: dark)
    shoot(Case(loading: false, loaded: true, waitingRoom: false, current: false,
                message: PersonalRoomSettingsRules.sentence(.keptAsWas)), "room-kept-as-was-\(tag)", dark: dark)
    shoot(Case(loading: false, loaded: false, waitingRoom: false, current: false,
                message: "Zoom couldn\u{2019}t do that: Invalid access token, does not contain scopes."), "room-load-failed-\(tag)", dark: dark)
}
