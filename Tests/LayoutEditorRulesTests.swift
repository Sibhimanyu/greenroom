import XCTest

/// The Workspaces editor's chrome: which menu holds what, what the inspector shows, the "Add a window" button.
/// A workspace only tiles windows (layouts-builder R50): nothing here is about the camera or the share.
final class LayoutEditorRulesTests: XCTestCase {
    private func template(two: Bool) -> LayoutTemplate {
        var t = LayoutTemplate(name: "T")
        if two { t.twoDisplays = TwoDisplay() }
        return t
    }

    func testLayoutMenuIsRenameDuplicateDeleteForYourOwn() {
        XCTAssertEqual(LayoutEditorRules.layoutMenu(isBuiltIn: false, canRestore: true), [.rename, .duplicate, .delete])
    }

    func testRestoreOriginalOnlyForARestorableBuiltIn() {
        XCTAssertEqual(LayoutEditorRules.layoutMenu(isBuiltIn: true, canRestore: true),
                       [.rename, .duplicate, .restoreOriginal, .delete])
        XCTAssertEqual(LayoutEditorRules.layoutMenu(isBuiltIn: true, canRestore: false), [.rename, .duplicate, .delete])
    }


    func testSecondMenuHasAutomaticDisplaysThenRemove() {
        XCTAssertEqual(LayoutEditorRules.secondMenu(connectedNonMainIDs: ["a", "b"], savedUUID: ""),
                       [.automatic, .display("a"), .display("b")])
    }

    func testSecondMenuKeepsAnUnpluggedSavedDisplay() {
        XCTAssertEqual(LayoutEditorRules.secondMenu(connectedNonMainIDs: ["a"], savedUUID: "gone"),
                       [.automatic, .display("a"), .savedNotConnected("gone")])
        XCTAssertEqual(LayoutEditorRules.secondMenu(connectedNonMainIDs: ["a"], savedUUID: "a"),
                       [.automatic, .display("a")])
    }

    // R9 (editor): the description lives in the empty inspector (the view decides that by selection).
    func testTheCaptionUnderCardsOnlyWithNoLayout() {
        XCTAssertFalse(LayoutEditorRules.captionUnderCards(hasActiveLayout: true))
        XCTAssertTrue(LayoutEditorRules.captionUnderCards(hasActiveLayout: false))
    }

    func testKeyboardHelpMentionsSendOnlyWithTwoDisplays() {
        XCTAssertFalse(LayoutEditorRules.keyboardHelp(twoDisplays: false).contains("\u{2325}"))
        XCTAssertTrue(LayoutEditorRules.keyboardHelp(twoDisplays: true).contains("other display"))
    }

    func testShowOnScreenAndApplyNow() {
        XCTAssertFalse(LayoutEditorRules.canShowOnScreen(pieceCount: 0))
        XCTAssertTrue(LayoutEditorRules.canShowOnScreen(pieceCount: 1))
        let me = UUID()
        XCTAssertFalse(LayoutEditorRules.offersApplyNow(liveLayoutID: nil, templateID: me))
        XCTAssertFalse(LayoutEditorRules.offersApplyNow(liveLayoutID: me, templateID: me))
        XCTAssertTrue(LayoutEditorRules.offersApplyNow(liveLayoutID: UUID(), templateID: me))
    }

    // MARK: Right-click on a piece

    // Spec: layouts-builder R50.3: no "hide from everyone" row, whatever the piece.
    func testAChatMenuOffersOnlyRemove() {
        let chat = LayoutPiece(kind: .chat, rect: UnitRect(x: 0, y: 0, w: 0.25, h: 0.25))
        XCTAssertEqual(LayoutEditorRules.pieceMenu(piece: chat, slot: .main, hasOtherDisplay: false), [.remove])
    }

    // R9.4
    func testTheOtherDisplayRowComesFirstAndNamesWhereItGoes() {
        let chat = LayoutPiece(kind: .chat, rect: UnitRect(x: 0, y: 0, w: 0.25, h: 0.25))
        XCTAssertEqual(LayoutEditorRules.pieceMenu(piece: chat, slot: .main, hasOtherDisplay: true).first,
                       .moveToOtherDisplay(toSecond: true))
        XCTAssertEqual(LayoutEditorRules.pieceMenu(piece: chat, slot: .second, hasOtherDisplay: true).first,
                       .moveToOtherDisplay(toSecond: false))
    }

