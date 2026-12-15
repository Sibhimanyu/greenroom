import XCTest

/// Spec: studio-recording R114. One answer to "is my video on for the meeting", "am I sharing right now" and "what does the
/// meeting's video carry". Each rule's cases, and the surfaces fed the same state agreeing with each other.
final class OneAnswerVideoShareTests: XCTestCase {
    private typealias Rules = ShareDeliveryRules

    // MARK: OwnShareStatus

    private func status(nothing: Bool = false, _ delivery: ShareDelivery = .asShare,
                        _ channel: ChannelRules.ShareChannelState = .running, zoom: Bool = false) -> OwnShareStatus {
        OwnShareStatus.make(targetSharesNothing: nothing, delivery: delivery, channel: channel, zoomReportsOwnShare: zoom)
    }

    // Spec: studio-recording R114.3
    func testTheStatusForEveryWayAShareCanStand() {
        XCTAssertEqual(status(nothing: true, zoom: false), .none)
        XCTAssertEqual(status(nothing: true, zoom: true), .zoomDisplay)
        XCTAssertEqual(status(.asShare, .idle), .share, "chosen, the channel not up yet")
        XCTAssertEqual(status(.asShare, .running, zoom: true), .share)
        XCTAssertEqual(status(.inMyVideo, .idle), .inMyVideo)
        XCTAssertEqual(status(.asShare, .refused("ended")), .endedByZoom)
        XCTAssertEqual(status(.asShare, .refused("host-only")), .refused("host-only"))
        XCTAssertEqual(status(.asShare, .refused("ended"), zoom: true), .zoomDisplay, "a display shared through Zoom after the end")
    }

    // Spec: studio-recording R114.3 (audit: after Zoom refuses a share, switching to In my video left the menus saying
    // "Share again", Draw hidden and Stop Share doing nothing while the screen stayed in everyone's video)
    func testARefusalDoesNotFollowTheScreenIntoMyVideo() {
        let s = status(.inMyVideo, .refused("other-sharing"))
        XCTAssertEqual(s, .inMyVideo)
        XCTAssertTrue(s.isGreenroomShare)
        XCTAssertFalse(s.needsShareAgain)
        XCTAssertEqual(s.stopAction, .turnTargetOff)
    }

    // Spec: studio-recording R114.3 (audit: with In my video Zoom never reports a share)
    func testInMyVideoIsASharePerTheStatusWhateverZoomReports() {
        let s = status(.inMyVideo, .idle, zoom: false)
        XCTAssertTrue(s.meetingHasMyShare)
        XCTAssertTrue(s.screenIsChosen)
        XCTAssertEqual(s.stopAction, .turnTargetOff)
    }

    // Spec: studio-recording R114.3, R111: "my screen is on" derives from the status.
    func testAScreenIsChosenExactlyWhenTheStatusSaysSo() {
        XCTAssertTrue(status(.asShare, .refused("ended")).screenIsChosen, "the recording still has the screen")
        XCTAssertTrue(status(.asShare, .refused("host-only")).screenIsChosen)
        XCTAssertFalse(status(nothing: true, zoom: true).screenIsChosen, "a Zoom display share is not the program's screen")
        XCTAssertFalse(status(nothing: true).screenIsChosen)
    }

    // MARK: The surfaces agree

    private struct Scenario { var name: String; var status: OwnShareStatus }
    private var scenarios: [Scenario] {
        [Scenario(name: "nothing", status: status(nothing: true)),
         Scenario(name: "as a share", status: status(.asShare, .running, zoom: true)),
         Scenario(name: "in my video", status: status(.inMyVideo, .idle)),
         Scenario(name: "zoom display", status: status(nothing: true, zoom: true)),
         Scenario(name: "ended by Zoom", status: status(.asShare, .refused("ended"))),
         Scenario(name: "refused", status: status(.asShare, .refused("disabled"))),
         Scenario(name: "refused then in my video", status: status(.inMyVideo, .refused("disabled")))]
    }

