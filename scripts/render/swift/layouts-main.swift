// Off-screen render of Settings -> Workspaces (scripts/render/layouts.sh). Sample data only: no app launch,
// no camera, no screen capture. The accessory activation policy never takes focus.
import SwiftUI
import AppKit

struct Case {
    let file: String
    let starter: String
    let twoDisplays: Bool
    let select: (LayoutTemplate) -> UUID?
    let slot: LayoutSlot
    var addsSecond = false
    var width: CGFloat = 760
    /// Draw the Add panel in place (the real one is a popover, which an off-screen render cannot show).
    var addPanel = false
    /// Own layouts added after the built-ins, so the strip has to scroll.
    var extraLayouts = 0
}

struct Host: View {
    @State var library: LayoutLibrary
    @State var restores = true
    @State var suggestions = true
    let c: Case
    let template: LayoutTemplate
    var body: some View { page.background(Color(nsColor: .windowBackgroundColor)) }
    @ViewBuilder var page: some View {
        let main = DisplayInfo(id: "main", displayID: 1, name: "Built-in Display", isMain: true, pixelWidth: 2880, pixelHeight: 1800)
        let second = DisplayInfo(id: "second", displayID: 2, name: "Studio Display", isMain: false, pixelWidth: 3840, pixelHeight: 2160)
        LayoutPageContent(
            library: $library, browserRestoresTabs: $restores, browserSearchSuggestions: $suggestions,
            apps: [AppInfo(bundleID: "com.apple.Safari", name: "Safari", url: nil),
                   AppInfo(bundleID: "com.apple.Notes", name: "Notes", url: nil)],
            displays: c.twoDisplays ? [main, second] : [main],
            mainSize: CGSize(width: 1440, height: 875),
            secondSize: { _ in c.twoDisplays ? CGSize(width: 1920, height: 1055) : nil },
            canMoveApps: true,
            openAccessibilitySettings: {}, showOnScreen: { _, _ in },
            opensOn: (selection: c.select(template), slot: c.slot),
            previewsAddPanel: c.addPanel)
        .frame(width: c.width)
    }
}

let outDir = CommandLine.arguments[1]
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let chatID: (LayoutTemplate) -> UUID? = { $0.oneDisplay.first { $0.kind.isChat }?.id }
let cases: [Case] = [
    // No second arrangement: the main canvas fills the panel, the dashed strip adds a second display, and
    // "Add a window" sits under the canvas.
    Case(file: "1-no-second-strip", starter: LayoutLibrary.roomLaptop, twoDisplays: false, select: { _ in nil }, slot: .main),
    Case(file: "5-no-second-strip-connected", starter: LayoutLibrary.roomLaptop, twoDisplays: true, select: { _ in nil }, slot: .main),
    // A second arrangement: both canvases side by side, each with its own "Add a window".
    Case(file: "2-with-second", starter: LayoutLibrary.rajMode, twoDisplays: true, select: { _ in nil }, slot: .main),
    Case(file: "4-chat", starter: LayoutLibrary.rajMode, twoDisplays: true, select: chatID, slot: .main),
    Case(file: "8-second-just-added", starter: LayoutLibrary.roomLaptop, twoDisplays: true, select: { _ in nil }, slot: .main, addsSecond: true),
    Case(file: "9-second-not-connected", starter: LayoutLibrary.rajMode, twoDisplays: false, select: { _ in nil }, slot: .main),
    Case(file: "7-hidden", starter: LayoutLibrary.roomLaptop, twoDisplays: false, select: { _ in nil }, slot: .main),
    Case(file: "12-chat-inspector", starter: LayoutLibrary.rajMode, twoDisplays: true, select: chatID, slot: .main),
    Case(file: "13-meeting-inspector", starter: LayoutLibrary.rajMode, twoDisplays: true,
         select: { $0.twoDisplays?.second.first { $0.kind.isMeeting }?.id }, slot: .second),
    Case(file: "15-app-inspector", starter: LayoutLibrary.rajMode, twoDisplays: true,
         select: { $0.oneDisplay.first { $0.kind.app != nil }?.id }, slot: .main),
    // The empty workspace: Leave my windows alone, and a new blank one (no pieces).
    Case(file: "16-empty-leave-alone", starter: LayoutLibrary.leaveAlone, twoDisplays: false, select: { _ in nil }, slot: .main),
    // One display (no second arrangement): the strip adds one; and the same with no window placed yet.
    Case(file: "18-one-display", starter: LayoutLibrary.rajMode, twoDisplays: false, select: { _ in nil }, slot: .main),
    Case(file: "19-one-display-empty", starter: LayoutLibrary.rajMode, twoDisplays: false, select: { _ in nil }, slot: .main),
    Case(file: "17-add-panel", starter: LayoutLibrary.rajMode, twoDisplays: false, select: { _ in nil }, slot: .main, addPanel: true),
    // R51: the Recording panel placed in a workspace, beside the Meeting window and the chat.
    Case(file: "23-recording-panel", starter: LayoutLibrary.rajMode, twoDisplays: false, select: { $0.oneDisplay.first { $0.kind.isRecordingPanel }?.id }, slot: .main),
    // The strip (Leave my windows alone first, fade when it scrolls).
    Case(file: "20-strip-three", starter: LayoutLibrary.leaveAlone, twoDisplays: false, select: { _ in nil }, slot: .main),
    Case(file: "21-strip-scrolls", starter: LayoutLibrary.leaveAlone, twoDisplays: false, select: { _ in nil }, slot: .main, extraLayouts: 4),
    Case(file: "22-strip-scrolls-last-chosen", starter: LayoutLibrary.leaveAlone, twoDisplays: false, select: { _ in nil }, slot: .main, extraLayouts: 4),
]

