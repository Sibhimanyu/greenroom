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
        XCTAssertEqual(table.count, CameraState.allCases.count * 2 - 1, "every state, stopped and not; Off with video on is its own test (R114.2)")
        for c in table {
            let what = "\(c.state.name), stopped \(c.stopped)"
            let cell = R.cell(state: c.state, videoStopped: c.stopped)
            XCTAssertEqual(cell.symbol, c.symbol, "icon, \(what)")
            XCTAssertEqual(cell.symbolBadge, c.badge, "badge, \(what)")
            XCTAssertEqual(cell.tint, c.tint, "tint, \(what)")
            XCTAssertEqual(cell.on, c.lit, "lit, \(what)")
            XCTAssertEqual(R.caption(videoStopped: c.stopped), c.caption, "toolbar caption, \(what)")
            XCTAssertEqual(R.press(videoStopped: c.stopped), c.press, "click, \(what)")
            let row = R.menuRow(videoStopped: c.stopped) {}
            XCTAssertEqual(row.map(\.kind), [.separator, .item], "a divider, then the row, \(what)")
            XCTAssertEqual(row.last?.title, c.menuRow, "menu row, \(what)")
            XCTAssertFalse(cell.help.localizedCaseInsensitiveContains("class"), what)
            XCTAssertFalse(cell.spoken.localizedCaseInsensitiveContains("class"), what)
            if c.stopped {
                XCTAssertTrue(cell.help.contains("Video stopped") && cell.spoken.contains("Video stopped"), what)
                XCTAssertTrue(cell.help.contains("start video"), "the help says what a click does, \(what)")
            } else {
                XCTAssertEqual(cell, MeetingBarModel.cameraStateCell(c.state), "not stopped, the camera state's own cell")
            }
        }
    }

    // Spec: studio-recording R30.1, R114.2. Camera Off with no video on is "video stopped": the surfaces are handed
    // `videoIsStopped`, which counts it, so the button, the caption, the menu row and the menu bar all say the same thing.
    func testCameraOffWithNoVideoReadsAsStoppedEverywhere() {
        let noScreen = ShareDeliveryRules.State(delivery: .asShare, session: .meeting, sharesNothing: false, cameraOff: true, inMeeting: true)
        let stopped = R.videoIsStopped(zoomStopped: false, inMeeting: true, state: noScreen)
        XCTAssertTrue(stopped, "as a share, camera Off is video off")
        let cell = R.cell(state: .off, videoStopped: stopped)
        XCTAssertEqual(cell.tint, .stopped, "Zoom's red for video that is off")
        XCTAssertEqual(R.caption(videoStopped: stopped), "Start video")
        XCTAssertEqual(R.menuRow(videoStopped: stopped) {}.last?.title, "Start video", "the menu says what the button says")
        XCTAssertEqual(R.menuBarTitle(videoStopped: stopped), "Start Video")
        XCTAssertNotEqual(R.cell(state: .everyoneAndMe, videoStopped: false).tint, .stopped)
    }

    // Spec: studio-recording R114.2: In my video with a screen shared, camera Off keeps the video, and the screen, on air.
    func testCameraOffWithTheScreenInTheVideoIsStillVideoOn() {
        var s = ShareDeliveryRules.State(delivery: .inMyVideo, session: .meeting, sharesNothing: false, cameraOff: true, inMeeting: true)
        XCTAssertFalse(R.videoIsStopped(zoomStopped: false, inMeeting: true, state: s))
        XCTAssertNil(R.requestToMatch(videoWanted: ShareDeliveryRules.zoomVideoShouldBeOn(s), videoStopped: false), "Zoom's video stays on")
        let on = R.cell(state: .off, videoStopped: false)
        XCTAssertNotEqual(on.tint, .stopped, "the button does not claim the video is stopped")
        XCTAssertEqual(R.caption(videoStopped: false), "Stop video")
        XCTAssertEqual(R.menuRow(videoStopped: false) {}.last?.title, "Stop video")
        // Stop sharing: nothing of yours is left in the video, so it stops.
        s.sharesNothing = true
        XCTAssertTrue(R.videoIsStopped(zoomStopped: false, inMeeting: true, state: s))
        XCTAssertEqual(R.requestToMatch(videoWanted: ShareDeliveryRules.zoomVideoShouldBeOn(s), videoStopped: false), .stop)
        // Before a meeting only Zoom's own flag counts (Home's chip keeps its camera wording).
        XCTAssertFalse(R.videoIsStopped(zoomStopped: false, inMeeting: false, state: s))
    }

    // Spec: studio-recording R114.2: Only me (an old saved state) is out of the meeting's picture, so Zoom's video follows.
    func testOnlyMeStopsZoomsVideoLikeOff() {
        let only = CameraState.onlyMe
        let s = ShareDeliveryRules.State(delivery: .asShare, session: .meeting, sharesNothing: true, cameraOff: only.noCamera, inMeeting: true)
        XCTAssertEqual(R.requestToMatch(videoWanted: ShareDeliveryRules.zoomVideoShouldBeOn(s), videoStopped: false), .stop)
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

    // Spec: studio-recording R30.1, R114.2. What Zoom's video should be and what it is are kept in step, one way or the other.
    func testRequestToMatchKeepsZoomsVideoInStepWithTheRule() {
        XCTAssertEqual(R.requestToMatch(videoWanted: false, videoStopped: false), .stop, "off stops Zoom's video")
        XCTAssertEqual(R.requestToMatch(videoWanted: true, videoStopped: true), .start, "on starts it again")
        XCTAssertNil(R.requestToMatch(videoWanted: false, videoStopped: true))
        XCTAssertNil(R.requestToMatch(videoWanted: true, videoStopped: false))
    }

    private func delivery(_ d: ShareDelivery, sharing: Bool, cameraOff: Bool) -> ShareDeliveryRules.State {
        ShareDeliveryRules.State(delivery: d, session: .meeting, sharesNothing: !sharing, cameraOff: cameraOff, inMeeting: true)
    }

    // Spec: studio-recording R30.1, R114.2. A co-host's stop or start moves the camera, unless the video carries the screen without it.
    func testZoomsOwnWordMovesTheCameraOnlyWhereTheCameraDecidesTheVideo() {
        let asShare = delivery(.asShare, sharing: true, cameraOff: false)
        XCTAssertEqual(R.cameraFollowing(videoStopped: true, state: asShare), .turnOff, "a co-host stop moves the camera")
        XCTAssertEqual(R.cameraFollowing(videoStopped: false, state: delivery(.asShare, sharing: true, cameraOff: true)), .turnOn)
        XCTAssertNil(R.cameraFollowing(videoStopped: true, state: delivery(.asShare, sharing: true, cameraOff: true)))
        XCTAssertNil(R.cameraFollowing(videoStopped: false, state: asShare))
        // In my video with the screen: the camera is not what the video lives on.
        XCTAssertNil(R.cameraFollowing(videoStopped: true, state: delivery(.inMyVideo, sharing: true, cameraOff: false)), "a host stop leaves the camera alone")
        XCTAssertNil(R.cameraFollowing(videoStopped: false, state: delivery(.inMyVideo, sharing: true, cameraOff: true)),
                     "starting the video for the screen must not turn the camera on")
        XCTAssertEqual(R.cameraFollowing(videoStopped: false, state: delivery(.inMyVideo, sharing: false, cameraOff: true)), .turnOn)
    }

    // Spec: studio-recording R114.2: Start video turns the camera back on only where that is what makes the video.
    func testStartVideoTurnsTheCameraOnOnlyWhereItsOffnessKeptTheVideoOff() {
        XCTAssertTrue(R.startTurnsCameraOn(state: delivery(.asShare, sharing: true, cameraOff: true)))
        XCTAssertFalse(R.startTurnsCameraOn(state: delivery(.inMyVideo, sharing: true, cameraOff: true)))
        XCTAssertFalse(R.startTurnsCameraOn(state: delivery(.asShare, sharing: true, cameraOff: false)))
    }

    // Spec: studio-recording R30.1, R114.2. A video that should be off joins off; the old auto-start never undoes it.
    func testAtJoinAVideoThatShouldBeOffStopsAndNeverStarts() {
        XCTAssertEqual(R.joinAction(status: .on, videoWanted: false, ownerStoppedThisMeeting: false, alreadyTried: false), .stop)
        XCTAssertEqual(R.joinAction(status: .on, videoWanted: false, ownerStoppedThisMeeting: false, alreadyTried: true), .none)
        for status in [OwnVideoStatus.off, .stoppedByHost, .unknown] {
            XCTAssertEqual(R.joinAction(status: status, videoWanted: false, ownerStoppedThisMeeting: false, alreadyTried: false), .none, "\(status)")
        }
        XCTAssertEqual(R.joinAction(status: .off, videoWanted: true, ownerStoppedThisMeeting: false, alreadyTried: false), .start)
        XCTAssertEqual(R.joinAction(status: .off, videoWanted: true, ownerStoppedThisMeeting: true, alreadyTried: false), .none)
        XCTAssertEqual(R.joinAction(status: .on, videoWanted: true, ownerStoppedThisMeeting: false, alreadyTried: false), .none)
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
