import XCTest

/// The editor page's sizes (docs/specs/editor-redesign.md R31 to R33).
final class EditorPageRulesTests: XCTestCase {
    private let sizes: [CGSize] = [
        CGSize(width: 1180, height: 700), CGSize(width: 1512, height: 898), CGSize(width: 1512, height: 930),
        CGSize(width: 1920, height: 1000), CGSize(width: 2560, height: 1400),
    ]

    // Spec: editor-redesign R31
    func testNoGapBetweenViewerColumnAndInspectorAtFullScreenSizes() {
        for width in [1512.0, 1920, 2560] {
            for height in [820.0, 898, 1000, 1400] {
                let l = EditorPageRules.layout(page: CGSize(width: width, height: height), aspect: 16.0 / 9)
                XCTAssertFalse(l.inspectorFloats)
                XCTAssertLessThanOrEqual(EditorPageRules.gapBesideInspector(l), 24, "\(width)x\(height)")
                XCTAssertEqual(l.column.minX, 16)
                // Column, gap, inspector and the two paddings use the whole width.
                XCTAssertEqual(l.column.width + EditorPageRules.gap + l.inspector.width + 32, width, accuracy: 0.01)
            }
        }
    }

    // Spec: editor-redesign R31
    func testViewerPanelFillsItsColumnAndThePictureIsCentred() {
        let l = EditorPageRules.layout(page: CGSize(width: 1920, height: 1000), aspect: 16.0 / 9)
        XCTAssertEqual(l.viewer.width, l.column.width)
        XCTAssertEqual(l.picture.midX, l.viewer.midX, accuracy: 0.01)
        XCTAssertEqual(l.picture.width / l.picture.height, 16.0 / 9, accuracy: 0.01)
        XCTAssertTrue(l.viewer.contains(l.picture))
        // A bigger page gives a bigger picture (not a fixed maximum).
        let big = EditorPageRules.layout(page: CGSize(width: 2560, height: 1400), aspect: 16.0 / 9)
        XCTAssertGreaterThan(big.picture.width, l.picture.width)
    }

    // Spec: editor-redesign R32
    func testTimelineSpansTheFullWidthAndStaysOnPage() {
        for size in sizes {
            let l = EditorPageRules.layout(page: size, aspect: 16.0 / 9)
            XCTAssertEqual(l.timeline.minX, 16)
            XCTAssertEqual(l.timeline.width, size.width - 32, accuracy: 0.01)
            XCTAssertLessThanOrEqual(l.timeline.maxY, size.height - 16 + 0.01)
            XCTAssertGreaterThanOrEqual(l.timeline.height, 150)
            XCTAssertGreaterThanOrEqual(l.viewer.height, 120, "\(size)")
            XCTAssertEqual(l.transport.width, l.column.width)
            XCTAssertEqual(l.transport.minY, l.viewer.maxY + EditorPageRules.transportGap, accuracy: 0.01)
        }
    }

    // Spec: editor-redesign R32
    func testTimelineHeightIsNaturalCappedAtFortyPercentAndKeptByHand() {
        XCTAssertEqual(EditorPageRules.timelineHeight(natural: 300, manual: nil, pageHeight: 900), 300)
        XCTAssertEqual(EditorPageRules.timelineHeight(natural: 700, manual: nil, pageHeight: 900), 360)
        XCTAssertEqual(EditorPageRules.timelineHeight(natural: 80, manual: nil, pageHeight: 900), 150)
        XCTAssertEqual(EditorPageRules.timelineHeight(natural: 300, manual: 200, pageHeight: 900), 200)
        XCTAssertEqual(EditorPageRules.timelineHeight(natural: nil, manual: nil, pageHeight: 900), 316)
        // A short page never squeezes the viewer under its minimum.
        let l = EditorPageRules.layout(page: CGSize(width: 1180, height: 560), aspect: 16.0 / 9, natural: 500)
        XCTAssertGreaterThanOrEqual(l.viewer.height, 100)
    }

    // Spec: editor-redesign R33
    func testInspectorWidthsAndFold() {
        XCTAssertEqual(EditorPageRules.inspectorWidth(pageWidth: 1512), 320)
        XCTAssertEqual(EditorPageRules.inspectorWidth(pageWidth: 1399), 280)
        XCTAssertEqual(EditorPageRules.inspectorWidth(pageWidth: 1180), 280)
        XCTAssertTrue(EditorPageRules.isFolded(pageWidth: 1099))
        XCTAssertFalse(EditorPageRules.isFolded(pageWidth: 1100))
        let folded = EditorPageRules.layout(page: CGSize(width: 1040, height: 700), aspect: 16.0 / 9)
        XCTAssertTrue(folded.inspectorFloats)
        XCTAssertEqual(folded.column.width, 1040 - 32)
        let hidden = EditorPageRules.layout(page: CGSize(width: 1512, height: 900), aspect: 16.0 / 9, inspectorShown: false)
        XCTAssertEqual(hidden.column.width, 1512 - 32)
        XCTAssertEqual(hidden.inspector.width, 0)
    }

    // Spec: editor-redesign R40
    func testTransportDropsItsWordsOnANarrowColumn() {
        XCTAssertTrue(EditorPageRules.transportShowsLabels(columnWidth: 1144))
        XCTAssertFalse(EditorPageRules.transportShowsLabels(columnWidth: 852))
    }

    // Spec: editor-redesign R31
    func testPictureFitsAnyShape() {
        let tall = EditorPageRules.fit(aspect: 9.0 / 16, in: CGSize(width: 800, height: 400))
        XCTAssertEqual(tall.height, 400)
        XCTAssertEqual(EditorPageRules.fit(aspect: .nan, in: CGSize(width: 160, height: 90)).width, 160, accuracy: 0.01)
        XCTAssertEqual(EditorPageRules.fit(aspect: 1.7, in: .zero), .zero)
    }

    // Spec: editor-redesign R37
    func testTimeFieldsParseAndKeepRangesApart() {
        XCTAssertEqual(TimeField.parse("13:40"), 820)
        XCTAssertEqual(TimeField.parse("1:02:09"), 3729)
        XCTAssertEqual(TimeField.parse(" 40 "), 40)
        XCTAssertEqual(TimeField.parse("0:07.5"), 7.5)
        XCTAssertNil(TimeField.parse("abc"))
        XCTAssertNil(TimeField.parse("1:75"))
        XCTAssertNil(TimeField.parse("-3"))
        XCTAssertNil(TimeField.parse(""))
        let a = TimeField.clamp(start: 900, end: 800, editedStart: true, duration: 3000, minLength: 0.5)
        XCTAssertEqual(a.start, 900); XCTAssertEqual(a.end, 900.5, accuracy: 0.001)
        let b = TimeField.clamp(start: 900, end: 800, editedStart: false, duration: 3000, minLength: 0.5)
        XCTAssertEqual(b.end, 800); XCTAssertEqual(b.start, 799.5, accuracy: 0.001)
        let c = TimeField.clamp(start: -5, end: 9000, editedStart: true, duration: 3000, minLength: 0.5)
        XCTAssertEqual(c.start, 0); XCTAssertEqual(c.end, 3000)
    }
}
