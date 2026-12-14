//
//  HomeView+Sizing.swift
//  Greenroom
//
//  The window sizing constants: column and card heights, widths, gaps.
//
//  Part of HomeView (split out of HomeView.swift; behaviour unchanged). The state lives in
//  HomeView itself; this file only holds the members, so they are not `private`.
//
import AVFoundation
import SwiftUI

extension HomeView {
    /// Height of the open log. Eight lines.
    static let statusLogHeight: CGFloat = 180
    /// Home is a compact options column (DESIGN.md, 2026-11-14): this wide (the window is 592 so the
    /// toolbar fits),
    /// with the 16:9 picture card beside it only when Preview is pressed.
    static let contentWidth: CGFloat = 496
    /// Space between the window's edge and the content, each side (owner,
    /// 2026-11-17: no wide dead margins). The column takes whatever width the
    /// window has beyond its natural one.
    static let sideMargin: CGFloat = 24
    /// The window's width with nothing but the content in it.
    static var naturalCollapsedWidth: CGFloat { contentWidth + sideMargin * 2 }
    /// Space between the column and the card, and the card's width: 16:9 of
    /// the column's height, so the card's top meets the logo and its bottom
    /// meets the Start button.
    static let cardGutter: CGFloat = 24
    /// The card is sized from its picture: the column's height less the
    /// eyebrow, times the picture's real aspect, so no width is left over.
    static func cardWidth(aspect: CGFloat) -> CGFloat {
        PreviewFrameRules.cardWidth(columnHeight: rowHeight, eyebrow: eyebrowSpace, aspect: aspect)
    }
    /// The preview picture's height (owner, 2026-12-14: the column alone held it
    /// to about 180pt; bigger by default, not by much).
    static let previewPictureHeight: CGFloat = 288
    /// The column and the card's row: tall enough for the picture; the column is centred in it.
    static var rowHeight: CGFloat {
        PreviewFrameRules.homeRowHeight(column: columnHeight, eyebrow: eyebrowSpace, picture: previewPictureHeight)
    }
    /// What the window gains when the card shows.
    static func previewExtraWidth(aspect: CGFloat) -> CGFloat { cardGutter + cardWidth(aspect: aspect) }
    /// The aspect assumed until the first frame arrives: the main display's.
    static var defaultPictureAspect: CGFloat {
        PreviewFrameRules.defaultAspect(screen: NSScreen.main?.frame.size)
    }
    /// Fixed heights of the column's parts: brand 42, name 32, summary 32,
    /// the Ready / Preview row 26, button 32, with 16pt between them.
    static let brandHeight: CGFloat = 42
    static let fieldHeight: CGFloat = 32
    /// The setup dock: one row of icon buttons with the value under each
    /// (owner, 2026-11-16, "B · Dock"), 6pt inside its plate.
    static let dockHeight: CGFloat = 70
    static let readyHeight: CGFloat = 24
    static let readyRowHeight: CGFloat = 26
    /// A standard macOS 26 large control.
    static let largeControlHeight: CGFloat = 32
    static let buttonHeight: CGFloat = 32
    static let columnGap: CGFloat = 16
    /// The column's rhythm (owner, 2026-11-14): logo to name 16, name to setup
    /// 12, setup to the Ready row 12, Ready row to the button 16.
    static let brandGap: CGFloat = 16
    static let fieldGap: CGFloat = 12
    static let summaryGap: CGFloat = 12
    static let readyGap: CGFloat = 16
    /// Start button to the microphone bar under it.
    static let micGap: CGFloat = 12
    /// Top margin under the toolbar and bottom margin under the last element.
    static let verticalMargin: CGFloat = 24
    static var columnHeight: CGFloat {
        brandHeight + fieldHeight + dockHeight + readyRowHeight + buttonHeight
            + brandGap + fieldGap + summaryGap + readyGap
            + micGap + MicBarView.height
    }
    /// The button fills the column (false: sized to its label, at the left).
    static let primaryFullWidth = true
}
