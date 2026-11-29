//
//  EditorPageRules.swift
//
//  The editor page's sizes as pure rules (Foundation + CoreGraphics only,
//  Tests/EditorPageRulesTests.swift, docs/specs/editor-redesign.md R31 to R33):
//  where the viewer, its transport, the inspector and the full-width timeline
//  go for a page of a given size. The page is fluid: the viewer column takes
//  every point the inspector does not, the timeline spans the whole width, and
//  nothing has a fixed maximum width that could leave a gap.
//
import CoreGraphics
import Foundation

enum EditorPageRules {
    static let padding: CGFloat = 16
    static let gap: CGFloat = 16
    /// The transport row under the viewer.
    static let transportHeight: CGFloat = 44
    /// Space between the viewer and its transport.
    static let transportGap: CGFloat = 8
    /// The divider's handle between the top and the timeline.
    static let handleHeight: CGFloat = 10
    static let timelineMin: CGFloat = 150
    static let timelineMaxFraction: CGFloat = 0.4
    static let viewerMinHeight: CGFloat = 120
    /// Used until the lanes have been measured.
    static let timelineFallback: CGFloat = 316

    static let inspectorWide: CGFloat = 320
    static let inspectorNarrow: CGFloat = 280
    /// From this page width the inspector is 320 wide.
    static let wideFrom: CGFloat = 1400
    /// Under this page width the inspector floats over the viewer instead of sitting beside it.
    static let foldBelow: CGFloat = 1100

    /// The transport shows its words (not icons and keys only) from this viewer column width.
    static let transportLabelsFrom: CGFloat = 960

    static func inspectorWidth(pageWidth: CGFloat) -> CGFloat {
        pageWidth >= wideFrom ? inspectorWide : inspectorNarrow
    }

    static func isFolded(pageWidth: CGFloat) -> Bool { pageWidth < foldBelow }

    static func transportShowsLabels(columnWidth: CGFloat) -> Bool { columnWidth >= transportLabelsFrom }

    /// The lanes' height: as dragged by hand, else as tall as they are (measured), kept between 150
    /// and 40% of the page, and never so tall that the viewer falls under its minimum.
    static func timelineHeight(natural: CGFloat?, manual: CGFloat?, pageHeight: CGFloat) -> CGFloat {
        let cap = timelineCap(pageHeight: pageHeight)
        return min(cap, max(timelineMin, manual ?? natural ?? timelineFallback))
    }

    static func timelineCap(pageHeight: CGFloat) -> CGFloat {
        let fixed = padding * 2 + handleHeight + transportHeight + transportGap + viewerMinHeight
        return max(timelineMin, min(pageHeight * timelineMaxFraction, pageHeight - fixed))
    }

    /// A picture's shape from its size; 16:9 until the size is known.
    static func safeAspect(_ size: CGSize) -> CGFloat {
        size.width > 0 && size.height > 0 ? size.width / size.height : 16.0 / 9
    }

    /// The largest rectangle of `aspect` (width over height) inside `box`; 16:9 for an unusable aspect.
    static func fit(aspect: CGFloat, in box: CGSize) -> CGSize {
        guard box.width > 0, box.height > 0 else { return .zero }
        let ratio = aspect.isFinite && aspect > 0.05 && aspect < 20 ? aspect : 16.0 / 9.0
        let byWidth = CGSize(width: box.width, height: box.width / ratio)
        if byWidth.height <= box.height { return byWidth }
        return CGSize(width: box.height * ratio, height: box.height)
    }

    struct Layout: Equatable {
        var page: CGSize
        /// The viewer column: viewer panel and transport. Its right edge is `gap` from the inspector.
        var column: CGRect
        /// The black viewer panel, filling the column above the transport.
        var viewer: CGRect
        /// The picture itself, 16:9 (or the take's own shape), centred in the viewer.
        var picture: CGRect
        var transport: CGRect
        var inspector: CGRect
        /// True when the inspector floats over the viewer column (a narrow page).
        var inspectorFloats: Bool
        var handle: CGRect
        var timeline: CGRect
    }

    /// - page: the area under the toolbar.
    /// - aspect: the take's picture shape (width over height).
    /// - inspectorShown: false when the person hid the side panel.
    static func layout(page: CGSize, aspect: CGFloat, natural: CGFloat? = nil, manual: CGFloat? = nil,
                       inspectorShown: Bool = true) -> Layout {
        let floats = isFolded(pageWidth: page.width)
        let inspectorW = inspectorShown ? inspectorWidth(pageWidth: page.width) : 0
        let beside = inspectorShown && !floats
        let columnW = max(0, page.width - padding * 2 - (beside ? inspectorW + gap : 0))
        let tlH = timelineHeight(natural: natural, manual: manual, pageHeight: page.height)
        let topH = max(0, page.height - padding * 2 - handleHeight - tlH)
        let viewerH = max(0, topH - transportHeight - transportGap)
        let column = CGRect(x: padding, y: padding, width: columnW, height: topH)
        let viewer = CGRect(x: padding, y: padding, width: columnW, height: viewerH)
        let size = fit(aspect: aspect, in: viewer.size)
        let picture = CGRect(x: viewer.midX - size.width / 2, y: viewer.midY - size.height / 2,
                             width: size.width, height: size.height)
        let transport = CGRect(x: padding, y: viewer.maxY + transportGap, width: columnW, height: transportHeight)
        let inspector = inspectorShown
            ? CGRect(x: page.width - padding - inspectorW, y: padding, width: inspectorW, height: topH)
            : CGRect(x: page.width - padding, y: padding, width: 0, height: topH)
        let handle = CGRect(x: padding, y: padding + topH, width: max(0, page.width - padding * 2), height: handleHeight)
        let timeline = CGRect(x: padding, y: handle.maxY, width: max(0, page.width - padding * 2), height: tlH)
        return Layout(page: page, column: column, viewer: viewer, picture: picture, transport: transport,
                      inspector: inspector, inspectorFloats: inspectorShown && floats, handle: handle, timeline: timeline)
    }

    /// The horizontal gap between the viewer column and the inspector: the one thing the owner's
    /// full-screen report said was wrong (a 350 pt hole). Zero-width inspector (hidden or floating)
    /// has no gap to measure.
    static func gapBesideInspector(_ layout: Layout) -> CGFloat {
        guard layout.inspector.width > 0, !layout.inspectorFloats else { return 0 }
        return layout.inspector.minX - layout.column.maxX
    }
}

// MARK: - Typing a time (R37)

enum TimeField {
    /// "13:40", "1:02:09", "40" (seconds) or "13:40.5" to seconds; nil when it is not a time.
    static func parse(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var total = 0.0
        for (index, part) in parts.enumerated() {
            guard let value = Double(part), value >= 0, value.isFinite else { return nil }
            // Minutes and seconds past the first part stay under 60.
            if index > 0, value >= 60 { return nil }
            total = total * 60 + value
        }
        return total
    }

    /// A range typed in two fields, kept inside the timeline and at least `minLength` long.
    /// The field that was just edited keeps its value; the other gives way.
    static func clamp(start: Double, end: Double, editedStart: Bool, duration: Double,
                      minLength: Double) -> (start: Double, end: Double) {
        let limit = max(duration, minLength)
        var s = min(max(0, start), limit)
        var e = min(max(0, end), limit)
        if e - s < minLength {
            if editedStart { e = min(limit, s + minLength); s = min(s, e - minLength) }
            else { s = max(0, e - minLength); e = max(e, s + minLength) }
        }
        return (s, e)
    }
}
