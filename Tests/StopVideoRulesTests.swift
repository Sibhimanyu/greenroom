//
//  StopVideoRulesTests.swift
//  GreenroomTests
//
//  R49 Stop video (owner, 2026-11-26, option A): Zoom's own video mute for the owner, apart from the
//  four camera states. One table: every camera state x video stopped, and what the one camera button
//  shows, says and does in each cell.
//
import XCTest

final class StopVideoRulesTests: XCTestCase {
    private typealias R = StopVideoRules

    private struct Cell {
        let state: CameraState
        let stopped: Bool
        let symbol: String
        let badge: String?
        let tint: VisibilitySymbol.Tint
        let lit: Bool
        let caption: String
        let press: CameraButtonPress
        let menuRow: String
    }

    /// lastOn is Everyone & me and a whole screen is shared (Off allowed).
    private let table: [Cell] = [
        Cell(state: .everyoneAndMe, stopped: false, symbol: "video.fill", badge: nil, tint: .primary, lit: false,
             caption: "Stop video", press: .stopVideo, menuRow: "Stop video"),
        Cell(state: .onlyEveryone, stopped: false, symbol: "video.fill", badge: nil, tint: .primary, lit: true,
             caption: "Stop video", press: .stopVideo, menuRow: "Stop video"),
        Cell(state: .onlyMe, stopped: false, symbol: "video.fill", badge: "eye.slash", tint: .primary, lit: true,
             caption: "Stop video", press: .stopVideo, menuRow: "Stop video"),
        Cell(state: .off, stopped: false, symbol: "video.slash.fill", badge: nil, tint: .stopped, lit: false,
             caption: "Start video", press: .startVideo, menuRow: "Stop video"),
        Cell(state: .everyoneAndMe, stopped: true, symbol: "video.slash.fill", badge: nil, tint: .stopped, lit: false,
             caption: "Start video", press: .startVideo, menuRow: "Start video"),
        Cell(state: .onlyEveryone, stopped: true, symbol: "video.slash.fill", badge: nil, tint: .stopped, lit: false,
             caption: "Start video", press: .startVideo, menuRow: "Start video"),
        Cell(state: .onlyMe, stopped: true, symbol: "video.slash.fill", badge: nil, tint: .stopped, lit: false,
             caption: "Start video", press: .startVideo, menuRow: "Start video"),
        Cell(state: .off, stopped: true, symbol: "video.slash.fill", badge: nil, tint: .stopped, lit: false,
             caption: "Start video", press: .startVideo, menuRow: "Start video"),
    ]

    func testEveryCellOfStateTimesVideoStopped() {
        XCTAssertEqual(table.count, CameraState.allCases.count * 2, "every state, stopped and not")
        for c in table {
            let what = "\(c.state.name), stopped \(c.stopped)"
            let cell = R.cell(state: c.state, videoStopped: c.stopped)
            XCTAssertEqual(cell.symbol, c.symbol, "icon, \(what)")
            XCTAssertEqual(cell.symbolBadge, c.badge, "badge, \(what)")
            XCTAssertEqual(cell.tint, c.tint, "tint, \(what)")
            XCTAssertEqual(cell.on, c.lit, "lit, \(what)")
            XCTAssertEqual(R.caption(state: c.state, videoStopped: c.stopped), c.caption, "toolbar caption, \(what)")
            XCTAssertEqual(R.press(videoStopped: c.stopped || c.state == .off), c.press, "click, \(what)")
            let row = R.menuRow(videoStopped: c.stopped) {}
            XCTAssertEqual(row.map(\.kind), [.separator, .item], "a divider, then the row, \(what)")
            XCTAssertEqual(row.last?.title, c.menuRow, "menu row, \(what)")
            XCTAssertFalse(cell.help.localizedCaseInsensitiveContains("class"), what)
            XCTAssertFalse(cell.spoken.localizedCaseInsensitiveContains("class"), what)
            if c.stopped {
                XCTAssertTrue(cell.help.contains("Video stopped") && cell.spoken.contains("Video stopped"), what)
                XCTAssertTrue(cell.help.contains("start video"), "the help says what a click does, \(what)")
            } else if c.state != .off {
                XCTAssertEqual(cell, MeetingBarModel.cameraStateCell(c.state), "not stopped, the camera state's own cell")
            }
        }
    }

