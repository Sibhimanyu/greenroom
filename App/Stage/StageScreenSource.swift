//
//  StageScreenSource.swift
//  Greenroom
//
//  One ScreenCaptureKit stream: a whole display, one app, or one window, the
//  three things `ShareTarget` can name.
//
//  Complete frames only, BGRA. Audio is off unless `captureAudio` is set (the
//  recorder's "Record the Mac's sound"): then the stream also delivers the
//  sound of what it captures (the display's, the app's or the window's app's)
//  to `onAudio`, with Greenroom's own sound left out so the meeting is not
//  recorded twice.
//
import AppKit
import CoreMedia
import Foundation
import ScreenCaptureKit

final class StageScreenSource: NSObject, SCStreamOutput, SCStreamDelegate {

    enum Target {
        case display
        case app(bundleID: String)
        case window(id: CGWindowID)
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    let id = UUID()
    let target: Target
    let displayUUID: String
    /// A whole display fills its box; an app or window is fitted with a margin.
    var wholeDisplay: Bool { if case .display = target { return true } else { return false } }

    /// Called on the capture queue with each complete frame.
    var onFrame: ((CVPixelBuffer) -> Void)?
    /// Called just before `onFrame` with the frame's own host-clock time, for
    /// whoever measures delivery (the Projector, DEBUG).
    var onFrameTime: ((CMTime) -> Void)?
    /// Frames per second asked of ScreenCaptureKit and how many it may queue. The
    /// compositor's 30 and 4 by default; the Projector asks for the display's
    /// 60 and 3. Set before `start()`.
    var framesPerSecond: Int32 = 30

    /// S18: change the capture rate of a running stream (the Projector opened or closed). `framesPerSecond` is kept
    /// for a stream that starts later.
    func setFramesPerSecond(_ fps: Int32) {
        stateLock.lock()
        framesPerSecond = fps
        let running = stream, config = liveConfiguration
        stateLock.unlock()
        guard let running, let config else { return }
        config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        Task {
            do { try await running.updateConfiguration(config); Self.log("Capture rate is now up to \(fps) fps.") }
            catch { Self.log("The capture rate could not change to \(fps) fps (\(Self.describe(error))); it stays as it was.") }
        }
    }
    var queueDepth = 4
    /// Called on the capture queue with each buffer of the Mac's sound
    /// (48 kHz stereo Float32, host-clock stamps). Only when `captureAudio`.
    var onAudio: ((CMSampleBuffer) -> Void)?
    /// Called when macOS ends the stream under us (-3805 and friends).
    var onStop: ((Error) -> Void)?
    /// Called once, on a background queue, when a window capture has shown no
    /// complete frame 3 s after starting. Plain words for the person.
    var onNoPicture: ((String) -> Void)?

    /// Called on a background queue when the capture moves to a slide show
    /// (the app's name) or back to the chosen window (nil). Phase 6.
    var onFollowing: ((String?) -> Void)?
    /// Called once, on a background queue, when the chosen window has been gone for `SharedWindowRules.missedLooksToClose`
    /// looks in a row (closed, or its app quit). A window capture only.
    var onWindowClosed: (() -> Void)?
    /// Asked at each look: is "follow the slide show" on? Set by the
    /// compositor from the share target, so a change applies without a restart.
    var followsSlideShow: () -> Bool = { false }

    /// A room's window share: no other window and no child window, and a closed one is noticed within half a second.
    var exactWindowOnly = false

    /// How many share pickers are on screen (Settings).
    /// While one is, and Greenroom is the front app, the person may be choosing
    /// a target, and the capture is never moved under them.
    static let pickersOnScreen = LockedBox<Int>(0)

