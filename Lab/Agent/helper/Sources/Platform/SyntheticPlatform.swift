//
//  SyntheticPlatform.swift
//
//  A stand-in for the whole machine, for `--selftest`: pictures are a moving test pattern, the microphone a tone, the
//  overlay, injector, input log and speaker only record what they are asked to do and print it as `SELFTEST {json}`
//  lines on stdout. No window server, no permissions, no devices. The encoders, framing, clock stamping, IPC and
//  controller are the REAL ones, so a test that drives this over the Unix socket checks everything except capture,
//  the overlay window, the event tap, CGEvent posting and audio playback.
//
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

enum SelftestReport {
    private static let lock = NSLock()
    static func emit(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        lock.lock()
        FileHandle.standardOutput.write(Data("SELFTEST ".utf8) + data + Data("\n".utf8))
        lock.unlock()
    }
}

/// Everything allowed; records nothing but says when it was asked to open.
final class SyntheticSetup: PermissionSetup {
    var permissions = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: true)
    var onPermissionsChange: ((HelperPermissions) -> Void)?
    var onRename: ((String) -> Void)?
    var onPermissionReset: ((SetupPermission) -> Void)?
    private(set) var resetAnswers: [(permission: SetupPermission, ok: Bool)] = []
    func permissionResetDone(_ permission: SetupPermission, ok: Bool) { resetAnswers.append((permission, ok)) }
    var onPairingPlaceChange: (() -> Void)?
    var onLabRequest: ((HelperLabRequest) -> Void)?
    var watchesLab = false
    private(set) var news: [HelperLabNews] = []
    func labNews(_ news: HelperLabNews) { self.news.append(news) }
    private(set) var shown = 0
    private(set) var device: (name: String, paired: Bool)?
    private(set) var pairing: PairingCard?
    /// A test sets this to stand for a window open at step 2.
    var showsPairing = false
    func setDevice(name: String, paired: Bool) { device = (name, paired) }
    func presentPairing(_ card: PairingCard?) -> Bool { pairing = card; return showsPairing }
    private(set) var sessionActive = false
    func show() {
        guard !sessionActive else { return }
        shown += 1
        SelftestReport.emit(["event": "setup.show"])
    }
    func setSessionActive(_ active: Bool) { sessionActive = active }
    /// Every ask, in order. A permission this stands for as missing answers `card`; nothing is ever shown.
    private(set) var asks: [(permissions: [SetupPermission], explicit: Bool)] = []
    func ask(_ permissions: [SetupPermission], explicit: Bool) -> [SetupPermission: PermissionAskOutcome] {
        asks.append((permissions, explicit))
        return Dictionary(uniqueKeysWithValues: permissions.map { ($0, $0.allowed(self.permissions) ? .allowed : .card) })
    }
}

final class SyntheticPlatform: HelperPlatform {
    var thisMac: Bool
    var leftOutPID: Int32?
    init(thisMac: ThisMacLaunch? = nil) {
        self.thisMac = thisMac != nil
        leftOutPID = thisMac?.leaveOutPID
    }
    let setup: PermissionSetup = SyntheticSetup()
    let synthetic = SyntheticMachine()
    var machine: MachineControls { synthetic }
    var selectedDisplayID: UInt32?
    var capturedDisplayID: UInt32 { selectedDisplayID ?? 1 }
    var displayFrame: CGRect { selectedDisplayID == 2 ? CGRect(x: 1440, y: 0, width: 1920, height: 1080) : CGRect(x: 0, y: 0, width: 1440, height: 900) }
    let syntheticWeb = SyntheticWeb()
    var web: WebBrowsing { syntheticWeb }
    let activityProbe = SyntheticActivityProbe()
    func makeActivityProbe() -> ActivityProbe { activityProbe }
    var displayPixels = CGSize(width: 2880, height: 1800)
    var helperVersion: String { "0.1.0-selftest" }
    var capabilities: HelperCapabilities {
        HelperCapabilities(screen: true, camera: true, mic: true, speaker: true, overlay: true, inputLog: true, inputInject: true)
    }

    func makeScreen(excludingWindow: @escaping () -> UInt32?) -> PictureSource { SyntheticPictures(width: 1280, height: 800, name: "screen") }
    func makeCamera() -> PictureSource { SyntheticPictures(width: 640, height: 360, name: "camera") }
    func makeMic() -> MicSource { SyntheticMic() }
    func makeSystemAudio() -> SystemAudioSource { SyntheticSystemAudio() }
    func makeOverlay() -> OverlayPresenting { SyntheticOverlay(size: displayFrame.size) }
    func makeInputLogger() -> InputLogging { SyntheticInputLogger() }
    func makeInjector() -> InputInjecting { SyntheticInjector() }
    func makeSpeaker() -> TalkPlaying { SyntheticSpeaker() }

