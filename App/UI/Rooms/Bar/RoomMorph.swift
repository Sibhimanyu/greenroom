//
//  RoomMorph.swift
//  Greenroom Rooms
//
//  One shape that changes between two places: the room window and the bar, or the bar and the small G. It is drawn
//  by Core Animation in a clear window that never changes size, so nothing is resized while it moves. The rules are
//  Store/RoomMorphRules; SharingBarWindow says from where to where. Its layers are in RoomMorphLayers, the flat
//  picture of the room in RoomMorphPicture.
//
//  Like the bar, the screen capture leaves these windows out as this app's own.
//

import AppKit
import SwiftUI

@MainActor final class RoomMorph {
    enum Kind { case room, g }

    struct Place {
        var rect: CGRect
        var radius: CGFloat
        var ground: NSColor
        /// What it shows, and where on the screen.
        var image: CGImage?
        var imageRect: CGRect
        /// The picture goes with the card, rather than stand in its true place.
        var fills = false
        /// Asked once the other side is covered, when the picture cannot be had before.
        var late: (() -> CGImage?)? = nil
    }

    private static let frame = 1.0 / 60
    private static let shadowRoom: CGFloat = 80
    struct Flight {
        var kind: Kind
        var a: Place
        var b: Place
        var still: Bool
        var spring: RoomMorphSpring
        /// When the spring started moving; nil while the first picture is still being put up.
        var started: CFTimeInterval?
        var arrive: () -> Void
        var landed = false
        var layers: [Layers] = []
    }

    var flight: Flight?
    /// Clear windows made ahead and used again.
    var spare: [NSPanel] = []
    /// When the press was taken up, and what each step since has cost.
    private var began = CACurrentMediaTime()
    private var lapped = CACurrentMediaTime()
    private var laps: [String] = []
    private var movingAfter = 0.0
    /// Anything scheduled for an earlier direction is dropped.
    private var turn = 0
    #if DEBUG
    private let meter = RoomMorphMeter()
    #endif

    /// Whether to only fade, and where the log line goes: the wiring\u{2019}s to say.
    private let reduceMotion: () -> Bool
    private let log: (String) -> Void

    init(reduceMotion: @escaping () -> Bool, log: @escaping (String) -> Void) {
        self.reduceMotion = reduceMotion
        self.log = log
    }

    var kind: Kind? { flight?.kind }
    /// Still on its way: nothing is to be redrawn under it.
    var isFlying: Bool { flight.map { !$0.landed } ?? false }

    /// Called as a press is taken up, before anything is done for it.
    func start(at time: CFTimeInterval = CACurrentMediaTime()) {
        began = time
        lapped = time
        laps = []
    }

    /// A step is done: its time goes in the log line.
    func lap(_ name: String) {
        let now = CACurrentMediaTime()
        laps.append(String(format: "%@ %.0f", name, (now - lapped) * 1000))
        lapped = now
    }

    /// A clear window for each display, before the first press needs one.
    func prepare() {
        while spare.count < NSScreen.screens.count { spare.append(Self.window()) }
    }

    /// `a` is the bigger place, `b` the smaller; `end` is 1 to go to `b`, 0 to go to `a`. The shape starts at once.
    /// `covered` then hides what it comes from, under its picture, and only after that are the pictures that could
    /// not be had before asked for; `arrive` puts up what it goes to, under the picture.
    func fly(_ kind: Kind, _ a: Place, _ b: Place, to end: Double,
             covered: @escaping () -> Void, arrive: @escaping () -> Void) {
        stop()
        let still = reduceMotion()
        let duration = still ? RoomsMotion.morphFade : RoomsMotion.morph
        var new = Flight(kind: kind, a: a, b: b, still: still,
                         spring: RoomMorphSpring(from: 1 - end, to: end, duration: duration), arrive: arrive)
        new.layers = RoomMorphRules.windows(a.rect, b.rect, screens: NSScreen.screens.map(\.frame),
                                            room: Self.shadowRoom).map { layers($0) }
        flight = new
        turn += 1
        set(new.spring.from)
        for layers in new.layers { layers.window?.orderFrontRegardless() }
        lap("windows")
        move()
        lap("first draw")
        movingAfter = CACurrentMediaTime() - began
        let this = turn
        // A frame later it is on the screen: only then does what it stands in for go.
        after(Self.frame) { [weak self] in
            guard let self, self.turn == this else { return }
            self.lapped = CACurrentMediaTime()
            covered()
            self.lap("then: hiding")
            self.after(Self.frame) { [weak self] in
                guard let self, self.turn == this else { return }
                self.lapped = CACurrentMediaTime()
                self.bringIn()
                self.lap("late picture")
            }
        }
    }

