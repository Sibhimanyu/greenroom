//
//  SharingBarWindow.swift
//  Greenroom Rooms
//
//  The bar's floating panel, and the shape change (RoomMorph) between it, the room window and the small G. It takes the keyboard only while a menu is open, shows
//  on every Space and over full-screen apps, and stays where it was put on each display.
//
//  Others never see it: the screen capture leaves this app's windows out (StageScreenSource), and nothing here
//  adds a window to the ones it lets in.
//

import AppKit
import SwiftUI

@MainActor final class SharingBarWindow {
    /// Room for the pill at the bottom and the card or menu above it; its clear parts let clicks through. As the
    /// small G the panel is only as big as the G.
    static let size = CGSize(width: 920, height: 600)
    private static let placesKey = "rooms.sharingBar.places"

    private static let inset = RoomSlimBar.margin
    /// The pill as it was last drawn, for keeping it on the screen and for where the window shrinks to.
    private var pillWidth = RoomSlimBar.narrowest
    private var pill: CGSize { CGSize(width: pillWidth, height: RoomSlimBar.height) }
    private var footprint: CGSize { size.footprint(pill: RoomSlimBar.footprint(pillWidth)) }
    private var down = false
    private var fold = RoomBarFold()
    private let morph: RoomMorph

    init(reduceMotion: @escaping () -> Bool, log: @escaping (String) -> Void) {
        morph = RoomMorph(reduceMotion: reduceMotion, log: log)
        Task { @MainActor [weak self] in self?.morph.prepare() }
    }
    /// The one pass let through while the shape is moving: the bar at its new size.
    private var passing = false
    /// The displays in use for the audience or people, and whether the bar is being put somewhere by us.
    private var used: Set<UInt32> = []
    private var placing = false
    private var panel: Panel?
    private var host: Host?
    private var redraw = RoomBarRedraw()
    /// The panel\u{2019}s content was built before its first show, and whether that has been done this run.
    private var ahead = false
    private var warmed = false
    private var size = RoomBarSize()
    /// The last pass, to draw again as soon as it is made small or full; `pending` is where it then stands.
    private var again: (() -> Void)?
    private var pending: CGPoint?
    private var moved: NSObjectProtocol?
    /// Up and full size: its cards are seen. As the small G it shows only a count.
    var showsCards: Bool { panel?.isVisible == true && !size.isSmall }
    var screenShown: NSScreen? { panel?.isVisible == true ? panel?.screen : nil }
    /// The room window's frame from before it folded.
    private var roomFrame: CGRect?

