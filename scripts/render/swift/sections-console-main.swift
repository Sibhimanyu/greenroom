// Off-screen render of the Stage console's New section card (docs/specs/sections.md SC5 to SC8): the button and its
// "Now" line, the name popover with presenters, a section held until recording, the auto-start switch off. Sample names only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func save<V: View>(_ view: V, _ size: NSSize, _ dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

/// The card as the console's sidebar holds it (14 pt margins, 300 wide), under a stand-in for the Screen row.
struct Sidebar<V: View>: View {
    let content: V
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)).frame(height: 54)
                .overlay(Text("Screen row").font(.system(size: 11)).foregroundStyle(.secondary))
            content
            RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)).frame(height: 54)
                .overlay(Text("Co-hosts").font(.system(size: 11)).foregroundStyle(.secondary))
        }
        .padding(14).frame(width: 300)
    }
}

let people = [SectionRules.Presenter(slot: 1, name: "Asha Verma"), SectionRules.Presenter(slot: 2, name: "Ravi Menon"), SectionRules.Presenter(slot: 3, name: "")]

for dark in [false, true] {
    let s = dark ? "dark" : "light"
    save(Sidebar(content: SectionStartCard(state: SectionConsoleState(now: "Asha Verma", since: 724_000, presenters: people))), NSSize(width: 300, height: 300), dark, "mac-console-section-button-\(s)")
    save(Sidebar(content: SectionStartCard(state: SectionConsoleState(now: nil, presenters: people, recording: false))), NSSize(width: 300, height: 300), dark, "mac-console-section-held-\(s)")
    save(Sidebar(content: SectionStartCard(state: SectionConsoleState(now: "Section 2", since: 1_980_000, presenters: [], autoStart: false))), NSSize(width: 300, height: 300), dark, "mac-console-section-auto-off-\(s)")
    save(SectionNamePopover(presenters: people, start: { _, _ in }), NSSize(width: 260, height: 290), dark, "mac-console-section-popover-\(s)")
    save(SectionNamePopover(presenters: [], held: true, start: { _, _ in }), NSSize(width: 260, height: 170), dark, "mac-console-section-popover-empty-\(s)")
}