    /// Asked for the other way half-way: it turns round from where it is. False when nothing is up to turn.
    func turn(to end: Double, covered: () -> Void, arrive: @escaping () -> Void) -> Bool {
        guard var now = flight else { return false }
        let elapsed = now.started.map { CACurrentMediaTime() - $0 } ?? 0
        now.spring = now.spring.turned(to: end, at: elapsed)
        now.arrive = arrive
        now.landed = false
        flight = now
        turn += 1
        for layers in now.layers {
            layers.window?.animator().alphaValue = 1
            layers.window?.alphaValue = 1
        }
        move()
        movingAfter = CACurrentMediaTime() - began
        // The room and the bar are asked for before what they are drawn from goes; the G\u{2019}s bar after it is redrawn.
        if now.kind == .room { bringIn() }
        covered()
        if now.kind == .g { bringIn() }
        return true
    }

    func stop() {
        turn += 1
        for window in flight?.layers.compactMap(\.window) ?? [] {
            window.orderOut(nil)
            window.contentView = nil
            spare.append(window)
        }
        flight = nil
        #if DEBUG
        meter.stop()
        #endif
    }

    /// The pictures that were not there at the start, faded in where the shape now is.
    private func bringIn() {
        guard var now = flight, now.a.late != nil || now.b.late != nil else { return }
        if let late = now.a.late { now.a.image = late(); now.a.late = nil }
        if let late = now.b.late { now.b.image = late(); now.b.late = nil }
        flight = now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layers in now.layers {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = RoomsMotion.morphHandover
            let big = now.a.fills ? layers.picture : layers.first
            big.add(fade, forKey: "late")
            layers.last.add(fade, forKey: "late")
            big.contents = now.a.image
            layers.last.contents = now.b.image
        }
        CATransaction.commit()
        CATransaction.flush()
    }

    private func move() {
        guard var now = flight else { return }
        now.started = CACurrentMediaTime()
        flight = now
        let spring = now.spring
        let count = max(Int((spring.duration * 120).rounded()), 1)
        let steps = (0...count).map { spring.value(at: spring.duration * Double($0) / Double(count)) }
        animate(steps, duration: spring.duration)
        // The window server draws it from here, whatever the main thread does next.
        CATransaction.flush()
        let this = turn
        #if DEBUG
        if let view = now.layers.first?.window?.contentView { meter.start(view) }
        #endif
        after(spring.duration) { [weak self] in
            guard let self, self.turn == this else { return }
            self.land()
        }
    }

    private func land() {
        guard var now = flight else { return }
        now.landed = true
        flight = now
        #if DEBUG
        meter.line(length: now.spring.duration,
                   work: String(format: "moving after %.0f ms (%@)", movingAfter * 1000, laps.joined(separator: ", ")))
            .map(log)
        #endif
        let this = turn
        now.arrive()
        CATransaction.flush()
        after(3 * Self.frame) { [weak self] in
            guard let self, self.turn == this, let now = self.flight else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = RoomsMotion.morphHandover
                for layers in now.layers { layers.window?.animator().alphaValue = 0 }
            }
            self.after(RoomsMotion.morphHandover + Self.frame) { [weak self] in
                guard let self, self.turn == this else { return }
                self.stop()
            }
        }
    }

    private func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { work() } }
    }
}

#if DEBUG
/// Counts the screen\u{2019}s frames as the main thread sees them while the shape moves, and says it in the session log.
@MainActor private final class RoomMorphMeter: NSObject {
    private var link: AnyObject?
    private var frames = 0
    private var last: CFTimeInterval = 0
    private var longest: CFTimeInterval = 0

    func start(_ view: NSView) {
        stop()
        frames = 0
        longest = 0
        last = CACurrentMediaTime()
        if #available(macOS 14.0, *) {
            let made = view.displayLink(target: self, selector: #selector(tick))
            made.add(to: .main, forMode: .common)
            link = made
        }
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        longest = max(longest, now - last)
        last = now
        frames += 1
    }

    func stop() {
        if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
        link = nil
    }

    func line(length: Double, work: String) -> String? {
        guard link != nil else { return nil }
        stop()
        let gap = max(longest, CACurrentMediaTime() - last)
        return String(
            format: "Room shape change: %.2f s, %d frames, main thread\u{2019}s longest gap %.0f ms, %@.",
            length, frames, gap * 1000, work)
    }
}
#endif