    // Spec: studio-recording R30.1. Camera Off is Zoom's video off, so Off wears the same red mark as Stop video:
    // there is nothing left that sends an "off card" and reads differently from a stopped video.
    func testOffAndStoppedAreTheSameThing() {
        let off = R.cell(state: .off, videoStopped: false), stopped = R.cell(state: .off, videoStopped: true)
        XCTAssertEqual(off.symbol, stopped.symbol)
        XCTAssertEqual(off.tint, stopped.tint)
        XCTAssertEqual(stopped.tint, .stopped, "Zoom's red for video that is off")
        XCTAssertEqual(R.caption(state: .off, videoStopped: false), "Start video")
        XCTAssertNotEqual(R.cell(state: .everyoneAndMe, videoStopped: false).tint, .stopped)
    }

    // The menu row's words: a one-line note, and never "class".
    func testTheMenuRowSaysWhatStopVideoDoes() {
        let stop = R.menuRow(videoStopped: false) {}.last!, start = R.menuRow(videoStopped: true) {}.last!
        XCTAssertEqual(stop.note, "Everyone sees your name. A screen share, if you have one, keeps going.")
        XCTAssertNotNil(start.note)
        var ran = 0
        R.menuRow(videoStopped: false) { ran += 1 }.last?.action?()
        XCTAssertEqual(ran, 1)
        for e in [stop, start] { XCTAssertFalse((e.title + (e.note ?? "")).localizedCaseInsensitiveContains("class")) }
    }

    // Spec: studio-recording R30.1. The click is Zoom's real video on or off, always.
    func testTheClickIsAlwaysZoomsVideoOnOrOff() {
        XCTAssertEqual(R.press(videoStopped: false), .stopVideo)
        XCTAssertEqual(R.press(videoStopped: true), .startVideo)
    }

    // Spec: studio-recording R30.1. Camera Off and Zoom's video are kept in step, one way or the other.
    func testRequestToMatchKeepsZoomsVideoInStepWithTheCamera() {
        XCTAssertEqual(R.requestToMatch(cameraOff: true, videoStopped: false), .stop, "Off stops Zoom's video")
        XCTAssertEqual(R.requestToMatch(cameraOff: false, videoStopped: true), .start, "On starts it again")
        XCTAssertNil(R.requestToMatch(cameraOff: true, videoStopped: true))
        XCTAssertNil(R.requestToMatch(cameraOff: false, videoStopped: false))
        XCTAssertEqual(R.cameraFollowing(videoStopped: true, cameraOff: false), .turnOff, "a co-host stop moves the camera")
        XCTAssertEqual(R.cameraFollowing(videoStopped: false, cameraOff: true), .turnOn)
        XCTAssertNil(R.cameraFollowing(videoStopped: true, cameraOff: true))
        XCTAssertNil(R.cameraFollowing(videoStopped: false, cameraOff: false))
    }

    // Spec: studio-recording R30.1. A camera that is Off joins with video off; the old auto-start never undoes it.
    func testAtJoinACameraThatIsOffStopsVideoAndNeverStartsIt() {
        XCTAssertEqual(R.joinAction(status: .on, cameraOff: true, ownerStoppedThisMeeting: false, alreadyTried: false), .stop)
        XCTAssertEqual(R.joinAction(status: .on, cameraOff: true, ownerStoppedThisMeeting: false, alreadyTried: true), .none)
        for status in [OwnVideoStatus.off, .stoppedByHost, .unknown] {
            XCTAssertEqual(R.joinAction(status: status, cameraOff: true, ownerStoppedThisMeeting: false, alreadyTried: false), .none, "\(status)")
        }
        XCTAssertEqual(R.joinAction(status: .off, cameraOff: false, ownerStoppedThisMeeting: false, alreadyTried: false), .start)
        XCTAssertEqual(R.joinAction(status: .off, cameraOff: false, ownerStoppedThisMeeting: true, alreadyTried: false), .none)
        XCTAssertEqual(R.joinAction(status: .on, cameraOff: false, ownerStoppedThisMeeting: false, alreadyTried: false), .none)
    }

    // Zoom's word is the truth: its callback, a co-host's stop included. An unknown status changes nothing.
    func testZoomsVideoStatusIsTheTruth() {
        for was in [false, true] {
            XCTAssertFalse(R.videoStopped(after: OwnVideoStatus.on, was: was))
            XCTAssertTrue(R.videoStopped(after: OwnVideoStatus.off, was: was))
            XCTAssertTrue(R.videoStopped(after: OwnVideoStatus.stoppedByHost, was: was))
            XCTAssertEqual(R.videoStopped(after: OwnVideoStatus.unknown, was: was), was)
        }
    }

