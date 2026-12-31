// Off-screen render of the session page's Feedback tab (docs/specs/feedback.md FB2) as the side card draws
// it: tab row, the written feedback on top, the crew's timed feedback under it. Sample data only. Light and dark.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func crew(_ n: Int) -> [TimelineEntry] {
    let all: [(String, Int, String, String?)] = [
        ("n-1", 22_000, "Intro landed well. Slides in sync.", "Meera Iyer (Operator)"),
        ("n-2", 140_000, "Question about pricing tiers, pick up after the demo.", "Tomas Berg (Moderator)"),
        ("n-3", 305_000, "Camera two is soft here.", nil),
    ]
    return SessionTimelineRules.merge(
        clips: [], notes: all.prefix(n).map { TimelineNoteInput(id: $0.0, atMs: $0.1, text: $0.2, by: $0.3) },
        chat: [], reactions: [], layerEvents: [], edits: TimelineEdits(), questions: QuestionTrack())
}

struct Card: View {
    let writing: FeedbackWriting
    var summary: String?
    let entries: [TimelineEntry]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GreenroomUnderlineTabs("Work", selection: .constant("Feedback"),
                                   options: ["Timeline", "Feedback", "Transcript"]) { Text($0) }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity)
            SessionFeedbackPanel(writing: writing, summary: summary,
                                 caveat: nil, crewCount: entries.count) {
                SessionTimelinePanel(entries: entries, filter: .constant(.all),
                                     emptyLine: "No feedback yet. Add it below; it saves with the recording.", playhead: 150)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(16)
        .frame(width: 320, height: 560, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

func save(_ view: some View, _ dark: Bool, _ name: String) {
    let size = NSSize(width: 360, height: 600)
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

let summary = "A clear, well-paced talk. The opening landed and the demo kept to time; the pricing question needed a straighter answer, and the camera went soft for a stretch in the middle."
for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    save(Card(writing: .analysed(engine: "On this Mac", when: Date()), summary: summary, entries: crew(3)), dark, "feedback-written-\(suffix)")
    save(Card(writing: .ready(engine: "On this Mac"), entries: crew(2)), dark, "feedback-ready-\(suffix)")
    save(Card(writing: .running(step: "Step 2 of 4: listening"), entries: crew(0)), dark, "feedback-running-empty-\(suffix)")
}