    private var stream: SCStream?   // under stateLock
    /// The configuration the running stream was started with (under stateLock), so the rate can change in place.
    private var liveConfiguration: SCStreamConfiguration?
    private var followTask: Task<Void, Never>?   // under stateLock
    /// "Show on my share": watches the windows let into a display share.
    private var exceptionTask: Task<Void, Never>?   // under stateLock
    private var exceptionsApplied = ShareVisibleWindows.FilterState()    // under stateLock (written once in start)
    /// This capture's entry in `ShareVisibleWindows`: which of our windows its filter really lets in.
    private let listKey = UUID()
    private let queue = DispatchQueue(label: "greenroom.stage.screen", qos: .userInteractive)
    /// The sound is handed on from here, never on the capture's own callback: ScreenCaptureKit
    /// calls us deep in its message receiver, which had already used most of the thread's
    /// stack, and converting and mixing the shared sound on top of it ran off the end (a
    /// crash mid-take, 2026-12-14). A hop gives the handlers a fresh stack, in order.
    // R86: its own thread with an 8 MB stack; a shared dispatch worker ran out of stack here twice.
    private let soundLane = SoundLane(name: "greenroom.stage.screen.sound")
    private let maxSize: CGSize
    let captureAudio: Bool

    init(target: Target, displayUUID: String, maxSize: CGSize, captureAudio: Bool = false) {
        self.target = target
        self.displayUUID = displayUUID
        self.maxSize = maxSize
        self.captureAudio = captureAudio
    }

    /// Shows macOS's own prompt the first time. After a refusal macOS never
    /// prompts again, so the Screen Recording pane is opened instead - the
    /// only place the answer can be changed.
    @MainActor static func askForPermission() {
        if CGRequestScreenCaptureAccess() { return }
        if let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(pane)
        }
    }

    static let permissionMessage = "Greenroom can\u{2019}t record the screen yet. Allow it in System Settings \u{2192} Privacy & Security \u{2192} Screen & System Audio Recording, then quit and reopen Greenroom."

    // MARK: Log

