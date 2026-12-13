import XCTest

/// R32 to R36 (docs/specs/layouts-builder.md): the share pop-out, the simple inspectors, and Home's share hint.
/// The canvas marks and Preview: Everyone are gone (R50): a workspace only tiles windows.
final class SharePopoutRulesTests: XCTestCase {
    private func sections(_ c: SharePopoutContext, _ kind: ShareTarget.Kind = .display, displays: Int = 1,
                          two: Bool = false, browsing: Bool = false, gone: Bool = false, perm: Bool = false) -> [SharePopoutRules.Section] {
        SharePopoutRules.sections(context: c, kind: kind, displayCount: displays, hasTwoDisplays: two,
                                  browsingWindows: browsing, gone: gone, permissionMissing: perm)
    }

    // R32.2
    func testTheHeaderSaysWhichContext() {
        XCTAssertEqual(SharePopoutRules.title(.thisMeeting), "Screen \u{00B7} this meeting")
        XCTAssertEqual(SharePopoutRules.title(.atStart), "Screen \u{00B7} at start")
    }

    // R32.3
    func testSharedDisplayOnlyAtStartWithTwoDisplays() {
        XCTAssertEqual(sections(.atStart, two: true), [.share, .sharedDisplay])
        XCTAssertEqual(sections(.atStart, two: false), [.share])
        XCTAssertFalse(sections(.thisMeeting, displays: 2, two: true).contains(.sharedDisplay))
    }

    // R32.3: the display only matters for Whole screen; a window, app, whiteboard or Just me ignores it.
    func testSharedDisplayOnlyForWholeScreen() {
        for kind in [ShareTarget.Kind.window, .whiteboard, .nothing] {
            XCTAssertFalse(sections(.atStart, kind, two: true).contains(.sharedDisplay), "\(kind)")
        }
        XCTAssertTrue(sections(.atStart, .display, two: true).contains(.sharedDisplay))
        XCTAssertFalse(sections(.atStart, .display, two: false).contains(.sharedDisplay))
    }

    // R32.3
    func testAtStartHasNothingLive() {
        let s = sections(.atStart, .display, displays: 3, two: true, gone: true, perm: true)
        XCTAssertFalse(s.contains(.displays)); XCTAssertFalse(s.contains(.gone)); XCTAssertFalse(s.contains(.permission))
        let live = sections(.thisMeeting, .display, displays: 3, gone: true, perm: true)
        XCTAssertEqual(live, [.share, .gone, .permission, .displays])
    }

    // R32.3
    func testWindowsAndFollowForOneWindow() {
        XCTAssertEqual(sections(.atStart, .window, two: true), [.share, .windows, .follow])
        XCTAssertEqual(sections(.atStart, .display, two: false, browsing: true), [.share, .windows])
        XCTAssertEqual(sections(.thisMeeting, .window), [.share, .windows, .follow])
    }

    // R32.4
    func testTilesSetTheKindAndKeepTheRest() {
        var s = ShareTarget(); s.kind = .window; s.appBundleID = "a.b"; s.appName = "Notes"; s.followsSlideShow = false
        for (tile, kind) in [(ScreenPanelRules.Tile.screen, ShareTarget.Kind.display), (.whiteboard, .whiteboard)] {
            let out = SharePopoutRules.applying(tile, to: s)
            XCTAssertEqual(out?.kind, kind)
            XCTAssertEqual(out?.appBundleID, "a.b"); XCTAssertEqual(out?.followsSlideShow, false)
        }
        XCTAssertNil(SharePopoutRules.applying(.window, to: s), "a window tile waits for a pick")
    }

    // R32.4
    func testPickingAWindowSetsItAndKeepsFollow() {
        var s = ShareTarget(); s.followsSlideShow = false
        let out = SharePopoutRules.picking(bundleID: "com.apple.Notes", appName: "Notes", title: "Todo", in: s)
        XCTAssertEqual(out.kind, .window); XCTAssertEqual(out.appBundleID, "com.apple.Notes")
        XCTAssertEqual(out.appName, "Notes"); XCTAssertEqual(out.windowTitle, "Todo"); XCTAssertFalse(out.followsSlideShow)
    }

