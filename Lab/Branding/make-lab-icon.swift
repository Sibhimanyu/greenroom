// Greenroom Lab app icon: Greenroom's app icon (Branding/greenroom-mark/svg) with a lime "LAB" badge.
// Stand-in until the Lab mark (split lime square) is designed. Colours from DESIGN.md: deep #00401C, lime #78C000
// (lime as a fill, deep text on it). At 16 and 32 px the small-size master is used and the badge drops its text.
// Run from the repo root: swift Lab/Branding/make-lab-icon.swift
import AppKit

let root = FileManager.default.currentDirectoryPath
let svgDir = "\(root)/Branding/greenroom-mark/svg"
let out = "\(root)/Lab/App/Assets.xcassets/AppIcon.appiconset"
let deep = NSColor(srgbRed: 0, green: 0x40/255.0, blue: 0x1C/255.0, alpha: 1)
let lime = NSColor(srgbRed: 0x78/255.0, green: 0xC0/255.0, blue: 0, alpha: 1)

func render(px: Int, small: Bool) -> Data {
    let base = NSImage(contentsOfFile: "\(svgDir)/greenroom-app-icon\(small ? "-small" : "").svg")!
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)
    base.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
    // Badge sits over the tile's bottom-right corner (AppKit y is up). A deep ring keeps it apart from the tile.
    let badge = small ? NSRect(x: 620, y: 40, width: 340, height: 140) : NSRect(x: 560, y: 56, width: 400, height: 160)
    let ring = NSBezierPath(roundedRect: badge.insetBy(dx: -18, dy: -18), xRadius: badge.height / 2 + 18, yRadius: badge.height / 2 + 18)
    deep.setFill(); ring.fill()
    let pill = NSBezierPath(roundedRect: badge, xRadius: badge.height / 2, yRadius: badge.height / 2)
    lime.setFill(); pill.fill()
    if !small {
        let font = NSFont.systemFont(ofSize: 110, weight: .heavy)
        let text = NSAttributedString(string: "LAB", attributes: [.font: font, .foregroundColor: deep, .kern: 6])
        let size = text.size()
        text.draw(at: NSPoint(x: badge.midX - size.width / 2 + 3, y: badge.midY - size.height / 2 + 4))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for px in [16, 32, 64, 128, 256, 512, 1024] {
    try! render(px: px, small: px <= 32).write(to: URL(fileURLWithPath: "\(out)/icon_\(px).png"))
}
print("wrote \(out)")
