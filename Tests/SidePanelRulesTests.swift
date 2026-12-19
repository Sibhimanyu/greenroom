import XCTest

/// Spec: docs/specs/side-panels.md (R1 to R9).
final class SidePanelRulesTests: XCTestCase {
    private typealias R = SidePanelRules
    private typealias Where = SidePanelRules.Where
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    // R1: the Meeting window opens every panel as its side panel.
    func testTheMeetingWindowOpensEveryPanelAsTheSidePanel() {
        for panel in MeetingSidePanel.allCases {
            XCTAssertEqual(R.open(panel, from: .meetingWindow, at: Where()), .showSide(panel))
            XCTAssertEqual(R.toggle(panel, from: .meetingWindow, at: Where()), .showSide(panel))
            XCTAssertEqual(R.toggle(panel, from: .meetingWindow, at: Where(side: panel)), .closeSide)
        }
    }

    // R2: the Bar opens them as floating panels.
    func testTheBarOpensEveryPanelAsAFloatingOne() {
        for panel in MeetingSidePanel.allCases {
            XCTAssertEqual(R.open(panel, from: .bar, at: Where()), .showFloating(panel))
            XCTAssertEqual(R.toggle(panel, from: .bar, at: Where()), .showFloating(panel))
            XCTAssertEqual(R.toggle(panel, from: .bar, at: Where(floating: [panel])), .closeFloating(panel))
        }
    }

    // R5: a popped-out panel is brought forward, never opened twice, from either place.
    func testAPoppedOutPanelIsBroughtForwardNotDuplicated() {
        let state = Where(side: .people, poppedOut: [.chat])
        for source in [R.Source.meetingWindow, .bar] {
            XCTAssertEqual(R.open(.chat, from: source, at: state), .bringForward(.chat))
            XCTAssertEqual(R.toggle(.chat, from: source, at: state), .bringForward(.chat), "a toggle never closes someone's window")
        }
        XCTAssertEqual(R.toggle(.shots, from: .meetingWindow, at: state), .showSide(.shots))
    }

    // R4: popping out moves the panel; the other side panel is untouched, and one side panel at a time.
    func testPoppingOutClosesTheSideAndKeepsTheOthersWindows() {
        let out = R.popOut(.chat, from: Where(side: .chat, poppedOut: [.shots]))
        XCTAssertNil(out.side)
        XCTAssertEqual(out.poppedOut, [.chat, .shots])
    }

    func testPoppingOutAPanelThatIsNotTheSideOneChangesNothing() {
        let state = Where(side: .people)
        XCTAssertEqual(R.popOut(.chat, from: state), state)
    }

    // R6: Back to the side docks it, replacing whatever side panel is showing.
    func testDockingReplacesTheSidePanelAndEndsThePopOut() {
        let out = R.docked(.chat, from: Where(side: .people, poppedOut: [.chat, .shots]))
        XCTAssertEqual(out.side, .chat)
        XCTAssertEqual(out.poppedOut, [.shots])
    }

    // R7: closing the Meeting window keeps pop-outs and remembers the docked panel for the next open.
    func testClosingTheWindowKeepsPopOutsAndRemembersTheSidePanel() {
        let closed = R.windowClosed(from: Where(side: .shots, poppedOut: [.chat]))
        XCTAssertNil(closed.side)
        XCTAssertEqual(closed.poppedOut, [.chat])
        XCTAssertEqual(closed.remembered, .shots)
        let reopened = R.windowReopened(from: closed)
        XCTAssertEqual(reopened.side, .shots)
        XCTAssertNil(reopened.remembered)
    }

    func testReopeningNeverReplacesAChoiceOrDuplicatesAPopOut() {
        var chosen = Where(side: .people); chosen.remembered = .shots
        XCTAssertEqual(R.windowReopened(from: chosen).side, .people)
        var out = Where(poppedOut: [.shots]); out.remembered = .shots
        XCTAssertNil(R.windowReopened(from: out).side, "Studio is in its own window already")
        XCTAssertNil(R.windowReopened(from: Where()).side)
    }

    func testClosingTheWindowWithNothingDockedKeepsAnEarlierMemory() {
        var state = Where(); state.remembered = .chat
        XCTAssertEqual(R.windowClosed(from: state).remembered, .chat)
    }

