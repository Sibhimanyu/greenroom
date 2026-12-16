//
//  RecordSelfViewRules.swift
//  Greenroom
//
//  Record mode's self view: the person sees themselves while recording, as a floating bubble or as a window like the
//  meeting's view windows, and can hide either from the recording toolbar's "Me" cell. One value, three states
//  (bubble, window, hidden); the last choice is remembered. View-only: it never drives the recorded picture (the
//  recording draws the camera itself). The decisions with no AppKit live here; `CoordinatorController+SelfView.swift`
//  and `App/UI/SelfView/` apply them. Foundation and CoreGraphics only, so the test target compiles this file as it is.
//  (Not `SelfViewRules`: that name is the meeting's own-row look, App/UI/SelfViewRules.swift.)
//
import CoreGraphics
import Foundation

enum RecordSelfViewRules {

    /// The two shapes the self view takes while it is shown.
    enum Form: String, Equatable { case bubble, window }

    /// What the person last chose: which form, and whether it is hidden. Default: bubble, shown.
    struct Choice: Equatable {
        var form: Form = .bubble
        var hidden = false

        /// What is on screen: nothing, the bubble or the window (given the surface allows it).
        var shown: Form? { hidden ? nil : form }

        /// The Me cell: shown or hidden again, in the same form.
        func toggled() -> Choice { Choice(form: form, hidden: !hidden) }
        /// The bubble's "Open as window".
        func openedAsWindow() -> Choice { Choice(form: .window, hidden: false) }
        /// The window's red button: hidden, remembering the window form so the Me cell brings the window back.
        func windowClosed() -> Choice { Choice(form: form, hidden: true) }
    }

    /// Only plain Record (never Stage, never a meeting), only while the Record pill is up (a take rolls), and only
    /// with a camera on. `placed`: the session's workspace has a Self view piece and has placed it (see below); that
    /// holds the self view up from Get ready, before any pill, until the session's workspace closes.
    static func offered(session: SessionMode, pillUp: Bool, cameraOn: Bool, placed: Bool = false) -> Bool {
        session == .record && (pillUp || placed) && cameraOn
    }

    // MARK: A workspace's Self view piece

    /// What a placing pass makes of the self view when the workspace has a Self view piece: the WINDOW form, shown, for
    /// this session only (the saved choice is never overwritten; the person's own Me cell or red button then edit the
    /// session's choice). Placing the piece is an explicit ask, so Get ready shows it even if the Me cell had hidden
    /// it; Snap Back (an explicit pass too) does the same, like it reopens the Recording panel the person closed.
    /// A pass that only fills in (a display coming or going, a tick) changes nothing: it returns nil.
    static func workspaceChoice(explicitPass: Bool) -> Choice? {
        explicitPass ? Choice(form: .window, hidden: false) : nil
    }

    /// What to put on screen now: the person's choice, if the self view is offered at all.
    static func presentation(_ choice: Choice, offered: Bool) -> Form? {
        offered ? choice.shown : nil
    }

    /// The choice in force: the session's (set by a workspace's Self view piece), else the person's saved one.
    static func effective(saved: Choice, session: Choice?) -> Choice { session ?? saved }

    /// The Me cell is in the pill exactly when the self view is offered.
    static func cellOffered(session: SessionMode, cameraOn: Bool) -> Bool {
        session == .record && cameraOn
    }

    // MARK: Words

    static let title = "Self view"
    static let cellTitle = "Me"
    static let openAsWindow = "Open as window"

    static func cellHelp(hidden: Bool) -> String { hidden ? "Show me" : "Hide me" }
    static func cellSymbol(hidden: Bool) -> String { hidden ? "person.crop.circle.badge.xmark" : "person.crop.circle" }

    // MARK: Bubble size

    static let bubbleSizeRange: ClosedRange<CGFloat> = 120...360
    static let bubbleDefaultSize: CGFloat = 180

    static func clampedBubbleSize(_ side: CGFloat) -> CGFloat {
        guard side.isFinite else { return bubbleDefaultSize }
        return min(max(side, bubbleSizeRange.lowerBound), bubbleSizeRange.upperBound)
    }

    /// Where the bubble first appears: the bottom-left corner of `area`, inset.
    static func defaultBubbleFrame(in area: CGRect, size: CGFloat = bubbleDefaultSize) -> CGRect {
        CGRect(x: area.minX + 24, y: area.minY + 24, width: size, height: size)
    }

    /// A saved frame kept on screen: clamped in size, square, and moved inside `area` when it would be off it.
    static func restoredBubbleFrame(saved: CGRect?, in area: CGRect) -> CGRect {
        guard let saved, saved.width > 0, saved.height > 0 else { return defaultBubbleFrame(in: area) }
        let side = clampedBubbleSize(min(saved.width, saved.height))
        var x = saved.minX, y = saved.minY
        x = min(max(x, area.minX), max(area.minX, area.maxX - side))
        y = min(max(y, area.minY), max(area.minY, area.maxY - side))
        return CGRect(x: x, y: y, width: side, height: side)
    }
}
