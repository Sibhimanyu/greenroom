import XCTest

/// One truth for who sees what: the rule (`Visibility`) against a pure model of
/// the capture filter. The sample list is itself an exhaustive switch, so a new
/// `LayoutPiece.Kind` stops this file compiling until it is covered. A workspace piece has no "hidden from
/// everyone" setting (layouts-builder R50.3): every placed piece is in a whole-screen share's picture.
final class ShareVisibilityTruthTests: XCTestCase {
    private let chosenApp = "com.example.keynote"

    private enum Sample: CaseIterable { case meeting, chat, view, browser, otherApp, roomScreen }

    private func piece(_ s: Sample, startsHidden: Bool = false, app: String? = nil) -> LayoutPiece {
        let kind: LayoutPiece.Kind
        switch s {
        case .meeting: kind = .meeting(fillsDisplay: false, startsHidden: startsHidden)
        case .chat: kind = .chat
        case .view: kind = .view(.gallery, startsHidden: startsHidden)
        case .browser: kind = .app(AppPiece(bundleID: "com.sibhimanyu.greenroom.browser"))
        case .otherApp: kind = .app(AppPiece(bundleID: app ?? chosenApp, opensMinimised: startsHidden))
        case .roomScreen: kind = .roomScreen
        }
        // Compile-time guard: every real kind is named here.
        switch kind { case .meeting, .chat, .view, .app, .roomScreen, .recordingPanel: break }
        return LayoutPiece(kind: kind, rect: .full)
    }

    private var targets: [Visibility.Target] {
        [.wholeScreen, .window(bundleID: chosenApp), .window(bundleID: nil), .whiteboard, .justMe]
    }

    /// A pure model of the capture: our own windows are dropped unless excepted
    /// (the real `ShowOnShare.exceptionIDs`), other apps stay on a display share
    /// unless the filter excludes them (`Visibility.hiddenAppIDs`, what the capture
    /// passes to ScreenCaptureKit), only the chosen window is in a window share,
    /// nothing app-like otherwise.
    private func captured(_ p: LayoutPiece, number: Int, target: Visibility.Target) -> Bool {
        let isBrowser: Bool
        let ownWindow: Bool
        switch p.kind {
        case .meeting, .chat, .view: ownWindow = true; isBrowser = false
        case let .app(a): isBrowser = AppCatalogID.isBuiltInBrowser(a.bundleID); ownWindow = isBrowser
        case .roomScreen, .recordingPanel: return false
        }
        switch target {
        case .whiteboard, .presentation, .justMe: return false
        case let .window(id):
            if case let .app(a) = p.kind { return a.bundleID == id }
            return false
        case .wholeScreen:
            guard ownWindow else {
                guard case let .app(a) = p.kind else { return true }
                return !Visibility.hiddenAppIDs(pieces: [p], target: target).contains(a.bundleID)
            }
            let registry: Set<Int> = !isBrowser ? [number] : []
            let always: Set<Int> = isBrowser ? [number] : []
            return ShowOnShare.exceptionIDs(kind: target.shareKind, registry: registry, alwaysShared: always)?.contains(number) ?? false
        }
    }

    func testRuleAgreesWithTheCaptureForEveryKindAndTarget() {
        var cases = 0
        for s in Sample.allCases {
            for target in targets {
                for hidden in [true, false] {
                    let p = piece(s, startsHidden: hidden)
                    let badge = Visibility.everyoneSees(piece: p, target: target)
                    XCTAssertEqual(badge.isOn, captured(p, number: 7, target: target), "\(s) hidden=\(hidden) on \(target)")
                    cases += 1
                }
            }
        }
        XCTAssertEqual(cases, Sample.allCases.count * targets.count * 2)
    }

    func testTheExceptionListIsTheRulesOwnWindowsOnAWholeScreen() {
        // Two own windows (numbers 1, 2), the browser (3): the list is exactly the ones the rule turns on.
        let pieces = [piece(.meeting), piece(.chat), piece(.browser)]
        let numbers = [1, 2, 3]
        let registry = Set([1, 2])
        let list = ShowOnShare.exceptionIDs(kind: .display, registry: registry, alwaysShared: [3]) ?? []
        let ruleSays = Set(zip(pieces, numbers).filter { Visibility.everyoneSees(piece: $0.0, target: .wholeScreen).isOn }.map { $0.1 })
        XCTAssertEqual(list, ruleSays)
        XCTAssertEqual(list, [1, 2, 3])
    }

