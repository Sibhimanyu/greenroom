// The Faces window through `LiveRoomFaces`' own sequence, off screen: the real panel (RoomFloatingWindow, its glass,
// drag and pill), real presses through NSApp's queue. A press on Close must leave no Faces window on screen, as the
// window server counts them, and must be one close; the toolbar's button must bring one back, and only one.
import SwiftUI

extension RoomFloatingWindow {
    nonisolated static let recordingIdentifier = "rooms.recordingPanel"
    nonisolated static let galleryIdentifier = "rooms.gallery"
}
enum OffScreen { static let frame = CGRect(x: -9000, y: -9000, width: 1200, height: 900) }
enum DisplayResolver {
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? { 1 }
    static func screen(forUUID uuid: String) -> NSScreen? { nil }
}
@MainActor enum BrowserWindowController { static func owns(_ w: NSWindow) -> Bool { false }; static var visibleWindowNumber: Int? { nil } }

@MainActor final class Program {
    func roomSounding() -> Set<UInt32> { [] }
    func newestPeopleFrames() -> [UInt32: PeopleFrame] { [:] }
}
@MainActor final class CoordinatorController {
    static var shared: CoordinatorController?
    static var said: [String] = []
    static func sessionLog(_ line: String) { said.append(line) }
    var program: Program? = Program()
    /// The worst case: the room draws again from inside what Faces asks of the feed.
    var redraw: () -> Void = {}
    func showRooms() {}
    func oneLinkID(_ id: String) -> UInt32? { nil }
    func syncDirectorFeed() { redraw() }
}

/// The room, as much of it as Faces sees.
@MainActor final class Stand {
    let coordinator = CoordinatorController()
    lazy var faces = LiveRoomFaces(coordinator: coordinator)
    var kept = RoomFacesKept()
    var sharing = true
    var someone = true
    var actions = RoomActions()
    var shownAsOut = false
    private let id = UUID()

