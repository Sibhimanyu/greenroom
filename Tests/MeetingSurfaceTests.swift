import XCTest

/// Spec: docs/specs/meeting-surface.md (R1 to R12).
final class MeetingSurfaceTests: XCTestCase {
    typealias M = MeetingSurface

    private func model(_ events: M.Event...) -> M {
        var m = M()
        for e in events { m.apply(e) }
        return m
    }
    /// Live with the window up, no morph or settle pending.
    private func liveWindow() -> M { model(.startBegan, .wentLiveOnWindow, .morphFinished, .settleElapsed) }

    // R1
    func testFreshModelShowsNothing() {
        let m = M()
        XCTAssertNil(m.surface)
        XCTAssertTrue(m.visible.isEmpty)
        XCTAssertFalse(m.isMorphing)
        XCTAssertNil(m.reopenTarget)
    }
    func testEnvironmentEventsAreIgnoredWhileIdle() {
        for e in M.Event.allCases where e != .startBegan && e != .wentLiveOnBar && e != .wentLiveOnWindow {
            var m = M(); m.apply(e)
            XCTAssertEqual(m, M(), "\(e)")
        }
    }
    // R11
    func testSessionEndFromAnywhereShowsNothing() {
        var m = liveWindow()
        m.apply(.collapse); m.apply(.closeRequested); m.apply(.covered)
        m.apply(.sessionEnded)
        XCTAssertEqual(m, M())
    }
    // R2
    func testStartingShowsTheBar() {
        XCTAssertEqual(model(.startBegan).surface, .bar)
    }
    // R3 (owner, 2026-11-26): the Bar unless the layout places a Meeting window piece.
    func testStartIsTheBarUnlessTheLayoutPlacesTheMeeting() {
        XCTAssertEqual(M.wentLive(layoutPlacesMeeting: false), .wentLiveOnBar)
        XCTAssertEqual(M.wentLive(layoutPlacesMeeting: true), .wentLiveOnWindow)
        XCTAssertEqual(model(.startBegan, M.wentLive(layoutPlacesMeeting: false)).surface, .bar)
        XCTAssertEqual(model(.startBegan, M.wentLive(layoutPlacesMeeting: true)).surface, .window)
    }
    func testABarStartStaysTheBarUntilThePersonAsks() {
        var m = model(.startBegan, .wentLiveOnBar, .morphFinished)
        XCTAssertEqual(m.visible, [.bar])
        XCTAssertFalse(m.isMorphing, "starting and live are both the Bar: no morph")
        XCTAssertEqual(m.reopenTarget, .bar)
        XCTAssertFalse(m.layoutMayRaiseWindow)
        // The bar's Meeting button and the shortcut send expand.
        m.apply(.expand)
        XCTAssertEqual(m.surface, .window)
    }
    // R5
    func testCollapseExpandToggle() {
        var m = liveWindow()
        m.apply(.collapse)
        XCTAssertEqual(m.surface, .bar); XCTAssertTrue(m.isMorphing)
        m.apply(.morphFinished)
        XCTAssertEqual(m.visible, [.bar]); XCTAssertFalse(m.isMorphing)
        m.apply(.toggle); XCTAssertEqual(m.surface, .window)
        m.apply(.morphFinished)
        m.apply(.toggle); XCTAssertEqual(m.surface, .bar)
        m.apply(.expand); XCTAssertEqual(m.surface, .window)
    }
    func testExpandClearsEverythingKeepingTheWindowDown() {
        var m = liveWindow()
        for e in [M.Event.covered, .movedToOtherDesktop, .minimised, .tileHidden, .collapse, .settleElapsed, .morphFinished] { m.apply(e) }
        XCTAssertEqual(m.surface, .bar)
        m.apply(.expand)
        XCTAssertEqual(m.surface, .window)
    }
    // R6
    func testCoveredGivesTheBarAfterTheSettle() {
        var m = liveWindow()
        m.apply(.covered)
        XCTAssertEqual(m.visible, [.window, .bar])
        m.apply(.settleElapsed)
        XCTAssertEqual(m.surface, .bar); XCTAssertEqual(m.visible, [.bar])
        m.apply(.uncovered)
        XCTAssertEqual(m.visible, [.window, .bar])
        m.apply(.settleElapsed)
        XCTAssertEqual(m.visible, [.window])
    }
    func testOtherDesktopAndBack() {
        var m = liveWindow()
        m.apply(.movedToOtherDesktop); m.apply(.settleElapsed)
        XCTAssertEqual(m.visible, [.bar])
        m.apply(.backOnDesktop); m.apply(.settleElapsed)
        XCTAssertEqual(m.visible, [.window])
    }
    func testCoveredAndOtherDesktopBothMustClearForTheWindow() {
        var m = liveWindow()
        m.apply(.covered); m.apply(.movedToOtherDesktop); m.apply(.uncovered); m.apply(.settleElapsed)
        XCTAssertEqual(m.surface, .bar)
    }
    // R7
    func testTileHideGivesTheBarAtOnce() {
        var m = liveWindow()
        m.apply(.tileHidden)
        XCTAssertEqual(m.surface, .bar); XCTAssertEqual(m.visible, [.bar])
        m.apply(.tileShown)
        XCTAssertEqual(m.visible, [.window])
    }
    func testTileShownWhileCoveredStaysBar() {
        var m = liveWindow()
        m.apply(.tileHidden); m.apply(.covered); m.apply(.settleElapsed); m.apply(.tileShown); m.apply(.settleElapsed)
        XCTAssertEqual(m.surface, .bar)
    }
    // R8
    func testMinimiseAndRestore() {
        var m = liveWindow()
        m.apply(.minimised)
        XCTAssertEqual(m.surface, .bar); XCTAssertTrue(m.isMorphing)
        m.apply(.morphFinished)
        m.apply(.restored)
        XCTAssertEqual(m.surface, .window)
    }
    // R14: a real minimise (the window cannot shrink) still leaves the Bar, never nothing.
    func testARealMinimiseLeavesTheBarAndTheScreenMatchesIt() {
        var m = liveWindow()
        m.apply(.minimised)
        m.apply(.morphFinished)
        XCTAssertEqual(m.visible, [.bar])
        XCTAssertTrue(m.screenMatches([.bar]))
        XCTAssertFalse(m.screenMatches([]))
        // Nothing on screen, which is what a minimise with no Bar built leaves, does not match.
        XCTAssertFalse(m.screenMatches(Set<M.Surface>()))
    }
    // R9
    func testCloseQuestionLeavesTheSurface() {
        var m = liveWindow()
        m.apply(.closeRequested)
        XCTAssertTrue(m.closePromptUp); XCTAssertEqual(m.visible, [.window])
        m.apply(.closeCancel)
        XCTAssertFalse(m.closePromptUp); XCTAssertEqual(m.visible, [.window])
    }
    func testCloseAnswers() {
        var a = liveWindow(); a.apply(.closeRequested); a.apply(.closeEnd)
        XCTAssertEqual(a, M())
        var b = liveWindow(); b.apply(.closeRequested); b.apply(.closeLeave)
        XCTAssertEqual(b, M())
        var c = liveWindow(); c.apply(.closeRequested); c.apply(.closeShrink)
        XCTAssertEqual(c.surface, .bar); XCTAssertFalse(c.closePromptUp)
    }
    func testWindowClosedByCodeLeavesTheBarWithoutAMorph() {
        var m = liveWindow()
        m.apply(.windowClosedByCode)
        XCTAssertEqual(m.visible, [.bar]); XCTAssertFalse(m.isMorphing)
        m.apply(.expand); XCTAssertEqual(m.surface, .window)
    }
    // R10
    func testReopenGoesToTheWindowWhenOnlyCoveredOrElsewhere() {
        for e in [M.Event.covered, .movedToOtherDesktop, .minimised] {
            var m = liveWindow()
            m.apply(e); m.apply(.settleElapsed); m.apply(.morphFinished)
            XCTAssertEqual(m.surface, .bar, "\(e)")
            XCTAssertEqual(m.reopenTarget, .window, "\(e)")
        }
    }
    func testReopenGoesToTheBarWhenThePersonChoseIt() {
        let chosen: [[M.Event]] = [[.collapse], [.toggle], [.closeRequested, .closeShrink], [.tileHidden]]
        for events in chosen {
            var m = liveWindow()
            for e in events { m.apply(e) }
            XCTAssertEqual(m.reopenTarget, .bar, "\(events)")
        }
        var barStart = model(.startBegan, .wentLiveOnBar, .morphFinished)
        XCTAssertEqual(barStart.reopenTarget, .bar)
        barStart.apply(.covered)
        XCTAssertEqual(barStart.reopenTarget, .bar)
    }
    func testReopenBringsTheWindowForwardAndClearsWhatCoveredIt() {
        var m = liveWindow()
        m.apply(.covered); m.apply(.movedToOtherDesktop); m.apply(.settleElapsed)
        XCTAssertEqual(m.surface, .bar)
        m.apply(.reopen)
        XCTAssertEqual(m.surface, .window)
        XCTAssertTrue(m.windowIsUp)
        XCTAssertTrue(m.visible.contains(.window))
        var mini = liveWindow()
        mini.apply(.minimised); mini.apply(.morphFinished); mini.apply(.reopen)
        XCTAssertEqual(mini.surface, .window)
    }
    func testReopenAfterACodeCloseBringsTheWindowBack() {
        var m = liveWindow()
        m.apply(.windowClosedByCode)
        XCTAssertEqual(m.surface, .bar)
        XCTAssertEqual(m.reopenTarget, .window)
        m.apply(.reopen)
        XCTAssertEqual(m.surface, .window)
        // A collapse after the code close is the person's choice again.
        var n = liveWindow()
        n.apply(.windowClosedByCode); n.apply(.collapse)
        XCTAssertEqual(n.reopenTarget, .bar)
    }
    func testTheEnvironmentFlagsAreReadable() {
        var m = liveWindow()
        m.apply(.covered); m.apply(.movedToOtherDesktop); m.apply(.minimised)
        XCTAssertTrue(m.isCovered); XCTAssertTrue(m.onOtherDesktop); XCTAssertTrue(m.isMinimised)
        m.apply(.expand)
        XCTAssertFalse(m.isCovered); XCTAssertFalse(m.onOtherDesktop); XCTAssertFalse(m.isMinimised)
    }
    func testALayoutPassMayNotRaiseTheWindowOverAChosenBar() {
        XCTAssertTrue(M().layoutMayRaiseWindow)
        XCTAssertTrue(liveWindow().layoutMayRaiseWindow)
        var covered = liveWindow(); covered.apply(.covered); covered.apply(.settleElapsed)
        XCTAssertTrue(covered.layoutMayRaiseWindow)
        for events in [[M.Event.collapse], [.closeRequested, .closeShrink], [.tileHidden]] {
            var m = liveWindow()
            for e in events { m.apply(e) }
            XCTAssertFalse(m.layoutMayRaiseWindow, "\(events)")
        }
        XCTAssertFalse(model(.startBegan, .wentLiveOnBar).layoutMayRaiseWindow)
    }
    func testReopenOfTheBarChangesNothing() {
        var m = liveWindow()
        m.apply(.collapse); m.apply(.morphFinished)
        let before = m
        m.apply(.reopen)
        XCTAssertEqual(m, before)
        var idle = M(); idle.apply(.reopen)
        XCTAssertEqual(idle, M())
    }
    // R12
    func testScreenMatches() {
        var m = liveWindow()
        XCTAssertTrue(m.screenMatches([.window]))
        XCTAssertFalse(m.screenMatches([.bar]))
        XCTAssertFalse(m.screenMatches([.window, .bar]))
        XCTAssertFalse(m.screenMatches([]))
        m.apply(.covered)
        XCTAssertTrue(m.screenMatches([.window, .bar]))
        XCTAssertTrue(m.screenMatches([.window]))
        XCTAssertFalse(M().screenMatches([.bar]))
        XCTAssertTrue(M().screenMatches([]))
    }

