//
//  RoomBarSize.swift
//  Greenroom Rooms
//
//  The small G: the bar gone small, where each display keeps it, dragging it, and what it says. Pure.
//

import Foundation

// MARK: The small G

/// The bar, the bar with the drawing tools, or the small G. Drawing is the engine's; small or full is yours. It only
/// changes when you press: moving it to another display, by you or by itself, takes its look along.
struct RoomBarSize: Equatable {
    enum Look: Equatable { case full, drawing, small }

    /// The G's circle, and it with room round it for its number and its time.
    static let g: CGFloat = 60
    static let box = CGSize(width: 80, height: 80)

    private(set) var isSmall = false
    /// Where the bar stood when it went small; nil once the G has been dragged.
    private var home: CGPoint?
    private var shown = false

    func look(drawing: Bool) -> Look { isSmall ? .small : drawing ? .drawing : .full }

    /// What it takes of the screen; `point` is the middle of its bottom edge, the same for both.
    func footprint(pill: CGSize) -> CGSize { isSmall ? Self.box : pill }

    /// Put up on `display`: small or full as it was left there. True the first time of a share.
    @discardableResult mutating func putUp(on display: UInt32, kept: RoomBarPlaces) -> Bool {
        guard !shown else { return false }
        shown = true
        isSmall = kept.small.contains(display)
        return true
    }

    /// Under the pointer when it is on the bar, so one more press opens it again; else (the keyboard, the start of a
    /// share) where the button is, at the bar's right end.
    static func underButton(pointer: CGPoint?, bar: CGPoint, pill: CGSize) -> CGPoint {
        // Their middles line up, whatever their heights.
        let middle = 8 + box.height / 2
        let on = CGRect(x: bar.x - pill.width / 2, y: bar.y, width: pill.width, height: pill.height + 16)
        if let pointer, on.contains(pointer) { return CGPoint(x: pointer.x, y: pointer.y - middle) }
        return CGPoint(x: bar.x + pill.width / 2 - box.width / 2, y: bar.y + (pill.height - box.height) / 2)
    }

    /// The G goes to the place kept for it on this display, else to the button that made it.
    mutating func collapse(at bar: CGPoint, button: CGPoint, saved: CGPoint?, screen: CGRect) -> CGPoint {
        isSmall = true
        home = bar
        return RoomBarPlacement.clamped(saved ?? button, screen: screen, bar: Self.box)
    }

    /// The bar opens back where it was, or where you dragged the G; all of it on the screen.
    mutating func expand(at point: CGPoint, screen: CGRect, pill: CGSize) -> CGPoint {
        isSmall = false
        defer { home = nil }
        let fromG = CGPoint(x: point.x, y: point.y + (Self.box.height - pill.height) / 2)
        return RoomBarPlacement.clamped(home ?? fromG, screen: screen, bar: pill)
    }

    mutating func dragged() { home = nil }

    /// The share ended; the next one asks what was kept.
    mutating func gone() {
        shown = false
        isSmall = false
        home = nil
    }
}

/// Where the bar and the G were left on each display, and which of them it was: `[x, y, small]` by display number,
/// with `[gx, gy]` after them once the G has been dragged.
struct RoomBarPlaces: Equatable {
    var points: [UInt32: CGPoint] = [:]
    var small: Set<UInt32> = []
    /// Where the G was dragged to.
    var g: [UInt32: CGPoint] = [:]

    init(stored: [String: [Double]] = [:]) {
        for (key, value) in stored where value.count >= 2 {
            guard let id = UInt32(key) else { continue }
            points[id] = CGPoint(x: value[0], y: value[1])
            if value.count > 2 && value[2] != 0 { small.insert(id) }
            if value.count > 4 { g[id] = CGPoint(x: value[3], y: value[4]) }
        }
    }

    var stored: [String: [Double]] {
        Dictionary(uniqueKeysWithValues: points.map { id, point -> (String, [Double]) in
            let place = [Double(point.x), Double(point.y), small.contains(id) ? 1 : 0]
            return (String(id), place + (g[id].map { [Double($0.x), Double($0.y)] } ?? []))
        })
    }

    /// `moved`: it was dragged there. Otherwise only small or full is new, and the place stays.
    mutating func keep(_ display: UInt32, small isSmall: Bool, at point: CGPoint, moved: Bool) {
        if moved || points[display] == nil { points[display] = point }
        if isSmall { small.insert(display) } else { small.remove(display) }
    }