    /// A test's stand for where the item sits (nil: nowhere).
    var indicatorFrame: CGRect?
    private(set) var indicator: TesterIndicator?
    /// No status item: what it would say is printed.
    func showIndicator(_ new: TesterIndicator?) {
        indicator = new
        guard let new else { SelftestReport.emit(["event": "indicator", "state": "none"]); return }
        SelftestReport.emit(["event": "indicator", "state": new.recording ? "recording" : "watched", "title": IndicatorRules.title(new), "line": IndicatorRules.line(new)])
    }
    func isOnIndicator(_ point: CGPoint) -> Bool { indicatorFrame?.contains(point) ?? false }
    func outputIsSilent() -> Bool { false }
    func needsEchoCancellation() -> Bool { false }

    /// Volume, brightness and Bluetooth that exist only here: the machine's own are never read or touched.
    private let levelsLock = NSLock()
    private var levels = DeviceLevels(volume: 0.5, muted: false, brightness: 0.8, bluetooth: true)
    func readLevels() -> DeviceLevels { levelsLock.lock(); defer { levelsLock.unlock() }; return levels }
    func setVolume(_ level: Double, muted: Bool) {
        levelsLock.lock(); if levels.volume != nil { levels.volume = level; levels.muted = muted }; levelsLock.unlock()
        SelftestReport.emit(["event": "volume.set", "level": level, "muted": muted])
    }
    func setBrightness(_ level: Double) {
        levelsLock.lock(); if levels.brightness != nil { levels.brightness = level }; levelsLock.unlock()
        SelftestReport.emit(["event": "brightness.set", "level": level])
    }
    func setBluetooth(_ on: Bool) {
        levelsLock.lock(); if levels.bluetooth != nil { levels.bluetooth = on }; levelsLock.unlock()
        SelftestReport.emit(["event": "bluetooth.set", "on": on])
    }
    /// A test's stand for the tester pressing the keys, or for a Mac without a control (nil).
    func simulate(_ new: DeviceLevels) { levelsLock.lock(); levels = new; levelsLock.unlock() }
}

private final class SyntheticPictures: PictureSource {
    let width: Int, height: Int, name: String
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "greenroom.lab.helper.synthetic.pictures")
    init(width: Int, height: Int, name: String) { self.width = width; self.height = height; self.name = name }

    func start(maxDimension: Int?, fps: Int, onFrame: @escaping (CVPixelBuffer, Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void) {
        let size = VideoSizeRules.fit(width: width, height: height, maxDimension: maxDimension)
        var n = 0
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.05, repeating: 1.0 / Double(fps))
        t.setEventHandler {
            n += 1
            if let pb = Self.pixels(size.width, size.height, phase: n) {
                onFrame(pb, CMClockGetTime(CMClockGetHostTimeClock()).seconds)
            }
        }
        timer = t
        t.resume()
        onState(.running, "synthetic \(name) \(size.width)x\(size.height)")
    }

    func stop() { timer?.cancel(); timer = nil }

    private static func pixels(_ w: Int, _ h: Int, phase: Int) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb) == kCVReturnSuccess, let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(pb)
        let bar = (phase * 8) % w
        for y in 0..<h {
            let row = base + y * stride
            for x in 0..<w {
                let on = abs(x - bar) < 12
                row[x * 4] = on ? 255 : UInt8(truncatingIfNeeded: x * 255 / w)       // B
                row[x * 4 + 1] = on ? 255 : UInt8(truncatingIfNeeded: y * 255 / h)   // G
                row[x * 4 + 2] = on ? 255 : 90                                       // R
                row[x * 4 + 3] = 255
            }
        }
        return pb
    }
}

private final class SyntheticMic: MicSource {
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "greenroom.lab.helper.synthetic.mic")
    func start(onSamples: @escaping ([Float], Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void) {
        var phase = 0.0
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.02, repeating: 0.01)
        t.setEventHandler {
            // 10 ms of a 440 Hz tone per tick: buffers are not 20 ms on purpose (the blocker must regroup them).
            var block = [Float](repeating: 0, count: 480)
            for i in 0..<480 { block[i] = Float(sin(phase)) * 0.3; phase += 2 * .pi * 440 / 48_000 }
            onSamples(block, CMClockGetTime(CMClockGetHostTimeClock()).seconds)
        }
        timer = t
        t.resume()
        onState(.running, "synthetic tone")
    }
    func stop() { timer?.cancel(); timer = nil }
}

