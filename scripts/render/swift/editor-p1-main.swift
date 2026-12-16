// Off-screen render of the editor's lane timeline (docs/specs/editor-redesign.md R15 to R30) with
// staged data only: drawn slide tiles, made-up names, speech-like envelopes. No recordings.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

// Staged filmstrip tiles: slide, gallery, code, chart.
func tile(_ kind: Int, size: CGSize = CGSize(width: 200, height: 112)) -> CGImage {
    let image = NSImage(size: size)
    image.lockFocus()
    let bg: NSColor = [NSColor(white: 0.97, alpha: 1), NSColor(white: 0.13, alpha: 1),
                       NSColor(srgbRed: 0.1, green: 0.14, blue: 0.2, alpha: 1), NSColor(white: 0.88, alpha: 1)][kind % 4]
    bg.setFill(); NSRect(origin: .zero, size: size).fill()
    let line: NSColor = kind % 4 == 0 || kind % 4 == 3 ? NSColor(white: 0.55, alpha: 1) : NSColor(white: 0.5, alpha: 1)
    line.setFill()
    if kind % 4 == 1 {
        for r in 0..<2 { for c in 0..<3 {
            NSColor(srgbRed: 0.3 + 0.12 * CGFloat(c), green: 0.35, blue: 0.5 - 0.1 * CGFloat(r), alpha: 1).setFill()
            NSRect(x: 8 + CGFloat(c) * 62, y: 8 + CGFloat(r) * 50, width: 58, height: 46).fill()
        } }
    } else {
        for r in 0..<6 { NSRect(x: 18, y: 14 + CGFloat(r) * 14, width: 120 - CGFloat((r * 37) % 50), height: 5).fill() }
    }
    NSColor(srgbRed: 0.4, green: 0.6, blue: 0.75, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: size.width - 36, y: 6, width: 26, height: 26)).fill()
    image.unlockFocus()
    var rect = CGRect(origin: .zero, size: size)
    return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)!
}
let tiles = LaneTiles(images: Dictionary(uniqueKeysWithValues: (0..<16).map { ($0, tile($0 / 2 + $0 % 3)) }), count: 16)

func person(_ name: String) -> LaneVoice { LaneVoice(file: "\(name).m4a", name: name) }
let names = ["Sibhimanyu (you)", "Priya Raman", "Sam Okafor", "Lena Fischer", "Arun Mehta",
             "Marta Alvarez", "Jonas Weber", "Keiko Tanaka"]
let people = names.map(person)

func peaks(_ seed: Int) -> [Float] {
    let raw: [Float] = (0..<240).map { i in
        let x = Double(i + seed * 37)
        let burst = max(0, sin(x / 9.0) * sin(x / 23.0 + Double(seed)))
        let jitter = 0.55 + 0.45 * abs(sin(x * 1.7))
        return Float(min(1, burst * jitter * 1.4))
    }
    return WaveformBuckets.normalised(raw)
}
let waves = Dictionary(uniqueKeysWithValues: people.enumerated().map { ($1.file, peaks($0 + 1)) })

