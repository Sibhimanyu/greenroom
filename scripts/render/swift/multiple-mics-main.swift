// Off-screen render of the several-microphones UI (docs/specs/multiple-mics.md): Settings' Microphone section and the editor's
// "Main microphone" menu, sample names only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func save<V: View>(_ view: V, width: CGFloat, dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.padding(16).frame(width: width).background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light))
    hosting.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let size = hosting.fittingSize
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.appearance = hosting.appearance
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

let mics: [LocalDeviceResolver.Microphone] = [
    .init(id: "built-in", name: "MacBook Pro Microphone", isBuiltIn: true),
    .init(id: "iphone", name: "Sam\u{2019}s iPhone Microphone", isBuiltIn: false),
    .init(id: "usb", name: "Blue Yeti", isBuiltIn: false),
    .init(id: "headset", name: "USB Headset", isBuiltIn: false),
]

func entry(_ name: String, _ file: String, beside: Bool? = nil) -> VoiceEntry {
    VoiceEntry(name: name, userID: 0, file: file, firstHeardMs: 0, secondsHeard: 5, beside: beside)
}
let recordTake = [entry("Blue Yeti mic", "yeti.m4a", beside: true), entry("Sam\u{2019}s iPhone Microphone mic", "phone.m4a", beside: true)]
let meetingTake = [entry("Sam (you)", "sam.m4a"), entry("Guest", "guest.m4a"), entry("Blue Yeti mic", "yeti.m4a", beside: true)]

struct Voices: View {
    @State var settings: VoiceMixSettings
    let entries: [VoiceEntry]
    var body: some View {
        EditorVoicesContent(people: entries.count, availability: .usable, settings: $settings,
                            mainChoices: MainMicRules.choices(entries),
                            mainFile: MainMicRules.current(settings, entries: entries),
                            chooseMain: { settings = MainMicRules.choosing($0, in: settings, entries: entries) })
            .frame(width: 300)
    }
}

for dark in [false, true] {
    let s = dark ? "dark" : "light"
    save(Form { Section("Microphone") {
        MicrophoneContent(microphones: mics, selection: "built-in", extras: ["usb", "iphone"], choose: { _ in }, refresh: {}) } }
        .formStyle(.grouped), width: 520, dark: dark, "settings-two-extras-\(s)")
    save(Form { Section("Microphone") {
        MicrophoneContent(microphones: mics, selection: "", systemDefaultUID: "built-in", extras: [], choose: { _ in }, refresh: {}) } }
        .formStyle(.grouped), width: 520, dark: dark, "settings-none-on-\(s)")
    save(Form { Section("Microphone") {
        MicrophoneContent(microphones: [mics[0]], selection: "", choose: { _ in }, refresh: {}) } }
        .formStyle(.grouped), width: 520, dark: dark, "settings-one-input-\(s)")
    save(Voices(settings: VoiceMixSettings(), entries: recordTake), width: 320, dark: dark, "editor-record-take-\(s)")
    save(Voices(settings: MainMicRules.choosing("yeti.m4a", in: VoiceMixSettings(), entries: recordTake), entries: recordTake),
         width: 320, dark: dark, "editor-record-take-yeti-main-\(s)")
    save(Voices(settings: VoiceMixSettings(), entries: meetingTake), width: 320, dark: dark, "editor-meeting-take-\(s)")
    var off = VoiceMixSettings(); off.useSeparate = false
    save(Voices(settings: off, entries: recordTake), width: 320, dark: dark, "editor-separate-off-\(s)")
}