    private final class Host: NSHostingView<AnyView> {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// Show or redraw the bar; `room` folds into it the first time. `content` is told which way to open, how much
    /// room there is for it, whether it is the small G and how to change that, and is asked for only when `shows`
    /// or one of those has changed. `used` are the
    /// displays it must not be on; `people` the one showing people.
    func show(shows: RoomModel, _ content: @escaping (Bool, CGFloat, Bool, @escaping (Bool) -> Void) -> AnyView,
              used: Set<UInt32>, people: UInt32?,
              room: NSWindow?) {
        let first = !fold.isFolded
        let pressed = CACurrentMediaTime()
        // Not while it is being dragged.
        if !first && (panel?.dragging == true || NSEvent.pressedMouseButtons != 0) { return }
        self.used = used
        again = { [weak self, weak room] in
            self?.show(shows: shows, content, used: used, people: people, room: room)
        }
        // Nothing is redrawn while the shape moves; it is drawn again when it lands.
        if !first && morph.isFlying && !passing { return }
        let all = NSScreen.screens.map {
            RoomBarScreen(id: Self.number($0), frame: $0.frame, visible: $0.visibleFrame, notch: $0.safeAreaInsets.top)
        }
        let here = room?.screen ?? NSScreen.main
        let laptop = all.first { CGDisplayIsBuiltin($0.id) != 0 }?.id
        let kept = self.kept
        let at = pending ?? (first ? nil : panel.map(point(of:)))
        pending = nil
        func settle() -> (display: UInt32, point: CGPoint)? {
            RoomBarPlacement.settle(at: at, screens: all, roomOn: here.map(Self.number) ?? 0, laptop: laptop,
                                    used: used, places: kept.points, bar: footprint,
                                    people: people)
        }
        guard var settled = settle(),
              let screen = all.first(where: { $0.id == settled.display }) else { return }
        // A share that starts small: the bar's place is found first, and the G goes by it.
        if size.putUp(on: settled.display, kept: kept) && size.isSmall {
            settled.point = goSmall(from: settled.point, pointer: nil, on: screen)
        }
        let point = settled.point, small = size.isSmall
        let placed: (frame: CGRect, down: Bool)
        if small {
            placed = (CGRect(x: point.x - RoomBarSize.box.width / 2, y: point.y, width: RoomBarSize.box.width,
                             height: RoomBarSize.box.height + 2 * Self.inset), false)
        } else {
            placed = RoomBarPlacement.window(point: point, screen: screen.reach, size: Self.size,
                                             pill: RoomSlimBar.height, inset: Self.inset)
        }
        down = placed.down
        let height = placed.frame.height
        let panel = self.panel ?? makePanel()
        // Cards and menus stay on the screen when the window hangs off a side of it.
        let over = RoomBarOverhang(width: placed.frame.width,
                                   leading: max(0, screen.frame.minX - placed.frame.minX),
                                   trailing: max(0, placed.frame.maxX - screen.frame.maxX))
        if redraw.needed(shows, opensDown: placed.down, height: height, small: small,
                         overhang: over.leading - over.trailing) {
            let setSmall: (Bool) -> Void = { [weak self] small in
                // After the press is over: nothing is redrawn while the mouse is down.
                DispatchQueue.main.async { self?.make(small: small) }
            }
            let room = small ? RoomBarSize.box.height : height - RoomSlimBar.height - 40
            let framed = AnyView(content(placed.down, room, small, setSmall)
                .padding(.vertical, Self.inset)
                .frame(width: placed.frame.width, height: height, alignment: placed.down ? .top : .bottom)
                // The menus' host is only as wide as what is on the screen.
                .padding(.leading, -over.leading).padding(.trailing, -over.trailing)
                .roomsMenuHost()
                .padding(.leading, over.leading).padding(.trailing, over.trailing)
                .environment(\.roomBarOverhang, over)
                .roomsBase())
            if let host {
                host.rootView = framed
            } else {
                let host = Host(rootView: framed)
                // The panel's size is ours: the content never holds it open.
                host.sizingOptions = []
                panel.contentView = host
                self.host = host
            }
        }
        if panel.frame != placed.frame {
            placing = true
            panel.setFrame(placed.frame, display: true)
            placing = false
        }
        ahead = false
        guard let turn = fold.fold() else { return }
        roomFrame = room?.frame
        morph.start(at: pressed)
        host?.layoutSubtreeIfNeeded()
        morph.lap("bar laid out")
        foldAway(room, panel, from: pillFrame(at: point), turn: turn)
    }

    /// A share is on its way, already said yes to: the panel and the bar\u{2019}s first view tree are built now, unseen,
    /// rather than as the room starts to turn into the bar. Once a run: only the first build is slow. Nothing is
    /// ordered in, and `show` puts its own content in place of this one.
    func prepare(_ content: () -> AnyView) {
        guard !warmed, !fold.isFolded, host == nil else { return }
        (warmed, ahead) = (true, true)
        let panel = self.panel ?? makePanel()
        let made = Host(rootView: AnyView(content().frame(width: Self.size.width, height: Self.size.height,
                                                          alignment: .bottom).roomsMenuHost().roomsBase()))
        made.sizingOptions = []
        panel.contentView = made
        host = made
        made.layoutSubtreeIfNeeded()
    }

    /// The share did not come about: what was built for it goes.
    func dropPrepared() {
        guard ahead else { return }
        ahead = false
        panel?.contentView = nil
        host = nil
    }

    /// The small G opens to the full bar.
    func grow() { make(small: false) }

