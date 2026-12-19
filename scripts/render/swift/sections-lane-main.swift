// Off-screen render of the editor's Sections lane (docs/specs/sections.md SC10) with staged data only: made-up names, a flat filmstrip.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func block(_ id: String, _ name: String, _ start: Double, _ end: Double, who: String? = nil, selected: Bool = false) -> SectionLane.Block {
    SectionLane.Block(id: id, name: name, start: start, end: end, assignee: who, selected: selected)
}

func data(_ sections: [SectionLane.Block], marks: Bool = true) -> LaneTimelineData {
    var d = LaneTimelineData()
    d.duration = 2930; d.mainDuration = 2930
    d.trimStart = 0; d.trimEnd = 2930
    d.playhead = 1300
    d.sections = sections
    if marks {
        d.marks = [.init(id: UUID(), start: 620, end: 930, label: "Clip \u{00B7} 5 min")]
        d.cuts = [.init(id: UUID(), start: 1240, end: 1480)]
    }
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

let four = [block("s0000000a", "Opening", 0, 300), block("s0000000b", "Asha Verma", 300, 1180, who: "asha@example.com", selected: true),
            block("s0000000c", "Ravi Menon", 1180, 2200), block("s0000000d", "Q and A", 2200, 2930)]
let many = (0..<14).map { i in block(String(format: "s%08x", i), "Section \(i + 1)", Double(i) * 200, Double(i + 1) * 200) }

for dark in [false, true] {
    let s = dark ? "dark" : "light"
    save(LaneTimeline(data: data(four)), width: 1180, dark: dark, "mac-editor-sections-lane-\(s)")
    save(LaneTimeline(data: data(many)), width: 1180, dark: dark, "mac-editor-sections-lane-many-\(s)")
    save(LaneTimeline(data: data(four)), width: 760, dark: dark, "mac-editor-sections-lane-narrow-\(s)")
    save(LaneTimeline(data: data([], marks: true)), width: 1180, dark: dark, "mac-editor-sections-lane-none-\(s)")
}
