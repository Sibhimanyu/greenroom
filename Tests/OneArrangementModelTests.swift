import XCTest

/// ADR 0002: the model (R25), built-ins (R28) and editor rules (R29, R30).
final class OneArrangementModelTests: XCTestCase {
    private let browser = LayoutPiece(kind: .app(AppPiece(bundleID: "com.example.browser")), rect: UnitRect(x: 0, y: 0, w: 0.75, h: 1))
    private let chat = LayoutPiece(kind: .chat, rect: UnitRect(x: 0.75, y: 0, w: 0.25, h: 1))
    private let meeting = LayoutPiece(kind: .meeting(fillsDisplay: true, startsHidden: false), rect: .full)

    private func withSecond(main: [LayoutPiece], second: [LayoutPiece]) -> LayoutTemplate {
        var t = LayoutTemplate(name: "T", oneDisplay: main)
        t.addSecondDisplay()
        t.setPieces(second, for: .second)
        return t
    }

    // MARK: R25

    // R25.2
    func testPieceCountAndPlacedPiecesWalkMainAndSecondOnce() {
        let t = withSecond(main: [browser, chat], second: [meeting])
        XCTAssertEqual(t.pieceCount, 3)
        XCTAssertEqual(t.placedPieces.map(\.piece.id), [browser.id, chat.id, meeting.id])
        XCTAssertEqual(t.placedPieces.map(\.slot), [.main, .main, .second])
        XCTAssertEqual(t.pieces(for: .main), [browser, chat])
        XCTAssertEqual(LayoutTemplate(name: "Alone", oneDisplay: [chat]).pieces(for: .second), [])
    }

