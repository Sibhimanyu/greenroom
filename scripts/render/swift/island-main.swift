// Off-screen render of the island's states, with and without a notch: the real NotchPillView
// with sample content. The pill is cropped to its own body so insets can be read off the PNG.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

// The logo, from the asset catalog's file (there is no catalog in this tool).
if let dir = ProcessInfo.processInfo.environment["GR_MARK_DIR"],
   let f = (try? FileManager.default.contentsOfDirectory(atPath: dir))?.first(where: { $0.hasSuffix(".pdf") || $0.hasSuffix(".png") || $0.hasSuffix(".svg") }),
   let img = NSImage(contentsOfFile: dir + "/" + f) {
    img.setName("MenuBarMark")
}

@MainActor func save(name: String, content: IslandContent, notch: CGRect?, open: Bool = false) {
    let model = NotchStatusModel()
    model.notch = notch
    model.content = content
    model.failureOpen = open
    model.shown = true
    model.onCancelStart = {}
    let w = NotchGeometry.panelWidth + (notch == nil ? 0 : 2 * NotchGeometry.shadowInset)
    let h = (notch?.height ?? 0) + NotchGeometry.panelBodyHeight + (notch == nil ? 0 : NotchGeometry.shadowInset)
    let view = NotchPillView(model: model).frame(width: w, height: h, alignment: .top)
        .background(Color(white: 0.3))
    let hosting = NSHostingView(rootView: view)
    hosting.frame = NSRect(x: 0, y: 0, width: w, height: h)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

func working(_ text: String, done: Int, of n: Int) -> IslandContent {
    var steps: [NotchStep] = []
    for i in 0..<n { steps.append(NotchStep(label: i == done ? text : "Step \(i + 1)", state: i < done ? .done : (i == done ? .active : .pending))) }
    return .status(.working(NotchProgress(steps: steps, detail: nil, cancellable: true)))
}

MainActor.assumeIsolated {
    let notch = CGRect(x: 0, y: 0, width: 200, height: 32)
    let states: [(String, IslandContent, Bool)] = [
        ("connecting", working("Connecting to Zoom\u{2026}", done: 2, of: 3), false),
        ("live", .status(.live(recording: false)), false),
        ("recording", .status(.live(recording: true)), false),
        ("countdown", .countdown(.tick(3)), false),
        ("go", .countdown(.go), false),
        ("toast", .toast(IslandToast(title: "Recording saved", detail: nil, kind: .success, duration: 3)), false),
        ("toast2", .toast(IslandToast(title: "Recording saved", detail: "Class \u{00B7} 14 Nov \u{00B7} 982 KB", kind: .success, duration: 3)), false),
        ("failed", .status(.failed(NotchFailure(message: "Zoom refused the sign-in", detail: "Sample detail line"))), false),
        ("failed-open", .status(.failed(NotchFailure(message: "Zoom refused the sign-in", detail: "Sample detail line that explains more of what went wrong."))), true),
        ("hand", .prompt(IslandPrompt(title: HandNoticeWords.title([RaisedHand(id: 1, name: "Ana Fernandes"), RaisedHand(id: 2, name: "Ben"), RaisedHand(id: 3, name: "Chen")]), detail: HandNoticeWords.detail, uploadTitle: "Lower all", style: .hand, dismissTitle: "Dismiss")), false),
        ("prompt", .prompt(IslandPrompt(title: "Upload this recording to YouTube?", detail: "Class \u{00B7} 14 Nov \u{00B7} 982 KB \u{00B7} Unlisted")), false),
    ]
    for (n, c, o) in states {
        save(name: "\(n)-notch", content: c, notch: notch, open: o)
        save(name: "\(n)-nonotch", content: c, notch: nil, open: o)
    }
}