    // R4: every reachable state, every event, every order.
    func testNeverZeroAndExactlyOneOutsideSettleOrMorph() {
        var seen: Set<M> = [M()]
        var queue = [M()]
        var edges = 0
        while let s = queue.popLast() {
            for e in M.Event.allCases {
                var n = s; n.apply(e); edges += 1
                if let live = n.surface {
                    XCTAssertFalse(n.visible.isEmpty, "zero after \(e) from \(s)")
                    XCTAssertTrue(n.visible.contains(live), "target not visible after \(e)")
                    if !n.isMorphing && !n.isSettling { XCTAssertEqual(n.visible, [live], "not one after \(e) from \(s)") }
                    XCTAssertNotNil(n.reopenTarget)
                    if n.reopenTarget == .window { XCTAssertTrue(n.visible.contains(.window) || n.surface == .bar) }
                    XCTAssertTrue(n.screenMatches(n.visible))
                } else {
                    XCTAssertTrue(n.visible.isEmpty); XCTAssertNil(n.reopenTarget); XCTAssertFalse(n.isMorphing)
                    XCTAssertFalse(n.closePromptUp)
                }
                if seen.insert(n).inserted { queue.append(n) }
            }
        }
        XCTAssertGreaterThan(seen.count, 30)
        XCTAssertGreaterThan(edges, 500)
    }
    /// Settled states (no morph, no settle) with the window held down by any reason show the Bar; otherwise the Window.
    func testSettledAnswerFollowsTheReasons() {
        var seen: Set<M> = [M()]
        var queue = [M()]
        while let s = queue.popLast() {
            for e in M.Event.allCases {
                var n = s; n.apply(e)
                if seen.insert(n).inserted { queue.append(n) }
            }
        }
        for s in seen where s.isLive {
            var settled = s; settled.apply(.morphFinished); settled.apply(.settleElapsed)
            XCTAssertEqual(settled.visible.count, 1)
            XCTAssertEqual(settled.surface, settled.windowIsUp ? .window : .bar)
        }
    }