    // R25.1: the file has no second-display main any more; R51: the extra displays are saved as a list.
    func testAnEncodedLayoutHasNoTwoDisplayMain() throws {
        let t = withSecond(main: [browser], second: [meeting])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as? [String: Any])
        XCTAssertNil(json["twoDisplays"], "the old key is no longer written")
        let extras = try XCTUnwrap(json["extraDisplays"] as? [[String: Any]])
        XCTAssertNil(extras[0]["main"])
        XCTAssertNotNil(extras[0]["pieces"])
        XCTAssertNotNil(json["oneDisplay"], "the main arrangement keeps its saved key")
    }

    // R25.4
    func testAnOldFileLoadsWithMainFromOneDisplayAndTheOldTwoDisplayMainKeptForMigration() throws {
        let old = LegacyFile.template(name: "Old", oneDisplay: [browser, chat], oldMain: [browser], second: [meeting])
        let t = try JSONDecoder().decode(LayoutTemplate.self, from: old)
        XCTAssertEqual(t.pieces(for: .main), [browser, chat])
        XCTAssertEqual(t.pieces(for: .second), [meeting])
        XCTAssertEqual(t.twoDisplays?.legacyMain, [browser])
        let again = try JSONDecoder().decode(LayoutTemplate.self, from: JSONEncoder().encode(t))
        XCTAssertNil(again.twoDisplays?.legacyMain, "read for the migration, never written")
    }

    // R25.3
    func testAddingASecondDisplayAddsAnEmptyOneAndMovesNothing() {
        var t = LayoutTemplate(name: "T", oneDisplay: [browser, chat])
        t.addSecondDisplay()
        XCTAssertEqual(t.pieces(for: .main), [browser, chat])
        XCTAssertEqual(t.pieces(for: .second), [])
        XCTAssertNotNil(t.twoDisplays)
        let before = t
        t.addSecondDisplay()
        XCTAssertEqual(t, before, "adding twice changes nothing")
    }

    // R25.3
    func testRemovingTheSecondDisplayDropsItWithItsPiecesAndKeepsMain() {
        var t = withSecond(main: [browser], second: [meeting])
        t.removeSecondDisplay()
        XCTAssertNil(t.twoDisplays)
        XCTAssertEqual(t.pieces(for: .main), [browser])
        XCTAssertEqual(t.pieceCount, 1)
        t.removeSecondDisplay()
        XCTAssertNil(t.twoDisplays)
    }

    // R25.5
    func testMeetingAndChatLimitsCountAcrossBothArrangements() {
        let t = withSecond(main: [browser, chat], second: [meeting])
        XCTAssertFalse(t.canAdd(.chat, to: .second), "one Chat, on either display")
        XCTAssertFalse(t.canAdd(.meeting(fillsDisplay: false, startsHidden: false), to: .main), "one Meeting, on either display")
        XCTAssertTrue(t.canAdd(.app(AppPiece(bundleID: "com.example.other")), to: .second))
    }

    // R25.2: the Meeting-starts-hidden flag and the app swap reach the second arrangement too.
    func testTemplateWideEditsReachBothArrangements() {
        var t = withSecond(main: [browser, chat], second: [meeting])
        t.setMeetingStartsHidden(true)
        XCTAssertEqual(t.meetingStartsHidden, true)
        t.replaceApp("com.example.browser", with: "com.example.new")
        XCTAssertEqual(t.firstAppBundleID, "com.example.new")
    }

    // MARK: R28

    // R28.1
    func testRajSanModeIsBrowserAndChatOnMainAndThenTwoMoreDisplays() throws {
        let raj = try XCTUnwrap(LayoutLibrary.shipped(LayoutLibrary.rajMode))
        let main = raj.pieces(for: .main)
        XCTAssertEqual(main.count, 2, "no speaker piece (owner, 2026-11-27)")
        XCTAssertNotNil(main[0].kind.app)
        XCTAssertEqual(main[0].rect, UnitRect(x: 0, y: 0, w: 0.75, h: 1))
        XCTAssertTrue(main[1].kind.isChat)
        XCTAssertEqual(main[1].rect, UnitRect(x: 0.75, y: 0, w: 0.25, h: 7.0 / 12))
        XCTAssertEqual(raj.pieces(for: .second).count, 2, "the Recording panel and the Gallery (2026-12-13)")
        XCTAssertEqual(raj.pieces(for: .extra(1)).count, 1, "the audience screen")
        XCTAssertEqual(LayoutLibrary.description(forStarter: LayoutLibrary.rajMode),
                       "Share the browser with chat; your Recording panel and everyone on the second screen; the audience screen on the third.")
    }

    // R28.1 (revised 2026-11-27): the owner's own layout has no speaker piece, so on the laptop alone it is the browser and Chat.
    func testRajSanModeOnTheLaptopAlonePlacesTheBrowserAndChat() throws {
        let raj = try XCTUnwrap(LayoutLibrary.shipped(LayoutLibrary.rajMode))
        let screen = LayoutScreen(id: "MAIN", name: "Built-in", visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875), isMain: true)
        // Raj San Mode ships no speaker piece (2026-11-27): on the laptop alone it places the browser and Chat only.
        let placed = LayoutResolver.resolve(raj, screens: [screen], primaryHeight: 900)
        XCTAssertTrue(placed.views.isEmpty)
        XCTAssertNil(placed.meeting)
        XCTAssertNotNil(placed.chat)
        XCTAssertEqual(placed.apps.count, 1)
    }

    // R28.1: an Active speaker on main may sit beside the Meeting on second (views count per version).
    func testActiveSpeakerOnMainIsAllowedBesideAMeetingOnSecond() throws {
        let raj = try XCTUnwrap(LayoutLibrary.shipped(LayoutLibrary.rajMode))
        var noSpeaker = raj
        noSpeaker.setPieces(raj.pieces(for: .main).filter { $0.kind.view != .activeSpeaker }, for: .main)
        XCTAssertTrue(noSpeaker.canAdd(.view(.activeSpeaker, startsHidden: false), to: .main))
    }

    // R28.2
    func testRoomPlusLaptopIsBrowserAndChatOnMainAndTheRoomScreenOnSecond() throws {
        let room = try XCTUnwrap(LayoutLibrary.shipped(LayoutLibrary.roomLaptop))
        XCTAssertEqual(room.pieces(for: .main).count, 2)
        XCTAssertEqual(room.pieces(for: .second).map(\.kind.isRoomScreen), [true])
    }

    // R28.3
    func testLeaveMyWindowsAloneHasOnlyAMainArrangement() throws {
        XCTAssertNil(try XCTUnwrap(LayoutLibrary.shipped(LayoutLibrary.leaveAlone)).twoDisplays)
        for key in LayoutLibrary.retiredStarterKeys { XCTAssertNil(LayoutLibrary.shipped(key), "\(key) is no longer built in") }
    }

    // R28.4
    func testIsAsShippedComparesBothArrangements() throws {
        var raj = try XCTUnwrap(LayoutLibrary.shipped(LayoutLibrary.rajMode))
        XCTAssertTrue(raj.isAsShipped)
        raj.setPieces([], for: .second)
        XCTAssertFalse(raj.isAsShipped, "second changed")
        raj = try XCTUnwrap(LayoutLibrary.shipped(LayoutLibrary.rajMode))
        raj.removeSecondDisplay()
        XCTAssertFalse(raj.isAsShipped, "second removed")
    }

    // MARK: R29, R30

    // Spec: layouts-builder R50.2: a workspace has no say in which display the meeting sees, so an old file's
    // `sharedDisplay` key is read and dropped, and the second display's Room screen has no "shared display" refusal.
    func testAnOldSharedDisplayKeyIsDropped() throws {
        let json = #"{"second":[{"kind":{"type":"roomScreen"},"rect":{"x":0,"y":0,"w":1,"h":1}}],"secondUUID":"","sharedDisplay":"second"}"#
        let two = try JSONDecoder().decode(TwoDisplay.self, from: Data(json.utf8))
        XCTAssertEqual(two.second.count, 1)
        XCTAssertFalse(String(data: try JSONEncoder().encode(two), encoding: .utf8)!.contains("sharedDisplay"))
        var t = LayoutTemplate(name: "x", twoDisplays: two)
        t.setPieces([], for: .second)
        XCTAssertTrue(t.canAdd(.roomScreen, to: .second), "nothing marks the second display as the shared one")
    }

    // R29.3: the strip also shows on Leave my windows alone; clicking it forks (like +) and adds the second there.
    func testTheStripOnLeaveMyWindowsAloneForksThenAddsTheSecond() throws {
        var lib = LayoutLibrary(templates: LayoutLibrary.builtIns())
        lib.activeID = lib.leaveAloneID
        let before = lib.templates.count
        let id = try XCTUnwrap(lib.addSecondDisplayToActive())
        XCTAssertEqual(lib.templates.count, before + 1)
        XCTAssertEqual(lib.activeID, id)
        XCTAssertNotNil(lib.template(id: id)?.twoDisplays)
        XCTAssertNil(lib.template(id: id)?.starter)
        XCTAssertNil(lib.templates.first { $0.starter == LayoutLibrary.leaveAlone }?.twoDisplays, "the built-in stays clean")
    }

    func testTheStripOnAnyOtherLayoutAddsTheSecondInPlace() throws {
        var lib = LayoutLibrary(templates: LayoutLibrary.builtIns() + [LayoutTemplate(name: "Mine")])
        let teach = try XCTUnwrap(lib.templates.first { $0.name == "Mine" })
        lib.activeID = teach.id
        let before = lib.templates.count
        XCTAssertEqual(lib.addSecondDisplayToActive(), teach.id)
        XCTAssertEqual(lib.templates.count, before)
        XCTAssertNotNil(lib.template(id: teach.id)?.twoDisplays)
    }

    // R29.3
    func testTheDashedStripShowsOnlyWithoutASecondDisplay() {
        XCTAssertTrue(LayoutEditorRules.showsAddSecondStrip(hasSecondDisplay: false))
        XCTAssertFalse(LayoutEditorRules.showsAddSecondStrip(hasSecondDisplay: true))
        XCTAssertEqual(LayoutEditorRules.addSecondTooltip, "Add a second display")
    }

    // R29.3 (owner, 2026-11-26): the strip is wide enough to read, and the main canvas stays dominant.
    func testTheStripIsWideAndTheMainCanvasStaysDominant() {
        for panel: CGFloat in [640, 760, 1000, 1400] {
            let w = LayoutEditorRules.stripWidth(panelWidth: panel)
            XCTAssertGreaterThanOrEqual(w, 120, "panel \(panel)")
            XCTAssertLessThanOrEqual(w, 140, "panel \(panel)")
        }
        let w = LayoutEditorRules.stripWidth(panelWidth: 760)
        XCTAssertGreaterThan(760 - w - 6, 3.5 * w, "the main canvas is clearly the larger at 760pt")
        XCTAssertEqual(LayoutEditorRules.stripTitle, "Second display")
        XCTAssertEqual(LayoutEditorRules.stripDetail, "For an audience screen or another monitor")
    }

    // R29.4
    func testWithASecondBothCanvasesShareTheWidthAtOneHeight() throws {
        let w = LayoutEditorRules.canvasWidths(panelWidth: 700, gap: 12, mainAspect: 16.0 / 10, secondAspect: 16.0 / 9)
        let second = w.second
        XCTAssertEqual(w.main + 12 + second, 700, accuracy: 0.001)
        XCTAssertEqual(w.main / (16.0 / 10), second / (16.0 / 9), accuracy: 0.001, "same height")
        XCTAssertGreaterThan(w.main, 100)
        XCTAssertGreaterThan(second, 100)
    }

    // R29.4: the bezel's own padding is not part of the picture, so the pictures, not the frames, share one height.
    func testWithASecondTheDrawnDisplaysShareOneHeightAfterThePadding() throws {
        let w = LayoutEditorRules.canvasWidths(panelWidth: 700, gap: 12, mainAspect: 16.0 / 10, secondAspect: 16.0 / 9,
                                               inset: 8)
        let second = w.second
        XCTAssertEqual(w.main + 12 + second, 700, accuracy: 0.001)
        XCTAssertEqual((w.main - 16) / (16.0 / 10), (second - 16) / (16.0 / 9), accuracy: 0.001)
    }

    // R30.1
    func testTheSecondMenuSaysRemoveSecondDisplay() {
        XCTAssertEqual(LayoutEditorRules.removeSecondTitle, "Remove second display")
    }

    // R30.2
    func testRemovingAsksOnlyWhenTheSecondHasPieces() {
        XCTAssertFalse(LayoutEditorRules.removeSecondNeedsConfirmation(secondPieceCount: 0))
        XCTAssertTrue(LayoutEditorRules.removeSecondNeedsConfirmation(secondPieceCount: 1))
    }

    // R30.4: undo or redo leaves the editor on a canvas that exists.
    func testAfterRemovingTheSecondTheActiveCanvasIsMain() {
        let t = LayoutTemplate(name: "T", oneDisplay: [chat])
        let r = LayoutEditorRules.reconciled(.init(activeSlot: .second, selection: nil), in: t)
        XCTAssertEqual(r.activeSlot, .main)
        let two = withSecond(main: [chat], second: [])
        XCTAssertEqual(LayoutEditorRules.reconciled(.init(activeSlot: .second, selection: nil), in: two).activeSlot, .second)
    }
}