private final class SyntheticOverlay: OverlayPresenting {
    let size: CGSize
    var windowID: UInt32 { 4242 }
    init(size: CGSize) { self.size = size }
    private var lastCard: TesterCard?
    /// Selftest only: what the card says, so a test can read it (a real helper never prints the code).
    func presentCard(_ card: TesterCard?) {
        defer { lastCard = card }
        guard let card else { if lastCard != nil { SelftestReport.emit(["event": "card.hide"]) }; return }
        switch card {
        case .pairing(let p):
            let frame = CardRules.frame(display: size, size: CGSize(width: CardRules.width(display: size), height: 260))
            if case .pairing(let before)? = lastCard, before.code == p.code, before.hostName == p.hostName {
                SelftestReport.emit(["event": "pairing.update", "phase": String(describing: p.phase), "tries_left": p.triesLeft ?? -1, "shakes": p.shakes])
            } else {
                SelftestReport.emit(["event": "pairing.show", "code": p.code, "host_name": p.hostName, "expires_at": Int(p.expiresAt.timeIntervalSince1970),
                                     "title": PairingCardRules.title, "grouped": PairingCardRules.groupedCode(p.code),
                                     "frame": [Double(frame.origin.x), Double(frame.origin.y), Double(frame.width), Double(frame.height)]])
            }
        case .identify(let i): SelftestReport.emit(["event": "identify.show", "device": i.deviceName, "label": i.testerLabel])
        case .calibrationIntro(let c): SelftestReport.emit(["event": "gaze.intro", "seconds_left": c.secondsLeft, "can_skip": c.canSkip])
        case .calibrationDone: SelftestReport.emit(["event": "gaze.done"])
        }
    }
    private var lastGaze: Int?
    /// Selftest only: one line per dot (when its place in the run changes), and one when the dim lifts.
    func showCalibration(_ scene: CalibrationScene?) {
        guard let scene else { if lastGaze != nil { lastGaze = nil; SelftestReport.emit(["event": "gaze.hide"]) }; return }
        guard let dot = scene.dot, lastGaze != dot.index else { return }
        lastGaze = dot.index
        SelftestReport.emit(["event": "gaze.dot", "x": dot.x, "y": dot.y, "leadIn": dot.leadIn, "index": dot.index, "total": dot.total, "can_skip": scene.canSkip])
    }
    func show() { SelftestReport.emit(["event": "overlay.show"]) }
    func hide() { SelftestReport.emit(["event": "overlay.hide"]) }
    func showPointer(_ trail: PointerTrail) {
        let frame = trail.frame(at: ProcessInfo.processInfo.systemUptime)
        let at = frame.head.map { MarkMapping.point(UnitPoint(x: $0.x, y: $0.y), size: size) }
        SelftestReport.emit(["event": "pointer.update", "dot": at.map { [Double($0.x), Double($0.y)] } ?? [], "ripples": frame.ripples.count])
    }
    func update(_ board: MarkBoard) {
        let marks: [[String: Any]] = board.marks.map { m in
            let pts = m.points.map { MarkMapping.point($0, size: size) }
            return ["id": m.id, "tool": m.tool.rawValue, "color": m.colorHex, "count": pts.count,
                    "last": pts.last.map { [Double($0.x), Double($0.y)] } ?? []]
        }
        // Paint through Greenroom's model too, so a selftest exercises the same replay the real overlay does.
        var painted = 0
        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                let model = ScreenAnnotationModel()
                MarkMapping.replay(board, size: size, into: model)
                painted = model.marks.count
            }
        }
        SelftestReport.emit(["event": "overlay.update", "marks": marks, "painted": painted])
    }
}

private final class SyntheticInputLogger: InputLogging {
    func listenForEscape(_ handler: (() -> Void)?) {}
    func watchInput(_ handler: ((Double) -> Void)?) {}
    func start(display: CGRect, onEvent: @escaping (LoggedInput) -> Void) -> Bool {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            onEvent(LoggedInput(kind: .click, x: 0.4, y: 0.6, button: .left, hostSeconds: CMClockGetTime(CMClockGetHostTimeClock()).seconds))
        }
        // Then the pointer drifting (the host keeps 10 a second of these for the pointer heatmap).
        for (i, x) in [0.45, 0.5].enumerated() {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.35 + 0.15 * Double(i)) {
                onEvent(LoggedInput(kind: .move, x: x, y: 0.6, hostSeconds: CMClockGetTime(CMClockGetHostTimeClock()).seconds))
            }
        }
        return true
    }
    func stop() {}
}

