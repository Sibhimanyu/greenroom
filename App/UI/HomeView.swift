//
//  HomeView.swift
//  Greenroom
//
//  Home, "Direction A: Picture first" (DESIGN.md decisions log, 2026-11-13).
//
//  Calmer (DESIGN.md, 2026-11-13): setup is ONE summary line with an Edit
//  button that unfolds the five tiles in place; readiness is one "Ready" chip
//  (or only the problems); the primary button and its menu are one shape.
//  Left, a 16:9 card showing the look the class will see. Right, the few
//  things that change a start: a name (or the meeting to join), the setup
//  line, the readiness chip, and ONE button that follows the mode. A last
//  session line sits under both. The New / Join / Record switcher lives in
//  the window toolbar (ContentView).
//
//  The card draws the look from the working copy's own numbers
//  (`WebcamShapePreview`), so the camera is NOT on just because Home is
//  visible. "Show live" asks for the same preview Settings -> Layouts and the
//  Record view use (`startShapePreview`) and it is turned off again when
//  Home goes away or a start begins.
//
//  Nothing here owns logic. Each chip makes one change to the Meeting setup (saved into the
//  active layout before a meeting, for this meeting during one; the setup tells the Stage);
//  the button calls `start()`.
//
import AVFoundation
import SwiftUI

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var coordinator: CoordinatorController
    /// My Stage sessions still to come, listed in My Meetings beside the Zoom meetings (signed in only).
    @ObservedObject var crewClient = CrewInviteClient.shared
    @Environment(\.openSettings) var openSettings
    @Environment(\.undoManager) var undoManager
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    /// The status log's disclosure. Owned by ContentView, which sizes the
    /// window for it.
    @Binding var statusShown: Bool
    /// The picture is hidden until asked for (DESIGN.md, 2026-11-14): the
    /// owner's choice, kept per Mac by ContentView, which also grows the window.
    @Binding var previewShown: Bool
    /// Whether the card is drawn. It outlives `previewShown` by the window's
    /// shrink, so a collapse reveals nothing but a closing curtain.
    let previewMounted: Bool
    /// The picture's real aspect, reported up so the window can size the card.
    @Binding var pictureAspect: CGFloat


    @State var showLive = false
    /// Meeting or Recording (R25). Remembered for the run only (`PreviewModeMemory`), never saved.
    @State var previewMode = PreviewModeMemory.mode
    /// The plain camera and the screen for the drawn boards (R25), only while a board needs them.
    @StateObject var modeFeeds = PreviewModeFeeds()
    /// The window is on screen to the person (`HomePreviewRules.windowSeen`), after the stop debounce.
    @State var windowSeen = true
    @State var pauseTask: Task<Void, Never>?
    /// The live preview was asked for but no picture came, even after one
    /// automatic restart: the card says so and offers Try again.
    @State var previewStalled = false
    /// This Home's claim on the shared preview (CoordinatorController.PreviewViewer).
    @State var previewID = UUID()
    /// What the preview card shows: the picture the class sees, or how your
    /// screen is laid out (owner, 2026-11-16: "preview the layout and all").
    @State var cameras: [LocalDeviceResolver.Camera] = []
    @State var microphones: [LocalDeviceResolver.Microphone] = []
    @State var displays: [DisplayInfo] = []
    @State var apps: [(bundleID: String, name: String)] = []
    @State var windows: [ShareTarget.Window] = []
    @State var walkingWindows = false
    @State var screenAllowed = StageCompositor.screenRecordingGranted
    @State var cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
    @State var cameraOpen = false
    /// R42.7: the phone pairing sheet, opened from the Camera pop-out.
    @State var phonePairing = false
    @State var shareOpen = false
    @State var layoutOpen = false
    @State var recordOpen = false
    @State var micOpen = false
    @State var moreOpen = false
    /// Stage only: the Questions button's pop-out (StagePopouts.swift).
    @State var questionsOpen = false
    /// Only ever started while a session is live, when the microphone is
    /// already in use: see `micMeter`. Held, not observed: the level changes
    /// about 47 times a second, and only `LiveMiniMeter` watches it, so Home
    /// does not redraw (and re-resolve its layout) on every one. Made on first
    /// use, since it owns an audio engine.
    @State var meter: MicLevelMonitor?
    /// The meter was started for the bar under the preview (R27), so only the bar's rules stop it.
    @State var barListening = false

    // MARK: Derived

    var startDisabled: Bool { coordinator.startActionDisabled }
    /// R115.5: "live" is a session being up: a meeting, or a Record or Stage session, starting or running, and between its
    /// takes too (it used to leave a Record session out).
    var isLive: Bool { coordinator.phase.isSessionUp }
    var mode: MeetingMode { coordinator.meetingMode }

    var body: some View {
        #if DEBUG
        let _ = Self._printChanges()   // crash hunt 2026-12-15 (Greenroom-body-changes.log); remove when found
        #endif
        // One column, top to bottom. Extra window height is shared out above
        // and below the block, so a tall window never leaves dead space under
        // only one end.
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: Self.cardGutter) {
                    setupColumn
                        .frame(minWidth: Self.contentWidth, maxWidth: .infinity)
                    if previewMounted {
                        // The row is the card's height (`rowHeight`); the column
                        // sits centred beside it.
                        // At most its natural width; in a tighter window it takes what is left beside
                        // the column and the picture scales down inside it (R25.7), never past the edge.
                        pictureCard
                            .frame(minWidth: 0, maxWidth: Self.cardWidth(aspect: pictureAspect))
                            .layoutPriority(1)
                            .transition(.opacity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if statusShown {
                    statusLog.frame(maxWidth: .infinity).padding(.top, 12)
                }
                if mode == .stage { UpcomingHomeCard(coordinator: coordinator).padding(.top, 12) }   // crew invites: planned sessions
            }
            // Side margins come from ContentView (one value, sideMargin).
            Spacer(minLength: 0)
        }
        // The window sizes the card from the picture's real shape.
        .onChange(of: frameAspect) { _, a in
            // Only a real picture moves it (PreviewFrameRules.heldAspect): leaving for a
            // page stops the camera, and the default aspect then reset the card wider than
            // the window Home returns to.
            let held = PreviewFrameRules.heldAspect(current: pictureAspect, live: aspectKnown ? a : nil)
            if held != pictureAspect { pictureAspect = held }
            if aspectKnown { coordinator.lastPictureAspect = held }
        }
        // R117: every input of `syncModeFeeds` in ONE value, so the feeds follow whatever changes what the preview draws
        // (In my video flipped the shown picture to the program while nothing asked the program for it: a blank preview).
        .onChange(of: modeFeedInputs) { _, _ in syncModeFeeds() }
        .onAppear {
            coordinator.loadSecretsIfNeeded()
            refreshDevices()
            refreshPermissions()
            refreshShareLists()
            if coordinator.stageLive { startMeter() }
            syncMicBar()
            // The card opens with Home (owner, 2026-11-16), so its picture is live too.
            if previewShown, windowSeen { startLive() }
        }
        .onDisappear {
            pauseTask?.cancel()
            modeFeeds.stop()
            stopLive()
            meter?.stop()
            barListening = false
        }
        // The camera runs while the card is open on Home, and stops when it
        // folds (or Home goes away, or a start begins).
        .onChange(of: previewShown) { _, shown in if shown, windowSeen { startLive() } else { stopLive() } }
        .onChange(of: coordinator.isRunning) { _, running in
            if running { stopLive() } else if previewShown, coordinator.mainPage.isHome, windowSeen { startLive() }
        }
        .onChange(of: coordinator.mainPage.isHome) { _, home in
            if !home { stopLive() } else if previewShown, !coordinator.isRunning, windowSeen { startLive() }
        }
        // A covered, minimised, other-Space or hidden window lets the camera go (onDisappear does not
        // fire for those). Stopping waits a beat so a brief occlusion does not thrash the camera;
        // being seen again starts it at once.
        .background(WindowSeenReader { seen in
            pauseTask?.cancel()
            if seen {
                windowSeen = true
                if HomePreviewRules.shouldRun(homeShown: coordinator.mainPage.isHome, previewShown: previewShown,
                                              sessionRunning: coordinator.isRunning, windowSeen: true) { startLive() }
            } else {
                pauseTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(HomePreviewRules.stopDelay * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    windowSeen = false
                    stopLive()
                }
            }
        })
        .onChange(of: coordinator.stageLive) { _, live in
            if live { startMeter() } else if !barListening { meter?.stop() }
            syncMicBar()
        }
        // R58.5: the Meeting-mode Recording pop-out has no tile in Record mode; close it rather than leave it floating.
        .onChange(of: mode) { _, _ in if RecordTileRules.closesRecordPopout(session: coordinator.sessionMode) { recordOpen = false } }
        // R117: one value from every input of the decision (page, window, session, the bar's face), not a trigger per input.
        .onChange(of: micBarShouldListen) { _, _ in syncMicBar() }
        .onChange(of: coordinator.micDeviceUID) { _, _ in syncMicBar() }
        .onChange(of: coordinator.shareTarget.kind) { _, _ in refreshShareLists() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            guard windowSeen else { return }
            refreshPermissions()
            syncMicBar()
            refreshShareLists()
            keepPreviewHonest()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in refreshDevices() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in refreshDevices() }
        // R42.3: a paired phone that connects or goes is one more camera in the list, or one less.
        .onReceive(coordinator.wifiCamera.$state.map(\.devices).removeDuplicates()) { _ in refreshDevices() }   // R47.2: any state change
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = DisplayResolver.connectedDisplays()
        }
        #if DEBUG
        // DebugTour `popup name=`: opens one dock popup, as its button does.
        .onReceive(NotificationCenter.default.publisher(for: .debugTourPopup)) { note in
            let name = note.userInfo?["name"] as? String ?? ""
            cameraOpen = name == "camera"; shareOpen = name == "share"
            layoutOpen = name == "layout"; recordOpen = name == "record"; micOpen = name == "mic"
            moreOpen = name == "more"; questionsOpen = name == "questions"
        }
        #endif
    }


    // MARK: Refresh

    func refreshDevices() {
        cameras = LocalDeviceResolver.availableCamerasWithPaired()   // R47.1: paired devices that are away are listed too
        microphones = LocalDeviceResolver.availableMicrophones()
        displays = DisplayResolver.connectedDisplays()
    }

    func refreshPermissions() {
        screenAllowed = StageCompositor.screenRecordingGranted
        cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
    }

    /// Both lists, whatever is picked now: the Share menu offers every app and
    /// every window at once. Set only when they changed, so the 2s tick does
    /// not redraw Home for nothing. Windows arrive a moment later.
    func refreshShareLists() {
        let freshApps = ShareTarget.runningApps()
        if freshApps.map(\.bundleID) != apps.map(\.bundleID) || freshApps.map(\.name) != apps.map(\.name) {
            apps = freshApps
        }
        // The window list is the slow one (it walks every window on the
        // system), so it is read off the main thread; one walk at a time.
        guard !walkingWindows else { return }
        walkingWindows = true
        let sizes = NSScreen.screens.map(\.frame.size)
        Task.detached(priority: .utility) {
            var seen = Set<String>()
            let fresh = ShareTarget.windows(displaySizes: sizes).filter { seen.insert($0.key).inserted }
            await MainActor.run {
                walkingWindows = false
                if fresh != windows { windows = fresh }
            }
        }
    }


    /// Settings on the named tab (`SettingsTabs`), e.g. "devices".
    func openSettingsTab(_ tab: String) {
        openSettings()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .showSettingsTab, object: tab)
        }
    }
}


@MainActor
enum PreviewModeMemory {
    static var mode = PreviewMode.default
}
