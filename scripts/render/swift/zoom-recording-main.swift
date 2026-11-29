// Off-screen render of the "Zoom recording" group in the Devices tab's Recording section, in every state.
// Sample data only; nothing calls Zoom.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

typealias Rules = ZoomRecordingSettingsRules
typealias Model = ZoomRecordingSettingsModel

struct Case: View {
    let model: Model
    var ownApps = true
    @State private var includeAudio = true
    @State private var auto = true
    var body: some View {
        Form {
            Section("Recording") {
                Toggle("Keep the last 5 minutes clippable", isOn: .constant(true))
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Include the meeting\u{2019}s audio", isOn: $includeAudio)
                    Text("Adds everyone else\u{2019}s voices from Zoom. Zoom tells the meeting it is being recorded.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ZoomRecordingGroupView(model: model, ownApps: ownApps, onChange: { _ in }, onTryAgain: {}, onPermission: {})
                Toggle("Record automatically with the meeting", isOn: $auto)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(width: 700)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func shoot<V: View>(_ v: V, _ file: String, dark: Bool) {
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: v)
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil)
    spin(0.8)
    win.setContentSize(host.fittingSize); spin(0.6); host.layoutSubtreeIfNeeded()
    win.setContentSize(host.fittingSize); spin(0.3)
    let b = host.bounds
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = b.size
    host.cacheDisplay(in: b, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    print("wrote \(file) \(Int(b.width))x\(Int(b.height))")
    win.orderOut(nil)
}

func ready(local: Bool, voice: Rules.VoicePrompt) -> Model {
    var m = Model(); m.loadFinished(.reading(.init(localRecording: local, voicePrompt: voice))); return m
}

for dark in [false, true] {
    let t = dark ? "dark" : "light"
    shoot(Case(model: Model()), "loading-\(t)", dark: dark)
    shoot(Case(model: ready(local: true, voice: .allParticipants)), "ready-on-\(t)", dark: dark)
    shoot(Case(model: ready(local: false, voice: .guestOnly)), "ready-off-\(t)", dark: dark)
    var saving = ready(local: false, voice: .allParticipants); _ = saving.ask(.localRecording(true))
    shoot(Case(model: saving), "saving-\(t)", dark: dark)
    var kept = ready(local: false, voice: .noOne); _ = kept.ask(.localRecording(true))
    kept.saveFinished(asked: .localRecording(true), write: .ok, readBack: .reading(.init(localRecording: false, voicePrompt: .noOne)))
    shoot(Case(model: kept), "kept-\(t)", dark: dark)
    var perm = Model(); perm.loadFinished(.missingPermission)
    shoot(Case(model: perm, ownApps: true), "permission-own-apps-\(t)", dark: dark)
    shoot(Case(model: perm, ownApps: false), "permission-signed-in-\(t)", dark: dark)
    var none = Model(); none.loadFinished(nil)
    shoot(Case(model: none), "not-connected-\(t)", dark: dark)
    var failed = Model(); failed.loadFinished(.failed("Zoom is not answering right now."))
    shoot(Case(model: failed), "failed-\(t)", dark: dark)
    var unconfirmed = ready(local: false, voice: .allParticipants); _ = unconfirmed.ask(.localRecording(true))
    unconfirmed.saveFinished(asked: .localRecording(true), write: .ok, readBack: .failed("x"))
    shoot(Case(model: unconfirmed), "read-back-failed-\(t)", dark: dark)
}
