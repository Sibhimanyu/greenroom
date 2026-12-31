//
//  RoomsSetupFlow.swift
//  Greenroom Rooms
//
//  The setup for somebody new, as one value: which pages there are, what is done, what was passed, what each page
//  says and what its buttons are, from what macOS and the services say. Pure (Foundation only, tested in
//  Tests/RoomsSetupFlowTests.swift). Proof that an allowed camera or microphone really works is `SetupStepRules`'.
//

import Foundation

enum RoomsSetupPage: String, Codable, CaseIterable, Equatable {
    case hello, camera, screen, signIn, zoom, name
}

/// What the machine and the services say.
struct RoomsSetupFacts: Equatable {
    var camera = PermissionFlag.notAsked
    var mic = PermissionFlag.notAsked
    /// macOS has one answer for screen recording: yes or not. Whether it was asked is in the progress.
    var screen = false
    var cameraProof = SetupProof.notChecked
    var micProof = SetupProof.notChecked
    /// macOS's question is up.
    var asking = false
    var account = RoomsSettingsValues.Account.signedOut(problem: nil)
    /// Other people's Zoom accounts can sign in (`ZoomSignInAvailability`). While they can't, nothing says Zoom.
    var zoomOffered = false
    var zoomConnected = false
    /// No camera is plugged in.
    var noCamera = false

    var signedIn: Bool { if case .signedIn = account { return true }; return false }
}

/// What is kept across a quit or the reopen.
struct RoomsSetupProgress: Codable, Equatable {
    var page = RoomsSetupPage.hello
    var skipped: Set<RoomsSetupPage> = []
    var askedScreen = false
    /// Opened from Settings by somebody who already has rooms.
    var again = false
    /// Shown once to somebody who updated from the Greenroom before rooms: they have done an onboarding, so
    /// what is granted and signed in shows as done. Nil: not.
    var update: Bool? = nil

    static let key = "rooms.firstSetup"

    static func load(_ defaults: UserDefaults) -> RoomsSetupProgress? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(RoomsSetupProgress.self, from: $0) }
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    static func clear(_ defaults: UserDefaults) { defaults.removeObject(forKey: key) }

    // MARK: Somebody updating

    static let welcomedKey = "rooms.updateWelcomed"

    /// Asked at launch, before anything is brought over or made: this Mac\u{2019}s Greenroom was set up, and has
    /// never had rooms.
    static func owesUpdate(_ defaults: UserDefaults, hadRooms: Bool) -> Bool {
        !hadRooms && !defaults.bool(forKey: welcomedKey) && defaults.bool(forKey: "hasCompletedOnboarding")
            && load(defaults) == nil
    }

    /// Keeps the pages up until they are finished or skipped. With rooms brought over there is none to name.
    static func oweUpdate(_ defaults: UserDefaults, roomsBrought: Bool) {
        RoomsSetupProgress(again: roomsBrought, update: true).save(defaults)
        defaults.set(true, forKey: welcomedKey)
    }
}

/// A button of the setup.
enum RoomsSetupPress: Equatable {
    case start, goOn, finish
    /// Leaves the setup from its first page: everything is asked when first needed.
    case skipAll
    case notNow, close
    case askCameraAndMic, openCameraSettings, openMicSettings
    case askScreen, reopen, openScreenSettings
    case signIn, openSignInPage, cancelSignIn, connectZoom
    /// macOS is being waited for: the button cannot be pressed.
    case waiting
}

struct RoomsSetupButton: Equatable {
    let press: RoomsSetupPress
    let title: String
}

enum RoomsSetupMark: Equatable { case done, now, skipped, toCome }

struct RoomsSetupFlow: Equatable {
    var progress: RoomsSetupProgress
    var facts: RoomsSetupFacts

    /// Whether the setup is up: only for somebody new, or asked for from Settings.
    static func shows(asked: Bool, completed: Bool, isFirstTime: Bool, again: Bool, update: Bool = false) -> Bool {
        asked && (again || update || (isFirstTime && !completed))
    }