func data(people list: [LaneVoice], open: Bool, settings: VoiceMixSettings, marks: Bool, cut: Bool = true,
          selection: Bool = true, hasVoices: Bool = true, notes: Bool = true) -> LaneTimelineData {
    var d = LaneTimelineData()
    d.duration = 2930; d.mainDuration = 2930
    d.trimStart = 38; d.trimEnd = 2860
    d.playhead = 900
    d.zoom = 1
    d.mainTiles = tiles
    if cut {
        d.cuts = [.init(id: UUID(), start: 1240, end: 1480), .init(id: UUID(), start: 2250, end: 2310)]
    }
    d.speeds = [.init(id: UUID(), start: 1560, end: 1790, factor: 2)]
    if notes { d.notes = [.init(id: UUID(), start: 1560, end: 1800, icon: "drop.halffull", label: "Blur"),
                          .init(id: UUID(), start: 2000, end: 2400, icon: "textformat", label: "Text")] }
    if marks {
        d.marks = [.init(id: UUID(), start: 620, end: 930, label: "Clip \u{00B7} 5 min"),
                   .init(id: UUID(), start: 1600, end: 1730, label: "Clip \u{00B7} 2m 10s")]
    }
    if marks {
        // Made-up questions, overlapping the clips, the cut (1240-1480) and the speed change (1560-1790).
        func e(_ k: QuestionLogEvent.Kind, _ id: String, _ t: Double, end: QuestionLogEvent.End? = nil, text: String? = nil, name: String? = nil) -> QuestionLogEvent {
            QuestionLogEvent(t: t, at: "", event: k, id: id, text: text, name: name, by: nil, end: end, before: nil)
        }
        let log = [
            e(.asked, "a", 600, text: "How do I start a new session?", name: "Priya Raman"), e(.shown, "a", 700), e(.offScreen, "a", 860, end: .answered), e(.answered, "a", 860),
            e(.asked, "b", 900, text: "Is this recorded?", name: "Sam Okafor"), e(.shown, "b", 1200), e(.offScreen, "b", 1300, end: .hidden),
            e(.asked, "c", 1000, text: "Why a speed change here?"), e(.shown, "c", 1580), e(.offScreen, "c", 1650, end: .replaced),
            e(.asked, "d", 1100, text: "Can you go back one slide?", name: "Keiko Tanaka"), e(.shown, "d", 1650), e(.offScreen, "d", 1800, end: .answered), e(.answered, "d", 1800),
            e(.asked, "e", 1900, text: "Thanks, one more thing?"), e(.answered, "e", 2100),
            e(.shown, "b", 2600),
        ]
        d.questions = QuestionLane.placed([.init(offset: 0, duration: 2930, track: QuestionTrack.read(log, takeEnd: 2930))])
    }
    d.music = .init(start: 38, end: 2860, name: "Calm piano", loops: true)
    if selection { d.selection = 820...1010 }
    if hasVoices { d.voices = .init(people: list, peaks: waves, settings: settings, open: open) }
    return d
}

func save(_ view: some View, width: CGFloat, dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: width, alignment: .topLeading)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.colorScheme, dark ? .dark : .light))
    let fitted = hosting.fittingSize
    hosting.frame = NSRect(origin: .zero, size: NSSize(width: width, height: fitted.height))
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

var mixed = VoiceMixSettings()
mixed.setMute(true, for: people[3].file)
mixed.setMute(true, for: people[5].file)
mixed.setSolo(true, for: people[1].file)
mixed.setVolume(0.5, for: people[4].file)
var quieter = VoiceMixSettings()
quieter.setVolume(1.5, for: people[2].file)
quieter.setMute(true, for: people[6].file)
var off = VoiceMixSettings()
off.useSeparate = false

struct Switches: View {
    @State var settings: VoiceMixSettings
    let availability: VoiceAvailability
    var body: some View {
        VStack(spacing: 14) {
            EditorVoicesContent(people: 8, availability: availability, settings: $settings)
        }
        .padding(14)
        .frame(width: 320)
    }
}

for dark in [false, true] {
    let s = dark ? "dark" : "light"
    // The overview: voices collapsed, with the summary of what is not default.
    save(LaneTimeline(data: data(people: people, open: false, settings: mixed, marks: true)), width: 1180, dark: dark, "collapsed-\(s)")
    // Opened with 8 people: the list scrolls inside its cap; the other lanes stay on screen.
    save(LaneTimeline(data: data(people: people, open: true, settings: mixed, marks: true)), width: 1180, dark: dark, "expanded-8-\(s)")
    // Opened with 4 people: no scrolling.
    save(LaneTimeline(data: data(people: Array(people.prefix(4)), open: true, settings: quieter, marks: true)), width: 1180, dark: dark, "expanded-4-\(s)")
    // A plain take: no marks, no voices, nothing edited.
    save(LaneTimeline(data: data(people: [], open: false, settings: VoiceMixSettings(), marks: false, cut: false,
                                 selection: false, hasVoices: false, notes: false)), width: 1180, dark: dark, "plain-\(s)")
    // A narrow page: the header column is 140 and names truncate.
    save(LaneTimeline(data: data(people: people, open: true, settings: mixed, marks: true)), width: 900, dark: dark, "narrow-\(s)")
    // The separate-voices switch is off: the lane says it is the recording's own sound.
    save(LaneTimeline(data: data(people: people, open: false, settings: off, marks: false, notes: false)), width: 1180, dark: dark, "switch-off-\(s)")
    save(Switches(settings: mixed, availability: .usable), width: 320, dark: dark, "side-switches-\(s)")
}
