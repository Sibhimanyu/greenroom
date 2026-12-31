//
//  ShareSurfaceRules.swift
//  Greenroom
//
//  R70 (docs/specs/studio-recording.md): ONE answer to "what is shared, so what does each reader draw", and the
//  whiteboard window's lifecycle. Before this the whiteboard was five separate facts kept in step by hand (the stage's
//  mode flag, the page push, the screen capture retire, the marks switch, the drawing window); a share change that
//  reached one and not another left the preview on the desktop. Now `plan(kind:)` is the only place a kind becomes
//  "capture", "page" or "nothing", and every reader (the Stage's board, the screen sync, the marks, the share plate)
//  asks it. Pure: Foundation and CoreGraphics only; the tests compile this file as it is.
//
import CoreGraphics
import Foundation

enum ShareSurfaceRules {

    // MARK: What is shared, as the pictures see it

    /// Where the shared picture comes from.
    enum Content: Equatable {
        /// A real capture: a display, an app or a window (ScreenCaptureKit).
        case capture
        /// The whiteboard page the host draws on. Nothing is captured.
        case page
        /// Stage mode's slides: `PresentationFeed`'s picture, letterboxed into the screen slot. Nothing is captured.
        case presentation
        /// Share off: no content.
        case none
    }

    struct Plan: Equatable {
        var content: Content
        /// A ScreenCaptureKit source runs (and Screen Recording is asked for).
        var capturesScreen: Bool { content == .capture }
        /// The page is the screen of the picture.
        var drawsPage: Bool { content == .page }
        /// The screen marks (the drawing canvas over the real screen) apply; the page has its own ink.
        var marksApply: Bool { content == .capture }
        /// The Zoom share plate has a picture to send.
        var plateHasPicture: Bool { content != .none }
        /// The slides are the screen of the picture (fit, never cropped).
        var drawsPresentation: Bool { content == .presentation }
        /// The drawing surface for this share is a Greenroom window (the whiteboard), not a canvas over the screen.
        var drawsInWhiteboardWindow: Bool { content == .page }
    }

    /// The status's one error line once nothing is shared.
    static func errorAfterNothingShared(_ error: String?, screenPermission: String) -> String? {
        error == screenPermission ? nil : error
    }

    static func plan(kind: ShareTarget.Kind) -> Plan {
        switch kind {
        case .display, .app, .window: return Plan(content: .capture)
        case .whiteboard: return Plan(content: .page)
        case .presentation: return Plan(content: .presentation)
        case .nothing: return Plan(content: .none)
        }
    }

    /// Which picture the Stage's board hands out as "the screen" (and so every reader after it: the Stage's own
    /// frame, the program, the channel plate, the layers). The page never falls back to a capture and a capture
    /// never to the page: a missing picture is nothing, which each reader draws as its own card.
    enum Picked: Equatable { case capture, page, presentation, nothing }

    static func picked(_ plan: Plan, hasCapture: Bool, hasPage: Bool, hasPresentation: Bool = false) -> Picked {
        switch plan.content {
        case .capture: return hasCapture ? .capture : .nothing
        case .page: return hasPage ? .page : .nothing
        case .presentation: return hasPresentation ? .presentation : .nothing
        case .none: return .nothing
        }
    }

    // MARK: The share plate (Zoom's share, R29.2)

    /// What the plate last drew, to tell a repeated tick from a new picture.
    struct PlateKey: Equatable {
        var seq: UInt64
        var marks: ObjectIdentifier?
        var content: Content
    }

    /// Draw again when the picture is new, or when WHAT is shared changed even if the picture counter did not.
    static func plateNeedsRedraw(last: PlateKey?, now: PlateKey) -> Bool {
        guard let last else { return true }
        return last != now
    }

    // MARK: The whiteboard window (R70.3 to R70.6)

    /// What the window should do given where things stand.
    enum WindowAction: Equatable { case open, close, none }

    struct WindowState: Equatable {
        /// The share is the whiteboard.
        var shareIsWhiteboard: Bool
        /// A meeting or a Record session is up and its start has finished (not starting, not stopping).
        var sessionLive: Bool
        /// The owner closed the window with its own button while this share and session stood.
        var ownerClosed: Bool
        var isOpen: Bool
    }

    /// The window is open exactly while the whiteboard is shared in a live session, unless the owner put it away.
    /// Before a meeting (Home's preview) it never opens: the page feeds the preview, the window is for drawing live.
    static func windowAction(_ s: WindowState) -> WindowAction {
        let allowed = s.shareIsWhiteboard && s.sessionLive
        if allowed, !s.ownerClosed, !s.isOpen { return .open }
        if !allowed, s.isOpen { return .close }
        return .none
    }

    /// "Owner closed it" lasts only while the same share and session stand: choosing another share, or the meeting
    /// ending, forgets it, so the next whiteboard opens its window again.
    static func ownerClosedAfter(_ current: Bool, shareIsWhiteboard: Bool, sessionLive: Bool) -> Bool {
        current && shareIsWhiteboard && sessionLive
    }

    /// Why the window is being opened, which decides focus.
    enum OpenReason: Equatable {
        /// The meeting (or Record session) came up with the whiteboard already chosen.
        case sessionCameLive
        /// The owner chose Whiteboard (or pressed Draw / W) just now.
        case chosen
    }

    /// Start hands keyboard focus over once, at its end, so a window opened by Start never takes it; a window the owner
    /// just asked for does.
    static func opensActive(_ reason: OpenReason) -> Bool { reason == .chosen }

    // MARK: Where it opens

    static let defaultWidthFraction: CGFloat = 0.62
    static let minSize = CGSize(width: 480, height: 270)

    /// The window's frame (screen coordinates, same space as `visible`). A place the layout gives it wins (clamped
    /// into the display); otherwise a 16:9 page, `defaultWidthFraction` of the main display's usable width, centred.
    /// `layoutFrame` is the seam for a layout piece: layouts have none for the whiteboard today, so callers pass nil.
    static func frame(layoutFrame: CGRect?, visible: CGRect, aspect: CGFloat = 16.0 / 9.0) -> CGRect {
        if let layoutFrame, layoutFrame.width >= minSize.width, layoutFrame.height >= minSize.height {
            let w = min(layoutFrame.width, visible.width), h = min(layoutFrame.height, visible.height)
            let x = min(max(layoutFrame.minX, visible.minX), visible.maxX - w)
            let y = min(max(layoutFrame.minY, visible.minY), visible.maxY - h)
            return CGRect(x: x, y: y, width: w, height: h)
        }
        var w = max(minSize.width, (visible.width * defaultWidthFraction).rounded())
        var h = (w / aspect).rounded()
        // A small display: shrink to fit both ways, keeping the shape.
        if h > visible.height { h = visible.height; w = (h * aspect).rounded() }
        if w > visible.width { w = visible.width; h = (w / aspect).rounded() }
        return CGRect(x: (visible.midX - w / 2).rounded(), y: (visible.midY - h / 2).rounded(), width: w, height: h)
    }
}
