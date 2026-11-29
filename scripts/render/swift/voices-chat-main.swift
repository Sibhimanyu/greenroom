// Off-screen render of a take's Chat and Voices tabs (docs/specs/recording-voices-and-chat.md R9)
// as the side panel's card draws them: tab row, then the panel, with sample data. Light and
// dark, the chat with the playhead on a message, and the Voices list.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func entry(_ id: String, _ who: String, _ text: String, ms: Int, me: Bool = false, priv: Bool = false,
           to: String? = nil, files: [String] = []) -> ChatLogEntry {
    ChatLogEntry(id: id, sender: who, fromMe: me, isPrivate: priv, recipient: to, text: text,
                 files: files, time: Date(), positionMs: ms)
}
let chat = [
    entry("1", "Priya Raman", "Good morning everyone", ms: 12_000),
    entry("2", "You", "Morning! We start with page 12.", ms: 31_000, me: true),
    entry("3", "Sam Okafor", "can you share the slides?", ms: 754_000),
    entry("4", "Priya Raman", "sorry, my mic was off. Can you say that again?", ms: 801_000, priv: true),
    entry("5", "You", "Sending them now, one second.", ms: 833_000, me: true, priv: true, to: "Sam Okafor"),
    entry("6", "Sam Okafor", "", ms: 905_000, files: ["homework-week-4.pdf"]),
    entry("7", "Lena Fischer", "thanks!\nsee you next week", ms: 3_660_000),
]
let voices = [
    VoiceEntry(name: "Sibhimanyu V (you)", userID: 16_778_240, file: "Sibhimanyu V (you).m4a", firstHeardMs: 1_200, secondsHeard: 1_845),
    VoiceEntry(name: "Priya Raman", userID: 16_779_264, file: "Priya Raman.m4a", firstHeardMs: 12_000, secondsHeard: 312),
    VoiceEntry(name: "Sam Okafor", userID: 16_780_288, file: "Sam Okafor.m4a", firstHeardMs: 740_000, secondsHeard: 95),
]

struct Card<Content: View>: View {
    let tabs: [String]
    let selected: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GreenroomUnderlineTabs("Work", selection: .constant(selected), options: tabs) { Text($0) }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity)
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(16)
        .frame(width: 320, height: 420, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

func save(_ view: some View, _ dark: Bool, _ name: String) {
    let size = NSSize(width: 360, height: 460)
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

let tabs = SessionDetailRules.sideTabs(takeCount: 1, clipCount: 0, showsLinks: false, hasChat: true, hasVoices: true).map(\.rawValue)
for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    save(Card(tabs: tabs, selected: "Chat") {
        SessionChatPanel(entries: chat, playhead: 805, isPlaying: false)
    }, dark, "chat-\(suffix)")
    save(Card(tabs: tabs, selected: "Voices") {
        SessionVoicesPanel(entries: voices)
    }, dark, "voices-\(suffix)")
}
