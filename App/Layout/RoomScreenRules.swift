//
//  RoomScreenRules.swift
//  Greenroom
//
//  The pure rules of the Projector piece (R54, once the "Projector"): a window on a second display (a big
//  screen in the room, set as extended, not mirrored) that shows the screen alone, edge to edge, like an HDMI feed.
//  Foundation only, so the tests compile it.
//
import CoreGraphics
import Foundation

enum RoomScreenRules {

    /// What the room screen draws (stage-mode S15.8). The host's own slide, while it is on air in the recording, is the
    /// picture whatever the recording's layout shows, and so is a question or join card when the layout has no screen
    /// (`PresentationFeed.projectorPicture`, cards on top); otherwise the layout's screen picture, or the waiting card.
    enum Choice: Equatable { case feed, screen, waiting }

    static func picture(feedPictureFirst: Bool, layoutShowsScreen: Bool) -> Choice {
        if feedPictureFirst { return .feed }
        return layoutShowsScreen ? .screen : .waiting
    }

    /// Where a picture of `content` size goes inside `container`: as large as fits, never cropped or stretched,
    /// centred (the bars are the caller's black). Zero or negative sizes give an empty rect at the container's centre.
    static func fitRect(content: CGSize, in container: CGSize) -> CGRect {
        guard content.width > 0, content.height > 0, container.width > 0, container.height > 0 else {
            return CGRect(x: container.width / 2, y: container.height / 2, width: 0, height: 0)
        }
        let scale = min(container.width / content.width, container.height / content.height)
        let w = content.width * scale, h = content.height * scale
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    /// The hide shortcut and "Starts hidden" are about the owner's own screen; the people in the
    /// room keep their view from Start to Stop, so the layout's hide never reaches the Projector.
    static func isHidden(layoutHidden: Bool) -> Bool { false }

    /// The hint under the tile in the Add panel.
    static let hint = "Just the screen, full frame, for a screen in the room"
    static let title = "Audience screen"
    static let symbol = "tv"

    /// At most one per layout, and only on an extra display's arrangement (any of them, R51): on the main
    /// display it copies it would show itself.
    static func canAdd(to slot: LayoutSlot, existing: [LayoutPiece.Kind]) -> Bool {
        slot != .main && !existing.contains { $0.isRoomScreen }
    }

    /// Why the Add panel's tile is disabled, or nil when it can be added. `slot` is
    /// where the editor is adding now; `hasSecondDisplay` is whether the layout has a second arrangement.
    static func blockReason(slot: LayoutSlot, existing: [LayoutPiece.Kind], hasSecondDisplay: Bool) -> String? {
        if canAdd(to: slot, existing: existing) { return nil }
        if existing.contains(where: { $0.isRoomScreen }) { return "Already in this workspace" }
        if slot == .main {
            return hasSecondDisplay
                ? "The audience screen goes on another display, not the main one"
                : "Needs a second display, set as extended, not mirrored. Add a second display first."
        }
        return "Put it on another display: on the main display it would show itself."
    }

    /// The Projector to draw right now, or nil. Only the two-display variant
    /// qualifies, on any extra display's slot, on a display that is not the main one. A
    /// mirrored set is one display, so the resolver gives the one-display variant
    /// and there is nothing to place; so does an unplugged second display.
    static func placement(in result: LayoutResolver.Result) -> LayoutResolver.Placed? {
        guard result.variant == .twoDisplays else { return nil }
        return result.placed.first { $0.piece.kind.isRoomScreen && $0.slot != .main && !$0.screen.isMain }
    }

    /// What the Projector window shows, decided from three explicit facts only (R54.x): there is a window, the
    /// layout hid it, and the program exists. The program is made at Start and let go at Stop, so the picture
    /// moves placeholder -> live -> placeholder exactly with those two moments; nothing settles or is polled, so
    /// nothing can flash in between.
    enum Picture: Equatable { case none, placeholder, live }

    static func picture(windowOpen: Bool, hidden: Bool, programExists: Bool) -> Picture {
        guard windowOpen, !hidden else { return .none }
        return programExists ? .live : .placeholder
    }

    /// True when the piece fills the whole display (the layout builder's "full" rectangle, a hair of
    /// rounding allowed): the window then goes into native full screen on that display.
    static func isFullDisplay(_ rect: UnitRect) -> Bool {
        let t = 0.005
        return rect.x <= t && rect.y <= t && rect.maxX >= 1 - t && rect.maxY >= 1 - t
    }

    /// A room\u{2019}s audience screen: a window of ours over the whole display, never macOS full screen.
    enum Cover {
        /// The window as it is.
        struct Seen: Equatable {
            var frame: CGRect
            var level: Int
            var display: String?
            var shown: Bool
        }

        /// What is wrong with it, for the log; nothing when it is right. `display` and `frame` are the chosen
        /// display\u{2019}s, whole, wherever it sits beside the main one.
        static func wrong(_ now: Seen, display: String, frame: CGRect, level: Int) -> [String] {
            var out: [String] = []
            if !now.shown { out.append("not shown") }
            if LayoutResolver.differs(now.frame, from: frame, tolerance: 0.5) { out.append("frame \(words(now.frame)), not \(words(frame))") }
            if now.level != level { out.append("level \(now.level), not \(level)") }
            if now.shown, let on = now.display, on != display { out.append("on another display") }
            return out
        }

        private static func words(_ r: CGRect) -> String {
            "\(Int(r.width))\u{00D7}\(Int(r.height)) at \(Int(r.minX)),\(Int(r.minY))"
        }
    }

    /// One thing `RoomScreen.place` does to the window.
    enum PlaceStep: Equatable {
        case setFrame(CGRect)
        case enterFullScreen
        case leaveFullScreen
    }

    /// What placing the piece does to the window (R46). It is a real window: a full piece goes into
    /// macOS full screen on its display (framed there first, so leaving full screen lands on that
    /// display), a smaller piece is a window at its rect. Once the owner has moved, resized or
    /// changed its full screen by hand, nothing: Greenroom leaves it where they put it.
    static func placeSteps(rect: UnitRect, pieceFrame: CGRect, currentFrame: CGRect?,
                           isFullScreen: Bool, ownerTookOver: Bool) -> [PlaceStep] {
        if ownerTookOver { return [] }
        let alreadyThere = currentFrame.map { !LayoutResolver.differs($0, from: pieceFrame, tolerance: 0.5) } ?? false
        let frame: [PlaceStep] = alreadyThere ? [] : [.setFrame(pieceFrame)]
        if isFullDisplay(rect) { return isFullScreen ? [] : frame + [.enterFullScreen] }
        return (isFullScreen ? [.leaveFullScreen] : []) + (isFullScreen ? [.setFrame(pieceFrame)] : frame)
    }

    /// Tells the owner's changes to the window from Greenroom's own. Our `setFrame` calls run
    /// between `beginPlacing` and `endPlacing`; full screen animates, so a change we asked for is expected until it ends.
    struct Ownership {
        enum Change { case moveOrResize, fullScreenWillChange, fullScreenDidChange }

        private(set) var ownerTookOver = false
        private var placingNow = false
        private var oursExpected = false
        private var inTransition = false

        /// Around our own `setFrame`. Two calls, not a closure: the window reports the resize through the
        /// same shared value while `setFrame` runs, and a mutating closure would hold it open (exclusivity
        /// crash at Start, 2026-11-26).
        mutating func beginPlacing() { placingNow = true }
        mutating func endPlacing() { placingNow = false }

        mutating func expectOurFullScreenChange() { oursExpected = true }

        mutating func windowChanged(_ change: Change) {
            switch change {
            case .moveOrResize:
                if !placingNow && !inTransition { ownerTookOver = true }
            case .fullScreenWillChange:
                if !oursExpected { ownerTookOver = true }
                inTransition = true
            case .fullScreenDidChange:
                inTransition = false
                oursExpected = false
            }
        }
    }
}