    // Spec: studio-recording R114.3
    func testTheToolbarTheShareMenuThePresentMenuAndStopAgree() {
        for scenario in scenarios {
            let st = scenario.status
            // The toolbar's button and the Share menu's own rows (MeetingControls feeds both `sharing`).
            var menuState = MeetingMenus.ShareMenuState()
            menuState.sharing = st.meetingHasMyShare
            menuState.displays = [(1, "Built-in")]
            let share = MeetingMenus.share(menuState, MeetingMenus.ShareMenuActions())
            let titles = share.map(\.title)
            XCTAssertEqual(titles.contains("Stop Share"), st.meetingHasMyShare, "Stop Share in the Share menu, \(scenario.name)")
            XCTAssertEqual(titles.contains("Built-in"), !st.meetingHasMyShare,
                           "a second share is offered only while nothing of mine is in the meeting, \(scenario.name)")
            // The Present menu ticks nothing and offers "Share again" exactly when a chosen screen is not reaching the meeting.
            var present = PresentMenu.State()
            present.kind = st.screenIsChosen ? .display : .nothing
            present.zoomEndedIt = st.needsShareAgain
            let entries = PresentMenu.entries(present, PresentMenu.Actions()).map(\.title)
            XCTAssertEqual(entries.contains(PresentMenu.shareAgainTitle), st.needsShareAgain || !st.screenIsChosen, scenario.name)
            XCTAssertEqual(entries.contains(PresentMenu.stopSharingTitle), st.isGreenroomShare, scenario.name)
            // Stop does something exactly while a share of mine is up.
            XCTAssertEqual(st.stopAction != .nothingToStop, st.meetingHasMyShare, scenario.name)
            // Draw is offered exactly while the screen reaches the meeting through Greenroom.
            XCTAssertEqual(ShareStopRules.canDraw(pictureUp: true, sharing: st.isGreenroomShare), st.isGreenroomShare, scenario.name)
        }
    }

    // Spec: studio-recording R114.3 (audit: Home would not stop sharing with no webcam; the bar's menu would)
    func testStopSharingIsOfferedByHomeAndTheMenuAlike() {
        var share = ShareTarget()
        share.kind = .display
        XCTAssertEqual(SharePopoutRules.tapped(.screen, share: share, context: .thisMeeting), .stopSharing)
        var present = PresentMenu.State()
        present.kind = .display
        XCTAssertTrue(PresentMenu.entries(present, PresentMenu.Actions()).map(\.title).contains(PresentMenu.stopSharingTitle))
    }

    // Spec: studio-recording R114.4: the Present menu's row and the pop-out's row are one rule.
    func testTheDeliveryRowIsOneRuleOnEverySurface() {
        for delivery in ShareDelivery.allCases { for sharing in [true, false] { for cameraOff in [true, false] {
            let state = Rules.State(delivery: delivery, session: .meeting, sharesNothing: !sharing, cameraOff: cameraOff, inMeeting: true)
            var present = PresentMenu.State()
            present.kind = sharing ? .display : .nothing
            present.delivery = Rules.showsRow(state) ? delivery : nil
            let has = PresentMenu.entries(present, PresentMenu.Actions()).map(\.title).contains(ShareDelivery.inMyVideo.title)
            XCTAssertEqual(has, Rules.showsRow(state), "\(delivery) sharing=\(sharing) cameraOff=\(cameraOff)")
        } } }
    }

    // MARK: Video

    // Spec: studio-recording R114.2 (audit: the bar said "Start video" while the camera menu and the menu bar said "Stop video")
    func testTheButtonTheCaptionTheMenuRowAndTheMenuBarSayTheSameThing() {
        for delivery in ShareDelivery.allCases { for sharing in [true, false] { for cameraOff in [true, false] { for zoomStopped in [true, false] {
            let state = Rules.State(delivery: delivery, session: .meeting, sharesNothing: !sharing, cameraOff: cameraOff, inMeeting: true)
            let stopped = StopVideoRules.videoIsStopped(zoomStopped: zoomStopped, inMeeting: true, state: state)
            let camera: CameraState = cameraOff ? .off : .everyoneAndMe
            let name = "\(delivery) sharing=\(sharing) cameraOff=\(cameraOff) zoomStopped=\(zoomStopped)"
            let cell = StopVideoRules.cell(state: camera, videoStopped: stopped)
            let caption = StopVideoRules.caption(videoStopped: stopped)
            let row = StopVideoRules.menuRow(videoStopped: stopped) {}.last?.title
            let bar = StopVideoRules.menuBarTitle(videoStopped: stopped)
            XCTAssertEqual(cell.tint == .stopped, stopped, name)
            XCTAssertEqual(caption, stopped ? "Start video" : "Stop video", name)
            XCTAssertEqual(row, caption, name)
            XCTAssertEqual(bar.lowercased(), caption.lowercased(), name)
            XCTAssertEqual(StopVideoRules.press(videoStopped: stopped) == .startVideo, stopped, name)
            // What is asked of Zoom agrees with what the labels will say once Zoom answers.
            let request = StopVideoRules.requestToMatch(videoWanted: Rules.zoomVideoShouldBeOn(state), videoStopped: zoomStopped)
            if let request { XCTAssertEqual(request == .start, zoomStopped, name) }
            XCTAssertEqual(stopped, zoomStopped || !Rules.zoomVideoShouldBeOn(state), name)
        } } } }
    }
}
