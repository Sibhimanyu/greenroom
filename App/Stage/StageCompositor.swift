//
//  StageCompositor.swift
//  Greenroom
//
//  The class picture, made in-process: the shared screen, then the live
//  camera shaped and placed over it, at a fixed clock, handed to whoever
//  subscribed. The geometry is in StageRenderer.swift.
//
//  Threads. Drawing happens on `renderQueue` (userInteractive, serial) and
//  nowhere else; never the main thread. Inputs arrive on their own capture
//  queues and are dropped into `StageInputBoard`, a lock around "latest of
//  each". A tick reads the board and draws what is there; an input that has
//  not delivered is skipped, nothing waits.
//
//  Live changes never blank the picture. Layout, shape and look are swapped
//  on the render queue between ticks. A new share target is started beside
//  the old one, and only replaces it when its first frame has arrived.
//
import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation

/// Plain-language, observable state for the coordinator to show later.
/// Mutated on the main thread only.
final class StageStatus: ObservableObject {
    @Published fileprivate(set) var isRunning = false
    /// The screen capture is running and has delivered a picture. (A still
    /// screen delivers no new frames, so this is not "a frame this second".)
    @Published fileprivate(set) var screenLive = false
    /// One entry per camera slot: a frame arrived in the last two seconds.
    @Published fileprivate(set) var camerasLive: [Bool] = []
    /// One entry per camera slot: that camera's green screen is found now (R67.4). Plain values.
    @Published fileprivate(set) var greenScreenFound: [Bool] = []
    /// False while background removal finds nobody in slot 0's camera.
    @Published fileprivate(set) var personInView = true
    /// What is being shared ("Keynote", "Chrome \u{2013} Lesson plan"), nil for a display.
    @Published fileprivate(set) var shareLabel: String?
    /// The app whose slide show the capture has moved to (phase 6); nil while
    /// the chosen window itself is shown.
    @Published fileprivate(set) var followingApp: String?
    /// Why the picked app or window was not shared and the display was.
    @Published fileprivate(set) var shareFallback: String?
    /// A saved display was not plugged in and the main display was used.
    @Published fileprivate(set) var displayFellBack = false
    @Published fileprivate(set) var lastError: String?
    /// Slot 0's camera is gone and another stands in: a sentence for the log.
    /// Nil while the chosen camera is the one in use.
    @Published fileprivate(set) var cameraStandIn: String?
}

/// Latest picture from each input, behind one lock.
final class StageInputBoard {
    /// `seq` changes whenever a new picture arrives or the whiteboard page changes, so a layer recorder can
    /// tell a repeated tick from a new picture without comparing pixels.
    struct Screen { var image: CIImage; var wholeDisplay: Bool; var seq: UInt64 = 0 }
    struct Snapshot {
        var screen: Screen?
        var slotUIDs: [String]
        var cameras: [String: CutoutPublisher.Frame]
        var cameraAge: [String: TimeInterval]
        /// What the screen is, from `ShareSurfaceRules` (R70): the page, a capture, or nothing.
        var plan = ShareSurfaceRules.Plan(content: .capture)
        var whiteboardMode: Bool { plan.drawsPage }
    }