private final class SyntheticInjector: InputInjecting {
    var isTrusted: Bool { true }
    func post(_ actions: [InjectAction]) {
        for a in actions { SelftestReport.emit(["event": "inject", "action": String(describing: a)]) }
    }
}

private final class SyntheticSpeaker: TalkPlaying {
    private let decoder = OpusPacketDecoder(channels: 1)
    func start(voiceProcessing: Bool, onMic: (([Float], Double) -> Void)?) -> TalkStart {
        SelftestReport.emit(["event": "speaker.start", "voiceProcessing": voiceProcessing])
        return voiceProcessing ? .echoCancelled : .plain
    }
    func play(opus packet: Data) {
        SelftestReport.emit(["event": "speaker.play", "bytes": packet.count, "decodedSamples": decoder?.decode(packet).count ?? -1])
    }
    func stop() { SelftestReport.emit(["event": "speaker.stop"]) }
}

private final class SyntheticSystemAudio: SystemAudioSource {
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "greenroom.lab.helper.synthetic.sound")
    func start(onSamples: @escaping ([Float], Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void) {
        var phase = 0.0
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.02, repeating: 0.01)
        t.setEventHandler {
            // 10 ms of a 660 Hz tone on the left only, so a test can tell the two sides apart.
            var block = [Float](repeating: 0, count: 960)
            for i in 0..<480 { block[i * 2] = Float(sin(phase)) * 0.3; phase += 2 * .pi * 660 / 48_000 }
            onSamples(block, CMClockGetTime(CMClockGetHostTimeClock()).seconds)
        }
        timer = t
        t.resume()
        onState(.running, "synthetic tone")
    }
    func stop() { timer?.cancel(); timer = nil }
}

/// Starts nothing: it says a Chrome is up, and remembers what it was asked.
final class SyntheticWeb: WebBrowsing {
    private let lock = NSLock()
    private var test: (id: String, exited: () -> Void)?
    private(set) var asked: [String] = []
    var isAvailable = true
    var pid: Int32? { lock.lock(); defer { lock.unlock() }; return test == nil ? nil : 4343 }

    func launch(testID: String, done: @escaping (Result<WebLaunch, WebFailure>) -> Void, exited: @escaping () -> Void) {
        lock.lock(); asked.append("launch \(testID)"); if isAvailable { test = (testID, exited) }; lock.unlock()
        SelftestReport.emit(["event": "web.launch"])
        // Port 1: nothing listens there, and no real Chrome is reached by accident.
        done(isAvailable ? .success(WebLaunch(port: 1, pid: 4343, version: "synthetic")) : .failure(WebFailure(reason: WebRules.noChrome)))
    }

    func quit(testID: String?, wait: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard let test, testID == nil || testID == test.id else { return }
        asked.append("quit \(test.id)")
        self.test = nil
        SelftestReport.emit(["event": "web.quit"])
    }

    /// A test's stand for the tester quitting Chrome.
    func crash() {
        lock.lock(); let gone = test; test = nil; lock.unlock()
        gone?.exited()
    }
}

/// One made-up app with one made-up button under every click.
final class SyntheticActivityProbe: ActivityProbe {
    let ownPID: Int32 = 1
    var canAsk = true
    private let app = FrontApp(pid: 101, name: "Synthetic App", bundleID: "com.example.synthetic")

    func frontApp() -> FrontApp? { app }
    func watchFrontApp(_ handler: ((FrontApp) -> Void)?) {}
    func snapshot() -> WindowSnapshot {
        WindowSnapshot(front: app.pid, windows: [ScreenWindow(id: 1, pid: app.pid, layer: 0, bounds: CGRect(x: 0, y: 0, width: 4000, height: 3000))])
    }
    func element(at point: CGPoint, in snapshot: WindowSnapshot, seconds: Double) -> ElementAnswer? {
        ElementAnswer(app: app, element: ElementDescription(role: "button", name: "Synthetic button", ctx: "", active: true,
                                                            frame: CGRect(x: point.x - 40, y: point.y - 12, width: 80, height: 24)))
    }
}