    // R8: when the meeting ends, popped-out panels close, except Notes (which saves itself first).
    func testWhenTheMeetingEndsOnlyNotesIsLeftToItsOwnSave() {
        XCTAssertEqual(MeetingSidePanel.allCases.filter(R.closesWhenMeetingEnds), [.chat, .people, .shots])
    }

    // R3: titles and the pop-out wording.
    func testTitles() {
        XCTAssertEqual(R.title(.chat, people: 4), "Chat")
        XCTAssertEqual(R.title(.people, people: 4), "Participants (4)")
        XCTAssertEqual(R.title(.shots, people: 4), "Recording")
        XCTAssertEqual(R.title(.notes, people: 4), "Feedback")
        XCTAssertEqual(R.windowTitle(.people), "Participants")
        XCTAssertEqual(R.windowTitle(.shots), "Recording")
        XCTAssertEqual(R.popOutLabel, "Pop out")
        XCTAssertEqual(R.backLabel, "Back to the side")
    }

    // R4: the window's size and place.
    func testAFreshWindowOpensBesideTheMeetingWindowOnItsScreen() {
        let meeting = CGRect(x: 1500, y: 100, width: 1200, height: 800)
        let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let frame = R.popOutFrame(.chat, remembered: nil, meeting: meeting, areas: [screen, second], cascade: 0)
        XCTAssertTrue(second.contains(frame))
        XCTAssertEqual(frame.size, R.defaultSize(.chat))
    }

    func testARememberedFrameIsKeptWhenStillOnAScreen() {
        let kept = CGRect(x: 200, y: 200, width: 500, height: 600)
        XCTAssertEqual(R.popOutFrame(.chat, remembered: kept, meeting: nil, areas: [screen], cascade: 0), kept)
    }

    func testARememberedFrameOnAMissingScreenIsReplaced() {
        let gone = CGRect(x: 4000, y: 200, width: 500, height: 600)
        let frame = R.popOutFrame(.chat, remembered: gone, meeting: nil, areas: [screen], cascade: 0)
        XCTAssertTrue(screen.contains(frame))
    }

    func testASmallScreenCapsTheWindowAndNeverGoesBelowItsMinimum() {
        let small = CGRect(x: 0, y: 0, width: 800, height: 500)
        let frame = R.popOutFrame(.shots, remembered: nil, meeting: small, areas: [small], cascade: 0)
        XCTAssertTrue(small.contains(frame))
        XCTAssertLessThanOrEqual(frame.height, small.height)
        let min = R.minSize(.shots)
        XCTAssertGreaterThanOrEqual(R.clamped(CGSize(width: 10, height: 10), for: .shots).width, min.width)
    }

    func testEachNextWindowIsOffsetSoTheyDoNotStackExactly() {
        let a = R.popOutFrame(.chat, remembered: nil, meeting: screen, areas: [screen], cascade: 0)
        let b = R.popOutFrame(.people, remembered: nil, meeting: screen, areas: [screen], cascade: 1)
        XCTAssertNotEqual(a.origin, b.origin)
    }

    func testEveryPanelHasASaneMinimumUnderItsDefault() {
        for panel in MeetingSidePanel.allCases {
            XCTAssertLessThanOrEqual(R.minSize(panel).width, R.defaultSize(panel).width)
            XCTAssertLessThanOrEqual(R.minSize(panel).height, R.defaultSize(panel).height)
        }
    }

    // R10: Notes in the Meeting window is a panel, so the floating notes bar steps away.
    func testNotesBarIsShownOnlyWhenNotesIsNotInAPanel() {
        XCTAssertTrue(R.notesBarShows(wanted: true, inPanel: false))
        XCTAssertFalse(R.notesBarShows(wanted: true, inPanel: true))
        XCTAssertFalse(R.notesBarShows(wanted: false, inPanel: false))
    }

    // Spec: studio-recording R100.3
    func testNotesAreOpenInTheFloatingBarOrInAPanel() {
        XCTAssertFalse(SidePanelRules.notesOpen(barWanted: false, inPanel: false))
        XCTAssertTrue(SidePanelRules.notesOpen(barWanted: true, inPanel: false))
        XCTAssertTrue(SidePanelRules.notesOpen(barWanted: false, inPanel: true))
        XCTAssertTrue(SidePanelRules.notesOpen(barWanted: true, inPanel: true))
    }
}
