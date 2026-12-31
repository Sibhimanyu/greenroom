// Off-screen render of the Share modal's per-person "What they see" picker (docs/specs/sections.md SC12, SC13). Sample data only.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

let sampleFrame: NSImage = {
    let s = NSSize(width: 320, height: 180)
    return NSImage(size: s, flipped: false) { r in
        NSGradient(colors: [NSColor(srgbRed: 0.1, green: 0.3, blue: 0.5, alpha: 1), NSColor(srgbRed: 0.9, green: 0.7, blue: 0.2, alpha: 1)])!.draw(in: r, angle: 35)
        return true
    }
}()

func sec(_ id: String, _ name: String, _ a: Int, _ b: Int) -> SectionRules.Section {
    SectionRules.Section(id: id, name: name, takeNo: 1, startMs: a * 1000, endMs: b * 1000, assignee: nil, source: .auto, slot: nil, manualEndMs: nil)
}
let sampleSections = [sec("s0000000a", "Opening", 0, 300), sec("s0000000b", "Asha Verma", 300, 1180), sec("s0000000c", "Ravi Menon", 1180, 2200), sec("s0000000d", "Q and A", 2200, 2930)]

struct Modal: View {
    var existing: [(email: String, role: ShareRole)] = []
    var draft: [(email: String, role: ShareRole)] = []
    var scopes: [String: SharePersonScope] = [:]
    var tick: String?
    var sections: [SectionRules.Section] = sampleSections
    @State private var chat = true
    @State private var questions = false
    var body: some View {
        ShareModalView(input: ShareModalInput(title: "Intro to cells, week 3", length: 48 * 60, image: sampleFrame, readiness: .ready,
                                              ownEmail: "sibhi@example.com", existing: existing, phase: .form,
                                              includedLine: "The recording, its layers, voices, edits and saved versions. About 412 MB.",
                                              sections: sections, existingScopes: scopes, tickSection: tick),
                       includeChat: $chat, includeQuestions: $questions, draft: draft)
    }
}

func save<V: View>(_ view: V, _ size: NSSize, _ dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

let existing: [(email: String, role: ShareRole)] = [("meera.iyer@example.com", .editor), ("ravi@example.com", .viewer), ("asha@example.com", .viewer)]
let scopes = ["asha@example.com": SharePersonScope(sections: ["s0000000b"], video: .part),
              "ravi@example.com": SharePersonScope(sections: ["s0000000c", "s0000000d"], video: .whole)]

for dark in [false, true] {
    let s = dark ? "dark" : "light"
    let w = ShareModalView.width
    save(Modal(existing: existing, scopes: scopes), NSSize(width: w, height: 760), dark, "mac-share-section-picker-\(s)")
    save(Modal(draft: [("kim@example.com", .viewer)], tick: "s0000000b"), NSSize(width: w, height: 760), dark, "mac-share-section-from-editor-\(s)")
    save(Modal(draft: [("kim@example.com", .viewer), ("lee@example.com", .editor)]), NSSize(width: w, height: 600), dark, "mac-share-section-whole-default-\(s)")
    save(Modal(draft: [("kim@example.com", .viewer)], sections: []), NSSize(width: w, height: 560), dark, "mac-share-section-none-\(s)")
}