    /// One plain line in the session log, the one the coordinator writes.
    /// Never per frame.
    static func log(_ line: String) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { CoordinatorController.sessionLog("Screen: " + line) }
        }
    }

    /// "That went wrong (code -3805)": the real error, in words.
    static func describe(_ error: Error) -> String {
        let e = error as NSError
        return "\(e.localizedDescription) (code \(e.code), \(e.domain))"
    }

    // MARK: Permission

    private static let paneLock = NSLock()
    private static var paneOpened = false

    /// Opens Screen Recording in System Settings, the first time in a launch
    /// only. Callers do it for something the person just did (Start, or
    /// choosing a screen-based tile), never from merely showing Settings.
    @discardableResult
    static func openPermissionPaneOnce() -> Bool {
        paneLock.lock()
        let first = !paneOpened
        paneOpened = true
        paneLock.unlock()
        guard first else { return false }
        log("Screen Recording is off for Greenroom; opening System Settings. Turn Greenroom on there, then quit and reopen it.")
        DispatchQueue.main.async {
            if let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(pane)
            }
        }
        return true
    }

    /// A real permission problem: Screen Recording is off, or ScreenCaptureKit
    /// says the person declined (-3801). Anything else is something else.
    static func isPermissionProblem(_ error: Error) -> Bool {
        if !CGPreflightScreenCaptureAccess() { return true }
        let e = error as NSError
        return e.domain == SCStreamErrorDomain && e.code == SCStreamError.Code.userDeclined.rawValue
    }

    /// "Stop sharing" pressed in macOS's own strip or menu (-3817).
    static func isUserStop(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == SCStreamErrorDomain && e.code == SCStreamError.Code.userStopped.rawValue
    }

    /// Set by the compositor: a failed start that is not a permission refusal
    /// is not logged here, because the compositor's retry loop logs the first
    /// one and the recovery, and nothing between (no line per 5 s of sleep).
    var quietFailures = false

    private func failure(for error: Error, doing what: String) -> Failure {
        if Self.isPermissionProblem(error) {
            Self.log("\(what) refused: \(Self.describe(error)). Screen Recording is not allowed for this launch.")
            return Failure(errorDescription: Self.permissionMessage)
        }
        if !quietFailures { Self.log("\(what) failed: \(Self.describe(error)).") }
        return Failure(errorDescription: "The screen capture couldn\u{2019}t start: \(error.localizedDescription) (code \((error as NSError).code)).")
    }

    private var targetText: String {
        switch target {
        case .display: return "whole screen"
        case .app(let id): return "app \(id)"
        case .window(let id): return "window \(id)"
        }
    }

    // MARK: Start / stop

    private let stateLock = NSLock()
    private var stopReason: String?
    private var sawFirstFrame = false
    /// Set when the capture is of one window (a window share, or an app that
    /// is on another desktop), for the no-picture check.
    private var windowLabel: String?
    /// What the picture is OF, in global CoreGraphics points (top-left origin
    /// of the main display): the display's frame, or the window being
    /// followed. Set in `start()`; read by `capturedFrame()`.
    private var capturedDisplayFrame: CGRect?
    private var capturedWindowID: CGWindowID?
    /// The process that owns the chosen window (`.window` only): a slide show
    /// is followed only when it belongs to the same one.
    private var followPID: pid_t?

    /// The screen area the current picture shows, right now, in global
    /// CoreGraphics points. A window is looked up afresh each call, because
    /// it moves and resizes; nil when it has gone.
    /// The capture follows one window (a window share, or an app that is on
    /// another desktop), so its frame moves; false for a whole display.
    var followsWindow: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return capturedWindowID != nil
    }

    /// What a recording brings to the front as it starts: the app (by bundle
    /// id, or the owner of the chosen window) and the one window the picture
    /// follows, if any. Nil for a whole display: there is nothing to raise.
    /// The window the capture follows, nil for a whole display.
    var followedWindowID: CGWindowID? {
        stateLock.lock(); defer { stateLock.unlock() }
        return capturedWindowID
    }

    var frontTarget: (bundleID: String?, pid: pid_t?, windowID: CGWindowID?)? {
        stateLock.lock()
        let followed = capturedWindowID
        stateLock.unlock()
        switch target {
        case .display:
            return nil
        case .app(let bundleID):
            return (bundleID, nil, followed)
        case .window(let id):
            let windowID = followed ?? id
            let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]])?.first
            let pid = (info?[kCGWindowOwnerPID as String] as? Int).map { pid_t($0) }
            return (nil, pid, windowID)
        }
    }

    /// `onThisDesktop`: nil for a followed window that is on another Space (or
    /// minimised), so an outline drawn here does not frame an empty spot where
    /// that window would be (owner, 2026-11-16).
    func capturedFrame(onThisDesktop: Bool = false) -> CGRect? {
        stateLock.lock()
        let windowID = capturedWindowID, display = capturedDisplayFrame
        stateLock.unlock()
        guard let windowID else { return display }
        guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]])?.first,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
        if onThisDesktop, (info[kCGWindowIsOnscreen as String] as? Bool) != true { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }

    func start() async throws {
        let content: SCShareableContent
        do {
            // Every window, not only those on this Space: a full-screen or
            // other-Space window is "off screen" but the per-window filter
            // below follows it. Unusable ones are filtered by ScreenWindowRules.
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw failure(for: error, doing: "Listing the screens")
        }
        guard let display = content.displays.first(where: {
            LocalDeviceResolver.uuid(for: $0.displayID) == displayUUID
        }) ?? content.displays.first else {
            if !quietFailures { Self.log("No display was found among \(content.displays.count).") }
            throw Failure(errorDescription: "No screen was found to share.")
        }
        stateLock.lock(); capturedDisplayFrame = display.frame; stateLock.unlock()
        let displays = content.displays.enumerated().map { i, d in
            ScreenDisplayInfo(index: i + 1, frame: d.frame, isMain: d.displayID == CGMainDisplayID())
        }
        let displayInfo = displays.first { $0.frame == display.frame }
            ?? ScreenDisplayInfo(index: 1, frame: display.frame, isMain: true)
        Self.log("Capture requested: \(targetText), on display \(displayInfo.index) (\(display.width)\u{00D7}\(display.height))\(displayInfo.isMain ? ", the main one" : "").")

        let listed = Set(content.windows.map { Int($0.windowID) })
        let filter: SCContentFilter
        switch target {
        case .display:
            let key = listKey
            // Read and recorded in one turn: a window taken off a moment later is known to be on its way in.
            let wanted = await MainActor.run {
                let wanted = ShareVisibleWindows.filterState
                ShareVisibleWindows.tryingCapture(key, wanted.windowNumbers.intersection(listed))
                return wanted
            }
            let (built, own) = Self.displayFilter(display: display, content: content, state: wanted)
            // Overlay panels made later (control bar, border, countdown) are
            // Greenroom's windows too, and are kept out only because the whole
            // app is excluded. If macOS does not list the app, say so.
            if own.isEmpty { Self.log("Greenroom is not in ScreenCaptureKit's application list, so its own windows are not excluded from this capture.") }
            stateLock.lock(); exceptionsApplied = wanted; stateLock.unlock()
            filter = built
        case .app(let bundleID):
            filter = try appFilter(bundleID: bundleID, content: content, display: display,
                                   info: displayInfo, all: displays)
        case .window(let windowID):
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                Self.log("Window \(windowID) is not in the list of \(content.windows.count) windows.")
                throw Failure(errorDescription: "That window has gone. Pick another one.")
            }
            guard ScreenWindowRules.isCapturable(layer: window.windowLayer, size: window.frame.size) else {
                Self.log("Window \(windowID) can\u{2019}t give a picture (layer \(window.windowLayer), \(Int(window.frame.width))\u{00D7}\(Int(window.frame.height))).")
                throw Failure(errorDescription: "That window can\u{2019}t be shared. Pick another one.")
            }
            windowLabel = Self.windowName(window)
            followPID = window.owningApplication?.processID
            if !window.isOnScreen {
                Self.log("\(windowLabel ?? "The window") is on another desktop or full screen; following it there.")
            }
            stateLock.lock(); capturedWindowID = window.windowID; stateLock.unlock()
            filter = SCContentFilter(desktopIndependentWindow: window)
        }

        let configuration = makeConfiguration(for: filter)

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        stateLock.lock(); liveConfiguration = configuration; stateLock.unlock()
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if captureAudio {
                // meeting-audio R11.6: no sound is not a reason to lose the picture.
                do { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
                catch { Self.log("The shared screen\u{2019}s sound could not be captured (\(error.localizedDescription)); sharing without sound.") }
            }
            try await stream.startCapture()
        } catch {
            forgetList()
            throw failure(for: error, doing: "Starting the capture")
        }
        // stop() may have come while the stream was starting. It had nothing to
        // stop yet, so it is stopped here rather than left running unseen.
        stateLock.lock()
        let early = stopReason
        if early == nil { self.stream = stream }
        stateLock.unlock()
        if let early {
            Self.log("Stopped as it finished starting (\(early)).")
            try? await stream.stopCapture()
            forgetList()
            return
        }
        Self.log("Capture started: \(targetText).")
        if let label = windowLabel { watchForPicture(of: label) }
        if case .window(let id) = target, let pid = followPID { startFollowing(original: id, pid: pid) }
        if case .display = target {
            stateLock.lock(); let applied = exceptionsApplied.windowNumbers; stateLock.unlock()
            let lets = applied.intersection(listed)
            noteList { ShareVisibleWindows.setCapture($0, .init(lets: lets)) }
            startWatchingExceptions(displayID: display.displayID)
        }
    }

    /// The stream's settings for a filter: sized to the content, shrunk (never
    /// enlarged) to fit the canvas. Also used when the capture follows another window.
    private func makeConfiguration(for filter: SCContentFilter) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        // Pixel size of the content, shrunk (never enlarged) to fit the canvas.
        let size = filter.contentRect.size
        let scale = max(1, CGFloat(filter.pointPixelScale))
        let nativeW = size.width * scale, nativeH = size.height * scale
        let fit = min(1, maxSize.width / max(nativeW, 1), maxSize.height / max(nativeH, 1))
        configuration.width = max(2, Int((nativeW * fit).rounded()) & ~1)
        configuration.height = max(2, Int((nativeH * fit).rounded()) & ~1)
        Self.log("Filter is \(Int(size.width))\u{00D7}\(Int(size.height)) points; capturing \(configuration.width)\u{00D7}\(configuration.height) pixels.")
        stateLock.lock(); let fps = framesPerSecond; stateLock.unlock()
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = true
        configuration.capturesAudio = captureAudio
        if captureAudio {
            // The meeting's sound is not recorded today: nothing else adds it to the
            // mix. Greenroom's own process audio is left out because the Zoom SDK
            // plays the meeting in this process; letting it in would mean dropping
            // `excludesCurrentProcessAudio` and taking on the doubling and echo.
            configuration.excludesCurrentProcessAudio = true
            configuration.sampleRate = 48_000
            configuration.channelCount = 2
        }
        configuration.backgroundColor = .clear
        configuration.ignoreShadowsSingleWindow = true      // show_shadow: false
        configuration.queueDepth = queueDepth
        if exactWindowOnly, #available(macOS 14.2, *) { configuration.includeChildWindows = false }
        return configuration
    }

    /// A window capture that delivers nothing is not retried; it is said.
    /// Whether ScreenCaptureKit keeps drawing a window on another desktop is
    /// the thing this tells us on a real Mac.
    private func watchForPicture(of label: String) {
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let seen = self.sawFirstFrame, stopped = self.stopReason != nil
            self.stateLock.unlock()
            guard !seen, !stopped else { return }
            Self.log("no picture from \(label) \u{2014} macOS isn\u{2019}t drawing it (minimised or on a desktop it won\u{2019}t capture)")
            self.onNoPicture?("\(label) isn\u{2019}t giving a picture. It may be minimised, or on a desktop macOS won\u{2019}t capture. Bring it forward, or pick another window.")
        }
    }

    private static func windowName(_ w: SCWindow) -> String {
        let app = w.owningApplication?.applicationName ?? "A window"
        guard let title = w.title, !title.isEmpty else { return app }
        return "\(app) \u{2013} \(title)"
    }

    private func appFilter(bundleID: String, content: SCShareableContent, display: SCDisplay,
                           info: ScreenDisplayInfo, all: [ScreenDisplayInfo]) throws -> SCContentFilter {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        let pids = Set(running.map(\.processIdentifier))
        let infos = content.windows.map {
            ScreenWindowInfo(id: $0.windowID, pid: $0.owningApplication?.processID ?? 0,
                             bundleID: $0.owningApplication?.bundleIdentifier, frame: $0.frame,
                             layer: $0.windowLayer, onScreen: $0.isOnScreen)
        }
        let verdict = ScreenAppMatch.match(bundleID: bundleID, pids: pids, windows: infos,
                                           display: info, allDisplays: all,
                                           ownPID: ProcessInfo.processInfo.processIdentifier)
        let name = running.first?.localizedName ?? bundleID
        let listed = content.applications.first { $0.bundleIdentifier == bundleID }
            ?? content.applications.first { pids.contains($0.processID) }
        Self.log("App \(bundleID): \(running.isEmpty ? "not running" : "running as pid \(pids.sorted())"); "
                 + "ScreenCaptureKit \(listed == nil ? "does not list it" : "lists it"); windows: \(verdict).")

        switch verdict {
        case .elsewhere(let windowID, let onScreen):
            // Full screen on its own desktop, or only on another desktop or
            // display: a display filter would show nothing, so follow its
            // main window instead.
            if let window = content.windows.first(where: { $0.windowID == windowID }) {
                windowLabel = Self.windowName(window)
                Self.log("\(name) is on \(onScreen ? "another display" : "another desktop"); showing its main window.")
                stateLock.lock(); capturedWindowID = window.windowID; stateLock.unlock()
                return SCContentFilter(desktopIndependentWindow: window)
            }
        case .windows(let ids):
            if let listed {
                return SCContentFilter(display: display, including: [listed], exceptingWindows: [])
            }
            let chosen = content.windows.filter { ids.contains($0.windowID) }
            return SCContentFilter(display: display, including: chosen)
        case .noWindows:
            break
        }
        if running.isEmpty {
            throw Failure(errorDescription: "\(name) isn\u{2019}t open.")
        }
        throw Failure(errorDescription: "\(name) is open but has no window that can be shared. Bring a window forward, then try again.")
    }

    /// Stops the stream. `reason` goes in the log: who did it, and why.
    func stop(because reason: String) {
        stateLock.lock()
        let existing = stream
        stream = nil
        if stopReason == nil { stopReason = reason }
        let following = followTask
        followTask = nil
        let watching = exceptionTask
        exceptionTask = nil
        stateLock.unlock()
        following?.cancel()
        watching?.cancel()
        onFollowing = nil
        onFrame = nil
        onFrameTime = nil
        onAudio = nil
        soundLane.stop()
        onStop = nil
        Self.log("Capture stopped: \(targetText), \(reason).")
        let key = listKey
        Task {
            try? await existing?.stopCapture()
            await MainActor.run { ShareVisibleWindows.setCapture(key, nil) }
        }
    }

    // MARK: SCStreamOutput / SCStreamDelegate

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        if type == .audio {
            if sampleBuffer.isValid, CMSampleBufferGetNumSamples(sampleBuffer) > 0 {
                soundLane.async { [weak self] in self?.onAudio?(sampleBuffer) }
            }
            return
        }
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        stateLock.lock()
        let first = !sawFirstFrame
        sawFirstFrame = true
        stateLock.unlock()
        if first {
            Self.log("First frame: \(targetText), \(CVPixelBufferGetWidth(pixels))\u{00D7}\(CVPixelBufferGetHeight(pixels)).")
        }
        onFrameTime?(sampleBuffer.presentationTimeStamp)
        onFrame?(pixels)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Self.log("macOS ended the capture: \(targetText), \(Self.describe(error)).")
        forgetList()
        onStop?(error)
    }

    deinit {
        soundLane.stop()
        forgetList()
        Self.log("Capture released: \(targetText).")
    }
}