    func testFixedBadgesCarryAReasonAndSwitchesDoNot() {
        for s in Sample.allCases {
            for target in targets {
                let b = Visibility.everyoneSees(piece: piece(s), target: target)
                switch b {
                case let .fixedOn(r), let .fixedOff(r): XCTAssertFalse(r.isEmpty); XCTAssertTrue(b.isFixed)
                case .on, .off: XCTAssertFalse(b.isFixed)
                }
            }
        }
    }

    func testTheBrowserAndOtherAppsAreInThePictureOnAWholeScreen() {
        guard case .fixedOn = Visibility.everyoneSees(piece: piece(.browser), target: .wholeScreen)
        else { return XCTFail("browser must be fixed on") }
        // Another app is not fixed, and nothing turns it off: a workspace has no switch for it.
        XCTAssertEqual(Visibility.everyoneSees(piece: piece(.otherApp), target: .wholeScreen), .on)
    }

    // Spec: layouts-builder R50.3: no workspace piece is kept out of the capture, so the filter excludes nothing.
    func testTheFilterExcludesNothingBecauseOfAWorkspace() {
        let apps = [piece(.otherApp, app: "com.example.one"), piece(.otherApp, app: "com.example.two"), piece(.browser), piece(.chat)]
        for t in targets { XCTAssertTrue(Visibility.hiddenAppIDs(pieces: apps, target: t).isEmpty, "\(t)") }
    }

    func testOtherAppsOpenMinimisedWhenTheirEyeIsOffAndOnlyThen() {
        XCTAssertEqual(Visibility.onMyScreen(piece: piece(.otherApp, startsHidden: true)), .off)
        XCTAssertTrue(Visibility.opensMinimised(piece: piece(.otherApp, startsHidden: true)))
        XCTAssertFalse(Visibility.opensMinimised(piece: piece(.otherApp, startsHidden: false)))
        // The Greenroom Browser, the chat and views keep their own meaning.
        let browser = LayoutPiece(kind: .app(AppPiece(bundleID: Visibility.builtInBrowserID, opensMinimised: true)), rect: .full)
        XCTAssertTrue(Visibility.onMyScreen(piece: browser).isFixed)
        XCTAssertFalse(Visibility.opensMinimised(piece: browser))
        XCTAssertFalse(Visibility.opensMinimised(piece: piece(.meeting, startsHidden: true)))
    }

    func testMinimisedStateSurvivesSavingAndAnOldHiddenFromEveryoneIsDropped() throws {
        let old = #"{"bundleID":"com.example.keynote"}"#.data(using: .utf8)!
        XCTAssertFalse(try JSONDecoder().decode(AppPiece.self, from: old).opensMinimised)
        // An older file's piece that was hidden from everyone loads with the key gone, and is written without it.
        let oldPiece = #"{"kind":{"type":"app","app":{"bundleID":"x","minimised":true}},"rect":{"x":0,"y":0,"w":1,"h":1},"showsToEveryone":false}"#
        let decoded = try JSONDecoder().decode(LayoutPiece.self, from: Data(oldPiece.utf8))
        XCTAssertEqual(decoded.kind.app?.opensMinimised, true)
        XCTAssertEqual(Visibility.everyoneSees(piece: decoded, target: .wholeScreen), .on, "no longer kept out of the picture")
        let back = try JSONEncoder().encode(decoded)
        XCTAssertFalse(String(data: back, encoding: .utf8)!.contains("showsToEveryone"))
    }

