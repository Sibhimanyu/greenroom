//
//  PreviewFrameRules.swift
//
//  Home's preview card shows the composited 1920x1080 canvas, cropped to the
//  shared content when there is one (a 16:10 Mac then fills its frame, with
//  no pillarbox bars), and lets the presenter drag the camera in it. These are
//  the pure parts: the crop, the canvas's place behind the frame, and the
//  camera's rect in the frame, both ways. The camera maths is PresenceGeometry
//  with the frame as "the display", so the preview, the floating bubble and
//  the stage agree by construction.
//
import CoreGraphics

enum PreviewFrameRules {
    /// The compositor's canvas, canvas pixels.
    static let canvas = CGSize(width: 1920, height: 1080)

    /// What to show of the canvas, as a unit rect (top-left origin): the
    /// content rect when a screen or window is drawn (Presenter keeps the
    /// whole canvas: the camera is the other half of that picture), else the
    /// whole canvas.
    static func crop(content: CGRect?, presenter: Bool) -> CGRect {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard !presenter, let c = content, c.width > 1, c.height > 1 else { return whole }
        let r = CGRect(x: c.minX / canvas.width, y: c.minY / canvas.height,
                       width: c.width / canvas.width, height: c.height / canvas.height)
            .intersection(whole)
        return r.isNull || r.width < 0.05 || r.height < 0.05 ? whole : r
    }

    /// Width over height of the picture for a unit crop of a canvas of `canvasAspect`.
    /// The recording's canvas (1920x1080): the program picture's card is always this shape.
    static let programAspect: CGFloat = 16.0 / 9.0

    static func aspect(canvasAspect: CGFloat, crop: CGRect) -> CGFloat {
        guard crop.height > 0 else { return canvasAspect }
        return canvasAspect * crop.width / crop.height
    }

    /// True while a screen share's content rect has not arrived: the first frame
    /// after the picture opens can come before the compositor knows it, and the
    /// whole 16:9 canvas is then NOT the picture's shape. The card holds its
    /// last real shape until the rect is there.
    static func awaitingContent(capturesScreen: Bool, presenter: Bool, content: CGRect?) -> Bool {
        guard capturesScreen, !presenter else { return false }
        guard let c = content else { return true }
        return !(c.width > 1 && c.height > 1)
    }

    /// Home's row: the setup column beside the picture card, tall enough for a
    /// picture of `picture` points plus its eyebrow, so the preview is not held
    /// to the column's short height (owner, 2026-12-14: bigger by default, not
    /// by much). The column sits centred in it. The height is the same with the
    /// card hidden, so opening or closing the preview still moves only the
    /// right edge.
    static func homeRowHeight(column: CGFloat, eyebrow: CGFloat, picture: CGFloat) -> CGFloat {
        max(column, picture + eyebrow)
    }

    /// Home's card width: the setup column's height less the eyebrow, times the
    /// picture's aspect, so the picture fills the card. The aspect is held to
    /// 1:1...21:9 so an odd share never makes a sliver or a window wider than a screen.
    static func cardWidth(columnHeight: CGFloat, eyebrow: CGFloat, aspect: CGFloat) -> CGFloat {
        let a = min(max(aspect.isFinite ? aspect : 16.0 / 10.0, 1), 21.0 / 9.0)
        return (max(columnHeight - eyebrow, 0) * a).rounded()
    }

    /// The aspect the card is sized from, given the one it has and what the
    /// picture says now. Only a real picture changes it: with none (Home left
    /// for a page and its camera stopped, or the picture not up yet) the card
    /// keeps its last real shape, so the window Home returns to still fits it
    /// and the first frame back does not resize the window a second time.
    static func heldAspect(current: CGFloat, live: CGFloat?) -> CGFloat {
        guard let live, live.isFinite, abs(live - current) > 0.001 else { return current }
        return live
    }

    /// The width Home returns to: the one it left, but never less than its
    /// content needs, or the content overflows the window and its margins go.
    static func returnWidth(remembered: CGFloat?, current: CGFloat, floor: CGFloat) -> CGFloat {
        max(remembered ?? current, floor)
    }

    /// The aspect Home assumes before the first frame: the main display's.
    static func defaultAspect(screen: CGSize?) -> CGFloat {
        guard let s = screen, s.width > 0, s.height > 0 else { return 16.0 / 10.0 }
        return s.width / s.height
    }

    /// Where the whole canvas lies, in the frame's own space, so that `crop` fills `frame`.
    static func canvasRect(frame: CGRect, crop: CGRect) -> CGRect {
        guard crop.width > 0, crop.height > 0 else { return frame }
        let w = frame.width / crop.width, h = frame.height / crop.height
        return CGRect(x: frame.minX - crop.minX * w, y: frame.minY - crop.minY * h, width: w, height: h)
    }
}

/// How often the picture for Home and Settings is taken from the compositor
/// (which ticks at 30). Outside a live meeting nothing else is competing, so
/// the preview follows the drag at the full rate; while one is live the
/// meeting, the recorder and the preview share the machine, so it halves.
enum PreviewRate {
    static func framesPerSecond(meetingLive: Bool) -> Double { meetingLive ? 15 : 30 }
}
