// Off-screen render of the island's record request notice: the real NotchPillView with an
// IslandPrompt of style .request, as RecordRequestNotice builds it, on a notch display and
// on one without.
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

@MainActor func save(name: String, title: String, more: Int, notch: CGRect?) {
    let model = NotchStatusModel()
    model.notch = notch
    let prompt = IslandPrompt(title: RecordRequestWords.title(name: title),
                              detail: RecordRequestWords.detail(moreCount: more),
                              uploadTitle: "Allow", timeout: 60, style: .request, dismissTitle: "Deny")
    model.content = .prompt(prompt)
    model.shown = true
    let w = NotchGeometry.panelWidth + (notch == nil ? 0 : 2 * NotchGeometry.shadowInset)
    let h = (notch?.height ?? 0) + NotchGeometry.panelBodyHeight + (notch == nil ? 0 : NotchGeometry.shadowInset)
    // Behind a mid-grey so the glass and the black island both read.
    let view = NotchPillView(model: model).frame(width: w, height: h, alignment: .top)
        .background(Color(white: 0.62))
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

MainActor.assumeIsolated {
    let notch = CGRect(x: 0, y: 0, width: 200, height: 32)
    save(name: "request-notch", title: "Ana Ruiz", more: 0, notch: notch)
    save(name: "request-more-notch", title: "Ana Ruiz", more: 2, notch: notch)
    save(name: "request-long-name", title: "Bartholomew Okafor-Lindqvist (Guest)", more: 1, notch: notch)
    save(name: "request-no-notch", title: "Ana Ruiz", more: 2, notch: nil)
}