    // R9.4
    func testTheEyeRowIsOfferedOnlyWhereItIsASwitch() {
        let meeting = LayoutPiece(kind: .meeting(fillsDisplay: false, startsHidden: false),
                                  rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))
        XCTAssertEqual(LayoutEditorRules.pieceMenu(piece: meeting, slot: .main, hasOtherDisplay: false),
                       [.hideOnMyScreen, .remove])
        var hidden = meeting
        hidden.kind = .meeting(fillsDisplay: false, startsHidden: true)
        XCTAssertEqual(LayoutEditorRules.pieceMenu(piece: hidden, slot: .main, hasOtherDisplay: false),
                       [.showOnMyScreen, .remove])
        let browser = LayoutPiece(kind: .app(AppPiece(bundleID: Visibility.builtInBrowserID)),
                                  rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))
        XCTAssertEqual(LayoutEditorRules.pieceMenu(piece: browser, slot: .main, hasOtherDisplay: false), [.remove])
        XCTAssertFalse(LayoutEditorRules.pieceMenu(piece: meeting, slot: .main, hasOtherDisplay: true).description.contains("Everyone"))
    }

    // Spec: layouts-builder R50.3: a piece is spoken with its size and whether it starts hidden, never who sees it.
    func testAPieceIsSpokenWithItsSizeAndWhetherItStartsHidden() {
        XCTAssertEqual(LayoutEditorRules.spokenPiece(name: "Chat", columns: 3, onMyScreen: true), "Chat, 3 of 12 columns")
        XCTAssertEqual(LayoutEditorRules.spokenPiece(name: "Chat", columns: 3, onMyScreen: false),
                       "Chat, 3 of 12 columns, Starts hidden on your screen")
    }

    func testACanvasIsSpokenWithItsDisplay() {
        XCTAssertEqual(LayoutEditorRules.spokenCanvas(name: "Main display"), "Main display")
        XCTAssertEqual(LayoutEditorRules.spokenCanvas(name: "Second display"), "Second display")
    }

    // Spec: layouts-builder R50.7: "Add a window" is a labelled button under each display, and says which display.
    func testAddAWindowIsLabelledAndNamesItsDisplay() {
        XCTAssertEqual(LayoutEditorRules.addWindowTitle, "Add a window")
        XCTAssertEqual(LayoutEditorRules.addWindowHelp, "Add an app or the meeting window to this display")
        XCTAssertEqual(LayoutEditorRules.addWindowSpoken(slot: .main), "Add a window to the main display")
        XCTAssertEqual(LayoutEditorRules.addWindowSpoken(slot: .second), "Add a window to the second display")
    }

    // Spec: layouts-builder R50.7: nothing calls a window a screen, and the second display's strip is worded apart from it.
    func testAddAWindowIsNotConfusedWithAddingADisplay() {
        XCTAssertFalse(LayoutEditorRules.addWindowTitle.lowercased().contains("screen"))
        XCTAssertFalse(LayoutEditorRules.addWindowTitle.lowercased().contains("display"))
        XCTAssertEqual(LayoutEditorRules.addSecondTooltip, "Add a second display")
        XCTAssertEqual(LayoutEditorRules.stripTitle, "Second display")
        XCTAssertNotEqual(LayoutEditorRules.addWindowTitle, LayoutEditorRules.stripTitle)
        XCTAssertTrue(LayoutEditorRules.emptyCanvasText.contains("Add a window"))
    }

    // R9.4
    func testMenuRowsUseTheMeetingsWords() {
        typealias R = LayoutEditorRules
        XCTAssertEqual(R.title(for: .moveToOtherDisplay(toSecond: true), isApp: false), "Move to second display")
        XCTAssertEqual(R.title(for: .moveToOtherDisplay(toSecond: false), isApp: false), "Move to main display")
        XCTAssertEqual(R.title(for: .showOnMyScreen, isApp: false), "Starts on my screen")
        XCTAssertEqual(R.title(for: .hideOnMyScreen, isApp: false), "Starts hidden on my screen")
        XCTAssertEqual(R.title(for: .showOnMyScreen, isApp: true), "Open on my screen")
        XCTAssertEqual(R.title(for: .hideOnMyScreen, isApp: true), "Open minimised")
        XCTAssertEqual(R.title(for: .remove, isApp: false), "Remove")
    }

    // MARK: After an undo or redo the editor's own state follows the library

    private func state(two: Bool, slot: LayoutSlot, selection: UUID? = nil) -> LayoutEditorRules.EditorState {
        .init(activeSlot: slot, selection: selection)
    }

    // R9.1: undoing "Add Second Display" leaves no two-display version to show.
    func testNoSecondDisplayDropsBackToMain() {
        let t = template(two: false)
        let r = LayoutEditorRules.reconciled(state(two: true, slot: .second), in: t)
        XCTAssertEqual(r, state(two: false, slot: .main))
    }

    // R9.1: redoing "Add Second Display" shows one display at a time on a valid canvas.
    func testASecondDisplayKeepsTheActiveCanvas() {
        let t = template(two: true)
        XCTAssertEqual(LayoutEditorRules.reconciled(state(two: true, slot: .second), in: t),
                       state(two: true, slot: .second))
        XCTAssertEqual(LayoutEditorRules.reconciled(state(two: true, slot: .main), in: t),
                       state(two: true, slot: .main))
    }

    // R9.1: a selection whose piece an undo took away is cleared; live pieces stay.
    func testASelectionThatNoLongerExistsIsCleared() {
        let chat = LayoutPiece(kind: .chat, rect: UnitRect(x: 0, y: 0, w: 0.25, h: 0.5))
        var t = template(two: false)
        t.oneDisplay = [chat]
        XCTAssertEqual(LayoutEditorRules.reconciled(state(two: false, slot: .main, selection: chat.id), in: t).selection, chat.id)
        XCTAssertNil(LayoutEditorRules.reconciled(state(two: false, slot: .main, selection: UUID()), in: t).selection)
    }

    // R9.1: no active layout, nothing to show.
    func testNoActiveLayoutResetsTheEditor() {
        XCTAssertEqual(LayoutEditorRules.reconciled(state(two: true, slot: .second, selection: UUID()), in: nil),
                       state(two: false, slot: .main))
    }

    // R9.7: Home's camera drag note follows the camera state, never a fixed "moves for everyone".
    func testTheCameraNoteFollowsTheCameraState() {
        XCTAssertEqual(LayoutEditorRules.cameraMoveNote(everyoneSees: true, onMyScreen: true), "It moves for everyone.")
        XCTAssertEqual(LayoutEditorRules.cameraMoveNote(everyoneSees: false, onMyScreen: false), "The camera is off, so nobody sees it.")
    }

    // R9.7: the "starts hidden" action is offered only where the eye is a switch, as the right-click menu does.
    func testTheEyeActionIsOfferedOnlyWhereItCanChange() {
        let safari = LayoutPiece(kind: .app(AppPiece(bundleID: "com.apple.Safari")), rect: chat.rect)
        XCTAssertFalse(LayoutEditorRules.offersMyScreenAction(piece: chat), "the Chat is always on your screen")
        XCTAssertTrue(LayoutEditorRules.offersMyScreenAction(piece: safari))
    }

    private var chat: LayoutPiece { LayoutPiece(kind: .chat, rect: UnitRect(x: 0, y: 0, w: 0.25, h: 0.5)) }
}