    var pages: [RoomsSetupPage] {
        RoomsSetupPage.allCases.filter { $0 != .zoom || facts.zoomOffered }
    }

    /// The page on screen. A kept page that is no longer offered gives way to the one after it.
    var page: RoomsSetupPage {
        if pages.contains(progress.page) { return progress.page }
        let order = RoomsSetupPage.allCases
        return order.drop { $0 != progress.page }.first { pages.contains($0) } ?? .hello
    }

    private var index: Int { pages.firstIndex(of: page) ?? 0 }

    func isDone(_ step: RoomsSetupPage) -> Bool {
        switch step {
        case .hello: return index > 0
        case .camera: return working(facts.camera, facts.cameraProof) && working(facts.mic, facts.micProof)
        case .screen: return facts.screen
        case .signIn: return facts.signedIn
        case .zoom: return facts.zoomConnected
        case .name: return false
        }
    }

    private func working(_ flag: PermissionFlag, _ proof: SetupProof) -> Bool {
        switch SetupStepRules.state(flag: flag, proof: proof) {
        case .allowed, .allowedNotChecked, .checking: return true
        case .notAsked, .off, .allowedNotWorking: return false
        }
    }

    func mark(_ step: RoomsSetupPage) -> RoomsSetupMark {
        guard step != page else { return .now }
        if isDone(step) { return .done }
        if progress.skipped.contains(step) { return .skipped }
        return (pages.firstIndex(of: step) ?? 0) < index ? .skipped : .toCome
    }

    var canGoBack: Bool { index > 0 }

    /// The next page, the one passed remembered when it was not done.
    mutating func advance() {
        let here = page
        if isDone(here) || here == .hello { progress.skipped.remove(here) } else { progress.skipped.insert(here) }
        if index + 1 < pages.count { progress.page = pages[index + 1] }
    }

    mutating func back() {
        if index > 0 { progress.page = pages[index - 1] }
    }

    /// What to keep before reopening for screen recording: setup carries on at the next step.
    var afterReopen: RoomsSetupProgress {
        var next = self
        next.progress.askedScreen = true
        next.progress.skipped.remove(.screen)
        if next.page == .screen, next.index + 1 < next.pages.count { next.progress.page = next.pages[next.index + 1] }
        return next.progress
    }

    /// Opened again after macOS's own "Quit & Reopen": the screen step that now works is behind.
    var resumed: RoomsSetupProgress {
        guard page == .screen, progress.askedScreen, facts.screen else { return progress }
        var next = self
        next.advance()
        return next.progress
    }

    // MARK: Words

    static func stepName(_ step: RoomsSetupPage) -> String {
        switch step {
        case .hello: return "Welcome"
        case .camera: return "Camera"
        case .screen: return "Screen"
        case .signIn: return "Sign in"
        case .zoom: return "Zoom"
        case .name: return "Your room"
        }
    }

    /// The row of steps, said once.
    var spokenSteps: String {
        let done = pages.filter { mark($0) == .done }.map(Self.stepName)
        let said = "Step \(index + 1) of \(pages.count), \(Self.stepName(page))."
        return done.isEmpty ? said : said + " Done: \(done.joined(separator: ", "))."
    }

    var title: String {
        switch page {
        case .hello: return "Your own green room"
        case .camera: return "Camera and microphone"
        case .screen: return "Share your screen"
        case .signIn: return "Sign in"
        case .zoom: return "Connect your Zoom account"
        case .name: return progress.again ? "That\u{2019}s everything" : "Name your room"
        }
    }

    var line: String {
        switch page {
        case .hello: return "Open a room, bring people in, and record it. Recordings stay on this Mac until you send them."
        case .camera: return "So people can see and hear you."
        case .screen: return "So people can see what you show, and the recording can too."
        case .signIn: return "Signing in gives you:"
        case .zoom: return "Then people can join your room from anywhere, and you let each one in."
        case .name: return progress.again ? "You can change any of it later in Settings." : "You can change it later."
        }
    }

    /// What signing in gives, a line each.
    static let signInGives = ["Questions from your audience", "Operators and moderators you invite",
                              "Your recordings on the web"]

