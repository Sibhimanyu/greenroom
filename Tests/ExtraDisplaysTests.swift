import XCTest
import CoreGraphics

/// layouts-builder R52: any number of displays. A workspace is the main arrangement plus an ordered
/// list of extra display arrangements, each with its own pieces and a display choice.
final class ExtraDisplaysTests: XCTestCase {
    private let main = LayoutScreen(id: "MAIN", name: "Built-in", visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875), isMain: true)
    private let left = LayoutScreen(id: "LEFT", name: "Left", visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1050), isMain: false)
    private let right = LayoutScreen(id: "RIGHT", name: "Right", visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1050), isMain: false)
    private let far = LayoutScreen(id: "FAR", name: "Far", visibleFrame: CGRect(x: 3360, y: 0, width: 1920, height: 1050), isMain: false)
    private let ph: CGFloat = 900

    private func app(_ id: String) -> LayoutPiece {
        LayoutPiece(kind: .app(AppPiece(bundleID: id)), rect: .full)
    }

    /// Main holds `a`; each entry of `extras` is (display choice, pieces).
    private func workspace(_ extras: [(String, [LayoutPiece])]) -> LayoutTemplate {
        var t = LayoutTemplate(name: "T", oneDisplay: [app("a.main")])
        for (uuid, pieces) in extras {
            t.addDisplay(displayUUID: uuid)
            t.setPieces(pieces, for: .extra(t.extraDisplays.count - 1))
        }
        return t
    }

    private func screensOf(_ r: LayoutResolver.Result) -> [String: String] {
        Dictionary(uniqueKeysWithValues: r.placed.map { ($0.piece.kind.app?.bundleID ?? "?", $0.screen.id) })
    }

    // MARK: Model

    func testSlotsAreMainThenEachExtraInOrder() {
        let t = workspace([("", [app("b")]), ("", [app("c")]), ("", [])])
        XCTAssertEqual(t.slots, [.main, .extra(0), .extra(1), .extra(2)])
        XCTAssertEqual(t.displayCount, 4)
        XCTAssertEqual(LayoutSlot.second, .extra(0))
    }

    func testPiecesAreReadAndWrittenPerSlotAndAnOutOfRangeSlotIsEmpty() {
        var t = workspace([("", [app("b")]), ("", [app("c")])])
        XCTAssertEqual(t.pieces(for: .extra(1)).map { $0.kind.app?.bundleID }, ["c"])
        XCTAssertTrue(t.pieces(for: .extra(5)).isEmpty)
        t.setPieces([app("z")], for: .extra(5))
        XCTAssertEqual(t.pieceCount, 3, "writing to a display that is not there changes nothing")
        XCTAssertEqual(t.placedPieces.map(\.slot), [.main, .extra(0), .extra(1)])
        XCTAssertEqual(t.allPieces.count, 3)
    }

    func testRemovingAMiddleDisplayShiftsTheLaterOnesDown() {
        var t = workspace([("", [app("b")]), ("", [app("c")]), ("", [app("d")])])
        t.removeDisplay(at: 1)
        XCTAssertEqual(t.extraDisplays.map { $0.pieces.first?.kind.app?.bundleID }, ["b", "d"])
        t.removeDisplay(at: 9)
        XCTAssertEqual(t.extraDisplays.count, 2, "no such display, nothing happens")
    }

    func testAppsAreCountedAcrossEveryDisplay() {
        var t = workspace([("", [app("b")]), ("", [app("c")])])
        XCTAssertEqual(t.firstAppBundleID, "a.main")
        XCTAssertFalse(t.canAdd(.app(AppPiece(bundleID: "c")), to: .main), "one piece per app across all displays")
        t.replaceApp("c", with: "c2")
        XCTAssertEqual(t.pieces(for: .extra(1)).first?.kind.app?.bundleID, "c2", "replaceApp reaches the third display")
    }

    func testStartsHiddenReachesEveryDisplay() {
        var t = LayoutTemplate(name: "T", oneDisplay: [])
        t.addDisplay()
        t.addDisplay()
        t.setPieces([LayoutPiece(kind: .meeting(fillsDisplay: false, startsHidden: false), rect: .full)], for: .extra(1))
        XCTAssertEqual(t.meetingStartsHidden, false)
        t.setMeetingStartsHidden(true)
        XCTAssertEqual(t.meetingStartsHidden, true)
        XCTAssertEqual(t.pieces(for: .extra(1)).first?.kind, .meeting(fillsDisplay: false, startsHidden: true))
    }

    func testDuplicateGivesEveryDisplayFreshPieceIDs() {
        var lib = LayoutLibrary(templates: [workspace([("", [app("b")]), ("U", [app("c")])])])
        let copyID = lib.duplicate(lib.templates[0].id)!
        let original = lib.templates[0], copy = lib.templates.first { $0.id == copyID }!
        XCTAssertEqual(copy.extraDisplays.count, 2)
        XCTAssertEqual(copy.extraDisplays[1].displayUUID, "U")
        XCTAssertTrue(Set(original.allPieces.map(\.id)).isDisjoint(with: copy.allPieces.map(\.id)))
    }

    // MARK: Saved shape

    func testNewShapeRoundTrips() throws {
        let t = workspace([("UUID-1", [app("b")]), ("", [app("c")])])
        let again = try JSONDecoder().decode(LayoutTemplate.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(again, t)
        XCTAssertEqual(again.extraDisplays.map(\.displayUUID), ["UUID-1", ""])
    }

    func testOldFileWithASecondDisplayBecomesOneExtraDisplay() throws {
        let piece = String(decoding: try JSONEncoder().encode(app("b")), as: UTF8.self)
        let json = """
        {"id":"\(UUID().uuidString)","name":"Old","oneDisplay":[],
         "twoDisplays":{"second":[\(piece)],"secondUUID":"DISPLAY-9"}}
        """
        let t = try JSONDecoder().decode(LayoutTemplate.self, from: Data(json.utf8))
        XCTAssertEqual(t.extraDisplays.count, 1)
        XCTAssertEqual(t.extraDisplays[0].displayUUID, "DISPLAY-9")
        XCTAssertEqual(t.pieces(for: .second).count, 1)
        let written = String(decoding: try JSONEncoder().encode(t), as: UTF8.self)
        XCTAssertTrue(written.contains("extraDisplays"), "the new shape is written")
        XCTAssertFalse(written.contains("twoDisplays"))
    }

    func testOldFileWithoutASecondDisplayHasNoExtraDisplays() throws {
        let json = #"{"id":"\#(UUID().uuidString)","name":"Old","oneDisplay":[]}"#
        let t = try JSONDecoder().decode(LayoutTemplate.self, from: Data(json.utf8))
        XCTAssertTrue(t.extraDisplays.isEmpty)
        XCTAssertEqual(t.slots, [.main])
    }

    // MARK: Assigning displays

    func testAutomaticArrangementsTakeConnectedNonMainDisplaysInPositionOrder() {
        // The screen list order is the system's; the assignment follows position, left to right.
        let r = DisplayAssignment.assign(choices: ["", "", ""], screens: [main, far, right, left])
        XCTAssertEqual(r.screens.mapValues(\.id), [0: "LEFT", 1: "RIGHT", 2: "FAR"])
    }

    func testAnExplicitChoiceWinsAndAutomaticOnesTakeWhatIsLeft() {
        let r = DisplayAssignment.assign(choices: ["", "LEFT"], screens: [main, left, right])
        XCTAssertEqual(r.screens.mapValues(\.id), [0: "RIGHT", 1: "LEFT"])
        XCTAssertTrue(r.notes.isEmpty)
    }

    func testTwoArrangementsAskingForTheSameDisplayFirstWinsSecondTakesAnotherWithANote() {
        let r = DisplayAssignment.assign(choices: ["RIGHT", "RIGHT"], screens: [main, left, right])
        XCTAssertEqual(r.screens.mapValues(\.id), [0: "RIGHT", 1: "LEFT"])
        XCTAssertEqual(r.notes.count, 1)
    }

    func testTwoArrangementsAskingForTheSameDisplayWithNoOtherLeftSkipsTheSecond() {
        let r = DisplayAssignment.assign(choices: ["RIGHT", "RIGHT"], screens: [main, right])
        XCTAssertEqual(r.screens.mapValues(\.id), [0: "RIGHT"])
        XCTAssertNil(r.screens[1])
    }

    func testAnArrangementCannotTakeTheMainDisplay() {
        let r = DisplayAssignment.assign(choices: ["MAIN"], screens: [main, right])
        XCTAssertEqual(r.screens.mapValues(\.id), [0: "RIGHT"], "main is the main arrangement's")
    }

    func testAnUnpluggedChoiceFallsBackToTheNextFreeDisplayWithANote() {
        let r = DisplayAssignment.assign(choices: ["GONE"], screens: [main, right])
        XCTAssertEqual(r.screens.mapValues(\.id), [0: "RIGHT"])
        XCTAssertEqual(r.notes.count, 1)
    }

    func testMirroredDisplaysCountAsOne() {
        let mirror = LayoutScreen(id: "RIGHT", name: "Right (mirror)", visibleFrame: right.visibleFrame, isMain: false)
        let r = DisplayAssignment.assign(choices: ["", ""], screens: [main, right, mirror])
        XCTAssertEqual(r.screens.mapValues(\.id), [0: "RIGHT"])
    }

    // MARK: Resolving

    func testFourDisplaysPlaceEveryArrangementOnItsOwnDisplay() {
        let t = workspace([("", [app("b")]), ("", [app("c")]), ("", [app("d")])])
        let r = LayoutResolver.resolve(t, screens: [main, far, left, right], primaryHeight: ph)
        XCTAssertEqual(r.variant, .twoDisplays)
        XCTAssertEqual(screensOf(r), ["a.main": "MAIN", "b": "LEFT", "c": "RIGHT", "d": "FAR"])
        XCTAssertEqual(r.placed.map(\.slot), [.main, .extra(0), .extra(1), .extra(2)])
    }

    func testThreeDisplaysWithAThreeDisplayWorkspace() {
        let t = workspace([("", [app("b")]), ("", [app("c")])])
        let r = LayoutResolver.resolve(t, screens: [main, right, left], primaryHeight: ph)
        XCTAssertEqual(screensOf(r), ["a.main": "MAIN", "b": "LEFT", "c": "RIGHT"])
    }

    func testOneDisplayConnectedPlacesMainOnlyForAThreeDisplayWorkspace() {
        let t = workspace([("", [app("b")]), ("", [app("c")])])
        let r = LayoutResolver.resolve(t, screens: [main], primaryHeight: ph)
        XCTAssertEqual(r.variant, .oneDisplay)
        XCTAssertEqual(screensOf(r), ["a.main": "MAIN"])
        XCTAssertTrue(r.notes.isEmpty, "a missing display is no news")
    }

    func testTwoConnectedLeavesTheThirdArrangementsWindowsWhereTheyAre() {
        let t = workspace([("", [app("b")]), ("", [app("c")])])
        let r = LayoutResolver.resolve(t, screens: [main, right], primaryHeight: ph)
        XCTAssertEqual(screensOf(r), ["a.main": "MAIN", "b": "RIGHT"])
        XCTAssertNil(r.placed.first { $0.piece.kind.app?.bundleID == "c" })
    }

    func testAnExplicitDisplayKeepsItsArrangementWhenAnEarlierOneIsUnplugged() {
        let t = workspace([("LEFT", [app("b")]), ("RIGHT", [app("c")])])
        let r = LayoutResolver.resolve(t, screens: [main, right], primaryHeight: ph)
        XCTAssertEqual(screensOf(r)["c"], "RIGHT", "the arrangement that asked for RIGHT keeps it")
        XCTAssertNil(screensOf(r)["b"], "no display is free for the other, so it is skipped")
    }

    func testConnectedExtrasNamesTheArrangementsThatHaveADisplay() {
        let t = workspace([("", []), ("", []), ("", [])])
        XCTAssertEqual(LayoutResolver.connectedExtras(t, screens: [main, right, left]), [0, 1])
        XCTAssertEqual(LayoutResolver.connectedExtras(t, screens: [main]), [])
        XCTAssertTrue(LayoutResolver.secondIsConnected(t, screens: [main, left]))
    }

    func testActiveSpeakerStandsInUnlessAnyConnectedDisplayHasTheMeeting() {
        let speaker = LayoutPiece(kind: .view(.activeSpeaker, startsHidden: false), rect: UnitRect(x: 0.5, y: 0, w: 0.5, h: 0.5))
        let meeting = LayoutPiece(kind: .meeting(fillsDisplay: true, startsHidden: false), rect: .full)
        var t = LayoutTemplate(name: "T", oneDisplay: [speaker])
        t.addDisplay(); t.addDisplay()
        t.setPieces([meeting], for: .extra(1))
        let away = LayoutResolver.substitutingMeetingForActiveSpeaker(t, viewsCanOpen: false, connectedExtras: [0])
        XCTAssertTrue(away.pieces(for: .main).contains { $0.kind.isMeeting }, "the third display is not there")
        let there = LayoutResolver.substitutingMeetingForActiveSpeaker(t, viewsCanOpen: false, connectedExtras: [0, 1])
        XCTAssertFalse(there.pieces(for: .main).contains { $0.kind.isMeeting })
    }

    // MARK: Adding displays (editor rule)

    func testYouMayPlanOneMoreDisplayThanAreConnected() {
        // Owner 2026-12-13: three displays is the most; plan up to three whatever is connected now.
        XCTAssertEqual(LayoutTemplate.maxDisplays, 3)
        XCTAssertTrue(LayoutEditorRules.canAddDisplay(arrangements: 1, connected: 1))
        XCTAssertTrue(LayoutEditorRules.canAddDisplay(arrangements: 2, connected: 1))
        XCTAssertFalse(LayoutEditorRules.canAddDisplay(arrangements: 3, connected: 1))
        XCTAssertFalse(LayoutEditorRules.canAddDisplay(arrangements: 3, connected: 4))
        // At the limit the strip is not drawn at all (no dimmed button).
        XCTAssertFalse(LayoutEditorRules.showsAddDisplay(arrangements: 3, movesWindows: true))
        XCTAssertTrue(LayoutEditorRules.showsAddDisplay(arrangements: 2, movesWindows: true))
        XCTAssertTrue(LayoutEditorRules.showsAddDisplay(arrangements: 1, movesWindows: false))
    }

    // Spec: layouts-builder R52 (owner 2026-12-14: "why is one display bigger than the others?")
    func testAtThreeDisplaysNoRoomIsKeptForTheHiddenStripSoEveryCanvasHasOneHeight() {
        XCTAssertEqual(LayoutEditorRules.stripReserve(arrangements: 3, movesWindows: true, stripWidth: 120), 0)
        XCTAssertEqual(LayoutEditorRules.stripReserve(arrangements: 2, movesWindows: true, stripWidth: 120), 126)
        let aspects: [CGFloat] = [16.0 / 9, 16.0 / 9, 16.0 / 9]
        let row = LayoutEditorRules.canvasRow(panelWidth: 1360, gap: 12, aspects: aspects, inset: 8,
                                              reserve: LayoutEditorRules.stripReserve(arrangements: 3, movesWindows: true, stripWidth: 120))
        XCTAssertEqual(row.widths[0], row.widths[2], accuracy: 0.5)
    }

    func testCanvasRowSharesThePanelAtOneHeightAndKeepsTheStripOnTheLast() {
        let row = LayoutEditorRules.canvasRow(panelWidth: 900, gap: 12, aspects: [1.6, 1.78, 1.78], inset: 8, reserve: 146)
        XCTAssertFalse(row.scrolls)
        XCTAssertEqual(row.widths.reduce(0, +) + 24, 900, accuracy: 0.5, "canvases, gaps and strip fill the panel")
        let pictures = zip(row.widths.prefix(2), [1.6, 1.78]).map { ($0 - 16) / $1 }
        XCTAssertEqual(pictures[0], pictures[1], accuracy: 0.5, "one height")
    }

    func testCanvasRowScrollsWhenACanvasWouldBeTooSmall() {
        let row = LayoutEditorRules.canvasRow(panelWidth: 700, gap: 12, aspects: [1.6, 1.78, 1.78, 1.78], inset: 8, reserve: 146, minimum: 200)
        XCTAssertTrue(row.scrolls)
        XCTAssertGreaterThanOrEqual(row.widths.dropLast().min() ?? 0, 199.5)
    }

    func testOneCanvasFillsThePanelAndNeverScrolls() {
        let row = LayoutEditorRules.canvasRow(panelWidth: 300, gap: 12, aspects: [1.6], inset: 8, reserve: 146)
        XCTAssertFalse(row.scrolls)
        XCTAssertEqual(row.widths, [300], "the strip's reserve is part of the last canvas's frame")
    }

    func testCanvasAndMoveWords() {
        XCTAssertEqual(LayoutEditorRules.canvasTitle(.second, displayCount: 2), "Second display")
        XCTAssertEqual(LayoutEditorRules.canvasTitle(.extra(1), displayCount: 3), "Display 3")
        XCTAssertEqual(LayoutEditorRules.title(for: .moveToDisplay(.extra(1)), isApp: false, displayCount: 3), "Move to display 3")
        XCTAssertEqual(LayoutEditorRules.neighbour(of: .extra(0), step: 1, in: [.main, .extra(0), .extra(1)]), .extra(1))
        XCTAssertNil(LayoutEditorRules.neighbour(of: .extra(1), step: 1, in: [.main, .extra(0), .extra(1)]))
        XCTAssertEqual(LayoutEditorRules.neighbour(of: .main, step: -1, in: [.main, .extra(0)]), nil)
    }

    func testDisplayNotesSayHowManyDisplays() {
        XCTAssertNil(LayoutPanelRules.displaysNote(used: 1, usedConnected: 1))
        XCTAssertEqual(LayoutPanelRules.displaysNote(used: 3, usedConnected: 3), "Using 3 displays")
        XCTAssertEqual(LayoutPanelRules.displaysNote(used: 2, usedConnected: 2), "Using 2 displays")
        XCTAssertEqual(LayoutPanelRules.displaysNote(used: 2, usedConnected: 1), "Uses your second display when connected")
        XCTAssertEqual(LayoutPanelRules.displaysNote(used: 3, usedConnected: 2), "Uses 3 displays when connected")
    }

    func testTheProjectorMayGoOnAnyExtraDisplayButOnlyOne() {
        let t = workspace([("", []), ("", [])])
        XCTAssertTrue(t.canAdd(.roomScreen, to: .extra(1)))
        XCTAssertFalse(t.canAdd(.roomScreen, to: .main))
        var withOne = t
        withOne.setPieces([LayoutPiece(kind: .roomScreen, rect: .full)], for: .extra(1))
        XCTAssertFalse(withOne.canAdd(.roomScreen, to: .extra(0)), "at most one per workspace")
        let r = LayoutResolver.resolve(withOne, screens: [main, left, right], primaryHeight: ph)
        XCTAssertEqual(r.roomScreen?.screen.id, "RIGHT", "it lands on the third display")
        XCTAssertNil(LayoutResolver.resolve(withOne, screens: [main, left], primaryHeight: ph).roomScreen, "its display is unplugged")
        XCTAssertTrue(withOne.putsRoomScreenOnSecondDisplay)
    }

    func testUsedDisplayCountCountsOnlyDisplaysWithPieces() {
        let t = workspace([("", [app("b")]), ("", []), ("", [app("d")])])
        XCTAssertEqual(t.usedDisplayCount, 3)
        XCTAssertEqual(t.usedDisplayCount(connectedExtras: [0]), 2)
    }

    func testMovingAPieceToAThirdDisplayKeepsItAndRefusesAnAbsentOne() {
        var t = workspace([("", []), ("", [])])
        let chat = LayoutPiece(kind: .chat, rect: UnitRect(x: 0, y: 0, w: 0.25, h: 0.5))
        t.oneDisplay.append(chat)
        let size = CGSize(width: 1440, height: 875)
        guard case let .success(moved) = t.movingPiece(chat.id, from: .main, to: .extra(1), at: CGPoint(x: 0.5, y: 0.5),
                                                       fromDisplay: size, toDisplay: size) else { return XCTFail("should move") }
        XCTAssertEqual(moved.pieces(for: .extra(1)).map(\.id), [chat.id])
        XCTAssertFalse(moved.oneDisplay.contains { $0.id == chat.id })
        guard case let .failure(why) = t.movingPiece(chat.id, from: .main, to: .extra(7), at: CGPoint(x: 0.5, y: 0.5),
                                                     fromDisplay: size, toDisplay: size) else { return XCTFail("no such display") }
        XCTAssertEqual(why, .notFound)
    }
}
