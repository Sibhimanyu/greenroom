import XCTest
import CoreGraphics

/// Rule 2 of the owner's 2026-12-15 workspace rules: windows go to the desktop, not over a full-screen app.
final class WindowLandingTests: XCTestCase {

    private typealias Rules = WindowLandingRules
    private let explicit: [PlacementTrigger] = [.start, .switchedLayout, .snapBack]

    // MARK: The landing table

    func testTheLandingTable() {
        for trigger in PlacementTrigger.allCases {
            for owner in Rules.Owner.allCases {
                XCTAssertEqual(Rules.landing(trigger: trigger, displayIsFullScreen: false, owner: owner), .desktop,
                               "\(trigger) \(owner): no full-screen app, nothing special")
                let full = Rules.landing(trigger: trigger, displayIsFullScreen: true, owner: owner)
                switch owner {
                case .otherApp:
                    XCTAssertEqual(full, .wait, "\(trigger): another app's window waits for the desktop")
                case .ownWindow:
                    XCTAssertEqual(full, explicit.contains(trigger) ? .spaceInView : .here, "\(trigger)")
                }
            }
        }
    }

    func testChoosingAWorkspaceStartAndSnapBackBringTheDesktopIntoView() {
        for trigger in explicit {
            XCTAssertEqual(Rules.landing(trigger: trigger, displayIsFullScreen: true, owner: .ownWindow), .spaceInView)
        }
    }

    func testAWindowOpenedOnDemandStillComesToTheDesktopInView() {
        for trigger in [PlacementTrigger.windowAppeared, .meetingShown, .displaysConnectedOrDisconnected] {
            XCTAssertEqual(Rules.landing(trigger: trigger, displayIsFullScreen: true, owner: .ownWindow), .here, "\(trigger)")
        }
    }

    // MARK: Words for the session log

    func testEveryDecisionHasALogLineNamingTheWindowAndTheDisplay() {
        for landing in WindowLanding.allCases {
            let line = Rules.logLine(window: "The chat", display: "Studio Display", landing: landing)
            XCTAssertTrue(line.contains("The chat") && line.contains("Studio Display"), line)
        }
        XCTAssertNotEqual(Rules.logLine(window: "w", display: "d", landing: .spaceInView),
                          Rules.logLine(window: "w", display: "d", landing: .here))
    }

    func testANoticeOnlyWhenTheDesktopDidNotComeIntoView() {
        XCTAssertNotNil(Rules.notice(landing: .spaceInView, display: "Studio Display", onActiveSpace: false))
        XCTAssertNil(Rules.notice(landing: .spaceInView, display: "Studio Display", onActiveSpace: true))
        for landing in [WindowLanding.desktop, .here, .wait] {
            XCTAssertNil(Rules.notice(landing: landing, display: "d", onActiveSpace: false), "\(landing)")
        }
    }
}

final class FullScreenDetectorTests: XCTestCase {

    private let own: Int32 = 100
    private let safari: Int32 = 200
    private let screen = DisplaySnapshot(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    private let notched = DisplaySnapshot(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32)

    private func showing(_ display: DisplaySnapshot, _ windows: [WindowSnapshot], among: [DisplaySnapshot]? = nil,
                         separate: Bool = true) -> Bool {
        FullScreenDetector.isShowingFullScreenApp(display, among: among ?? [display], separateSpaces: separate,
                                                  windows: windows, ownPID: own)
    }

    func testAnEmptyDesktopShowsNoFullScreenApp() {
        XCTAssertFalse(showing(screen, []))
    }

    func testAnotherAppsWindowFillingTheDisplayIsFullScreen() {
        XCTAssertTrue(showing(screen, [WindowSnapshot(pid: safari, layer: 0, bounds: screen.frame)]))
    }

    func testTheNotchesStripIsAllowedForWhenAccessibilityConfirms() {
        let below = CGRect(x: 0, y: 32, width: 1512, height: 950)
        XCTAssertTrue(showing(notched, [WindowSnapshot(pid: safari, layer: 0, bounds: below, axFullScreen: true)]))
        XCTAssertTrue(showing(notched, [WindowSnapshot(pid: safari, layer: 0, bounds: notched.frame)]), "the whole frame needs no help")
    }

    func testMaximisedButNotFullScreenIsNot() {
        // Below the menu bar: top 25, no help from Accessibility.
        let zoomed = CGRect(x: 0, y: 25, width: 1920, height: 1055)
        XCTAssertFalse(showing(screen, [WindowSnapshot(pid: safari, layer: 0, bounds: zoomed)]))
        XCTAssertFalse(showing(screen, [WindowSnapshot(pid: safari, layer: 0, bounds: zoomed, axFullScreen: false)]))
        // On a notch Mac, the same window without Accessibility's word is not full screen either.
        let zoomedNotch = CGRect(x: 0, y: 32, width: 1512, height: 950)
        XCTAssertFalse(showing(notched, [WindowSnapshot(pid: safari, layer: 0, bounds: zoomedNotch)]))
    }

    func testAccessibilitySayingNotFullScreenWins() {
        XCTAssertFalse(showing(screen, [WindowSnapshot(pid: safari, layer: 0, bounds: screen.frame, axFullScreen: false)]))
    }

    func testSplitViewIsFullScreen() {
        let left = CGRect(x: 0, y: 0, width: 958, height: 1080)
        let right = CGRect(x: 962, y: 0, width: 958, height: 1080)
        XCTAssertTrue(showing(screen, [WindowSnapshot(pid: safari, layer: 0, bounds: left),
                                       WindowSnapshot(pid: 300, layer: 0, bounds: right)]))
        XCTAssertFalse(showing(screen, [WindowSnapshot(pid: safari, layer: 0, bounds: left)]), "one half alone is a tiled window")
    }

    func testOurOwnWindowsAreIgnored() {
        XCTAssertFalse(showing(screen, [WindowSnapshot(pid: own, layer: 0, bounds: screen.frame)]), "the audience screen's own full screen")
    }

    func testMenuBarsAndOverlaysAboveLayerZeroAreIgnored() {
        XCTAssertFalse(showing(screen, [WindowSnapshot(pid: safari, layer: 25, bounds: screen.frame)]))
        XCTAssertFalse(showing(screen, [WindowSnapshot(pid: safari, layer: 0, bounds: screen.frame, alpha: 0)]))
    }

    func testAFullScreenAppOnAnotherDisplayIsNotThisDisplays() {
        let other = DisplaySnapshot(frame: CGRect(x: 1920, y: 0, width: 1920, height: 1080))
        let window = WindowSnapshot(pid: safari, layer: 0, bounds: other.frame)
        XCTAssertFalse(showing(screen, [window], among: [screen, other], separate: true))
        XCTAssertTrue(showing(other, [window], among: [screen, other], separate: true))
    }

    func testWithSeparateSpacesOffOneSpaceSpansEveryDisplay() {
        let other = DisplaySnapshot(frame: CGRect(x: 1920, y: 0, width: 1920, height: 1080))
        let window = WindowSnapshot(pid: safari, layer: 0, bounds: other.frame)
        XCTAssertTrue(showing(screen, [window], among: [screen, other], separate: false))
        XCTAssertTrue(showing(other, [window], among: [screen, other], separate: false))
        XCTAssertFalse(showing(screen, [], among: [screen, other], separate: false))
    }
}