func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

for c in cases {
    var lib = LayoutLibrary(templates: LayoutLibrary.starters())
    var t = lib.templates.first { $0.starter == c.starter }!
    for i in 0..<c.extraLayouts { lib.templates.append(LayoutTemplate(name: "My workspace \(i + 1)")) }
    if c.file.hasPrefix("22-") { t = lib.templates.last! }
    lib.select(t.id)
    if c.addsSecond {
        var h = t; h.addSecondDisplay(); lib.update(h)
    }
    if c.file == "18-one-display" || c.file == "19-one-display-empty" {   // a workspace of your own, main display only
        var h = t
        h.removeSecondDisplay(); h.starter = nil; h.name = "My workspace"
        if c.file == "19-one-display-empty" { h.oneDisplay = [] }
        lib.update(h)
    }
    if c.file == "23-recording-panel" {
        var h = t
        h.removeSecondDisplay(); h.starter = nil; h.name = "My workspace"
        h.oneDisplay = [
            LayoutPiece(kind: .meeting(fillsDisplay: false, startsHidden: false), rect: UnitRect(x: 0, y: 0, w: 0.5, h: 1)),
            LayoutPiece(kind: .recordingPanel, rect: UnitRect(x: 0.5, y: 0, w: 0.25, h: 1)),
            LayoutPiece(kind: .chat, rect: UnitRect(x: 0.75, y: 0, w: 0.25, h: 1))]
        lib.update(h)
    }
    if c.file == "7-hidden" {   // a piece that starts hidden, and the camera as Only me
        var h = t
        for i in h.oneDisplay.indices where h.oneDisplay[i].kind.view != nil { h.oneDisplay[i].kind = .view(h.oneDisplay[i].kind.view!, startsHidden: true) }
        lib.update(h)
    }
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: c.width, height: 1500),
                       styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: Host(library: lib, c: c, template: t))
    win.contentView = host
    win.appearance = NSAppearance(named: .aqua)
    win.orderBack(nil)   // laid out, never raised, never key
    spin(1.2)
    host.layoutSubtreeIfNeeded()
    let fit = host.fittingSize.height
    if fit > 200 && fit < 1500 { win.setContentSize(NSSize(width: c.width, height: fit)); spin(0.5); host.layoutSubtreeIfNeeded() }
    let b = host.bounds
    let rep = host.bitmapImageRepForCachingDisplay(in: b)!
    let scaled = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2),
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    scaled.size = b.size
    _ = rep
    host.cacheDisplay(in: b, to: scaled)
    let png = scaled.representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: "\(outDir)/\(c.file).png"))
    print("wrote \(c.file) \(Int(b.width))x\(Int(b.height))")
    win.orderOut(nil)
}
