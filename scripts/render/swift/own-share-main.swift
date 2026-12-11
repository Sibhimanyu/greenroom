// Off-screen render of the Meeting window's gallery with "Your screen" as one more tile among the people
// (studio-recording R19.11). The real grid maths, name chrome and OwnShareView; the plate is a grey placeholder,
// the others are colour blocks. No footage, no app launch, no focus.
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

final class ColourBlock: NSView {
    let hue: CGFloat
    init(frame: NSRect, hue: CGFloat) { self.hue = hue; super.init(frame: frame) }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) { NSColor(hue: hue, saturation: 0.45, brightness: 0.55, alpha: 1).setFill(); bounds.fill() }
}

func grey(_ size: NSSize) -> NSImage {
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor(white: 0.45, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
    NSColor(white: 0.6, alpha: 1).setFill(); NSRect(x: 40, y: size.height - 70, width: size.width - 80, height: 30).fill()
    NSColor(white: 0.55, alpha: 1).setFill(); NSRect(x: 40, y: 40, width: size.width - 80, height: size.height - 150).fill()
    image.unlockFocus()
    return image
}

MainActor.assumeIsolated {
    let size = NSSize(width: 1280, height: 800)
    let root = NSView(frame: NSRect(origin: .zero, size: size))
    root.wantsLayer = true
    root.layer?.backgroundColor = MeetingTheme.windowNS.cgColor
    let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    win.contentView = root
    let top = MeetingTheme.topBarHeight, bottom = MeetingTheme.toolbarHeight
    for (y, hh) in [(size.height - top, top), (0, bottom)] {
        let bar = NSView(frame: NSRect(x: 0, y: y, width: size.width, height: hh))
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        root.addSubview(bar)
    }
    let area = NSRect(x: 0, y: bottom, width: size.width, height: size.height - top - bottom)
        .insetBy(dx: MeetingTheme.tileGap, dy: MeetingTheme.tileGap)
    // Three people, then the own share last, as OwnShareTileRules.candidates lists it.
    let ids = OwnShareTileRules.candidates((1...3).map { MeetingTileCandidate(id: UInt32($0), videoOn: true) }, running: true).map(\.id)
    let names = ["Aarav Shah", "Meera Iyer", "Tom Becker"]
    let frames = MeetingVideoLayout.gallery(count: ids.count, in: area.size)
    for (i, (id, f)) in zip(ids, frames).enumerated() {
        let tile = MeetingVideoTile(frame: f.offsetBy(dx: area.minX, dy: area.minY))
        let own = OwnShareTileRules.isOwn(id)
        tile.apply(MeetingViewPerson(id: id, name: own ? OwnShareTileRules.label : names[i], videoOn: true))
        if own {
            let view = OwnShareView(frame: NSRect(origin: .zero, size: f.size))
            view.show(grey(NSSize(width: 640, height: 360)))
            tile.attach(video: view)
        } else {
            tile.attach(video: ColourBlock(frame: NSRect(origin: .zero, size: f.size), hue: CGFloat(id) * 0.27))
        }
        root.addSubview(tile)
    }
    root.layoutSubtreeIfNeeded(); root.displayIfNeeded()
    let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
    root.cacheDisplay(in: root.bounds, to: rep)
    let url = URL(fileURLWithPath: outDir).appendingPathComponent("meeting-your-screen-tile.png")
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path)")
}