// MARK: Show on my share

extension StageScreenSource {

    fileprivate var isStreaming: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return stream != nil
    }

    /// Records on the main thread, and only while this capture runs: a late answer must not bring a stopped one back.
    fileprivate func noteList(_ record: @escaping @MainActor (UUID) -> Void) {
        let key = listKey
        DispatchQueue.main.async { [weak self] in
            guard self?.isStreaming == true else { return }
            MainActor.assumeIsolated { record(key) }
        }
    }

    fileprivate func forgetList() {
        let key = listKey
        DispatchQueue.main.async { MainActor.assumeIsolated { ShareVisibleWindows.setCapture(key, nil) } }
    }

    /// A look a second at which of our windows are let into the display share
    /// (a window that came on screen, went away, or was switched on or off). The
    /// filter is rebuilt and handed to the running stream only when that set changed.
    fileprivate func startWatchingExceptions(displayID: CGDirectDisplayID) {
        stateLock.lock(); let first = exceptionsApplied; stateLock.unlock()
        let task = Task.detached { [weak self] in
            var applied = first
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                let known = applied, key = self.listKey
                let wanted = await MainActor.run {
                    let wanted = ShareVisibleWindows.filterState
                    // Read and recorded in one turn, as at the start.
                    if wanted != known, self.isStreaming { ShareVisibleWindows.tryingCapture(key, wanted.windowNumbers) }
                    return wanted
                }
                guard wanted != applied else { continue }
                if await self.updateExceptions(wanted, displayID: displayID) { applied = wanted }
            }
        }
        stateLock.lock(); exceptionTask = task; stateLock.unlock()
    }

    /// The display filter: Greenroom's own windows stay out of the picture (the rail
    /// and notes bar are on this screen) except the "Show on my share" ones, and so
    /// does every other app whose 📡 is off (`state.hiddenAppIDs`, by bundle id, so a
    /// window it opens later is out too). Returns the own-app list for the log.
    fileprivate static func displayFilter(display: SCDisplay, content: SCShareableContent,
                                          state: ShareVisibleWindows.FilterState) -> (SCContentFilter, own: [SCRunningApplication]) {
        let own = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let hidden = content.applications.filter { state.hiddenAppIDs.contains($0.bundleIdentifier) }
        // Zoom's own processes are left out too, so the meeting's sound is never in the shared sound (meeting-audio R11.2).
        let zoom = content.applications.filter {
            OwnSharedSoundRules.isExcluded(bundleID: $0.bundleIdentifier, own: Bundle.main.bundleIdentifier ?? "") && !own.contains($0)
        }
        let excepted = content.windows.filter { state.windowNumbers.contains(Int($0.windowID)) }
        // Which apps' picture and sound this filter can carry: said as a share starts and at each change of it.
        log(CaptureAppsLine.line(listed: content.applications.map(\.bundleIdentifier),
                                 leftOut: (own + hidden + zoom).map(\.bundleIdentifier)))
        return (SCContentFilter(display: display, excludingApplications: own + hidden + zoom, exceptingWindows: excepted), own)
    }

    private func updateExceptions(_ wanted: ShareVisibleWindows.FilterState, displayID: CGDirectDisplayID) async -> Bool {
        stateLock.lock(); let running = stream; stateLock.unlock()
        guard let running,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let display = content.displays.first(where: { $0.displayID == displayID }) else {
            noteList { ShareVisibleWindows.tryingCapture($0, []) }
            return false
        }
        let filter = Self.displayFilter(display: display, content: content, state: wanted).0
        // A hidden app that is running but not listed yet (just launched) is not excluded by this
        // filter; the change is then not recorded as applied, and the next tick tries again (R7.2).
        let settled = ExclusionResolution.isSettled(hidden: wanted.hiddenAppIDs, running: wanted.runningHiddenIDs,
                                                    listed: Set(content.applications.map(\.bundleIdentifier)))
        do {
            try await running.updateContentFilter(filter)
        } catch {
            noteList { ShareVisibleWindows.tryingCapture($0, []) }
            Self.log("Updating which Greenroom windows show on the share failed: \(Self.describe(error)).")
            return false
        }
        // A wanted window ScreenCaptureKit does not list is not in this filter.
        let lets = wanted.windowNumbers.intersection(content.windows.map { Int($0.windowID) })
        noteList { ShareVisibleWindows.setCapture($0, .init(lets: lets)) }
        let n = wanted.windowNumbers.count
        Self.log((n == 0 ? "No Greenroom window is shown on the share." : "\(n) Greenroom window\(n == 1 ? "" : "s") shown on the share.")
                 + (wanted.hiddenAppIDs.isEmpty ? "" : " Kept out of everyone\u{2019}s picture: \(wanted.hiddenAppIDs.sorted().joined(separator: ", ")).")
                 )
        return settled
    }
}