    /// Under the words: how things stand on this page. Nil: nothing to say.
    var note: String? {
        switch page {
        case .hello, .name: return nil
        case .camera:
            if facts.camera == .denied { return "The camera is off for Greenroom. Turn it on in System Settings; this page notices when you come back." }
            if facts.mic == .denied { return "The microphone is off for Greenroom. Turn it on in System Settings; this page notices when you come back." }
            if broken(facts.camera, facts.cameraProof) || broken(facts.mic, facts.micProof) { return SetupStepRules.staleCopyWords }
            if facts.camera == .allowed, facts.noCamera { return "No camera is connected. You can plug one in later." }
            return nil
        case .screen:
            if facts.screen { return "Screen recording is allowed." }
            if progress.askedScreen { return "Turn on \(AppIdentity.appName) in System Settings, then reopen Greenroom. Setup carries on from here." }
            return "Once you turn it on, macOS needs Greenroom reopened. Setup carries on from here."
        case .signIn:
            switch facts.account {
            case .signedIn(let name, let email): return "Signed in as \(name.isEmpty ? email : name)."
            case .signingIn: return "Finish signing in in your browser."
            case .signedOut(let problem): return problem ?? "Everything else works without it."
            }
        case .zoom:
            if facts.zoomConnected { return "Your Zoom account is connected." }
            return facts.signedIn ? nil : "Sign in to Greenroom first."
        }
    }

    private func broken(_ flag: PermissionFlag, _ proof: SetupProof) -> Bool {
        SetupStepRules.state(flag: flag, proof: proof) == .allowedNotWorking
    }

    // MARK: Buttons

    /// The one filled button.
    var primary: RoomsSetupButton {
        func button(_ press: RoomsSetupPress, _ title: String) -> RoomsSetupButton { .init(press: press, title: title) }
        let goOn = button(.goOn, "Continue")
        switch page {
        case .hello: return button(.start, "Set up Greenroom")
        case .camera:
            if facts.asking { return button(.waiting, "Waiting for your answer\u{2026}") }
            if facts.camera == .denied { return button(.openCameraSettings, "Open System Settings") }
            if facts.mic == .denied { return button(.openMicSettings, "Open System Settings") }
            if facts.camera == .notAsked { return button(.askCameraAndMic, "Allow camera and microphone") }
            if facts.mic == .notAsked { return button(.askCameraAndMic, "Allow microphone") }
            if broken(facts.camera, facts.cameraProof) { return button(.openCameraSettings, "Open System Settings") }
            if broken(facts.mic, facts.micProof) { return button(.openMicSettings, "Open System Settings") }
            return goOn
        case .screen:
            if facts.screen { return goOn }
            return progress.askedScreen ? button(.reopen, "Reopen Greenroom") : button(.askScreen, "Allow screen sharing")
        case .signIn:
            switch facts.account {
            case .signedIn: return goOn
            case .signingIn: return button(.openSignInPage, "Open the page again")
            case .signedOut: return button(.signIn, "Sign in")
            }
        case .zoom:
            if facts.zoomConnected { return goOn }
            return facts.signedIn ? button(.connectZoom, "Connect your Zoom account") : button(.signIn, "Sign in")
        case .name: return progress.again ? button(.finish, "Done") : button(.finish, "Open my first room")
        }
    }

    /// The quiet buttons beside it.
    var quiet: [RoomsSetupButton] {
        switch page {
        case .hello: return progress.again && progress.update != true ? [] : [.init(press: .skipAll, title: "Skip setup")]
        case .name: return []
        default: break
        }
        var buttons: [RoomsSetupButton] = []
        if page == .screen, !facts.screen, progress.askedScreen {
            buttons.append(.init(press: .openScreenSettings, title: "Open System Settings"))
        }
        if page == .signIn, case .signingIn = facts.account {
            buttons.append(.init(press: .cancelSignIn, title: "Cancel"))
        }
        if primary.press != .goOn { buttons.append(.init(press: .notNow, title: "Not now")) }
        return buttons
    }
}
