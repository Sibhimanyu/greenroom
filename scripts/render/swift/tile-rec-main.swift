// Off-screen render of MeetingTileChrome with the REC mark (participant-recording R7).
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

@MainActor func tile(_ model: MeetingTileModel, _ size: NSSize) -> NSView {
    let holder = NSView(frame: NSRect(origin: .zero, size: size))
    holder.wantsLayer = true
    holder.layer?.backgroundColor = NSColor(white: 0.32, alpha: 1).cgColor
    let chrome = MeetingTileChrome(frame: holder.bounds)
    chrome.apply(model)
    holder.addSubview(chrome)
    chrome.frame = holder.bounds
    chrome.layoutSubtreeIfNeeded()
    return holder
}

MainActor.assumeIsolated {
    let cases: [(MeetingTileModel, NSSize)] = [
        (MeetingTileModel(name: "Ana Ruiz", recording: true), NSSize(width: 320, height: 180)),
        (MeetingTileModel(name: "Ben Okafor", muted: true, handUp: true, recording: true), NSSize(width: 320, height: 180)),
        (MeetingTileModel(name: "Bartholomew Okafor-Lindqvist (Guest)", muted: true, recording: true), NSSize(width: 240, height: 135)),
        (MeetingTileModel(name: "Cy Tran", recording: true), NSSize(width: 140, height: 79)),
        (MeetingTileModel(name: "Cy Tran"), NSSize(width: 140, height: 79)),
    ]
    let gap: CGFloat = 12
    let width = cases.map(\.1.width).reduce(0, +) + gap * CGFloat(cases.count + 1)
    let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 204))
    root.wantsLayer = true
    root.layer?.backgroundColor = NSColor(white: 0.1, alpha: 1).cgColor
    var x = gap
    for (m, s) in cases {
        let t = tile(m, s)
        t.frame.origin = NSPoint(x: x, y: 12)
        root.addSubview(t)
        x += s.width + gap
    }
    let window = NSWindow(contentRect: root.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = root
    root.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { exit(1) }
    root.cacheDisplay(in: root.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/tile-rec.png"))
}