    private let lock = NSLock()
    private var screen: Screen?
    /// The whiteboard page (phase 5). While `whiteboardMode` is on it IS the
    /// screen: the snapshot hands it out in place of a captured one.
    private var plan = ShareSurfaceRules.Plan(content: .capture)
    private var whiteboardPage: CIImage?
    private var whiteboardSeq: UInt64 = 0
    private var nextSeq: UInt64 = 0
    private var activeScreen: UUID?
    private var pendingScreen: UUID?
    private var slotUIDs: [String] = []
    private var cameras: [String: CutoutPublisher.Frame] = [:]
    private var cameraTime: [String: TimeInterval] = [:]

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        // R70.2: the share plan alone says which picture is "the screen"; one never stands in for the other.
        let shown: Screen?
        // Stage mode: the presenter's picture, read fresh each frame (it changes without a call to us).
        let slides = plan.drawsPresentation ? PresentationFeed.shared.latestPicture() : (image: nil, seq: 0)
        switch ShareSurfaceRules.picked(plan, hasCapture: screen != nil, hasPage: whiteboardPage != nil, hasPresentation: slides.image != nil) {
        case .capture: shown = screen
        case .page: shown = whiteboardPage.map { Screen(image: $0, wholeDisplay: true, seq: whiteboardSeq) }
        case .presentation: shown = slides.image.map { Screen(image: $0, wholeDisplay: true, seq: slides.seq) }
        case .nothing: shown = nil
        }
        // R42.2: a phone that stopped sending counts as no picture (the meeting must not freeze on its last frame).
        var shownCameras = cameras
        for (uid, at) in cameraTime where Camera2Rules.isWifiPhone(uid) && !PhoneCameraRules.isFresh(age: now - at) {
            shownCameras[uid] = nil
        }
        return Snapshot(screen: shown, slotUIDs: slotUIDs, cameras: shownCameras,
                        cameraAge: cameraTime.mapValues { now - $0 }, plan: plan)
    }

    /// R10 (shape-preview): whether cameras are chosen, and seconds since the freshest one sent a frame
    /// (nil when none has yet).
    func cameraFreshness() -> (hasSlots: Bool, freshestAge: TimeInterval?) {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        let ages = slotUIDs.compactMap { cameraTime[$0].map { now - $0 } }
        return (!slotUIDs.isEmpty, ages.min())
    }

    /// Seconds since each chosen camera's last picture (nil: none yet), and whether there is a screen picture at all.
    func pictureFacts() -> (cameraAges: [TimeInterval?], hasScreen: Bool) {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        return (slotUIDs.map { cameraTime[$0].map { now - $0 } }, screen != nil)
    }

    func setSlots(_ uids: [String]) {
        lock.lock(); defer { lock.unlock() }
        slotUIDs = uids
        for uid in Array(cameras.keys) where !uids.contains(uid) { cameras[uid] = nil; cameraTime[uid] = nil }
    }

    func setCamera(_ uid: String, _ frame: CutoutPublisher.Frame) {
        lock.lock(); defer { lock.unlock() }
        cameras[uid] = frame
        cameraTime[uid] = ProcessInfo.processInfo.systemUptime
    }

    func raw(slot: Int) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        guard slotUIDs.indices.contains(slot) else { return nil }
        return cameras[slotUIDs[slot]]?.raw
    }

    func setSurface(_ plan: ShareSurfaceRules.Plan) { lock.lock(); self.plan = plan; lock.unlock() }
    func setWhiteboardPage(_ page: CIImage?) { lock.lock(); whiteboardPage = page; nextSeq += 1; whiteboardSeq = nextSeq; lock.unlock() }

    func expectScreen(_ id: UUID) { lock.lock(); pendingScreen = id; lock.unlock() }
    func dropPending(_ id: UUID) { lock.lock(); if pendingScreen == id { pendingScreen = nil }; lock.unlock() }
    func clearScreen() { lock.lock(); screen = nil; activeScreen = nil; pendingScreen = nil; lock.unlock() }

    /// Returns true when this frame promoted a pending source to active.
    var activeScreenID: UUID? { lock.lock(); defer { lock.unlock() }; return activeScreen }

    func offerScreen(_ buffer: CVPixelBuffer, wholeDisplay: Bool, from id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if id == activeScreen {
            nextSeq += 1
            screen = Screen(image: CIImage(cvPixelBuffer: buffer), wholeDisplay: wholeDisplay, seq: nextSeq)
            return false
        }
        if id == pendingScreen {
            activeScreen = id; pendingScreen = nil
            nextSeq += 1
            screen = Screen(image: CIImage(cvPixelBuffer: buffer), wholeDisplay: wholeDisplay, seq: nextSeq)
            return true
        }
        return false
    }
}

final class StageCompositor: StageFrameSource, StageLayerSource, StageScreenFeed {

    let outputSize: CGSize
    let frameRate: Int
    let status = StageStatus()
    /// The window being shared closed, or its app quit (main queue, once). The coordinator turns sharing off.
    var onSharedWindowClosed: (() -> Void)?

    private let sinks = StageSinkList()
    /// Layer recorders (docs/specs/recording-layers.md R11): told what each tick was drawn from.
    private let layerSinks = StageLayerSinkList()
    private let renderer: StageRenderer
    private let pool: StageBufferPool
    private let board = StageInputBoard()
    private let renderQueue = DispatchQueue(label: "greenroom.stage.render", qos: .userInteractive)
    private let controlQueue = DispatchQueue(label: "greenroom.stage.control", qos: .userInitiated)
    private var timer: DispatchSourceTimer?

    // Render-queue state.
    private var scene = StageScene()
    private var slotUIDs: [String] = []
    private var fadeBegan: TimeInterval = 0
    private var fadeLength: TimeInterval = 0
    private var lastStatusPush: TimeInterval = 0
    private var lastPushed: (Bool, [Bool])?

    // Control state, only touched under `lock`.
    private let lock = NSLock()
    private var publishers: [String: CutoutPublisher] = [:]
    private var screenSources: [UUID: StageScreenSource] = [:]
    private var shareKey: String?
    private var screenGeneration = 0
    /// Retry/backoff and log decisions for a capture that is lost (under `lock`).
    private var recovery = ScreenRecovery()
    private var wakeObservers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var running = false
    /// The screen was wanted but Screen Recording was off. `update` tries again
    /// once it is on, without the caller having to change anything.
    private var waitingForPermission = false
    /// The configuration most recently applied, so a display change can
    /// rebuild the capture without being handed it again.
    private var lastConfiguration: StageConfiguration?
    /// What the running screen capture was built against (see DisplayPlan).
    private var activeCapture = DisplayPlan.Capture(activeUUID: nil, preferredUUID: "", fellBack: false,
                                                    activePixelSize: nil, isWholeDisplay: true)

    init?(size: CGSize = CGSize(width: 1920, height: 1080), frameRate: Int = 30) {
        guard let pool = StageBufferPool(size: size) else { return nil }
        self.pool = pool
        outputSize = size
        self.frameRate = frameRate
        renderer = StageRenderer(canvas: size)
    }