// MARK: Presentation follow (phase 6)

extension StageScreenSource {

    /// One look a second, from a task that ends with the capture. The window
    /// list is CoreGraphics' (no permission, no ScreenCaptureKit round trip);
    /// ScreenCaptureKit is asked only when the capture actually moves. The
    /// rule itself is `SlideShowFollow`.
    fileprivate func startFollowing(original: CGWindowID, pid: pid_t) {
        let exact = exactWindowOnly
        let task = Task.detached { [weak self] in
            var pending: SlideShowFollow.Move = .stay
            var known = Self.windowIDs(of: pid)
            var missedLooks = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: exact ? 250_000_000 : 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                // R30: the chosen window is gone (closed, or its app quit) for two looks in a row.
                missedLooks = Self.windowIDs(of: pid).contains(original) ? 0 : missedLooks + 1
                if SharedWindowRules.hasClosed(missedLooks: missedLooks) {
                    Self.log("The shared window is gone (closed or its app quit).")
                    self.onWindowClosed?()
                    return
                }
                if exact { continue }
                pending = await self.followLook(original: original, pid: pid, pending: pending, known: &known)
            }
        }
        stateLock.lock(); followTask = task; stateLock.unlock()
    }

    /// Returns the move seen on this look, so the next look can confirm it:
    /// a window must be seen twice in a row before the capture moves (no
    /// flapping on a window that flashes by).
    private func followLook(original: CGWindowID, pid: pid_t,
                            pending: SlideShowFollow.Move,
                            known: inout Set<CGWindowID>) async -> SlideShowFollow.Move {
        stateLock.lock()
        let current = capturedWindowID ?? original
        stateLock.unlock()
        let wanted = followsSlideShow()
        let choosing = await MainActor.run { NSApp.isActive && Self.pickersOnScreen.load() > 0 }
        if choosing { return .stay }

        let onScreen = Self.windowList(.optionOnScreenOnly)
        let existing = current == original ? [] : Set(Self.windowList(.optionAll).map(\.id))
        let insets = await MainActor.run { Self.notchInsets() }
        let nowIDs = Self.windowIDs(of: pid)
        var move = SlideShowFollow.decide(original: original, current: current, pid: pid,
                                          onScreen: onScreen, existing: existing,
                                          displayFrames: Self.displayFrames(), notchInsets: insets,
                                          knownWindowIDs: known)
        // "New window" is judged against the previous look. A candidate keeps
        // counting as new until it has been confirmed or has gone.
        if case .follow = move {} else { known = nowIDs }
        if !wanted {
            // Switched off mid-show: come back, once, without waiting to confirm.
            guard current != original else { return .stay }
            move = Set(Self.windowList(.optionAll).map(\.id)).contains(original) ? .backToOriginal : .stay
        } else if move != pending {
            return move   // seen once; confirm on the next look
        }
        switch move {
        case .stay:
            return .stay
        case .follow(let id):
            if await retarget(to: id, following: true) { return .stay }
        case .backToOriginal:
            if await retarget(to: original, following: false) { return .stay }
        }
        return .stay
    }

    /// Points the running stream at another window. The Stage keeps the same
    /// source, so the picture, the marks overlay and the events mapping all
    /// read the new window through `capturedFrame()`.
    private func retarget(to windowID: CGWindowID, following: Bool) async -> Bool {
        stateLock.lock(); let running = stream; stateLock.unlock()
        guard let running,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let window = content.windows.first(where: { $0.windowID == windowID }),
              ScreenWindowRules.isCapturable(layer: window.windowLayer, size: window.frame.size) else { return false }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        do {
            try await running.updateContentFilter(filter)
            let made = makeConfiguration(for: filter)
            try await running.updateConfiguration(made)
            stateLock.lock(); liveConfiguration = made; stateLock.unlock()
        } catch {
            Self.log("Following the slide show failed: \(Self.describe(error)).")
            return false
        }
        stateLock.lock()
        capturedWindowID = windowID
        stateLock.unlock()
        let app = window.owningApplication?.applicationName ?? "the app"
        Self.log(following ? "\(app) went full screen; following its slide show (window \(windowID))."
                           : "The slide show ended; back on the chosen window (window \(windowID)).")
        onFollowing?(following ? app : nil)
        return true
    }

    private static func windowList(_ option: CGWindowListOption) -> [SlideShowFollow.Window] {
        let raw = (CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID)
                   as? [[String: Any]]) ?? []
        return raw.compactMap { info in
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo) else { return nil }
            return SlideShowFollow.Window(id: id, pid: pid, layer: info[kCGWindowLayer as String] as? Int ?? -1,
                                          frame: bounds)
        }
    }

    /// Every window id the process has, here or on another Space.
    private static func windowIDs(of pid: pid_t) -> Set<CGWindowID> {
        Set(windowList(.optionAll).filter { $0.pid == pid }.map(\.id))
    }

    /// Each notched display's top safe-area inset, keyed by its CoreGraphics
    /// frame (matched by display ID). Displays without a notch are left out.
    @MainActor private static func notchInsets() -> [CGRect: CGFloat] {
        var result: [CGRect: CGFloat] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  screen.safeAreaInsets.top > 0 else { continue }
            result[CGDisplayBounds(CGDirectDisplayID(number.uint32Value))] = screen.safeAreaInsets.top
        }
        return result
    }

    private static func displayFrames() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
}
