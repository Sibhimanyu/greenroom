// Presses and drags on a popped-out window's top row, off screen: Close must close and the title must move it,
// also while the pictures under them change 15 times a second.
import SwiftUI

@MainActor final class Tick: ObservableObject { let live = RoomLivePictures() }

struct Page: View {
    @ObservedObject var tick: Tick
    let close: () -> Void
    var body: some View {
        var actions = RoomActions()
        actions.faces.close = close
        return FacesWindowPage(people: [RoomPeopleScreenPerson(id: "zoom:1", name: "Maya", hasCamera: true)],
                               pictures: tick.live, actions: actions)
    }
}

final class Host: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor func picture(_ n: Int) -> CVPixelBuffer {
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
    let buffer = made!
    CVPixelBufferLockBaseAddress(buffer, [])
    memset(CVPixelBufferGetBaseAddress(buffer)!, Int32(n % 10 * 25), CVPixelBufferGetBytesPerRow(buffer) * 240)
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    var bad = 0
    for moving in [false, true] {
        for pill in [false, true] {
            let tick = Tick()
            var closed = 0
            var view = AnyView(Page(tick: tick) { closed += 1 }.ignoresSafeArea().roomsMenuHost().roomsBase()
                .environment(\.roomsFrostable, true).environment(\.roomsOnGlass, true))
            if pill {
                var look = RoomSeenLook()
                look.pill = .onlyYou
                view = AnyView(view.environment(\.roomsSeen, RoomsSeen(look: look)))
            }
            let size = CGSize(width: 264, height: 250)
            let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size),
                                        styleMask: [.borderless, .resizable, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
            panel.isMovableByWindowBackground = true
            panel.becomesKeyOnlyIfNeeded = true
            let host = Host(rootView: view)
            host.sizingOptions = []
            panel.contentView = host
            panel.setFrame(CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), display: true)
            panel.orderFrontRegardless()
            var n = 0
            let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { _ in
                MainActor.assumeIsolated { n += 1; if moving { tick.live.show(["zoom:1": picture(n)]) } }
            }
            RunLoop.main.add(timer, forMode: .common)
            wait(0.5)
            func send(_ type: NSEvent.EventType, _ p: CGPoint) {
                let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                           clickCount: 1, pressure: 1)!
                panel.sendEvent(e)
            }
            let x = CGPoint(x: size.width - 12 - 18, y: size.height - 29)
            for _ in 0..<10 { send(.leftMouseDown, x); wait(0.12); send(.leftMouseUp, x); wait(0.1) }
            print("pictures \(moving ? "moving" : "still"), pill \(pill): Close heard \(closed) of 10;",
                  "title hit:", host.hitTest(CGPoint(x: 40, y: size.height - 29)).map { "\(type(of: $0)) moves window: \($0.mouseDownCanMoveWindow)" } ?? "nothing",
                  "| close hit:", host.hitTest(x).map { "\(type(of: $0)) moves window: \($0.mouseDownCanMoveWindow)" } ?? "nothing",
                  "| host opaque \(host.isOpaque)")
            if closed != 10 { bad += 1 }
            timer.invalidate()
            panel.orderOut(nil)
        }
    }
    exit(bad == 0 ? 0 : 3)
}