    /// Into the small G or back, and remembered for this display.
    private func make(small: Bool) {
        guard let panel, small != size.isSmall, let screen = screen(at: point(of: panel)) else { return }
        morph.start()
        let from = point(of: panel), reached = Self.described(screen)
        let old = pillFrame(at: from)
        let turning = morph.kind == .g
        let before = turning || !panel.isVisible ? nil : barPicture(old)
        morph.lap("bar picture")
        if small {
            pending = goSmall(from: from, pointer: NSEvent.mouseLocation, on: reached)
            keep(on: screen, at: from, moved: false)
        } else {
            let to = size.expand(at: from, screen: reached.reach, pill: pill)
            pending = to
            keep(on: screen, at: to, moved: false)
        }
        guard panel.isVisible, let to = pending else {
            again?()
            return
        }
        let new = pillFrame(at: to)
        let covered = { [weak self] in
            panel.alphaValue = 0
            self?.passing = true
            self?.again?()
            self?.passing = false
        }
        let arrive: () -> Void = { [weak self] in
            panel.alphaValue = 1
            panel.displayIfNeeded()
            self?.again?()
        }
        if turning && morph.turn(to: small ? 1 : 0, covered: covered, arrive: arrive) { return }
        // The room is still on its way: the bar only changes.
        if morph.isFlying {
            again?()
            return
        }
        var other = barPlace(new, small: small, picture: nil)
        other.late = { [weak self] in
            guard let self, let panel = self.panel else { return nil }
            return self.barPicture(self.pillFrame(at: self.point(of: panel)))
        }
        let this = barPlace(old, small: !small, picture: before)
        morph.fly(.g, small ? this : other, small ? other : this, to: small ? 1 : 0,
                  covered: covered, arrive: arrive)
    }

    private func goSmall(from bar: CGPoint, pointer: CGPoint?, on screen: RoomBarScreen) -> CGPoint {
        let saved = kept.g[screen.id].map {
            RoomBarPlacement.point(saved: $0, screen: screen.visible, bar: RoomBarSize.box, reach: screen.reach)
        }
        return size.collapse(at: bar, button: RoomBarSize.underButton(pointer: pointer, bar: bar, pill: pill),
                             saved: saved, screen: screen.reach)
    }

    /// The display the pill's or the G's middle is on: the window itself may hang over another.
    private func screen(at point: CGPoint) -> NSScreen? {
        let height = size.isSmall ? RoomBarSize.box.height : RoomSlimBar.height
        let middle = CGPoint(x: point.x, y: point.y + Self.inset + height / 2)
        return NSScreen.screens.first { $0.frame.contains(middle) } ?? panel?.screen
    }

    private static func described(_ screen: NSScreen) -> RoomBarScreen {
        RoomBarScreen(id: number(screen), frame: screen.frame, visible: screen.visibleFrame,
                      notch: screen.safeAreaInsets.top)
    }

    /// The bottom middle of the pill's place, from the window as it stands.
    private func point(of panel: NSPanel) -> CGPoint {
        CGPoint(x: panel.frame.midX,
                y: down ? panel.frame.maxY - 2 * Self.inset - RoomSlimBar.height : panel.frame.minY)
    }

    private func pillFrame(at point: CGPoint) -> CGRect {
        let bar = size.isSmall ? RoomBarSize.box : pill
        return CGRect(x: point.x - bar.width / 2, y: point.y + Self.inset, width: bar.width, height: bar.height)
    }

    /// The room has gone: the bar goes at once, with no change of shape, and the room window is there.
    func vanish(room: NSWindow?) {
        guard let panel, fold.unfold() != nil else { return }
        RoomsMenus.shared.close()
        morph.stop()
        size.gone()
        again = nil
        pending = nil
        panel.orderOut(nil)
        panel.contentView = nil
        panel.alphaValue = 1
        host = nil
        redraw.forget()
        guard let room else { return }
        if let home = roomFrame, !room.isVisible { room.setFrame(home, display: false) }
        room.alphaValue = 1
        NSApp.activate(ignoringOtherApps: true)
        room.makeKeyAndOrderFront(nil)
    }