    func addSink(_ sink: StageFrameSink) { sinks.add(sink) }
    func addLayerSink(_ sink: StageLayerSink) { layerSinks.add(sink) }
    func removeLayerSink(_ sink: StageLayerSink) { layerSinks.remove(sink) }
    /// The last frame's camera alpha (StageRenderer.lastCameraCoverage).
    /// Read on the render queue from a sink, it belongs to the frame being delivered.
    var lastCameraCoverage: CIImage? { renderer.lastCameraCoverage }
    /// Shape-preview R10: are cameras chosen, and how fresh is the newest camera frame. Any thread.
    var cameraFreshness: (hasSlots: Bool, freshestAge: TimeInterval?) { board.cameraFreshness() }

    /// R130: each camera's picture age, and whether a wanted screen capture is down. A still screen sends no new frames, so
    /// the screen is judged by the capture being lost, never by age.
    func pictureHealth() -> (cameraAges: [TimeInterval?], screenDown: Bool) {
        let facts = board.pictureFacts()
        lock.lock(); defer { lock.unlock() }
        let wantsScreen = running && lastConfiguration.map {
            $0.normalizedLayout.showsContent && ShareSurfaceRules.plan(kind: $0.share.kind).capturesScreen
        } == true
        return (facts.cameraAges, wantsScreen && (recovery.inOutage || !facts.hasScreen))
    }
    func removeSink(_ sink: StageFrameSink) { sinks.remove(sink) }

    /// Where the capture's sound goes: one handler, the sound router (docs/specs/meeting-audio.md). Called on the capture queue.
    /// `.macSound` when the capture hears the Mac, `.ownShare` when it is the owner's shared sound (R11.7: one place only).
    /// S18: told on each owner-screen frame (the Projector), and whether the capture runs at up to 60 (while it is open).
    private let screenArrival = LockedBox<(() -> Void)?>(nil)
    private let fastScreenCapture = LockedBox<Bool>(false)
    private let soundHandler = LockedBox<((SoundRoutes.Source, CMSampleBuffer) -> Void)?>(nil)
    var onSound: ((SoundRoutes.Source, CMSampleBuffer) -> Void)? {
        get { soundHandler.load() }   // R103: never `withLock { $0 }` for a function, it grows on every read
        set { soundHandler.store(newValue) }
    }

    // MARK: Drawing and the whiteboard (phase 5)

    /// The marks drawn on the screen, as a picture the shape of the screen
    /// (`AnnotationMarksRenderer`); nil for none. The renderer fits it over
    /// the screen content, so marks show in the meeting and the recording.
    private let marksOverlay = LockedBox<CIImage?>(nil)
    func setMarksOverlay(_ overlay: StageMarksOverlay?) {
        let image = overlay.map { CIImage(cgImage: $0.image) }
        marksOverlay.store(image)
    }

    /// The whiteboard page, drawn by the whiteboard window. Used as the
    /// screen while the share is `.whiteboard`.
    func setWhiteboardPage(_ page: CGImage?) { board.setWhiteboardPage(page.map { CIImage(cgImage: $0) }) }

    // MARK: Where the screen is in the picture

    /// What the live capture shows, right now, in global CoreGraphics points
    /// (top-left origin): the whole display, or the followed window's current
    /// frame. Nil when nothing is captured. For the recording border.
    func capturedScreenFrame(onThisDesktop: Bool = false) -> CGRect? {
        lock.lock()
        let source = board.activeScreenID.flatMap { screenSources[$0] }
        lock.unlock()
        return source?.capturedFrame(onThisDesktop: onThisDesktop)
    }

    /// The window being captured, nil for a whole display.
    func capturedWindowID() -> CGWindowID? {
        lock.lock()
        let source = board.activeScreenID.flatMap { screenSources[$0] }
        lock.unlock()
        return source?.followedWindowID
    }

    /// What to bring to the front when a recording starts (see StageScreenSource).
    func capturedFrontTarget() -> (bundleID: String?, pid: pid_t?, windowID: CGWindowID?)? {
        lock.lock()
        let source = board.activeScreenID.flatMap { screenSources[$0] }
        lock.unlock()
        return source?.frontTarget
    }

    /// The live capture follows one window, so drawing is confined to it.
    func followsWindow() -> Bool {
        lock.lock()
        let source = board.activeScreenID.flatMap { screenSources[$0] }
        lock.unlock()
        return source?.followsWindow ?? false
    }

    /// Maps a point on the real screen to where that spot is in the finished
    /// video: 0...1, top-left origin, over the whole canvas. Nil when the
    /// point is not on the shared content (outside the display or window being
    /// captured) or no screen is drawn right now (nothing shared, or layout
    /// with content off).
    ///
    ///   source  = captured display's frame, or the followed window's CURRENT
    ///             frame (global CG points, top-left origin)
    ///   u, v    = (p - source.origin) / source.size
    ///   rect    = where `StageRenderer.compose` drew the screen in the last
    ///             frame (canvas px, top-left): fitted + letterboxed into the
    ///             full-frame box, the window margin box or the presenter panel
    ///   x, y    = (rect.minX + u * rect.width) / canvas.width, likewise y
    ///
    /// Both halves are read at call time, so a window that moved or a layout
    /// that changed mid-recording is followed.
    func videoPosition(ofGlobalPoint p: CGPoint) -> CGPoint? {
        guard let rect = renderer.lastContentRect, rect.width > 0, rect.height > 0 else { return nil }
        lock.lock()
        let source = board.activeScreenID.flatMap { screenSources[$0] }
        lock.unlock()
        guard let frame = source?.capturedFrame(), frame.width > 1, frame.height > 1,
              frame.contains(p) else { return nil }
        let u = (p.x - frame.minX) / frame.width
        let v = (p.y - frame.minY) / frame.height
        return CGPoint(x: (rect.minX + u * rect.width) / outputSize.width,
                       y: (rect.minY + v * rect.height) / outputSize.height)
    }