    func testOnMyScreenFollowsStartsHiddenAndNothingElse() {
        XCTAssertEqual(Visibility.onMyScreen(piece: piece(.meeting, startsHidden: true)), .off)
        XCTAssertEqual(Visibility.onMyScreen(piece: piece(.view, startsHidden: false)), .on)
        XCTAssertTrue(Visibility.onMyScreen(piece: piece(.chat)).isFixed)
        XCTAssertTrue(Visibility.onMyScreen(piece: piece(.otherApp)).isOn)
        XCTAssertFalse(Visibility.onMyScreen(piece: piece(.otherApp)).isFixed)
        XCTAssertTrue(Visibility.onMyScreen(piece: piece(.roomScreen)).isOn)
    }

    // R6.1, R1, studio-recording R30.9: Off and Only me hide the camera from everyone on every share,
    // share Nothing included.
    func testTheCameraAcrossTheFourStatesAndEveryTarget() {
        for (noCamera, mine, state) in [(false, true, CameraState.everyoneAndMe), (false, false, .onlyEveryone),
                                        (true, true, .onlyMe), (true, false, .off)] {
            XCTAssertEqual(CameraState(noCamera: noCamera, shownOnMyScreen: mine), state)
            XCTAssertEqual(Visibility.cameraOnMyScreen(state: state).isOn, mine)
            for target in targets {
                let expected = !noCamera
                XCTAssertEqual(Visibility.cameraEveryoneSees(state: state, target: target).isOn, expected, "\(state) \(target)")
            }
        }
    }

    // MARK: Flipping the eye

    private func eye(_ p: LayoutPiece) -> Bool { Visibility.onMyScreen(piece: p).isOn }

    // Spec: layouts-builder R50.3: the eye flips starts-hidden and nothing else; the piece stays in the picture.
    func testTheEyeFlipsStartsHiddenOnly() {
        for s in [Sample.meeting, .view, .otherApp] {
            let shown = piece(s)
            XCTAssertTrue(eye(shown))
            let flipped = Visibility.flippedEye(shown)
            XCTAssertFalse(eye(flipped), "\(s)")
            XCTAssertEqual(Visibility.everyoneSees(piece: flipped, target: .wholeScreen).isOn, true, "\(s)")
            XCTAssertEqual(Visibility.flippedEye(flipped), shown, "\(s): flipping twice is the same piece")
        }
    }

    // R2.1, R2.2: a badge that can't change is not flipped (Chat's eye, the browser, the Room screen).
    func testFixedEyesDoNotFlip() {
        for p in [piece(.chat), piece(.browser), piece(.roomScreen)] {
            XCTAssertEqual(Visibility.flippedEye(p), p)
        }
    }

    // MARK: The cross-check compares like with like

    // R1.3: the DEBUG cross-check asks the rule about the share the capture really has,
    // so a layout that says "whole screen" while nothing is captured raises no alarm.
    func testCrossCheckUsesTheCapturesOwnKind() {
        XCTAssertEqual(Visibility.Target(captureKind: .display), .wholeScreen)
        XCTAssertEqual(Visibility.Target(captureKind: .window), .window(bundleID: nil))
        XCTAssertEqual(Visibility.Target(captureKind: .app), .window(bundleID: nil))
        XCTAssertEqual(Visibility.Target(captureKind: .other), .justMe)
        let browser = piece(.browser)
        let target = Visibility.Target(captureKind: .other)
        XCTAssertTrue(Visibility.mismatches(windows: [(browser, 3)], target: target, exceptionList: []).isEmpty)
    }

    func testCrossCheckFlagsAFixedWindowTheListDisagreesWith() {
        let browser = piece(.browser)
        let chat = piece(.chat)
        // Browser in the list, chat (switchable) not: agreement is only demanded of fixed badges.
        XCTAssertTrue(Visibility.mismatches(windows: [(browser, 3), (chat, 4)], target: .wholeScreen, exceptionList: [3]).isEmpty)
        XCTAssertEqual(Visibility.mismatches(windows: [(browser, 3)], target: .wholeScreen, exceptionList: []), [browser.id])
        XCTAssertEqual(Visibility.mismatches(windows: [(browser, 3)], target: .whiteboard, exceptionList: [3]), [browser.id])
    }
}

private enum AppCatalogID {
    static func isBuiltInBrowser(_ id: String) -> Bool { id == "com.sibhimanyu.greenroom.browser" }
}