    /// The bar goes and the room window grows back where it was.
    func hide(room: NSWindow?) {
        guard let panel, let turn = fold.unfold() else { return }
        // A menu left open would be there again at the next share.
        RoomsMenus.shared.close()
        morph.start()
        if morph.kind == .g { morph.stop() }
        let rect = pillFrame(at: point(of: panel)), small = size.isSmall
        let turning = morph.kind == .room
        let before = turning ? nil : barPicture(rect)
        morph.lap("bar picture")
        size.gone()
        again = nil
        pending = nil
        let covered = { [weak self] in
            // One brought forward some other way makes way for the picture of it.
            room?.orderOut(nil)
            panel.orderOut(nil)
            panel.contentView = nil
            panel.alphaValue = 1
            self?.host = nil
            self?.redraw.forget()
        }
        let arrive: () -> Void = { [weak self] in
            guard self?.fold.finish(turn) == true else { return }
            NSApp.activate(ignoringOtherApps: true)
            room?.makeKeyAndOrderFront(nil)
            room?.displayIfNeeded()
        }
        if turning && morph.turn(to: 0, covered: covered, arrive: arrive) { return }
        guard let room else {
            covered()
            return arrive()
        }
        room.animationBehavior = .none
        let home = roomFrame ?? room.frame
        // Laid out at its place while it is still out of sight.
        if !room.isVisible { room.setFrame(home, display: false) }
        guard var window = roomPlace(room, picture: nil) else {
            covered()
            return arrive()
        }
        // It comes in once the shape is on its way: it shows only as the shape nears the room.
        window.late = { [weak room] in room?.contentView.flatMap { RoomMorphPicture.of($0) } }
        morph.lap("room placed")
        morph.fly(.room, window, barPlace(rect, small: small, picture: before), to: 0,
                  covered: covered, arrive: arrive)
    }

    /// The room turns into the bar, which is laid out and waiting out of sight.
    private func foldAway(_ room: NSWindow?, _ panel: Panel, from rect: CGRect, turn: Int) {
        let small = size.isSmall
        if morph.kind == .g { morph.stop() }
        panel.alphaValue = 1
        let covered: () -> Void = { room?.orderOut(nil) }
        let arrive: () -> Void = { [weak self] in
            guard self?.fold.finish(turn) == true else { return }
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            panel.displayIfNeeded()
            self?.again?()
        }
        // Asked again half-way: it turns round from where it is.
        if morph.kind == .room && morph.turn(to: 1, covered: covered, arrive: arrive) { return }
        // The window is about to go, so its picture is taken now: at one pixel to the point, to be quick.
        // A window already closed has no shape to turn from.
        guard let room, room.isVisible, let view = room.contentView, let picture = RoomMorphPicture.of(view, sharp: false),
              let window = roomPlace(room, picture: picture) else {
            covered()
            return arrive()
        }
        morph.lap("room picture")
        room.animationBehavior = .none
        var bar = barPlace(rect, small: small, picture: nil)
        bar.late = { [weak self] in
            guard let self, let panel = self.panel else { return nil }
            return self.barPicture(self.pillFrame(at: self.point(of: panel)))
        }
        morph.fly(.room, window, bar, to: 1, covered: covered, arrive: arrive)
    }

    private func roomPlace(_ room: NSWindow, picture: CGImage?) -> RoomMorph.Place? {
        guard let view = room.contentView else { return nil }
        let rect = room.convertToScreen(view.convert(view.bounds, to: nil))
        return RoomMorph.Place(rect: rect, radius: RoomsMotion.windowCorner, ground: NSColor(Brand.ground),
                               image: picture, imageRect: rect, fills: true)
    }

    /// The pill, or the G\u{2019}s circle in the middle of its box.
    private func barPlace(_ rect: CGRect, small: Bool, picture: CGImage?) -> RoomMorph.Place {
        let spare = (RoomBarSize.box.width - RoomBarSize.g) / 2
        let card = small ? rect.insetBy(dx: spare, dy: spare) : rect
        return RoomMorph.Place(rect: card, radius: card.height / 2, ground: NSColor(Brand.surface),
                               image: picture, imageRect: rect)
    }