    // R32.4
    func testAnOldOneAppReadsBackAsTheWholeScreen() {
        var s = ShareTarget(); s.kind = .app
        XCTAssertEqual(SharePopoutRules.readBack(s).kind, .display)
        s.kind = .window
        XCTAssertEqual(SharePopoutRules.readBack(s).kind, .window)
    }

    // R32.5: at start a row is an app, chosen by its bundle id alone, whatever window title the share kept.
    func testAtStartAnAppRowIsChosenByItsBundleID() {
        var s = ShareTarget(); s.kind = .window; s.appBundleID = "a.b"; s.windowTitle = "Old tab title"
        XCTAssertTrue(SharePopoutRules.isChosen(.atStart, bundleID: "a.b", title: "", in: s))
        XCTAssertFalse(SharePopoutRules.isChosen(.atStart, bundleID: "c.d", title: "", in: s))
        s.kind = .display
        XCTAssertFalse(SharePopoutRules.isChosen(.atStart, bundleID: "a.b", title: "", in: s))
        XCTAssertFalse(SharePopoutRules.groupsByApp(.atStart))
        XCTAssertTrue(SharePopoutRules.groupsByApp(.thisMeeting))
    }
}

final class PieceInspectorRulesTests: XCTestCase {
    private let browser = AppPiece(bundleID: Visibility.builtInBrowserID)
    private let safari = AppPiece(bundleID: "com.apple.Safari")

    private func kinds() -> [LayoutPiece.Kind] {
        [.chat, .roomScreen, .meeting(fillsDisplay: false, startsHidden: false), .meeting(fillsDisplay: true, startsHidden: true),
         .view(.gallery, startsHidden: false), .app(browser), .app(safari)]
    }

    // R35.1
    func testNoKindHasMoreThanTwoRowsAtRest() {
        XCTAssertEqual(PieceInspectorRules.maxRowsAtRest, 2)
        for kind in kinds() { for slot in [LayoutSlot.main, .second, .extra(1)] {
            XCTAssertLessThanOrEqual(PieceInspectorRules.rows(for: kind, slot: slot).count, 2, "\(kind) \(slot)")
        } }
    }

    // R35.2
    func testTheRowsOfEachKind() {
        XCTAssertEqual(PieceInspectorRules.rows(for: .chat, slot: .main), [])
        XCTAssertEqual(PieceInspectorRules.rows(for: .roomScreen, slot: .second), [])   // R47
        let meeting = LayoutPiece.Kind.meeting(fillsDisplay: false, startsHidden: false)
        XCTAssertEqual(PieceInspectorRules.rows(for: meeting, slot: .main), [.startsHidden])
        XCTAssertEqual(PieceInspectorRules.rows(for: meeting, slot: .second), [.fillDisplay, .startsHidden])
        XCTAssertEqual(PieceInspectorRules.rows(for: .view(.gallery, startsHidden: false), slot: .main), [.startsHidden])
        XCTAssertEqual(PieceInspectorRules.rows(for: .app(safari), slot: .main), [.app, .opensAtStart])
    }

    // R35.3
    func testSecondaryActionsLiveInTheMenuAndRemoveIsLast() {
        for kind in kinds() { XCTAssertEqual(PieceInspectorRules.menu(for: kind).last, .remove) }
        XCTAssertEqual(PieceInspectorRules.menu(for: .app(safari)), [.closesOnStop, .opensMinimised, .remove])
        XCTAssertEqual(PieceInspectorRules.menu(for: .app(browser)), [.closesOnStop, .reopenLastTabs, .searchSuggestions, .remove])
        XCTAssertEqual(PieceInspectorRules.menu(for: .chat), [.remove])
    }

    // R35.4
    func testHintsAreTooltipsAndTheReadoutIsOneValue() {
        for kind in kinds() { XCTAssertFalse(PieceInspectorRules.tooltip(for: kind).isEmpty, "\(kind)") }
        XCTAssertEqual(PieceInspectorRules.readout(points: (w: 790, h: 460)), "790\u{00D7}460")
        XCTAssertEqual(PieceInspectorRules.readoutHelp(columns: 7...12, rows: 1...5, points: (w: 790, h: 460)),
                       "Columns 7\u{2013}12, rows 1\u{2013}5, 790\u{00D7}460 points")
    }
}