    init() {
        coordinator.redraw = { [weak self] in self?.redraw() }
        faces.changed = { [weak self] in self?.redraw() }
    }
    func redraw() {
        var saved = SavedRoom(id: id, name: "Off screen")
        var setup = RoomSetup()
        setup.faces = kept
        saved.setup = setup
        var model = RoomModel(room: saved)
        model.iAmSharing = sharing
        if someone { model.people = [RoomPerson(id: "zoom:1", name: "Maya", tint: .sage, place: "Participant", isRemote: true)] }
        faces.write(into: &model)
        shownAsOut = model.facesIsOut
        var made = RoomActions()
        made.faces.keep = { [weak self] _, kept in
            self?.kept = kept
            self?.redraw()
        }
        faces.wire(&made)
        actions = made
        faces.present(model, actions: made)
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    NSApp.finishLaunching()
    func wait(_ s: Double) {
        let end = Date().addingTimeInterval(s)
        while Date() < end {
            if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) {
                NSApp.sendEvent(e)
            }
        }
    }
    /// The Faces windows the window server has on screen: ours, whatever we think of them.
    func onScreen() -> [NSWindow] {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let numbers = Set(all.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
            .compactMap { $0[kCGWindowNumber as String] as? Int })
        return NSApp.windows.filter { numbers.contains($0.windowNumber) }
    }
    func faces() -> [NSWindow] { onScreen().filter { $0.identifier?.rawValue == RoomFloatingWindow.facesIdentifier } }
    func press(_ window: NSWindow, _ point: CGPoint, slips: CGFloat = 0) {
        func send(_ type: NSEvent.EventType, _ p: CGPoint) {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                               clickCount: 1, pressure: 1)!, atStart: false)
            wait(0.05)
        }
        send(.leftMouseDown, point)
        if slips > 0 { send(.leftMouseDragged, CGPoint(x: point.x + slips, y: point.y)) }
        send(.leftMouseUp, CGPoint(x: point.x + slips, y: point.y))
    }
    var bad = 0
    func check(_ ok: Bool, _ what: String) {
        print(ok ? "ok    " : "FAIL  ", what)
        if !ok { bad += 1 }
    }

    for (sharingPill, out, slips) in [(false, false, 0), (false, false, 6), (true, false, 0), (true, false, 6),
                                      (true, true, 0), (true, true, 6)] as [(Bool, Bool, CGFloat)] {
        print("-- pill \(sharingPill), shown to everyone \(out), pointer slips \(Int(slips))")
        RoomFrost.follow(sharingPill ? RoomSeenShare(sharing: true, wholeDisplay: true, goingOut: true, display: "a")
                                     : RoomSeenShare())
        CoordinatorController.said = []
        // A fresh room and window each time: nothing kept from the last case.
        let room = Stand()
        room.redraw()
        wait(0.6)
        guard faces().count == 1, let panel = faces().first else {
            check(false, "opens by itself: \(faces().count) Faces windows")
            room.faces.end()
            continue
        }
        var target: NSWindow = panel
        var point = CGPoint(x: panel.frame.width - 31, y: panel.frame.height - 29)
        if out {
            // Its pill, as the page would press it; the controls then live on the sheet over the window.
            RoomFrost.seen.press(panel.windowNumber)
            wait(1.2)
            if let sheet = onScreen().first(where: { $0.identifier?.rawValue == "rooms.seenControls" }) {
                target = sheet
                point = CGPoint(x: sheet.frame.width - 19, y: sheet.frame.height / 2)
            } else {
                check(false, "no sheet of controls over a shown window")
            }
        }
        press(target, point, slips: slips)
        wait(1.0)
        check(faces().isEmpty, "Close: \(faces().count) Faces windows left on screen")
        check(onScreen().isEmpty, "Close: nothing of it left (\(onScreen().compactMap { $0.identifier?.rawValue }))")
        check(room.kept.open == false, "Close: the room keeps it closed")
        room.redraw()
        wait(0.3)
        check(faces().isEmpty && !room.shownAsOut, "the next draw leaves it closed")
        room.actions.faces.show()
        wait(0.6)
        check(faces().count == 1, "the toolbar's button brings back one: \(faces().count)")
        // The room draws again from inside every step of closing and opening.
        room.someone = false
        room.redraw()
        wait(0.3)
        check(faces().isEmpty, "nobody left: closed")
        room.someone = true
        room.redraw()
        wait(0.3)
        check(faces().count == 1, "somebody back: one again (\(faces().count))")
        room.sharing = false
        room.redraw()
        wait(0.3)
        check(faces().isEmpty, "sharing stopped: closed")
        room.sharing = true
        room.redraw()
        wait(0.3)
        room.faces.end()
        wait(0.3)
        check(faces().isEmpty && onScreen().isEmpty, "room closed: nothing left (\(onScreen().count))")
        for line in CoordinatorController.said { print("      log: \(line)") }
    }
    // Sizing: every popped-out window, by each side and corner, with real presses.
    RoomFrost.follow(RoomSeenShare())
    typealias Side = RoomWindowResizeRules.Side
    let sides: [(String, Side)] = [("left", .left), ("right", .right), ("top", .top), ("bottom", .bottom),
                                   ("top left", [.left, .top]), ("top right", [.right, .top]),
                                   ("bottom left", [.left, .bottom]), ("bottom right", [.right, .bottom])]
    func send(_ window: NSWindow, _ type: NSEvent.EventType, screen: CGPoint) {
        NSApp.postEvent(NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: screen), modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                           clickCount: 1, pressure: type == .mouseMoved ? 0 : 1)!, atStart: false)
        wait(0.03)
    }
    for kind in [RoomFloatingWindow.faces, RoomFloatingWindow.people, RoomFloatingWindow.chat,
                 RoomFloatingWindow.questions, RoomFloatingWindow.feedback, RoomFloatingWindow.audience] {
        print("-- sizing \(kind.title)")
        let window = RoomFloatingWindow(kind)
        let start = CGRect(x: -9000, y: -9000, width: 420, height: 600)
        window.keptFrame = { _ in start }
        var kept: [(CGRect, Bool)] = []
        window.keepFrame = { frame, _, sized in kept.append((frame, sized)) }
        var area = CGSize.zero
        window.show(AnyView(VStack(spacing: 0) {
            RoomWindowHeader(title: kind.title, putBack: nil, close: {})
            GeometryReader { space in Color.clear.onChange(of: space.size, initial: true) { _, size in area = size } }
        }))
        wait(0.5)
        guard let panel = window.panelWindow else { check(false, "no window"); continue }
        for (name, side) in sides {
            panel.setFrame(start, display: true)
            wait(0.05)
            // Two points in from the side; a corner ten in from both of its sides.
            let inset: CGFloat = side.rawValue & 3 != 0 && side.rawValue & 12 != 0 ? 10 : 2
            let from = CGPoint(x: side.contains(.left) ? start.minX + inset : side.contains(.right) ? start.maxX - inset : start.midX,
                               y: side.contains(.bottom) ? start.minY + inset : side.contains(.top) ? start.maxY - inset : start.midY)
            func out(_ by: CGFloat) -> CGPoint {
                CGPoint(x: from.x + (side.contains(.left) ? -by : side.contains(.right) ? by : 0),
                        y: from.y + (side.contains(.bottom) ? -by : side.contains(.top) ? by : 0))
            }
            send(panel, .mouseMoved, screen: from)
            let pointer = RoomWindowCursor.asked && NSCursor.current == RoomWindowCursor.cursor(side)
            send(panel, .leftMouseDown, screen: from)
            send(panel, .leftMouseUp, screen: from)
            let still = panel.frame == start
            send(panel, .leftMouseDown, screen: from)
            var steps = true
            for by in [10, 25, 40] as [CGFloat] {
                send(panel, .leftMouseDragged, screen: out(by))
                let want = RoomWindowResizeRules.frame(start, side: side, by: CGSize(width: out(by).x - from.x,
                                                                                     height: out(by).y - from.y),
                                                       smallest: kind.smallest)
                steps = steps && panel.frame == want
            }
            window.takeKeptFrame()
            window.front()
            let held = panel.frame.size == CGSize(width: side.rawValue & 3 != 0 ? 460 : 420,
                                                  height: side.rawValue & 12 != 0 ? 640 : 600)
            let laid = abs(area.width - panel.frame.width) < 1 && abs(area.height - (panel.frame.height - 58)) < 1
            send(panel, .leftMouseDragged, screen: out(-2000))
            let small = panel.frame.size
            let least = CGSize(width: side.rawValue & 3 != 0 ? kind.smallest.width : 420,
                               height: side.rawValue & 12 != 0 ? kind.smallest.height : 600)
            send(panel, .leftMouseUp, screen: out(-2000))
            check(pointer && still && steps && held && laid && small == least,
                  "\(name): pointer \(pointer), a press alone moves nothing \(still), follows \(steps), "
                      + "nothing else sets it \(held), page follows \(laid), smallest \(small == least) \(small)")
        }
        send(panel, .mouseMoved, screen: CGPoint(x: panel.frame.midX, y: panel.frame.midY))
        check(!RoomWindowCursor.asked, "off the edges the pointer is let go of \(panel.frame)")
        window.close()
        wait(0.4)
        check(onScreen().isEmpty, "gone \(onScreen().map { ($0.identifier?.rawValue ?? "?", $0.frame) })")
    }

    // The Faces window through its owner: a size you give it is kept, and the draws do not take it back.
    print("-- sizing Faces in the room")
    let stand = Stand()
    stand.redraw()
    wait(0.6)
    if let panel = faces().first {
        let was = panel.frame
        let from = CGPoint(x: was.minX + 2, y: was.minY + 2)
        send(panel, .leftMouseDown, screen: from)
        send(panel, .leftMouseDragged, screen: CGPoint(x: from.x - 60, y: from.y - 60))
        send(panel, .leftMouseDragged, screen: CGPoint(x: from.x - 80, y: from.y - 80))
        send(panel, .leftMouseUp, screen: CGPoint(x: from.x - 80, y: from.y - 80))
        wait(1.2)
        let now = panel.frame
        let area = RoomFacesRules.area(now.size)
        check(now.width > was.width && abs(area.width / area.height - 16.0 / 9) < 0.02,
              "larger, and fitted to the face: \(was.size) to \(now.size)")
    } else {
        check(false, "Faces did not open")
    }
    stand.faces.end()
    print(bad == 0 ? "all passed" : "\(bad) failed")
    exit(bad == 0 ? 0 : 3)
}
