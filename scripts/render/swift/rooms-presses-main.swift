// A picture cut to fit its tile must take no press beyond it: the Faces and Gallery windows' header buttons, off
// screen, over upright, 4:3 and wide pictures. Where each button is, is found by pressing: every point of the header
// row once, then ten presses on the middle of where each one answered.
import SwiftUI

final class Host: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class Heard { var all: [String: Int] = [:]; func callAsFunction(_ name: String) { all[name, default: 0] += 1 } }

@MainActor func picture(_ width: Int, _ height: Int) -> CGImage {
    let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(red: 0.4, green: 0.5, blue: 0.3, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return c.makeImage()!
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    var bad = 0

    func run(_ label: String, size: CGSize, expected: [String], page: (Heard) -> AnyView) {
        let heard = Heard()
        var look = RoomSeenLook()
        look.pill = .onlyYou
        var seen = RoomsSeen(look: look)
        seen.press = { heard("pill") }
        let view = AnyView(page(heard).ignoresSafeArea().roomsMenuHost().roomsBase().environment(\.roomsSeen, seen))
        let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = Host(rootView: view)
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), display: true)
        panel.orderFrontRegardless()
        wait(0.4)
        func press(_ p: CGPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                                   clickCount: 1, pressure: 1)!)
                wait(0.01)
            }
        }
        // The Gallery's header takes a double press: two closer than that are one of those, not two on a button.
        let apart = NSEvent.doubleClickInterval + 0.05
        // The middle of the header row, then where along it each button answers.
        let y = size.height - 29
        var at: [String: [CGFloat]] = [:]
        for x in stride(from: CGFloat(20), to: size.width - 8, by: 14) {
            let before = heard.all
            press(CGPoint(x: x, y: y))
            wait(apart)
            for (name, count) in heard.all where count != before[name, default: 0] { at[name, default: []].append(x) }
        }
        var said: [String] = []
        for name in expected {
            guard let xs = at[name] else { said.append("\(name) 0/10 (never answered)"); bad += 1; continue }
            let before = heard.all[name, default: 0]
            for _ in 0..<10 { press(CGPoint(x: xs[xs.count / 2], y: y)); wait(apart) }
            let got = heard.all[name, default: 0] - before
            said.append("\(name) \(got)/10")
            if got != 10 { bad += 1 }
        }
        print(label + ": " + said.joined(separator: ", "))
        panel.orderOut(nil)
    }

    let shapes = [("upright", 360, 640), ("4:3", 640, 480), ("wide", 1280, 360)]
    for (shape, w, h) in shapes {
        for count in [1, 3] {
            let people = (1...count).map { RoomPeopleScreenPerson(id: "zoom:\($0)", name: "Maya \($0)", hasCamera: true) }
            let pictures = RoomLivePictures(Dictionary(uniqueKeysWithValues: people.map { ($0.id, picture(w, h)) }))
            run("Faces, \(shape), \(count)", size: CGSize(width: 420, height: 330), expected: ["person", "pill", "close"]) { heard in
                var actions = RoomActions()
                actions.faces.close = { heard("close") }
                actions.faces.onlyTalking = { _ in heard("person") }
                return AnyView(FacesWindowPage(people: people, pictures: pictures, across: count, actions: actions))
            }
            run("Gallery, \(shape), \(count)", size: CGSize(width: 520, height: 420), expected: ["fill", "pill", "close"]) { heard in
                var actions = RoomActions()
                actions.gallery.close = { heard("close") }
                actions.gallery.fill = { heard("fill") }
                return AnyView(GalleryWindowPage(model: RoomModel(room: SavedRoom(id: UUID(), name: "Off screen")),
                                                 people: people, pictures: pictures, perPage: count, actions: actions))
            }
        }
    }
    print(bad == 0 ? "PRESSES OK" : "PRESSES FAILED: \(bad)")
    exit(bad == 0 ? 0 : 1)
}
