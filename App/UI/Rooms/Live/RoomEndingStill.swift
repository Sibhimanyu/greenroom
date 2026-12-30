//
//  RoomEndingStill.swift
//  Greenroom Rooms
//
//  The still a closing room leaves over its window, moved by Core Animation so that it goes on while the engine
//  lets go on the main thread. The room\u{2019}s picture goes into its card, the bar sinks, the rest fades off the list
//  underneath. Rules in Store/RoomEndingRules; the picture of the window is RoomMorph\u{2019}s.
//

import AppKit
import SwiftUI

@MainActor final class RoomEndingStill {
    private(set) var state = RoomEnding()
    private var view: Cover?
    private var watching: [NSObjectProtocol] = []
    /// Anything scheduled for an earlier still is dropped.
    private var turn = 0

    /// The room window while it is to be seen.
    var window: () -> NSWindow? = { nil }
    var onRoomPage: () -> Bool = { false }
    /// The question goes, and the room is drawn without it.
    var putQuestionAway: () -> Void = {}
    var turnToList: () -> Void = {}
    /// Whether the big picture at the top of the list stands for this room.
    var isHero: (UUID) -> Bool = { _ in false }
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The list stays the page while the still moves.
    var holdsPage: Bool { state.phase == .moving }

    private final class Cover: NSView {
        /// The layers: the list shows through where they fade.
        let base = CALayer()
        let bar = CALayer()
        let picture = CALayer()
        let asked = CALayer()
        var bounds0 = CGRect.zero

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// Close was pressed: the still is taken while the room is still drawn, over the window, and moves on the next
    /// turn, when the list is under it.
    func close(_ room: UUID) {
        let window = seen()
        var trial = state
        guard trial.press(room, seen: window != nil), let window, let content = window.contentView,
              let asking = RoomMorphPicture.of(content, sharp: false) else { return }
        state = trial
        RoomsOpening.shared.finish()
        putQuestionAway()
        content.layoutSubtreeIfNeeded()
        guard let clean = RoomMorphPicture.of(content, sharp: false),
              put(on: window, clean: clean, bare: bare(content), asking: asking) else { return drop() }
        turn += 1
        let this = turn
        clearPlaces(room)
        RoomsOpening.shared.wentIn = false
        turnToList()
        CATransaction.flush()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                if let self, self.turn == this { self.move(room) }
            }
        }
    }

    /// The room is about to be left without a press of yours.
    func willLeave(_ room: UUID) {
        guard state.phase == .idle, let window = seen(), let content = window.contentView,
              let picture = RoomMorphPicture.of(content, sharp: false),
              state.ending(room, seen: true) else { return }
        turn += 1
        if !put(on: window, clean: picture, bare: bare(content), asking: nil) { return drop() }
        CATransaction.flush()
        clearPlaces(room)
    }

    /// The room has gone and the list is the page.
    func didLeave() {
        guard let room = state.room, state.left() else { return }
        RoomsOpening.shared.wentIn = false
        turn += 1
        let this = turn
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.turn == this else { return }
                self.move(room)
            }
        }
    }

    /// Gone at once, with nothing of the room kept.
    func drop() {
        turn += 1
        state.over()
        RoomsOpening.shared.bar.isAway = false
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []
        for layer in view.map({ [$0.base, $0.bar, $0.picture, $0.asked] }) ?? [] {
            layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            layer.contents = nil
        }
        view?.removeFromSuperview()
        view = nil
    }

    // MARK: The layers

    private func seen() -> NSWindow? {
        guard onRoomPage(), !NSApp.isHidden, let window = window(), window.isVisible, !window.isMiniaturized,
              window.attachedSheet == nil else { return nil }
        return window
    }

    private func clearPlaces(_ room: UUID) {
        RoomsOpening.shared.places["hero"] = nil
        RoomsOpening.shared.places[room.uuidString] = nil
    }

    /// The room without its bar, so the picture leaves without it.
    private func bare(_ content: NSView) -> CGImage? {
        RoomsOpening.shared.bar.isAway = true
        content.layoutSubtreeIfNeeded()
        return RoomMorphPicture.of(content, sharp: false)
    }

    /// Over the content and under the window\u{2019}s own buttons.
    private func put(on window: NSWindow, clean: CGImage, bare: CGImage?, asking: CGImage?) -> Bool {
        guard let content = window.contentView, let holder = content.superview else { return false }
        let cover = Cover(frame: content.frame)
        cover.autoresizingMask = [.width, .height]
        let root = CALayer()
        cover.layer = root
        cover.wantsLayer = true
        let size = content.bounds.size
        cover.bounds0 = CGRect(origin: .zero, size: size)
        Self.dress(cover, root: root, clean: clean, bare: bare ?? clean, asking: asking, size: size,
                   picture: RoomsOpening.shared.target, bar: RoomsOpening.shared.places["bar"])
        holder.addSubview(cover, positioned: .above, relativeTo: content)
        view = cover
        if let asked = cover.asked.superlayer, asked === root {
            let fade = Self.animation("opacity", from: 1, to: 0, for: RoomEndingRules.question)
            cover.asked.opacity = 0
            cover.asked.add(fade, forKey: "opacity")
        }
        for name in [NSWindow.didResizeNotification, NSWindow.willCloseNotification,
                     NSWindow.didMiniaturizeNotification] {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.drop() }
            })
        }
        return true
    }

    /// `picture` and `bar` are from the top left, as the screens say them.
    private static func dress(_ cover: Cover, root: CALayer, clean: CGImage, bare: CGImage, asking: CGImage?, size: CGSize,
                              picture: CGRect?, bar: CGRect?) {
        let all = CGRect(origin: .zero, size: size)
        let scale = CGSize(width: CGFloat(clean.width) / size.width, height: CGFloat(clean.height) / size.height)
        func crop(_ image: CGImage, _ rect: CGRect) -> CGImage? {
            image.cropping(to: CGRect(x: rect.minX * scale.width, y: rect.minY * scale.height,
                                      width: rect.width * scale.width, height: rect.height * scale.height))
        }
        cover.base.frame = all
        cover.base.contents = bare
        root.addSublayer(cover.base)
        /// Its own layer.
        func lift(_ layer: CALayer, _ rect: CGRect?, from image: CGImage, corner: (CGRect) -> CGFloat) -> CALayer? {
            guard let rect = rect?.intersection(all).integral, rect.width > 1, rect.height > 1,
                  let part = crop(image, rect) else { return nil }
            layer.frame = RoomEndingRules.flipped(rect, in: size.height)
            layer.contents = part
            layer.contentsGravity = .resizeAspectFill
            layer.cornerRadius = corner(rect)
            layer.cornerCurve = .continuous
            layer.masksToBounds = true
            root.addSublayer(layer)
            return layer
        }
        if let lifted = lift(cover.picture, picture, from: bare, corner: { _ in RoomsCorner.panel }) {
            // Plain ground where the picture was.
            let hole = CALayer()
            hole.frame = lifted.frame
            hole.cornerRadius = RoomsCorner.panel
            hole.backgroundColor = NSColor(Brand.ground).cgColor
            cover.base.addSublayer(hole)
        }
        _ = lift(cover.bar, bar, from: clean, corner: { $0.height / 2 })
        if let asking {
            cover.asked.frame = all
            cover.asked.contents = asking
            root.addSublayer(cover.asked)
        }
    }

    private static func timing() -> CAMediaTimingFunction {
        let c = RoomEndingRules.curve
        return CAMediaTimingFunction(controlPoints: c.0, c.1, c.2, c.3)
    }

    private static func animation(_ key: String, from: Any, to: Any, for seconds: Double) -> CABasicAnimation {
        let made = CABasicAnimation(keyPath: key)
        made.fromValue = from
        made.toValue = to
        made.duration = seconds
        made.timingFunction = timing()
        return made
    }

    /// Into the card, as the list underneath has just laid it out.
    private func move(_ room: UUID) {
        guard let view else { return }
        view.window?.contentView?.layoutSubtreeIfNeeded()
        view.window?.displayIfNeeded()
        let places = RoomsOpening.shared.places
        let size = view.bounds0.size
        let landing = RoomEndingRules.landing(reduceMotion: reduceMotion(), card: places[room.uuidString],
                                              hero: places["hero"], heroIsRoom: isHero(room), window: size,
                                              titleBar: RoomsLayout.titleBar)
        let seconds = landing == .fade ? RoomEndingRules.fade : RoomEndingRules.move
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        func go(_ layer: CALayer, _ key: String, _ to: Any, from: Any?) {
            let made = Self.animation(key, from: from ?? layer.value(forKeyPath: key) as Any, to: to, for: seconds)
            layer.setValue(to, forKeyPath: key)
            layer.add(made, forKey: key)
        }
        switch landing {
        case .fade:
            for layer in [view.base, view.bar, view.picture] { go(layer, "opacity", 0, from: nil) }
        case .shrink:
            for layer in [view.base, view.bar, view.picture] {
                go(layer, "opacity", 0, from: nil)
                // Each about the window\u{2019}s middle, so they keep together.
                let k = RoomEndingRules.shrink
                let middle = CGPoint(x: size.width / 2, y: size.height / 2)
                go(layer, "position", NSValue(point: CGPoint(x: middle.x + (layer.position.x - middle.x) * k,
                                                              y: middle.y + (layer.position.y - middle.y) * k)),
                   from: nil)
                go(layer, "transform.scale", k, from: 1)
            }
        case .card(let card):
            let hero = card == places["hero"]
            let place = RoomEndingRules.flipped(card, in: size.height)
            go(view.base, "opacity", 0, from: nil)
            go(view.bar, "opacity", 0, from: nil)
            go(view.bar, "position", NSValue(point: CGPoint(x: view.bar.position.x,
                                                             y: view.bar.position.y - RoomEndingRules.barSinks)),
               from: nil)
            go(view.picture, "position", NSValue(point: CGPoint(x: place.midX, y: place.midY)), from: nil)
            go(view.picture, "bounds", NSValue(rect: CGRect(origin: .zero, size: place.size)), from: nil)
            go(view.picture, "cornerRadius", hero ? RoomsCorner.panel : RoomsCorner.roomSmall, from: nil)
            // It gives way to the card\u{2019}s own photo as it arrives.
            let arrive = CAKeyframeAnimation(keyPath: "opacity")
            arrive.values = [1, 1, 0]
            arrive.keyTimes = [0, 0.7, 1]
            arrive.duration = seconds
            view.picture.opacity = 0
            view.picture.add(arrive, forKey: "opacity")
        }
        CATransaction.commit()
        CATransaction.flush()
        turn += 1
        let this = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                if let self, self.turn == this { self.drop() }
            }
        }
    }

    #if DEBUG
    /// The still at `at` of the way, for off-screen pictures: `page` is the list underneath.
    static func picture(clean: CGImage, bare: CGImage, asking: CGImage?, page: CGImage, size: CGSize, parts: (picture: CGRect, bar: CGRect),
                        card: CGRect, at p: CGFloat) -> CALayer {
        let back = CALayer()
        back.frame = CGRect(origin: .zero, size: size)
        back.contents = page
        let cover = Cover(frame: back.frame)
        cover.bounds0 = back.frame
        let root = CALayer()
        root.frame = back.frame
        dress(cover, root: root, clean: clean, bare: bare, asking: asking, size: size, picture: parts.picture,
              bar: parts.bar)
        back.addSublayer(root)
        cover.asked.opacity = p == 0 ? 1 : 0
        let place = RoomEndingRules.flipped(card, in: size.height)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
        let from = cover.picture.frame
        cover.picture.frame = CGRect(x: mix(from.minX, place.minX), y: mix(from.minY, place.minY),
                                     width: mix(from.width, place.width), height: mix(from.height, place.height))
        cover.picture.cornerRadius = mix(RoomsCorner.panel, RoomsCorner.roomSmall)
        cover.picture.opacity = Float(min(1, max(0, (1 - p) / 0.3)))
        cover.base.opacity = Float(1 - p)
        cover.bar.opacity = Float(1 - p)
        cover.bar.position.y -= RoomEndingRules.barSinks * p
        return back
    }
    #endif
}