    // MARK: Share Nothing (studio-recording R11.2)

    private func liveNothing(onBar: Bool = false) -> M {
        var m = M()
        m.apply(.startBegan)
        m.apply(onBar ? .wentLiveOnBar : .wentLiveOnWindow, sharesNothing: true)
        m.apply(.morphFinished, sharesNothing: true); m.apply(.settleElapsed, sharesNothing: true)
        return m
    }

    func testGoingLiveOnNothingOpensTheWindowEvenFromTheBarEvent() {
        XCTAssertEqual(liveNothing(onBar: true).surface, .window)
        XCTAssertEqual(liveNothing().surface, .window)
        XCTAssertTrue(M.windowWantedAtStart(layoutPlacesMeeting: false, sharesNothing: true))
        XCTAssertFalse(M.windowWantedAtStart(layoutPlacesMeeting: false, sharesNothing: false))
        XCTAssertTrue(M.windowWantedAtStart(layoutPlacesMeeting: true, sharesNothing: false))
    }

    func testNothingRefusesEveryWayDownToTheBar() {
        for e: M.Event in [.collapse, .windowClosedByCode, .tileHidden, .minimised, .toggle] {
            var m = liveNothing()
            m.apply(e, sharesNothing: true)
            XCTAssertEqual(m.surface, .window, "\(e)")
            XCTAssertEqual(m.visible, [.window], "\(e)")
        }
        // The same events with a real share still collapse (today's rule).
        for e: M.Event in [.collapse, .windowClosedByCode, .tileHidden, .minimised] {
            var m = liveWindow(); m.apply(e)
            XCTAssertEqual(m.surface, .bar, "\(e)")
        }
    }

