import XCTest

/// The setup for somebody new, as a value (`Store/RoomsSetupFlow.swift`).
final class RoomsSetupFlowTests: XCTestCase {
    private func flow(_ page: RoomsSetupPage = .hello, _ change: (inout RoomsSetupFacts) -> Void = { _ in }) -> RoomsSetupFlow {
        var facts = RoomsSetupFacts()
        change(&facts)
        var progress = RoomsSetupProgress()
        progress.page = page
        return RoomsSetupFlow(progress: progress, facts: facts)
    }

    func testOnlySomebodyNewIsSetUp() {
        XCTAssertTrue(RoomsSetupFlow.shows(asked: true, completed: false, isFirstTime: true, again: false))
        XCTAssertFalse(RoomsSetupFlow.shows(asked: true, completed: false, isFirstTime: false, again: false), "has rooms")
        XCTAssertFalse(RoomsSetupFlow.shows(asked: true, completed: true, isFirstTime: true, again: false), "has done it")
        XCTAssertFalse(RoomsSetupFlow.shows(asked: false, completed: false, isFirstTime: true, again: false))
        XCTAssertTrue(RoomsSetupFlow.shows(asked: true, completed: true, isFirstTime: false, again: true), "asked in Settings")
    }

    private func suite() -> UserDefaults {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testSomebodyUpdatingIsOwedThePagesOnce() {
        let defaults = suite()
        XCTAssertFalse(RoomsSetupProgress.owesUpdate(defaults, hadRooms: false), "a new Mac is set up as new")
        defaults.set(true, forKey: "hasCompletedOnboarding")
        XCTAssertFalse(RoomsSetupProgress.owesUpdate(defaults, hadRooms: true))
        XCTAssertTrue(RoomsSetupProgress.owesUpdate(defaults, hadRooms: false))
        RoomsSetupProgress.oweUpdate(defaults, roomsBrought: false)
        let kept = RoomsSetupProgress.load(defaults)
        XCTAssertEqual(kept?.update, true)
        XCTAssertEqual(kept?.again, false)
        XCTAssertTrue(RoomsSetupFlow.shows(asked: true, completed: true, isFirstTime: true, again: false, update: true))
        XCTAssertFalse(RoomsSetupProgress.owesUpdate(defaults, hadRooms: false), "kept until it is over")
        RoomsSetupProgress.clear(defaults)
        XCTAssertFalse(RoomsSetupProgress.owesUpdate(defaults, hadRooms: false), "never again")
        XCTAssertTrue(defaults.bool(forKey: "hasCompletedOnboarding"), "what 1.19.1 reads is left")
    }

    func testWhatIsGrantedAndSignedInShowsAsDoneAndIsNotAskedAgain() {
        var f = flow()
        f.progress.update = true
        f.facts.camera = .allowed
        f.facts.mic = .allowed
        f.facts.screen = true
        f.facts.account = .signedIn(name: "Sam", email: "sam@example.com")
        XCTAssertEqual(f.quiet.map(\.press), [.skipAll])
        for step in [RoomsSetupPage.camera, .screen, .signIn] { XCTAssertEqual(f.mark(step), .done, "\(step)") }
        for _ in 0..<3 {
            f.advance()
            XCTAssertEqual(f.primary.press, .goOn)
        }
        f.progress.again = true
        XCTAssertEqual(f.quiet.map(\.press), [], "on a later page, nothing to skip to")
        f.progress.page = .hello
        XCTAssertEqual(f.quiet.map(\.press), [.skipAll], "with rooms brought over it can still be skipped")
    }

    func testProgressFromBeforeStillReads() {
        let defaults = suite()
        defaults.set(Data(#"{"page":"screen","skipped":[],"askedScreen":true,"again":false}"#.utf8), forKey: RoomsSetupProgress.key)
        XCTAssertEqual(RoomsSetupProgress.load(defaults)?.page, .screen)
        XCTAssertNil(RoomsSetupProgress.load(defaults)?.update)
    }

    func testANewPersonGoesThroughFivePages() {
        var f = flow()
        XCTAssertEqual(f.pages, [.hello, .camera, .screen, .signIn, .name])
        XCTAssertEqual(f.primary.title, "Set up Greenroom")
        XCTAssertEqual(f.quiet.map(\.press), [.skipAll])
        XCTAssertFalse(f.canGoBack)
        f.advance()
        XCTAssertEqual(f.page, .camera)
        XCTAssertEqual(f.primary.press, .askCameraAndMic)
        XCTAssertEqual(f.quiet.map(\.press), [.notNow])
        f.facts.camera = .allowed
        f.facts.mic = .allowed
        f.facts.cameraProof = .proven
        f.facts.micProof = .proven
        XCTAssertEqual(f.primary.press, .goOn)
        XCTAssertEqual(f.quiet, [], "nothing to pass once it works")
        f.advance()
        XCTAssertEqual(f.page, .screen)
        XCTAssertEqual(f.mark(.camera), .done)
        XCTAssertEqual(f.mark(.screen), .now)
        XCTAssertEqual(f.mark(.name), .toCome)
    }

    func testZoomIsSaidOnlyWhenItCanSignIn() {
        let off = flow(.signIn)
        XCTAssertFalse(off.pages.contains(.zoom))
        for page in off.pages {
            let f = flow(page)
            let said = [f.title, f.line, f.note ?? "", f.primary.title, f.spokenSteps] + f.quiet.map(\.title)
            XCTAssertFalse(said.joined().contains("Zoom"), "\(page)")
        }
        var on = flow(.signIn) { $0.zoomOffered = true }
        XCTAssertEqual(on.pages, [.hello, .camera, .screen, .signIn, .zoom, .name])
        on.advance()
        XCTAssertEqual(on.page, .zoom)
        XCTAssertEqual(on.primary.press, .signIn, "signed out")
        on.facts.account = .signedIn(name: "Maya", email: "maya@example.com")
        XCTAssertEqual(on.primary.press, .connectZoom)
        on.facts.zoomConnected = true
        XCTAssertEqual(on.primary.press, .goOn)
        XCTAssertEqual(flow(.zoom).page, .name, "a kept page that has gone")
    }

    func testEachRefusalLeadsToItsOwnSettingsAndCanBePassed() {
        let camera = flow(.camera) { $0.camera = .denied }
        XCTAssertEqual(camera.primary.press, .openCameraSettings)
        XCTAssertTrue(camera.note?.hasPrefix("The camera is off") == true)
        let mic = flow(.camera) { $0.camera = .allowed; $0.mic = .denied }
        XCTAssertEqual(mic.primary.press, .openMicSettings)
        XCTAssertTrue(mic.note?.hasPrefix("The microphone is off") == true)
        for refused in [camera, mic] {
            var f = refused
            XCTAssertEqual(f.quiet.map(\.press), [.notNow])
            f.advance()
            XCTAssertEqual(f.page, .screen)
            XCTAssertEqual(f.mark(.camera), .skipped)
        }
        var screen = flow(.screen)
        XCTAssertEqual(screen.primary.press, .askScreen)
        XCTAssertTrue(screen.note?.contains("reopened") == true, "said before the press")
        screen.progress.askedScreen = true
        XCTAssertEqual(screen.primary.press, .reopen)
        XCTAssertEqual(screen.quiet.map(\.press), [.openScreenSettings, .notNow])
        var signIn = flow(.signIn) { $0.account = .signedOut(problem: "That code ran out.") }
        XCTAssertEqual(signIn.note, "That code ran out.")
        signIn.facts.account = .signingIn(code: "AB12")
        XCTAssertEqual(signIn.primary.press, .openSignInPage)
        XCTAssertEqual(signIn.quiet.map(\.press), [.cancelSignIn, .notNow])
    }

    func testAllowedIsNotEnoughWithoutAPicture() {
        var f = flow(.camera) { $0.camera = .allowed; $0.mic = .allowed; $0.cameraProof = .waiting(seconds: 0); $0.micProof = .proven }
        XCTAssertEqual(f.primary.press, .goOn, "still looking")
        XCTAssertNil(f.note)
        f.facts.cameraProof = .waiting(seconds: SetupStepRules.proofTimeout)
        XCTAssertEqual(f.note, SetupStepRules.staleCopyWords)
        XCTAssertEqual(f.primary.press, .openCameraSettings)
        XCTAssertFalse(f.isDone(.camera))
    }

    func testReopeningCarriesOnAtTheNextStep() {
        var f = flow(.screen)
        f.progress.skipped = [.camera]
        let kept = f.afterReopen
        XCTAssertEqual(kept.page, .signIn)
        XCTAssertTrue(kept.askedScreen)
        XCTAssertEqual(kept.skipped, [.camera])
        XCTAssertEqual(f.page, .screen, "the screen in front does not move: the quit may be turned down")

        // macOS's own Quit & Reopen: the page kept is still screen.
        var again = flow(.screen) { $0.screen = true }
        again.progress.askedScreen = true
        XCTAssertEqual(again.resumed.page, .signIn)
        f.progress.askedScreen = true
        XCTAssertEqual(f.resumed.page, .screen, "not turned on: stay")
    }

    func testProgressSurvivesAQuit() {
        let suite = "RoomsSetupFlowTests"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(RoomsSetupProgress.load(defaults))
        var kept = RoomsSetupProgress()
        kept.page = .signIn
        kept.skipped = [.camera]
        kept.askedScreen = true
        kept.save(defaults)
        XCTAssertEqual(RoomsSetupProgress.load(defaults), kept)
        RoomsSetupProgress.clear(defaults)
        XCTAssertNil(RoomsSetupProgress.load(defaults))
    }

    func testEverythingCanBePassed() {
        var f = flow(.camera)
        while f.page != .name {
            XCTAssertTrue(f.quiet.contains { $0.press == .notNow }, "\(f.page)")
            f.advance()
        }
        XCTAssertEqual([f.mark(.camera), f.mark(.screen), f.mark(.signIn)], [.skipped, .skipped, .skipped])
        XCTAssertEqual(f.primary.title, "Open my first room")
        XCTAssertEqual(f.quiet, [])
        f.back()
        XCTAssertEqual(f.page, .signIn)
    }

    func testRunAgainShowsWhatIsDoneAsDone() {
        var f = flow { facts in
            facts.camera = .allowed
            facts.mic = .allowed
            facts.screen = true
            facts.account = .signedIn(name: "Maya", email: "maya@example.com")
        }
        f.progress.again = true
        XCTAssertEqual(f.pages.map { f.mark($0) }, [.now, .done, .done, .done, .toCome])
        XCTAssertEqual(f.quiet, [], "Close is in the title bar; there is nothing to skip")
        f.progress.page = .name
        XCTAssertEqual(f.primary.title, "Done")
        XCTAssertEqual(f.title, "That\u{2019}s everything")
    }
}