    // A layout switch or Snap Back never starts the video. Start begins with video on; the end clears it.
    func testOnlyStartAndTheEndClearIt() {
        XCTAssertTrue(R.videoStopped(after: CameraStateSession.Moment.layoutSwitch, was: true))
        XCTAssertTrue(R.videoStopped(after: CameraStateSession.Moment.snapBack, was: true))
        XCTAssertFalse(R.videoStopped(after: CameraStateSession.Moment.start, was: true))
        XCTAssertFalse(R.videoStopped(after: CameraStateSession.Moment.end, was: true))
        for m: CameraStateSession.Moment in [.start, .snapBack, .end, .layoutSwitch] {
            XCTAssertFalse(R.videoStopped(after: m, was: false), "nothing stops the video by itself")
        }
    }

    // R49: the shortcut does what the menu row does; its toast says the outcome, quietly outside a meeting.
    func testTheShortcutsToast() {
        typealias T = StopVideoRules.ShortcutToast
        XCTAssertEqual(R.shortcutToast(.asked(.stop, accepted: true)), T(title: "Video stopped", style: .done))
        XCTAssertEqual(R.shortcutToast(.asked(.start, accepted: true)), T(title: "Video on", style: .done))
        XCTAssertEqual(R.shortcutToast(.asked(.stop, accepted: false)),
                       T(title: "Stop video: Zoom refused. Nothing changed.", style: .refused))
        XCTAssertEqual(R.shortcutToast(.asked(.start, accepted: false)),
                       T(title: "Start video: Zoom refused. Nothing changed.", style: .refused))
        let outside = R.shortcutToast(.notInMeeting)
        XCTAssertEqual(outside.style, .quiet)
        XCTAssertFalse(outside.title.localizedCaseInsensitiveContains("class"))
        XCTAssertTrue(outside.title.contains("meeting"), outside.title)
    }

    // R49: the menu-bar item's words, in menu-bar title case.
    func testTheMenuBarTitles() {
        XCTAssertEqual(R.menuBarTitle(videoStopped: false), "Stop Video")
        XCTAssertEqual(R.menuBarTitle(videoStopped: true), "Start Video")
    }

    // What asking Zoom means: Stop asks for video off, Start for on; a refusal leaves the UI as it was.
    func testARefusalLeavesTheStateAndLogsALine() {
        XCTAssertEqual(R.request(videoStopped: false), .stop)
        XCTAssertEqual(R.request(videoStopped: true), .start)
        XCTAssertNil(R.refusalLine(.stop, accepted: true))
        XCTAssertEqual(R.refusalLine(.stop, accepted: false), "Stop video: Zoom refused. Nothing changed.")
        XCTAssertEqual(R.refusalLine(.start, accepted: false), "Start video: Zoom refused. Nothing changed.")
    }

    // MARK: R49.13 Zoom starts the meeting with the owner's video off

    func testAutoStartWhenZoomJoinsWithVideoOff() {
        XCTAssertTrue(R.shouldAutoStart(atJoin: .off, ownerStoppedThisMeeting: false, alreadyTried: false))
    }

    func testNoAutoStartWhenVideoIsOnUnknownOrHostStopped() {
        XCTAssertFalse(R.shouldAutoStart(atJoin: .on, ownerStoppedThisMeeting: false, alreadyTried: false))
        XCTAssertFalse(R.shouldAutoStart(atJoin: .unknown, ownerStoppedThisMeeting: false, alreadyTried: false))
        XCTAssertFalse(R.shouldAutoStart(atJoin: .stoppedByHost, ownerStoppedThisMeeting: false, alreadyTried: false))
    }

    func testNeverUndoesTheOwnersStopAndNeverTriesTwice() {
        XCTAssertFalse(R.shouldAutoStart(atJoin: .off, ownerStoppedThisMeeting: true, alreadyTried: false))
        XCTAssertFalse(R.shouldAutoStart(atJoin: .off, ownerStoppedThisMeeting: false, alreadyTried: true))
    }

    func testStatusFromZoomsIsVideoOn() {
        XCTAssertEqual(R.status(isVideoOn: true), .on)
        XCTAssertEqual(R.status(isVideoOn: false), .off)
    }

    func testRefusedAutoStartLogsOnePlainLine() {
        XCTAssertEqual(R.autoStartRefusedLine, "Zoom started the meeting with your video off and refused to start it. Video stopped; use Start video.")
    }
}