/// An old file as a previous build wrote it: `twoDisplays.main` is in it.
enum LegacyFile {
    static func pieces(_ pieces: [LayoutPiece]) -> Any {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(pieces))) ?? []
    }

    /// A template's JSON with `twoDisplays.main` = `oldMain` (nil: no two-display version at all).
    static func templateObject(_ t: LayoutTemplate, oldMain: [LayoutPiece]?) -> [String: Any] {
        var o = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(t))) as? [String: Any] ?? [:]
        if let oldMain {
            var two = o["twoDisplays"] as? [String: Any] ?? [:]
            two["main"] = pieces(oldMain)
            if two["second"] == nil { two["second"] = [] }
            o["twoDisplays"] = two
        } else {
            o["twoDisplays"] = nil
        }
        return o
    }

    static func template(name: String, oneDisplay: [LayoutPiece], oldMain: [LayoutPiece], second: [LayoutPiece]) -> Data {
        var t = LayoutTemplate(name: name, oneDisplay: oneDisplay)
        t.addSecondDisplay()
        t.setPieces(second, for: .second)
        return (try? JSONSerialization.data(withJSONObject: templateObject(t, oldMain: oldMain))) ?? Data()
    }

    /// The library file of an old install.
    static func library(_ entries: [(LayoutTemplate, oldMain: [LayoutPiece]?)], activeID: UUID?) -> Data {
        var o: [String: Any] = ["version": 1, "templates": entries.map { templateObject($0.0, oldMain: $0.oldMain) }]
        if let activeID { o["activeID"] = activeID.uuidString }
        return (try? JSONSerialization.data(withJSONObject: o)) ?? Data()
    }
}