    /// The G was dragged there; the bar's own place stays.
    mutating func keep(_ display: UInt32, g point: CGPoint) {
        g[display] = point
        keep(display, small: true, at: point, moved: false)
    }
}

/// A press on the G, or a drag of it: once it has moved it is never a press.
struct RoomBarGrip: Equatable {
    /// A press on a trackpad moves a few points. Under this it is still a press, or a button would do nothing.
    static let slop: CGFloat = 8

    private var from: CGPoint?
    private var origin = CGPoint.zero
    private var dragged = false

    mutating func down(at mouse: CGPoint, window: CGPoint) {
        from = mouse
        origin = window
        dragged = false
    }

    /// Where the window goes, once it is a drag.
    mutating func move(to mouse: CGPoint) -> CGPoint? {
        guard let from else { return nil }
        let dx = mouse.x - from.x, dy = mouse.y - from.y
        if !dragged && hypot(dx, dy) < Self.slop { return nil }
        dragged = true
        return CGPoint(x: origin.x + dx, y: origin.y + dy)
    }

    /// True for a press.
    mutating func up() -> Bool {
        defer { from = nil }
        return from != nil && !dragged
    }
}

/// What the G still tells you.
struct RoomBarG: Equatable {
    var recording = false
    /// The time, "Paused", or the count down to recording.
    var time: String?
    var waiting = 0
    var muted = false
    var drawing = false
    /// Something else needs an answer: a new screen, a recording that failed.
    var needsYou = false
    /// A chat message you have not read.
    var newMessage = false

    init(_ m: RoomModel) {
        if let take = m.recording {
            recording = true
            time = take.paused ? "Paused" : RoomsClock.mmss(take.seconds)
        } else if let seconds = m.countdown {
            time = "\(seconds)"
        }
        waiting = m.knocks.count
        muted = !m.micOn
        drawing = m.drawing != nil
        newMessage = m.chatPanel.unread > 0
        needsYou = m.problem != nil || !m.helperNotes.isEmpty || m.audience?.ask != nil || m.audience?.hasNewScreen == true
        seconds = m.recording?.seconds ?? 0
        paused = m.recording?.paused == true
        countdown = m.countdown
    }

    private var seconds = 0
    private var paused = false
    private var countdown: Int?

    /// "Greenroom Rooms, recording 5 minutes, 2 people waiting. Open the toolbar"
    var spoken: String {
        var parts: [String] = []
        if recording {
            parts.append(paused ? "recording paused" : "recording \(Self.length(seconds))")
        } else if let countdown {
            parts.append("recording starts in \(countdown) seconds")
        }
        if waiting > 0 { parts.append(RoomsWords.count(waiting, "person waiting", "people waiting")) }
        if muted { parts.append("microphone off") }
        if drawing { parts.append("drawing") }
        if needsYou { parts.append("something needs you") }
        if newMessage { parts.append("New message") }
        return "\(AppIdentity.appName)\(parts.map { ", " + $0 }.joined()). Open the toolbar"
    }

    private static func length(_ seconds: Int) -> String {
        if seconds < 60 { return RoomsWords.count(seconds, "second") }
        let minutes = seconds / 60
        if minutes < 60 { return RoomsWords.count(minutes, "minute") }
        return RoomsWords.count(minutes / 60, "hour") + (minutes % 60 == 0 ? "" : " " + RoomsWords.count(minutes % 60, "minute"))
    }
}

/// Where a drag that moves a popped-out window may begin.
enum RoomWindowDragRules {
    /// The header's height.
    static let top: CGFloat = 58
    /// Along the edges a drag makes it bigger or smaller.
    static let edge: CGFloat = RoomWindowResizeRules.edge
    /// Put back and Close, at the right of the top row, where the window has not said what it has there.
    static let buttons: CGFloat = 96

    /// `point` is from the window's bottom left; `controls` are the top row's buttons, from its top left. A press on
    /// those is only ever a press: a pointer that slips a little on Close must still close.
    static func begins(at point: CGPoint, in size: CGSize, anywhere: Bool, controls: CGRect? = nil) -> Bool {
        let taken = controls ?? CGRect(x: size.width - buttons, y: 0, width: buttons, height: top)
        if taken.contains(CGPoint(x: point.x, y: size.height - point.y)) { return false }
        return CGRect(origin: .zero, size: size).insetBy(dx: edge, dy: edge).contains(point)
            && (anywhere || point.y >= size.height - top)
    }
}