final class ShareHintRulesTests: XCTestCase {
    // R36.1
    func testTheHintPerShare() {
        XCTAssertNil(ShareHintRules.hint(kind: .display, appName: ""))
        XCTAssertEqual(ShareHintRules.hint(kind: .nothing, appName: ""), "Arranges your screen. The meeting sees just you.")
        XCTAssertEqual(ShareHintRules.hint(kind: .whiteboard, appName: ""), "Arranges your screen. The meeting sees the whiteboard.")
        XCTAssertEqual(ShareHintRules.hint(kind: .window, appName: "Keynote"), "Arranges your screen. The meeting sees Keynote.")
        XCTAssertEqual(ShareHintRules.hint(kind: .window, appName: ""), "Arranges your screen. The meeting sees one window.")
        XCTAssertNil(ShareHintRules.hint(kind: .app, appName: "X"), "a saved One app reads as the whole screen")
    }

    // R36.2
    func testTheFooterShowsOneNoteRoomThenHintThenSecondDisplay() {
        XCTAssertEqual(ShareHintRules.footerNote(room: "R", hint: "H", secondDisplay: "S"), .room("R"))
        XCTAssertEqual(ShareHintRules.footerNote(room: nil, hint: "H", secondDisplay: "S"), .hint("H"))
        XCTAssertEqual(ShareHintRules.footerNote(room: nil, hint: nil, secondDisplay: "S"), .secondDisplay("S"))
        XCTAssertNil(ShareHintRules.footerNote(room: nil, hint: nil, secondDisplay: nil))
    }

    // R32.5: in the live meeting two windows of one app are told apart by their titles.
    func testThisMeetingAWindowRowIsChosenByBundleIDAndTitle() {
        var s = ShareTarget(); s.kind = .window; s.appBundleID = "a.b"; s.windowTitle = "Notes"
        XCTAssertTrue(SharePopoutRules.isChosen(.thisMeeting, bundleID: "a.b", title: "Notes", in: s))
        XCTAssertFalse(SharePopoutRules.isChosen(.thisMeeting, bundleID: "a.b", title: "Slides", in: s))
    }

    // R36.2, R15.2: the room note stands on its own; a layout that places no window still shows it.
    func testTheRoomNoteShowsEvenWhenTheLayoutPlacesNoWindows() {
        XCTAssertEqual(ShareHintRules.footer(hasRow: false, room: "R", hint: "H", secondDisplay: nil),
                       ShareHintRules.Footer(note: .room("R"), showsOutline: false))
        XCTAssertNil(ShareHintRules.footer(hasRow: false, room: nil, hint: "H", secondDisplay: nil),
                     "without a row and without a room note there is no footer")
        XCTAssertEqual(ShareHintRules.footer(hasRow: true, room: nil, hint: "H", secondDisplay: "S"),
                       ShareHintRules.Footer(note: .hint("H"), showsOutline: true))
        XCTAssertEqual(ShareHintRules.footer(hasRow: true, room: nil, hint: nil, secondDisplay: nil),
                       ShareHintRules.Footer(note: nil, showsOutline: true))
    }

    // R36.3
    func testTheTileLabelsAreTheShortNames() {
        XCTAssertEqual(ShareHintRules.tileLabel(kind: .display, appName: ""), "Whole screen")
        XCTAssertEqual(ShareHintRules.tileLabel(kind: .app, appName: "X"), "Whole screen")
        XCTAssertEqual(ShareHintRules.tileLabel(kind: .whiteboard, appName: ""), "Whiteboard")
        XCTAssertEqual(ShareHintRules.tileLabel(kind: .nothing, appName: ""), "Not sharing")
        XCTAssertEqual(ShareHintRules.tileLabel(kind: .window, appName: ""), "A window")
        XCTAssertEqual(ShareHintRules.tileLabel(kind: .window, appName: "Notes"), "Notes")
    }

    // R36.3
    func testALongAppNameIsCutCleanlyAtTheEnd() {
        let label = ShareHintRules.tileLabel(kind: .window, appName: "Google Chrome Canary")
        XCTAssertEqual(label.count, ShareHintRules.maxTileChars)
        XCTAssertTrue(label.hasSuffix("\u{2026}")); XCTAssertTrue(label.hasPrefix("Google"))
        for k in [ShareTarget.Kind.display, .whiteboard, .nothing, .window] {
            XCTAssertLessThanOrEqual(ShareHintRules.tileLabel(kind: k, appName: "").count, ShareHintRules.maxTileChars)
        }
    }
}