    // MARK: Permission

    /// Whether ScreenCaptureKit will deliver. Does not prompt.
    static var screenRecordingGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows macOS's prompt the first time; after a refusal it opens the
    /// System Settings pane instead (once per launch), the only place the
    /// answer can change.
    @MainActor static func requestScreenRecordingAccess() {
        if CGRequestScreenCaptureAccess() { return }
        StageScreenSource.openPermissionPaneOnce()
    }

    // MARK: Control

    /// Starts the clock and opens the inputs. Safe to call again: it then
    /// behaves as `update`.
    func start(_ configuration: StageConfiguration) {
        lock.lock()
        let already = running
        running = true
        lock.unlock()
        apply(configuration)
        guard !already else { return }
        lock.lock(); startWatchingWake(); lock.unlock()
        post { $0.isRunning = true; $0.lastError = nil }
        renderQueue.async { [self] in
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: renderQueue)
            t.schedule(deadline: .now(), repeating: 1.0 / Double(frameRate), leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    /// Changes layout, shape, look, share target or cameras while running.
    /// Nothing here blanks the picture.
    func update(_ configuration: StageConfiguration) { apply(configuration) }

    /// Where the display was drawn in the last frame (canvas pixels, top-left
    /// origin), or nil when no screen was drawn.
    var lastContentRect: CGRect? { renderer.lastContentRect }

    func stop() {
        lock.lock()
        running = false
        screenGeneration += 1
        let cams = Array(publishers.values), screens = Array(screenSources.values)
        publishers = [:]; screenSources = [:]; shareKey = nil
        PhoneCameraFeed.shared.setStageReceiver(nil)
        activeCapture.activeUUID = nil
        recovery.reset()
        stopWatchingWake()
        lock.unlock()
        cams.forEach { $0.stop() }
        screens.forEach { $0.stop(because: "the picture was stopped") }
        board.setSlots([]); board.clearScreen()
        renderQueue.async { [self] in timer?.cancel(); timer = nil }
        post {
            $0.isRunning = false; $0.screenLive = false; $0.camerasLive = []; $0.greenScreenFound = []
            $0.shareLabel = nil; $0.shareFallback = nil; $0.followingApp = nil
            MainActor.assumeIsolated { ShareVisibleWindows.setCaptureFellBack(false) }
        }
    }

    /// Cuts, or crossfades, to the camera in `slot`. The timing is
    /// `switchCamera`'s: smoothstep up for the incoming camera, one minus its
    /// square down for the outgoing one.
    func cut(toSlot slot: Int, fade: TimeInterval) {
        renderQueue.async { [self] in
            guard slot != scene.liveSlot else { return }
            let outgoing = scene.liveSlot
            scene.liveSlot = slot
            if fade > 0 {
                scene.fade = (outgoing, 0)
                fadeBegan = ProcessInfo.processInfo.systemUptime
                fadeLength = fade
            } else {
                scene.fade = nil
            }
        }
    }

    /// The most recent raw frame from the camera in `slot`, for
    /// CameraDirector. Opened cameras keep delivering while hidden, so the
    /// director can look through one the class cannot see.
    func latestCameraFrame(slot: Int) -> CVPixelBuffer? { board.raw(slot: slot) }

    // MARK: Applying a configuration

    private func apply(_ cfg: StageConfiguration) {
        let layout = cfg.normalizedLayout
        // R54: no shapes any more, so the camera picture always gets its look (R49).
        let background = cfg.cameraBackground

        // Cameras wanted: none when "No camera" was chosen.
        let uids = layout.opensCamera ? cfg.cameraUIDs : []
        board.setSlots(uids)
        board.setSurface(ShareSurfaceRules.plan(kind: cfg.share.kind))

        renderQueue.async { [self] in
            scene.layout = layout
            scene.background = background
            scene.backgroundImage = cfg.cameraBackgroundImage
            slotUIDs = uids
            if scene.liveSlot >= uids.count { scene.liveSlot = 0; scene.fade = nil }
        }

        lock.lock()
        lastConfiguration = cfg
        let key = "\(cfg.share.kind.rawValue)|\(cfg.share.appBundleID)|\(cfg.share.windowTitle)|\(cfg.displayUUID)|\(cfg.captureSystemAudio)|\(cfg.captureShareSound)"
        let permissionArrived = waitingForPermission && Self.screenRecordingGranted
        let restartScreen = key != shareKey || permissionArrived
        // Cleared here, in the same locked step that bumps the round. It used
        // to be cleared later inside syncScreen, so two applies in quick
        // succession (the permission watcher, then a tile click) each saw
        // "waiting" and each bumped the round: the first capture was started
        // and then stopped as superseded a few dozen milliseconds later.
        if permissionArrived { waitingForPermission = false }
        if restartScreen { shareKey = key; screenGeneration += 1; recovery.reset() }
        let generation = screenGeneration
        lock.unlock()
        if restartScreen {
            StageScreenSource.log("Screen wanted: \(cfg.share.kind.rawValue)\(cfg.share.appBundleID.isEmpty ? "" : " " + cfg.share.appBundleID)\(cfg.share.windowTitle.isEmpty ? "" : " \u{201C}" + cfg.share.windowTitle + "\u{201D}"), display \(cfg.displayUUID.isEmpty ? "automatic" : cfg.displayUUID) (round \(generation)).")
        }

        controlQueue.async { [self] in syncCameras(uids: uids, background: background, backgroundImage: cfg.cameraBackgroundImage, wantsPersonMask: cfg.wantsPersonMask) }
        if restartScreen { Task.detached { [self] in await syncScreen(cfg, generation: generation) } }
    }

    // MARK: Wake and unlock

    /// The Mac woke or was unlocked while the capture is lost: try now rather
    /// than at the next 5 s tick. Does nothing while the capture is fine.
    private func kickScreen(_ why: String) {
        lock.lock()
        let cfg = lastConfiguration, isRunning = running, lost = recovery.inOutage
        guard isRunning, lost, let cfg, cfg.share.kind.capturesScreen else { lock.unlock(); return }
        _ = why
        screenGeneration += 1   // retires the waiting retry; this attempt carries on the loop
        let generation = screenGeneration
        lock.unlock()
        Task.detached { [self] in
            // Displays are listed a moment after the wake notice.
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard isCurrent(generation) else { return }
            await syncScreen(cfg, generation: generation)
        }
    }

    private func startWatchingWake() {
        guard wakeObservers.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter, dn = DistributedNotificationCenter.default()
        let wake: (String) -> (Notification) -> Void = { [weak self] why in { _ in self?.kickScreen(why) } }
        wakeObservers = [
            (ws, ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: nil, using: wake("display woke"))),
            (ws, ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil, using: wake("Mac woke"))),
            (dn, dn.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: nil, using: wake("screen unlocked"))),
        ]
    }

    private func stopWatchingWake() {
        wakeObservers.forEach { $0.center.removeObserver($0.token) }
        wakeObservers = []
    }

    // MARK: Displays coming and going

    /// Called once the displays have settled after a plug or unplug.
    ///
    /// The picture never goes black: a replacement capture is started BESIDE
    /// the old one and only takes over when it has delivered its first frame
    /// (see `retireScreens` in `syncScreen`), so until then the class keeps
    /// seeing the last frame. A capture that is working is left alone, except
    /// to go back to the chosen display when it had fallen back to the main
    /// one and the chosen one has returned.
    func displaysDidChange(connected: [DisplayPlan.Display], main: String?, displaySetChanged: Bool) {
        lock.lock()
        let cfg = lastConfiguration, isRunning = running
        let capture = activeCapture
        lock.unlock()
        guard isRunning, let cfg, cfg.share.kind.capturesScreen, Self.screenRecordingGranted else { return }

        let decision: DisplayPlan.Decision
        if capture.activeUUID == nil {
            decision = .rebuild("the screen capture isn\u{2019}t running; trying again now the displays have settled")
        } else {
            decision = DisplayPlan.decide(capture: capture, connected: connected,
                                          displaySetChanged: displaySetChanged, main: main)
        }
        switch decision {
        case .keep:
            StageScreenSource.log("Displays changed; the screen capture is on a display that is still there, so it stays as it is.")
        case .rebuild(let reason):
            lock.lock()
            screenGeneration += 1
            let generation = screenGeneration
            lock.unlock()
            StageScreenSource.log("Displays changed: \(reason). The class keeps seeing the last picture until the new capture has one (round \(generation)).")
            Task.detached { [self] in await syncScreen(cfg, generation: generation, retries: 3) }
        }
    }

    // MARK: Cameras

    /// Every camera open at once, like `ensureCameraInputs`: a cut is a
    /// change of which one is drawn, nothing to open and nothing to wait for.
    /// Cameras already open are left alone so the picture does not blink.
    private func syncCameras(uids: [String], background: CameraBackground, backgroundImage: String, wantsPersonMask: Bool) {
        // Loaded here, off the render queue; cached by choice.
        let picture = background == .image ? CameraBackgroundLibrary.image(for: backgroundImage) : nil
        if background != .normal || wantsPersonMask { CameraEffects.warmUp() }
        // One camera held: the system default may stand in for it if it
        // disappears. Several: CameraDirector owns the choice of camera.
        let standIn = uids.count == 1
        lock.lock()
        guard running else { lock.unlock(); return }
        let existing = publishers
        lock.unlock()

        for (uid, publisher) in existing where !uids.contains(uid) {
            if Camera2Rules.isWifiPhone(uid) { PhoneCameraFeed.shared.setStageReceiver(nil) }
            publisher.stop()
            let gone = publisher.slot
            post { status in
                if gone < status.greenScreenFound.count { var list = status.greenScreenFound; list[gone] = false; status.greenScreenFound = list }
            }
            lock.lock(); publishers[uid] = nil; lock.unlock()
        }
        var failure: String?
        for (slot, uid) in uids.enumerated() {
            if let publisher = existing[uid] {
                publisher.setBackground(background, image: picture)
                publisher.setWantsPersonMask(wantsPersonMask)
                publisher.setAllowsStandIn(standIn)
                continue
            }
            // R42.2: the paired phone has no capture device and needs no camera permission: its decoded pictures arrive
            // through `PhoneCameraFeed` and take the same cutout, shape and background path as a camera's.
            let isPhone = Camera2Rules.isWifiPhone(uid)
            if !isPhone {
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .denied, .restricted:
                    failure = "Camera access is off for Greenroom. System Settings \u{2192} Privacy & Security \u{2192} Camera."
                    continue
                default: break
                }
            }
            guard let publisher = isPhone
                    ? CutoutPublisher(phoneSlot: slot, uid: uid)
                    : CutoutPublisher(uid: uid, slot: slot, allowsStandIn: standIn) else {
                let name = LocalDeviceResolver.cameraName(uid: uid) ?? "the camera"
                failure = "Couldn\u{2019}t open \u{201C}\(name)\u{201D}. It may be unplugged or in use by another app."
                continue
            }
            if isPhone { PhoneCameraFeed.shared.setStageReceiver { [weak publisher] in publisher?.submit($0) } }
            publisher.setBackground(background, image: picture)
            publisher.setWantsPersonMask(wantsPersonMask)
            publisher.onFrame = { [board] frame in board.setCamera(uid, frame) }
            publisher.onGreenScreen = { [weak self] found in
                self?.post { status in
                    var list = status.greenScreenFound
                    while list.count <= slot { list.append(false) }
                    list[slot] = found
                    status.greenScreenFound = list
                }
            }
            if slot == 0 {
                publisher.onStandIn = { [weak self] note in self?.post { $0.cameraStandIn = note } }
                publisher.onPersonInView = { [weak self] seen in self?.post { $0.personInView = seen } }
            }
            lock.lock(); publishers[uid] = publisher; lock.unlock()
            publisher.start()
        }
        if let failure { post { $0.lastError = failure } }
    }

    // MARK: Screen

    private func syncScreen(_ cfg: StageConfiguration, generation: Int, retries: Int = 0) async {
        func current() -> Bool { isCurrent(generation) }

        guard ShareSurfaceRules.plan(kind: cfg.share.kind).capturesScreen else {
            // Nothing shared, or the whiteboard (a page, not a capture): let
            // the screen go entirely, not hidden. (An earlier design
            // kept the source for the sake of a teardown crash;
            // ScreenCaptureKit has no such problem.)
            retireScreens(except: nil, because: cfg.share.kind == .whiteboard ? "The whiteboard was chosen for Behind you" : "Nothing was chosen for Behind you")
            board.clearScreen()
            post { $0.screenLive = false; $0.shareLabel = nil; $0.shareFallback = nil; $0.displayFellBack = false; $0.followingApp = nil }
            return
        }
        guard Self.screenRecordingGranted else {
            lock.lock(); waitingForPermission = true; lock.unlock()
            StageScreenSource.log("Not started: Screen Recording is off for Greenroom.")
            post { $0.screenLive = false; $0.lastError = StageScreenSource.permissionMessage }
            return
        }

        lock.lock(); waitingForPermission = false; lock.unlock()
        let display = LocalDeviceResolver.resolveCaptureDisplay(preferred: cfg.displayUUID)
        guard let displayUUID = display.uuid else {
            post { $0.lastError = "Couldn\u{2019}t find a screen to share." }
            return
        }
        // Resolved now, at start, by app and title, as ShareTarget does.
        let resolved = cfg.share.resolve(displayUUID: displayUUID)
        let target: StageScreenSource.Target
        switch resolved.kind {
        case .app: target = .app(bundleID: cfg.share.appBundleID)
        case .window: target = .window(id: CGWindowID(resolved.windowID ?? 0))
        default: target = .display
        }
        let source = StageScreenSource(target: target, displayUUID: displayUUID, maxSize: outputSize,
                                       captureAudio: cfg.captureSystemAudio || cfg.captureShareSound)
        source.framesPerSecond = Int32(ProjectorPacing.captureFPS(projectorOpen: fastScreenCapture.load()))
        let sharesSound = cfg.captureShareSound
        source.quietFailures = true   // `recovery` logs the first loss and the return, nothing between
        // Only the capture that is on air is heard: while a replacement starts
        // beside the old one, both would otherwise deliver the same sound.
        source.onAudio = { [weak self, weak source] buffer in
            guard let self, let source, self.board.activeScreenID == source.id else { return }
            // R11.7: one place only, so the same sound is never mixed twice.
            self.soundHandler.load()?(sharesSound ? .ownShare : .macSound, buffer)
        }
        source.onFrame = { [weak self, weak source] buffer in
            guard let self, let source else { return }
            if self.board.offerScreen(buffer, wholeDisplay: source.wholeDisplay, from: source.id) {
                self.retireScreens(except: source.id, because: "replaced by a newer capture that has a picture")
                self.lock.lock(); let back = self.recovery.recovered(); self.lock.unlock()
                if let back { StageScreenSource.log(back) }
                self.post { $0.screenLive = true; $0.lastError = nil }
            }
            self.screenArrival.load()?()   // S18: the audience screen draws this frame now, not on the next tick
        }
        // Presentation follow: read live, so the toggle applies without a restart.
        source.followsSlideShow = { [weak self] in
            guard let self else { return false }
            self.lock.lock(); defer { self.lock.unlock() }
            return self.lastConfiguration?.share.kind == .window && self.lastConfiguration?.share.followsSlideShow == true
        }
        source.onFollowing = { [weak self] app in self?.post { $0.followingApp = app } }
        // R30: the shared window closed or its app quit. Main queue, once; the coordinator turns sharing off.
        source.onWindowClosed = { [weak self] in
            DispatchQueue.main.async { self?.onSharedWindowClosed?() }
        }
        source.onNoPicture = { [weak self] message in
            self?.post { $0.screenLive = false; $0.lastError = message }
        }
        source.onStop = { [weak self, weak source] error in
            guard let self, let source else { return }
            // macOS ended the stream (display asleep, Mac locked, -3815). The
            // board keeps the last picture, so the meeting sees a still frame,
            // not black, while a replacement is tried.
            self.post {
                $0.screenLive = false
                $0.lastError = "The screen capture stopped (\(error.localizedDescription)). Restarting it."
            }
            self.setScreenSource(source.id, nil)
            let again = self.isCurrent(generation)
            source.stop(because: "macOS ended it, \(StageScreenSource.describe(error))")
            guard again else { return }
            self.lock.lock()
            let decision = self.recovery.failed(StageScreenSource.describe(error),
                                                permission: StageScreenSource.isPermissionProblem(error),
                                                choiceStands: true)
            self.lock.unlock()
            if let line = decision.logLine { StageScreenSource.log(line) }
            guard decision.retryIn != nil else { return }
            Task.detached {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard self.isCurrent(generation) else { return }
                await self.syncScreen(cfg, generation: generation)
            }
        }

        guard current() else {
            StageScreenSource.log("Not started: a newer choice (round \(generation) is out of date) arrived first.")
            return
        }
        setScreenSource(source.id, source)
        board.expectScreen(source.id)
        do { try await source.start() } catch {
            board.dropPending(source.id)
            setScreenSource(source.id, nil)
            // The old picture, if there is one, is still on screen: nothing
            // was retired. After a display change ScreenCaptureKit can take a
            // moment to list the new arrangement, so a rebuild tries again.
            if retries > 0, current() {
                StageScreenSource.log("The new capture didn\u{2019}t start (\(error.localizedDescription)); trying again in 1.5 s (\(retries) left).")
                Task.detached { [self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    await syncScreen(cfg, generation: generation, retries: retries - 1)
                }
                return
            }
            post { $0.screenLive = false; $0.lastError = error.localizedDescription }
            // A Mac whose display is asleep lists no displays at all (2026-11-17:
            // display off 12:58, on 13:49, Home's preview stayed black). Ask
            // again every 5 s while this choice stands, and at once on wake or
            // unlock (`kickScreen`). A permission refusal is not waited out.
            lock.lock()
            let decision = recovery.failed(StageScreenSource.describe(error),
                                           permission: StageScreenSource.isPermissionProblem(error),
                                           choiceStands: running && generation == screenGeneration)
            lock.unlock()
            if let line = decision.logLine { StageScreenSource.log(line) }
            if let wait = decision.retryIn {
                Task.detached { [self] in
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    guard current() else { return }
                    await syncScreen(cfg, generation: generation)
                }
            }
            return
        }
        let pixel = await MainActor.run { DisplayMonitor.connectedForCapture().first { $0.uuid == displayUUID }?.pixelSize }
        record(DisplayPlan.Capture(activeUUID: displayUUID, preferredUUID: cfg.displayUUID,
                                   fellBack: display.fellBack, activePixelSize: pixel,
                                   isWholeDisplay: source.wholeDisplay))
        post {
            $0.shareLabel = resolved.label
            $0.followingApp = nil
            $0.shareFallback = resolved.fallback
            $0.displayFellBack = display.fellBack
            let fellBackToDisplay = resolved.fallback != nil
            MainActor.assumeIsolated { ShareVisibleWindows.setCaptureFellBack(fellBackToDisplay) }   // R114.3: the eyes follow what is captured (`post` runs on main)
        }
        if !current() { // Superseded while starting.
            setScreenSource(source.id, nil)
            board.dropPending(source.id)
            source.stop(because: "superseded: the choice changed, or the picture stopped, while it was starting (round \(generation))")
        }
    }

    private func record(_ capture: DisplayPlan.Capture) {
        lock.lock(); activeCapture = capture; lock.unlock()
    }

    private func isCurrent(_ generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return running && generation == screenGeneration
    }

    private func setScreenSource(_ id: UUID, _ source: StageScreenSource?) {
        lock.lock(); screenSources[id] = source; lock.unlock()
    }

    private func retireScreens(except keep: UUID?, because reason: String) {
        lock.lock()
        let old = screenSources.filter { $0.key != keep }
        for key in old.keys { screenSources[key] = nil }
        lock.unlock()
        old.values.forEach { $0.stop(because: reason) }
    }

    // MARK: The screen straight from the Stage (StageScreenFeed, S18)

    func currentScreen() -> (image: CIImage, seq: UInt64)? {
        board.snapshot().screen.map { ($0.image, $0.seq) }
    }

    func setScreenArrival(_ arrival: (() -> Void)?) { screenArrival.store(arrival) }

    /// The capture runs at up to 60 only while the Projector is open; every running capture changes in place and a
    /// capture that starts later starts at the right rate.
    func setScreenFastCapture(_ on: Bool) {
        fastScreenCapture.store(on)
        lock.lock(); let sources = Array(screenSources.values); lock.unlock()
        let fps = Int32(ProjectorPacing.captureFPS(projectorOpen: on))
        sources.forEach { $0.setFramesPerSecond(fps) }
    }

    // MARK: The clock

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        #if DEBUG
        defer { LayerCostLog.recordTick(ProcessInfo.processInfo.systemUptime - now) }
        #endif
        let snap = board.snapshot()
        pushStatus(snap, now: now)
        guard !sinks.isEmpty || !layerSinks.isEmpty else { return }
        #if DEBUG
        PreviewFpsLog.count(.tick)
        #endif

        if let fade = scene.fade {
            let t = fadeLength > 0 ? (now - fadeBegan) / fadeLength : 1
            scene.fade = t >= 1 ? nil : (fade.outgoing, t)
        }
        scene.contentIsWholeDisplay = snap.screen?.wholeDisplay ?? true

        var cameras: [Int: StageCameraInput] = [:]
        var needed = [scene.liveSlot]
        if let fade = scene.fade { needed.append(fade.outgoing) }
        for slot in needed where slotUIDs.indices.contains(slot) {
            if let frame = snap.cameras[slotUIDs[slot]] {
                cameras[slot] = StageCameraInput(raw: CIImage(cvPixelBuffer: frame.raw), cutout: nil,
                                                      background: frame.background)
            }
        }
        // Marks belong to the real screen; the whiteboard page has its own ink.
        let marks = snap.plan.marksApply ? marksOverlay.load() : nil
        let image = renderer.compose(scene: scene,
                                     screen: snap.screen?.image,
                                     marks: marks,
                                     cameras: cameras)
        guard let buffer = pool.make() else { return }
        renderer.render(image, to: buffer)
        let stamp = CMClockGetTime(CMClockGetHostTimeClock())
        sinks.deliver(buffer, at: stamp)
        if !layerSinks.isEmpty { deliverLayers(snap, marks: marks, stamp: stamp) }
    }

    /// The layers' view of this tick (docs/specs/recording-layers.md R11.3): references only, no copy and no
    /// render here. The camera is left out when it is not in the composite (R6.1), and so is the screen
    /// when the layout shows no content, so a layer never holds what the picture did not show.
    private func deliverLayers(_ snap: StageInputBoard.Snapshot, marks: CIImage?, stamp: CMTime) {
        let showsCamera = scene.layout.showsCamera
        let live = slotUIDs.indices.contains(scene.liveSlot) ? snap.cameras[slotUIDs[scene.liveSlot]] : nil
        let camera = showsCamera ? live : nil
        let screen = scene.layout.showsContent ? snap.screen : nil
        let cameraSize = camera.map { CGSize(width: CVPixelBufferGetWidth($0.raw), height: CVPixelBufferGetHeight($0.raw)) }
        let layerScene = LayerScene(scene: scene, contentRect: renderer.lastContentRect,
                                    cameraRect: showsCamera ? renderer.lastCameraRect : nil,
                                    screenSize: screen?.image.extent.size, cameraSize: cameraSize,
                                    whiteboardMode: snap.whiteboardMode, marksPresent: screen != nil && marks != nil,
                                    canvas: outputSize)
        layerSinks.deliver(StageLayerFrame(
            time: stamp, screen: screen?.image, screenSeq: screen?.seq ?? 0,
            marks: screen != nil ? marks : nil,
            camera: camera?.raw, cameraPTS: camera?.pts.isValid == true ? camera?.pts : nil,
            mask: camera?.mask, scene: layerScene, cameraLook: camera?.background,
            personMask: camera?.personMask))
    }

    private func pushStatus(_ snap: StageInputBoard.Snapshot, now: TimeInterval) {
        guard now - lastStatusPush > 1 else { return }
        lastStatusPush = now
        let live = snap.slotUIDs.map { (snap.cameraAge[$0] ?? .infinity) < 2 }
        let screen = snap.screen != nil
        if let last = lastPushed, last.0 == screen, last.1 == live { return }
        lastPushed = (screen, live)
        post { if $0.isRunning { $0.screenLive = screen }; $0.camerasLive = live }
    }

    private func post(_ change: @escaping (StageStatus) -> Void) {
        DispatchQueue.main.async { [status] in change(status) }
    }
}
