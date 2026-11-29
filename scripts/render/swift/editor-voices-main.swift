// Off-screen render of the editor's Voices section (docs/specs/editor-voice-tracks.md R1, R7)
// with sample lanes: all voices at their defaults, a mix with Solo and Mute and a boosted
// voice, the switch off, and the one-line fallback. Light and dark.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func entry(_ name: String, _ file: String? = nil) -> VoiceEntry {
    VoiceEntry(name: name, userID: 1, file: file ?? "\(name).m4a", firstHeardMs: 0, secondsHeard: 60)
}
let entries = [entry("Sibhimanyu V (you)"), entry("Priya Raman"), entry("Sam Okafor"),
               entry("Lena Fischer with a very long display name")]

/// A speech-like envelope: bursts of talking with gaps, deterministic per seed.
func peaks(_ seed: Int) -> [Float] {
    (0..<240).map { i in
        let x = Double(i + seed * 37)
        let burst = max(0, sin(x / 9.0) * sin(x / 23.0 + Double(seed)))
        let jitter = 0.55 + 0.45 * abs(sin(x * 1.7))
        return Float(min(1, burst * jitter * 1.4))
    }
}
let waves = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.file, WaveformBuckets.normalised(peaks($0 + 1))) })

struct Holder: View {
    @State var settings: VoiceMixSettings
    let availability: VoiceAvailability
    let loaded: Bool
    var body: some View {
        EditorVoicesContent(entries: entries, waveforms: loaded ? waves : [:],
                            availability: availability, settings: $settings)
            .padding(20)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

func save(_ view: some View, _ dark: Bool, _ name: String) {
    let size = NSSize(width: 860, height: 300)
    let hosting = NSHostingView(rootView: view.frame(width: size.width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.colorScheme, dark ? .dark : .light))
    let fitted = hosting.fittingSize
    hosting.frame = NSRect(origin: .zero, size: NSSize(width: size.width, height: fitted.height))
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

var mixed = VoiceMixSettings()
mixed.setSolo(true, for: entries[1].file)
mixed.setSolo(true, for: entries[2].file)
mixed.setVolume(1.5, for: entries[2].file)
var muted = VoiceMixSettings()
muted.setMute(true, for: entries[3].file)
muted.setVolume(0.6, for: entries[0].file)
var off = VoiceMixSettings()
off.useSeparate = false

for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    save(Holder(settings: VoiceMixSettings(), availability: .usable, loaded: true), dark, "default-\(suffix)")
    save(Holder(settings: mixed, availability: .usable, loaded: true), dark, "solo-\(suffix)")
    save(Holder(settings: muted, availability: .usable, loaded: true), dark, "mute-\(suffix)")
    save(Holder(settings: VoiceMixSettings(), availability: .usable, loaded: false), dark, "loading-\(suffix)")
    save(Holder(settings: off, availability: .usable, loaded: true), dark, "switch-off-\(suffix)")
    save(Holder(settings: VoiceMixSettings(),
                availability: VoiceAvailability.decide(listed: 4, missing: 1, unreadable: 0), loaded: false),
         dark, "missing-\(suffix)")
}