    func testNothingNeverLeavesNoSurface() {
        for onBar in [false, true] {
            for e in M.Event.allCases where ![.sessionEnded, .closeEnd, .closeLeave, .startBegan].contains(e) {
                var m = liveNothing(onBar: onBar)
                m.apply(e, sharesNothing: true)
                XCTAssertNotNil(m.surface, "\(e)")
                XCTAssertFalse(m.visible.isEmpty, "\(e)")
            }
        }
    }

    // MARK: The person closes the window, whatever the share (studio-recording R18.9)

    // Spec: studio-recording R18.9
    func testClosingTheWindowOnNothingBringsTheBar() {
        var m = liveNothing()
        m.apply(.windowClosedByPerson, sharesNothing: true)
        XCTAssertEqual(m.surface, .bar)
        XCTAssertTrue(m.visible.contains(.bar))
    }

    // Spec: studio-recording R18.9
    func testTheCloseSheetsShrinkWorksOnNothing() {
        var m = liveNothing()
        m.apply(.closeRequested, sharesNothing: true)
        m.apply(.closeShrink, sharesNothing: true)
        XCTAssertEqual(m.surface, .bar)
        XCTAssertFalse(m.closePromptUp)
    }

    // Spec: studio-recording R18.9
    func testReopeningAfterAPersonCloseOnNothingBringsTheWindowBack() {
        var m = liveNothing()
        m.apply(.windowClosedByPerson, sharesNothing: true)
        XCTAssertEqual(m.reopenTarget, .window)
        m.apply(.expand, sharesNothing: true)
        XCTAssertEqual(m.surface, .window)
    }

    // Spec: studio-recording R18.9
    func testAPersonCloseWithARealShareIsTheSameAsBefore() {
        var m = liveWindow(); m.apply(.windowClosedByPerson)
        XCTAssertEqual(m.surface, .bar)
    }

    // Spec: layouts-builder R45.9
    func testCoveringTheWindowIsNotLeavingIt() {
        var m = liveWindow()
        XCTAssertTrue(m.windowInUse)
        m.apply(.covered); m.apply(.settleElapsed)
        XCTAssertEqual(m.surface, .bar, "the controls stay in reach")
        XCTAssertTrue(m.windowInUse, "but nothing else is rearranged for it")
        m.apply(.uncovered); m.apply(.settleElapsed)
        XCTAssertTrue(m.windowInUse)
        m.apply(.movedToOtherDesktop)
        XCTAssertTrue(m.windowInUse)
        m.apply(.backOnDesktop)
        m.apply(.collapseByPerson)
        XCTAssertFalse(m.windowInUse)
        m.apply(.expand)
        XCTAssertTrue(m.windowInUse)
        m.apply(.sessionEnded)
        XCTAssertFalse(m.windowInUse)
    }
}
