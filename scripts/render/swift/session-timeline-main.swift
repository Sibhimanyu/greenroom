// Off-screen render of the session page's Timeline tab (docs/specs/studio-recording.md R63) as the side card
// draws it: tab row, filter chips, rows. Sample data only. Light and dark: All with the playhead on a chat
// message, the Chat filter with one message removed from the video, and an empty take.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func chat(_ id: String, _ who: String, _ text: String, ms: Int, me: Bool = false, priv: Bool = false) -> ChatLogEntry {
    ChatLogEntry(id: id, sender: who, fromMe: me, isPrivate: priv, recipient: nil, text: text,
                 files: [], time: Date(), positionMs: ms)
}
func react(_ id: String, _ who: String, _ glyph: String, ms: Int) -> ReactionLogEntry {
    ReactionLogEntry(id: id, sender: who, glyph: glyph, time: Date(), positionMs: ms)
}
let layerEvents = [
    LayerEvent(t: 95, type: "share", fields: ["kind": .string("window"), "label": .string("Keynote window")]),
    LayerEvent(t: 410, type: "layoutSwitched", fields: ["name": .string("Side by side")]),
    LayerEvent(t: 640, type: "pausedHere", fields: ["paused": .bool(true)]),
    LayerEvent(t: 640, type: "pausedHere", fields: ["paused": .bool(false)]),
]
var edits = TimelineEdits()
edits.hide(entryID: "chat-3")
func qe(_ k: QuestionLogEvent.Kind, _ id: String, _ t: Double, end: QuestionLogEvent.End? = nil, text: String? = nil, name: String? = nil) -> QuestionLogEvent {
    QuestionLogEvent(t: t, at: "", event: k, id: id, text: text, name: name, by: nil, end: end, before: nil)
}
let questions = QuestionTrack.read([
    qe(.asked, "a", 20, text: "How do I start a new session?", name: "Priya Raman"), qe(.shown, "a", 40), qe(.offScreen, "a", 70, end: .answered), qe(.answered, "a", 70),
    qe(.asked, "b", 300, text: "Is this recorded?", name: "Sam Okafor"), qe(.shown, "b", 330), qe(.offScreen, "b", 360, end: .hidden),
    qe(.asked, "c", 500, text: "Can you go back one slide?"), qe(.answered, "c", 560),
], takeEnd: 900)
func entries(_ edits: TimelineEdits) -> [TimelineEntry] {
    SessionTimelineRules.merge(
        clips: [TimelineClipInput(id: "c-1", at: 300, label: "2 min")],
        notes: [TimelineNoteInput(id: "n-1", atMs: 45_000, text: "Slow down on the second example")],
        chat: [chat("1", "Priya Raman", "Good morning everyone", ms: 12_000),
               chat("2", "You", "Morning! We start with page 12.", ms: 31_000, me: true),
               chat("3", "Sam Okafor", "this is boring lol", ms: 754_000),
               chat("4", "Priya Raman", "can you share the slides?", ms: 801_000, priv: true)],
        reactions: [react("r1", "Lena Fischer", "\u{1F44D}", ms: 120_000), react("r2", "Sam Okafor", "\u{1F44F}", ms: 760_000)],
        layerEvents: layerEvents, edits: edits, questions: questions)
}

struct Card: View {
    let entries: [TimelineEntry]
    let filter: SessionTimelineRules.Filter
    var playhead: Double = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GreenroomUnderlineTabs("Work", selection: .constant("Timeline"),
                                   options: ["Timeline", "Transcript", "Voices"]) { Text($0) }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity)
            SessionTimelinePanel(entries: entries, filter: .constant(filter), playhead: playhead, exportedClipIDs: ["c-1"])
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(16)
        .frame(width: 320, height: 460, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

func save(_ view: some View, _ dark: Bool, _ name: String) {
    let size = NSSize(width: 360, height: 500)
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
        .environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    save(Card(entries: entries(TimelineEdits()), filter: .all, playhead: 805), dark, "session-timeline-all-\(suffix)")
    save(Card(entries: entries(edits), filter: .chat, playhead: 760), dark, "session-timeline-chat-removed-\(suffix)")
    save(Card(entries: [], filter: .all), dark, "session-timeline-empty-\(suffix)")
}