    /// What the bar draws in this part of the screen; its frost is not in it.
    private func barPicture(_ rect: CGRect) -> CGImage? {
        guard let panel, let view = panel.contentView else { return nil }
        view.layoutSubtreeIfNeeded()
        let local = view.convert(panel.convertFromScreen(rect), from: nil)
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: local) else { return nil }
        view.cacheDisplay(in: local, to: bitmap)
        return bitmap.cgImage
    }

    private func makePanel() -> Panel {
        let p = RoomsWindows.make(Panel.self, .bar, contentRect: CGRect(origin: .zero, size: Self.size),
                                  styleMask: [.borderless, .nonactivatingPanel])
        p.animationBehavior = .none
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        // The grip moves it, and nothing else does.
        p.isMovableByWindowBackground = false
        p.dropped = { [weak self] in DispatchQueue.main.async { self?.again?() } }
        p.measured = { [weak self] width in self?.measure(width) }
        p.appearance = NSAppearance(named: .aqua)
        moved = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: p, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.remember() }
        }
        panel = p
        return p
    }

    /// The pill grew or shrank: it is kept wholly on the screen again.
    private func measure(_ width: CGFloat) {
        guard width > 0, abs(width - pillWidth) > 0.5 else { return }
        pillWidth = width
        DispatchQueue.main.async { [weak self] in self?.again?() }
    }

    /// Dragged: its place on the display it is now on.
    private func remember() {
        guard !placing, let panel, panel.isVisible, let screen = screen(at: point(of: panel)) else { return }
        guard size.isSmall else { return keep(on: screen, at: point(of: panel), moved: true) }
        size.dragged()
        let id = Self.number(screen)
        guard !used.contains(id) else { return }
        var all = kept
        all.keep(id, g: RoomBarPlacement.saved(point(of: panel), screen: screen.visibleFrame))
        UserDefaults.standard.set(all.stored, forKey: Self.placesKey)
    }

    private func keep(on screen: NSScreen, at point: CGPoint, moved: Bool) {
        let id = Self.number(screen)
        guard !used.contains(id) else { return }
        var all = kept
        all.keep(id, small: size.isSmall, at: RoomBarPlacement.saved(point, screen: screen.visibleFrame), moved: moved)
        UserDefaults.standard.set(all.stored, forKey: Self.placesKey)
    }

    private var kept: RoomBarPlaces {
        RoomBarPlaces(stored: UserDefaults.standard.dictionary(forKey: Self.placesKey) as? [String: [Double]] ?? [:])
    }

    private static func number(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// How much of the bar\u{2019}s window hangs off each side of the screen.
struct RoomBarOverhang: Equatable {
    var width: CGFloat = 0
    var leading: CGFloat = 0
    var trailing: CGFloat = 0
}

private struct RoomBarOverhangKey: EnvironmentKey { static let defaultValue = RoomBarOverhang() }

extension EnvironmentValues {
    var roomBarOverhang: RoomBarOverhang {
        get { self[RoomBarOverhangKey.self] }
        set { self[RoomBarOverhangKey.self] = newValue }
    }
}

/// A card or menu over the pill, moved sideways as far as it takes to be on the screen.
struct RoomBarKept: Layout {
    let over: RoomBarOverhang
    /// A button\u{2019}s middle and the width of the row it is in, for a card that opens above that button.
    var above: (spot: CGFloat, row: CGFloat)? = nil

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let shift = above.map {
            RoomSlimBar.shift(card: bounds.width, over: $0.spot, row: $0.row, window: over.width, leading: over.leading,
                              trailing: over.trailing)
        } ?? RoomSlimBar.shift(card: bounds.width, window: over.width, leading: over.leading, trailing: over.trailing)
        subviews.first?.place(at: CGPoint(x: bounds.minX + shift, y: bounds.minY), proposal: proposal)
    }
}