/// A Meeting window that fills its display is an ordinary piece the owner can resize.
final class LayoutFillDisplayTests: XCTestCase {
    private let filling = LayoutPiece(kind: .meeting(fillsDisplay: true, startsHidden: true), rect: .full)
    private let smaller = UnitRect(x: 0.1, y: 0.1, w: 0.6, h: 0.6)

    // Owner request: resizing a filling piece turns fill off and keeps the rest.
    func testResizingAFillingMeetingTurnsFillOffAtTheNewRect() {
        let r = LayoutEditorRules.adjusting(filling, to: smaller)
        XCTAssertEqual(r.rect, smaller)
        XCTAssertEqual(r.kind, .meeting(fillsDisplay: false, startsHidden: true))
        XCTAssertEqual(r.id, filling.id)
    }

    // A drag that ends where it began changes nothing.
    func testAnUnchangedRectKeepsFill() {
        XCTAssertEqual(LayoutEditorRules.adjusting(filling, to: .full), filling)
    }

    func testOtherPiecesJustTakeTheRect() {
        let chat = LayoutPiece(kind: .chat, rect: UnitRect(x: 0, y: 0, w: 0.2, h: 0.2))
        XCTAssertEqual(LayoutEditorRules.adjusting(chat, to: smaller).rect, smaller)
        XCTAssertEqual(LayoutEditorRules.adjusting(chat, to: smaller).kind, .chat)
    }

    // The toggle: on fills the display, off keeps the rect.
    func testTheFillToggle() {
        var p = LayoutEditorRules.adjusting(filling, to: smaller)
        p = LayoutEditorRules.settingFill(p, on: true)
        XCTAssertEqual(p.rect, .full)
        XCTAssertEqual(p.kind, .meeting(fillsDisplay: true, startsHidden: true))
        let off = LayoutEditorRules.settingFill(p, on: false)
        XCTAssertEqual(off.kind, .meeting(fillsDisplay: false, startsHidden: true))
        XCTAssertEqual(off.rect, .full)
    }

    func testTheHintSaysWhatTurningFillOffChanges() {
        XCTAssertTrue(LayoutEditorRules.fillHint(othersOnDisplay: false).contains("people"))
        XCTAssertTrue(LayoutEditorRules.fillHint(othersOnDisplay: true).contains("Remove the other pieces"))
    }

    // One undo step named "Resize Meeting window"; undo puts back rect and fill.
    func testResizeIsOneNamedUndoStepAndUndoRestoresBoth() {
        let t = LayoutTemplate(name: "T", oneDisplay: [filling])
        let old = LayoutLibrary(templates: [t], activeID: t.id)
        var new = old
        new.templates[0].oneDisplay[0] = LayoutEditorRules.adjusting(filling, to: smaller)
        let step = LayoutEditHistory.describe(from: old, to: new) { _ in "Meeting window" }
        XCTAssertEqual(step?.name, "Resize Meeting window")
        let back = LayoutEditHistory.restoring(old, undoing: new, onto: new)
        XCTAssertEqual(back.templates[0].oneDisplay[0].rect, .full)
        XCTAssertEqual(back.templates[0].oneDisplay[0].kind, .meeting(fillsDisplay: true, startsHidden: true))
    }
}
