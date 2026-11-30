// Off-screen render of the Gallery with 60 people at 2560x1440 and 3840x2160 (points):
//  - the Gallery view window: MeetingViewContentView in .gallery, page size and tiers from
//    GalleryPage.choose with all 34 shared units free, a colour block in each tile as the video;
//  - the Meeting window's gallery: its real grid (MeetingVideoLayout, MeetingWindowLayout.galleryChoice)
//    with MeetingVideoTile (same name chrome) on stand-in top bar and toolbar.
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

let names = ["Aarav Shah", "Meera Iyer", "Tom Becker", "Lucía Fernández", "Wei Zhang", "Priya Nair", "Omar Haddad",
             "Sofia Rossi", "Kenji Tanaka", "Hannah Cole", "Ibrahim Yusuf", "Chloé Martin", "Dev Patel", "Anna Kowalska",
             "Mateo Silva", "Fatima Khan", "Jonas Berg", "Yuki Sato", "Nia Okafor", "Luca Bianchi"]
func person(_ i: Int) -> MeetingViewPerson {
    MeetingViewPerson(id: UInt32(100 + i), name: "\(names[i % names.count]) \(i / names.count == 0 ? "" : String(i))", videoOn: true)
}
let people = (0..<60).map(person)

/// A stand-in for the participant's video: a colour from the id, with the tier it was asked at.
final class ColourBlock: NSView {
    let hue: CGFloat, label: String
    init(frame: NSRect, hue: CGFloat, label: String) { self.hue = hue; self.label = label; super.init(frame: frame) }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(hue: hue, saturation: 0.45, brightness: 0.55, alpha: 1).setFill(); bounds.fill()
        let s = NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: max(10, bounds.height * 0.16), weight: .semibold),
                                                               .foregroundColor: NSColor.white.withAlphaComponent(0.6)])
        let size = s.size()
        s.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }
}
func hue(_ id: UInt32) -> CGFloat { CGFloat((Int(id) * 37) % 100) / 100 }

func write(_ view: NSView, _ window: NSWindow, _ file: String) throws {
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
    view.cacheDisplay(in: view.bounds, to: rep)
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(file)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
}

MainActor.assumeIsolated {
    for (w, h) in [(2560, 1440), (3840, 2160)] {
        let size = NSSize(width: w, height: h)

        // 1. The Gallery view window.
        let backing = NSView(frame: NSRect(origin: .zero, size: size))
        backing.wantsLayer = true
        backing.layer?.backgroundColor = MeetingTheme.windowNS.cgColor
        let content = MeetingViewContentView(view: .gallery, frame: NSRect(origin: .zero, size: size))
        backing.addSubview(content)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = backing
        var snap = MeetingViewSnapshot()
        snap.others = people
        let free = VideoBudget.smallUnitsFree(used: VideoUsage())
        let pageSize = content.galleryChoice(others: people.count, freeUnits: free).count
        let plans = content.slotPlans(snap, pageSize: pageSize, freeUnits: free)
        var tiers: [String: VideoTier?] = [:]
        for p in plans { tiers[content.planKey(p)] = .some(p.wanted) }
        content.render(snap, plans: plans, pageSize: pageSize, tiers: tiers, video: { plan, tier in
            ColourBlock(frame: NSRect(origin: .zero, size: plan.frame.size), hue: hue(plan.person.id), label: "\(tier.rawValue)p")
        })
        print("gallery view \(w)x\(h): page \(pageSize), tiles \(plans.count), tier \(plans.first?.wanted.rawValue ?? 0)p, tile \(Int(plans.first?.frame.width ?? 0))x\(Int(plans.first?.frame.height ?? 0))")
        try! write(backing, window, "gallery-view-\(w)x\(h).png")

        // 2. The Meeting window's gallery.
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        root.layer?.backgroundColor = MeetingTheme.windowNS.cgColor
        let win2 = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        win2.contentView = root
        let top = MeetingTheme.topBarHeight, bottom = MeetingTheme.toolbarHeight
        for (y, hh) in [(size.height - top, top), (0, bottom)] {
            let bar = NSView(frame: NSRect(x: 0, y: y, width: size.width, height: hh))
            bar.wantsLayer = true
            bar.layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
            root.addSubview(bar)
        }
        let area = NSRect(x: 0, y: bottom, width: size.width, height: size.height - top - bottom)
            .insetBy(dx: MeetingTheme.tileGap, dy: MeetingTheme.tileGap)
        let choice = MeetingWindowLayout.galleryChoice(width: area.width, height: area.height, freeUnits: VideoBudget.sharedUnits)
        let page = Array(people.prefix(choice.count))
        let frames = MeetingVideoLayout.gallery(count: page.count, in: area.size)
        for (p, f) in zip(page, frames) {
            let tile = MeetingVideoTile(frame: f.offsetBy(dx: area.minX, dy: area.minY))
            tile.apply(p)
            tile.attach(video: ColourBlock(frame: NSRect(origin: .zero, size: f.size), hue: hue(p.id), label: "\(choice.tier.rawValue)p"))
            root.addSubview(tile)
        }
        print("meeting window \(w)x\(h): page \(choice.count), tier \(choice.tier.rawValue)p, tile \(Int(frames.first?.width ?? 0))x\(Int(frames.first?.height ?? 0))")
        try! write(root, win2, "meeting-window-\(w)x\(h).png")
    }
}
