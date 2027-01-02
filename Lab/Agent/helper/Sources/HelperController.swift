//
//  HelperController.swift
//
//  The helper's brain: it speaks the service protocol (PROTOCOL.md section 9) and drives the platform (capture,
//  encoders, overlay, input, speaker). One serial queue owns all state; capture callbacks run on their own queues,
//  encode, and hand bytes to the link.
//
//  Wire contract in short:
//   * on `service.hello` it answers `helper.hello` (capabilities, display size in pixels);
//   * `capture.start` anchors the agent clock, shows the overlay, starts the wanted sources and the input log, and
//     reports each device with `capture.state`; pictures are H.264 (`config` text, then key/delta frames), the
//     microphone Opus 20 ms blocks (`audio` text first); every frame carries its capture time on the agent clock;
//   * `keyframe` forces a key frame; `forward` carries marks, talk, take-control and gaze messages;
//   * volume, brightness and Bluetooth need no session: `device.levels` after `service.hello` and on every change (polled once a
//     second), and `forward` carries `device.set_volume` / `device.set_brightness` /
//     `device.set_bluetooth`;
//   * `web.launch` / `web.quit` open and end the test Chrome (6.23); a session also reports `activity.event` (6.24);
//   * `pairing.show|update|hide` and `identify` put the one card on the tester's screen (it needs no session);
//   * `indicator` shows, changes or removes the menu bar item (CR35);
//   * `capture.stop`, or the link closing, stops everything and ends control.
//
import CoreGraphics
import CoreMedia
import AppKit
import Foundation

final class HelperController {
    /// How the controller reaches the service. `droppable` frames may be dropped under back-pressure; the result says
    /// whether the message was queued.
    typealias Sender = (HelperFrame, _ droppable: Bool) -> Bool

    let platform: HelperPlatform
    private let send: Sender
    private let log: (String) -> Void
    let q = DispatchQueue(label: "greenroom.lab.helper.controller")
    // Machine controls (HelperController+Commands.swift).
    let commandQueue = DispatchQueue(label: "greenroom.lab.helper.commands")
    let prepareQueue = DispatchQueue(label: "greenroom.lab.helper.prepare")
    var preparing = false
    let cancelPrepare = SharedFlag()
    var lastInfo: SystemDetails?
    var infoTimer: DispatchSourceTimer?
    /// A test session (a preview is not one).
    var hasSession: Bool { session.map { !$0.preview } ?? false }
    /// The injector, only while the host has control.
    var activeInjector: InputInjecting? { gate.isActive ? injector : nil }

    private var overlay: OverlayPresenting?
    private var board = MarkBoard()
    private var pointerTrail = PointerTrail()
    private var gate = ControlGate()
    private var injector: InputInjecting?
    private var mouse = InjectRules.MouseState()
    private var speaker: TalkPlaying?
    private var talkOn = false
    /// The speaker path is open: during a talk, and for `TalkRules.lingerSeconds` after it.
    private var speakerOpen: TalkStart?
    /// What the open path was asked for (the output can change between two presses).
    private var speakerWantedEchoCancellation = false
    private var speakerClose: DispatchWorkItem?
    private var talkOffAt = -Double.infinity
    /// When the speaker was last asked for, until the first voice arrives (the log's numbers, CR50).
    private var talkAskedAt: TimeInterval?
    private let talkLingerSeconds: Double
    private var micFromSpeaker = false
    private var session: Session?
    private var indicator: TesterIndicator?
    private var idleTimer: DispatchSourceTimer?
    /// The pairing card lives until its window ends (and a moment after); another card (Identify, the calibration's) shows over
    /// it while it is up, and the pairing card comes back when that one leaves.
    private var pairing: PairingCard?
    private var pairingTimer: DispatchWorkItem?
    private var transient: TesterCard?
    private var transientTimer: DispatchWorkItem?
    private var presented: TesterCard?
    private var gaze: GazeRun?
    private var doneTimer: DispatchWorkItem?
    private var levelTimer: DispatchSourceTimer?
    private var sentLevels: DeviceLevels?
    private let levelPollSeconds: Double
    private let resumeRules: ResumeRules

    /// A calibration run in progress: the tracker and its 30 Hz timer.
    private final class GazeRun {
        var tracker: GazeRunTracker
        let session: Session
        let canSkip: Bool
        var timer: DispatchSourceTimer?
        var shownIntro: Int?
        var introGone = false
        init(tracker: GazeRunTracker, session: Session, canSkip: Bool) { self.tracker = tracker; self.session = session; self.canSkip = canSkip }
    }
    /// How a calibration run ended.
    private enum GazeEnd { case completed, cut, skipped }

    private final class PicturePipe {
        let stream: HelperStream
        let source: PictureSource
        var encoder: H264Encoder?
        /// What the service asked for; kept when a new size needs a new encoder.
        var bitrate: Int?
        var lastPixels: CVPixelBuffer?
        var lastFrameAt = 0.0
        init(stream: HelperStream, source: PictureSource) { self.stream = stream; self.source = source }
    }

    private final class Session {
        let id: String
        let clock: AgentClockMap
        let fps: Int
        let maxDimension: Int?
        /// Screen only: no camera, microphone, input log, overlay or anything else on the tester's screen.
        let preview: Bool
        var pictures: [HelperStream: PicturePipe] = [:]
        var mic: MicSource?
        var micBlocker = OpusBlocker()
        var opus: OpusEncoder?
        var micAnnounced = false
        var voice = VoiceGate()
        var sound: SystemAudioSource?
        var soundBlocker: OpusBlocker = { var b = OpusBlocker(); b.channels = HelperSoundRules.channels; return b }()
        var soundOpus: OpusEncoder?
        var soundAnnounced = false
        var logger: InputLogging?
        var activity: ActivityRecorder?
        /// Devices that reported `denied`; started again when the permission arrives.
        var refused: Set<String> = []
        /// The input tap is running, so Esc can be heard (and skips a calibration).
        var escapeWorks = false
        /// The lab's policy (PROTOCOL.md 6.20): start again after the person at this Mac stops the sharing.
        let resumeAfterUserStop: Bool
        /// Devices that stopped or paused by themselves and have not come back.
        var lost: Set<String> = []
        var resume: [String: ResumeState] = [:]
        var pending: [String: DispatchWorkItem] = [:]
        /// Which source of a device is the current one; a replaced source's late words are ignored.
        var generation: [String: Int] = [:]
        init(id: String, clock: AgentClockMap, fps: Int, maxDimension: Int?, preview: Bool, resumeAfterUserStop: Bool) {
            self.id = id; self.clock = clock; self.fps = fps; self.maxDimension = maxDimension; self.preview = preview
            self.resumeAfterUserStop = resumeAfterUserStop
        }
    }

    init(platform: HelperPlatform, log: @escaping (String) -> Void = { _ in }, send: @escaping Sender, talkLingerSeconds: Double = TalkRules.lingerSeconds,
         levelPollSeconds: Double = LevelRules.pollSeconds, resumeRules: ResumeRules = ResumeRules()) {
        self.resumeRules = resumeRules
        self.talkLingerSeconds = talkLingerSeconds
        self.levelPollSeconds = levelPollSeconds
        self.platform = platform
        self.send = send
        self.log = log
        platform.setup.onPermissionsChange = { [weak self] p in self?.q.async { self?.sendText(.permissions(p)); self?.resumeGranted(p) } }
        platform.setup.onPermissionReset = { [weak self] p in self?.q.async { self?.sendText(.permissionReset(permission: p.wireName)) } }
        platform.setup.onRename = { [weak self] name in self?.q.async { self?.sendText(.rename(name: name)) } }
        platform.setup.onLabRequest = { [weak self] request in self?.q.async { self?.sendText(.lab(request)) } }
        platform.setup.onPairingPlaceChange = { [weak self] in self?.q.async { self?.refreshCard() } }
    }

    // MARK: Entry points (any thread)

    func handle(_ frame: HelperFrame) {
        q.async {
            switch frame {
            case .text(let t):
                do { self.handle(try HelperJSON.decode(ToHelper.self, from: t)) }
                catch { self.log("Ignored a service message that did not parse: \(error)") }
            case .binary(let b):
                guard let (stream, wire) = HelperFraming.unwrapMedia(b), stream == .talk else { return }
                let late = ProcessInfo.processInfo.systemUptime - self.talkOffAt < TalkRules.lateAudioSeconds
                if self.talkOn || late, let header = WifiCamWire.parseFrameHeader(wire), header.kind == .opus {
                    if let asked = self.talkAskedAt {
                        self.talkAskedAt = nil
                        self.log("talk: first voice \(Int((ProcessInfo.processInfo.systemUptime - asked) * 1000)) ms after the speaker was asked for")
                    }
                    self.speaker?.play(opus: wire.dropFirst(WifiCamWire.FrameHeader.payloadOffset))
                }
            }
        }
    }

    /// The socket closed: nobody is listening, so nothing keeps running.
    func linkClosed() { q.sync { self.platform.web.quit(testID: nil, wait: true); self.stopControls(); self.stopLevels(); self.stopEverything(announce: false); self.hidePairing(); self.clearTransient(); self.showIndicator(nil) } }

    // MARK: Messages (controller queue)

    private func handle(_ message: ToHelper) {
        switch message {
        case .serviceHello:
            _ = send(.text(HelperJSON.encode(FromHelper.helperHello(
                v: HelperIPC.version, helperVersion: platform.helperVersion, uid: UInt32(getuid()), capabilities: platform.capabilities,
                displayWidth: Int(platform.displayPixels.width), displayHeight: Int(platform.displayPixels.height)))), false)
            sendText(.permissions(platform.setup.permissions))
            if platform.setup.watchesLab { sendText(.lab(.watch)) }
            startLevels()
            startControls()
        case let .captureStart(sessionID, screen, camera, mic, fps, maxDimension, agentClock, preview, sound, resume):
            startCapture(id: sessionID, screen: screen, camera: camera, mic: mic, fps: fps, maxDimension: maxDimension, agentClockUS: agentClock, preview: preview, sound: sound,
                         resumeAfterUserStop: resume)
        case .captureStop:
            // The end of a preview is not the end of a session: what was set up for a test stays.
            let wasSession = hasSession
            stopEverything(announce: true)
            quitWeb(nil)
            if wasSession {
                releaseKeepAwake()
                if platform.selectedDisplayID != nil { selectDisplay(nil) }
            }
            sendInfo()
        case .hostGone:
            releaseKeepAwake()
        case let .bitrate(name, bps):
            guard let stream = HelperStream(jsonName: name), let pipe = session?.pictures[stream] else { return }
            pipe.bitrate = bps > 0 ? bps : nil
            pipe.encoder?.setBitrate(pipe.bitrate)
        case .keyframe(let name):
            guard let stream = HelperStream(jsonName: name) else { return }
            session?.pictures[stream]?.encoder?.requestKeyframe()
        case .forward(.command(let request)):
            handleCommand(request)
        case .forward(let host):
            forward(host)
        case let .pairingShow(code, hostName, expiresAt):
            showPairing(PairingCard(code: code, hostName: PairingCardRules.cleanHostName(hostName), expiresAt: Date(timeIntervalSince1970: TimeInterval(expiresAt))))
        case let .deviceState(name, paired):
            platform.setup.setDevice(name: name, paired: paired)
        case let .permissionResetDone(permission, ok):
            if let permission = SetupPermission(wireName: permission) { platform.setup.permissionResetDone(permission, ok: ok) }
        case let .webLaunch(testID):
            launchWeb(testID)
        case let .webQuit(testID):
            quitWeb(testID)
        case let .lab(news):
            platform.setup.labNews(news)
        case .setupShow:
            if !hasSession { platform.setup.show() }     // never during a session
        case .pairingHide:
            hidePairing()
        case let .pairingUpdate(state, triesLeft):
            updatePairing(state, triesLeft: triesLeft)
        case let .indicator(state, streams, unrecorded):
            showIndicator(IndicatorRules.indicator(state, streams: streams, unrecorded: unrecorded))
        case let .identify(deviceName, testerLabel):
            identify(IdentifyRules.card(deviceName: deviceName, testerLabel: testerLabel))
        }
    }

    private func showIndicator(_ new: TesterIndicator?) {
        guard new != indicator else { return }
        indicator = new
        platform.showIndicator(new)
    }

    // MARK: The card

    private func ensureOverlay() -> OverlayPresenting {
        let o = overlay ?? platform.makeOverlay()
        overlay = o
        return o
    }

    /// Shows what should be on top: a transient card (Identify, the calibration's) over the pairing card.
    private func refreshCard() {
        let inWindow = platform.setup.presentPairing(pairing)     // the set-up window shows the code itself at step 2
        let wanted = transient ?? (inWindow ? nil : pairing.map(TesterCard.pairing))
        guard wanted != presented else { return }
        presented = wanted
        if wanted == nil { overlay?.presentCard(nil) } else { ensureOverlay().presentCard(wanted) }
    }

    /// A card that takes the place of the pairing card for a while and then leaves (`seconds` nil: until it is cleared).
    private func showTransient(_ card: TesterCard, seconds: TimeInterval?) {
        transientTimer?.cancel(); transientTimer = nil
        transient = card
        refreshCard()
        if let seconds {
            let work = DispatchWorkItem { [weak self] in self?.clearTransient() }
            transientTimer = work
            q.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }

    private func clearTransient() {
        transientTimer?.cancel(); transientTimer = nil
        guard transient != nil else { return }
        transient = nil
        refreshCard()
    }

    /// The code the control room asked for appears on this screen (and only here). It ends by itself when the window runs out.
    private func showPairing(_ card: PairingCard) {
        guard platform.capabilities.overlay, !PairingCardRules.isExpired(card, now: Date()) else { return }
        pairingTimer?.cancel()
        pairing = card
        refreshCard()
        let work = DispatchWorkItem { [weak self] in self?.updatePairing(.closed, triesLeft: nil) }
        pairingTimer = work
        q.asyncAfter(deadline: .now() + max(0, card.expiresAt.timeIntervalSinceNow), execute: work)
    }

    /// A wrong code (the card shakes, says how many tries are left), paired, or closed: the last two stay a moment and leave.
    private func updatePairing(_ state: HelperPairingState, triesLeft: Int?) {
        guard let card = pairing else { return }
        let next = PairingCardRules.apply(state, triesLeft: triesLeft, to: card)
        guard next != card else { return }
        pairing = next
        refreshCard()
        if let linger = PairingCardRules.linger(next.phase) {
            pairingTimer?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.hidePairing() }
            pairingTimer = work
            q.asyncAfter(deadline: .now() + linger, execute: work)
        }
    }

    /// Takes the pairing card away now (a new window replaced it, or the link closed).
    private func hidePairing() {
        pairingTimer?.cancel(); pairingTimer = nil
        guard pairing != nil else { return }
        pairing = nil
        refreshCard()
    }

    /// Identify: the device's name and the tester's label for 3 s. A calibration in progress is not interrupted.
    private func identify(_ card: IdentifyCard) {
        guard platform.capabilities.overlay, gaze == nil, doneTimer == nil else { return }
        showTransient(.identify(card), seconds: IdentifyRules.seconds)
    }

    private func report(_ device: String, _ status: HelperCaptureStatus, _ detail: String? = nil) {
        _ = send(.text(HelperJSON.encode(FromHelper.captureState(device: device, status: status, detail: detail))), false)
    }

    // MARK: A website under test (PROTOCOL.md 6.23)

    private func launchWeb(_ testID: String) {
        platform.web.launch(testID: testID, done: { [weak self] result in
            self?.q.async {
                switch result {
                case .success(let l): self?.sendText(.webLaunched(testID: testID, port: l.port, pid: l.pid, version: l.version))
                case .failure(let f): self?.sendText(.webFailed(testID: testID, reason: f.reason))
                }
            }
        }, exited: { [weak self] in
            self?.q.async { self?.sendText(.webExited(testID: testID)) }
        })
    }

    /// Not waited for: quitting takes as long as Chrome does.
    private func quitWeb(_ testID: String?) { platform.web.quit(testID: testID, wait: false) }

    // MARK: Capture

    private func startCapture(id: String, screen: Bool, camera: Bool, mic: Bool, fps: Int?, maxDimension: Int?, agentClockUS: UInt64, preview: Bool, sound: Bool, resumeAfterUserStop: Bool) {
        stopEverything(announce: false)
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let s = Session(id: id, clock: AgentClockMap(agentAtAnchorUS: agentClockUS, anchorHostSeconds: now),
                        fps: preview ? VideoSizeRules.previewFPS(fps) : VideoSizeRules.clampedFPS(fps),
                        maxDimension: preview ? VideoSizeRules.previewDimension(maxDimension) : maxDimension, preview: preview,
                        resumeAfterUserStop: resumeAfterUserStop)
        session = s
        if !preview { platform.setup.setSessionActive(true) }          // closes the setup window before anything is captured
        let caps = platform.capabilities

        // On This Mac the (empty) overlay is up in a preview too: the capture leaves the helper out only once it has a window.
        if caps.overlay && (!preview || platform.thisMac) {
            let o = overlay ?? platform.makeOverlay()
            overlay = o
            o.show()
        }
        if screen {
            if caps.screen { startPicture(.screen, in: s, device: "screen", source: platform.makeScreen(excludingWindow: { [weak self] in self?.overlay?.windowID })) }
            else { report("screen", .unavailable, "This device cannot capture its screen.") }
        }
        if camera && !preview {
            if caps.camera { startPicture(.camera, in: s, device: "camera", source: platform.makeCamera()) }
            else { report("camera", .unavailable, "This device has no camera helper.") }
        }
        if mic && !preview {
            if caps.mic { startMic(in: s) }
            else { report("mic", .unavailable, "This device cannot capture its microphone.") }
        }
        if sound && !preview { startSound(in: s) }
        if !preview { s.activity = makeActivity(in: s) }
        if caps.inputLog && !preview { startInputLog(in: s) }
        s.activity?.start(watchIdle: s.escapeWorks)     // the input tap is running
        startIdleTimer()
    }

    private func startPicture(_ stream: HelperStream, in s: Session, device: String, source: PictureSource) {
        let pipe = PicturePipe(stream: stream, source: source)
        s.pictures[stream] = pipe
        let generation = watch(source, device: device, in: s)
        source.start(maxDimension: s.maxDimension, fps: s.fps, onFrame: { [weak self] pixels, host in
            self?.onPicture(pipe, session: s, pixels: pixels, hostSeconds: host)
        }, onState: { [weak self] status, detail in
            self?.q.async {
                guard let self, self.session === s, s.generation[device] == generation else { return }
                self.sourceState(device, status, detail, in: s)
            }
        })
    }

    /// Capture queue.
    private func onPicture(_ pipe: PicturePipe, session s: Session, pixels: CVPixelBuffer, hostSeconds: Double) {
        let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels)
        if pipe.encoder == nil || pipe.encoder!.width != w || pipe.encoder!.height != h {
            pipe.encoder?.invalidate()
            let enc = H264Encoder(width: w, height: h, fps: s.fps)
            enc?.onConfig = { [weak self] c in
                self?.sendText(.streamText(stream: pipe.stream.jsonName, text: .config(codec: c.codec, width: c.width, height: c.height, description: c.avcC.base64EncodedString())))
            }
            enc?.onFrame = { [weak self, weak enc] out in
                let wire = WifiCamWire.frameHeaderBytes(kind: out.isKey ? .h264Key : .h264Delta, timestampMicros: s.clock.agentMicros(hostSeconds: out.hostSeconds)) + out.payload
                let queued = self?.send(HelperFraming.media(pipe.stream, frame: wire), !out.isKey) ?? true
                if !queued { enc?.requestKeyframe() }     // the host will see a gap, then a fresh key frame
            }
            enc?.onError = { [weak self] why in self?.log(why) }
            enc?.setBitrate(pipe.bitrate)
            pipe.encoder = enc
            if enc == nil { q.async { self.report(pipe.stream.jsonName, .unavailable, "The video encoder could not start.") }; return }
        }
        pipe.lastPixels = pixels
        pipe.lastFrameAt = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        pipe.encoder?.encode(pixels, hostSeconds: hostSeconds)
    }

    func sendText(_ m: FromHelper) { _ = send(.text(HelperJSON.encode(m)), false) }

    private func startMic(in s: Session) {
        guard let opus = OpusEncoder() else { report("mic", .unavailable, "The Opus encoder is not available."); sendText(.streamText(stream: "mic", text: .audioOff(reason: "unsupported"))); return }
        s.opus = opus
        let source = platform.makeMic()
        s.mic = source
        let generation = watch(source, device: "mic", in: s)
        source.start(onSamples: { [weak self] samples, host in
            self?.onMicSamples(samples, host, session: s, fromSpeaker: false)
        }, onState: { [weak self] status, detail in
            self?.q.async {
                guard let self, self.session === s, s.generation["mic"] == generation else { return }
                guard self.sourceState("mic", status, detail, in: s) else { return }
                switch status {
                case .running: self.announceMic(s)
                case .denied: self.sendText(.streamText(stream: "mic", text: .audioOff(reason: "denied")))
                default: self.sendText(.streamText(stream: "mic", text: .audioOff(reason: "none")))
                }
            }
        })
    }

    private func announceMic(_ s: Session) {
        guard !s.micAnnounced else { return }
        s.micAnnounced = true
        sendText(.streamText(stream: "mic", text: .audio(codec: "opus", rate: PhoneMicRules.rate, channels: 1)))
    }

    /// Microphone queue (or the speaker's input tap while voice processing is on: only that path is echo-cancelled).
    private func onMicSamples(_ samples: [Float], _ host: Double, session s: Session, fromSpeaker: Bool) {
        q.async {
            guard self.session === s, self.micFromSpeaker == fromSpeaker, let opus = s.opus else { return }
            self.announceMic(s)
            if let speaking = s.voice.push(samples, at: host) { self.sendText(.voice(speaking: speaking)) }
            for (block, start) in s.micBlocker.push(samples, hostSeconds: host) {
                guard let packet = opus.encode(block) else { continue }
                let wire = WifiCamWire.frameHeaderBytes(kind: .opus, timestampMicros: s.clock.agentMicros(hostSeconds: start)) + packet
                _ = self.send(HelperFraming.media(.mic, frame: wire), true)
            }
        }
    }

    // MARK: The Mac's own sound

    private func startSound(in s: Session) {
        guard let opus = OpusEncoder(bitRate: HelperSoundRules.bitRate, channels: HelperSoundRules.channels) else {
            report("sound", .unavailable, "The Opus encoder is not available.")
            sendText(.streamText(stream: "sound", text: .audioOff(reason: "unsupported")))
            return
        }
        s.soundOpus = opus
        let source = platform.makeSystemAudio()
        s.sound = source
        let generation = watch(source, device: "sound", in: s)
        source.start(onSamples: { [weak self] samples, host in
            self?.q.async { self?.onSoundSamples(samples, host, session: s) }
        }, onState: { [weak self] status, detail in
            self?.q.async {
                guard let self, self.session === s, s.generation["sound"] == generation else { return }
                guard self.sourceState("sound", status, detail, in: s) else { return }
                switch status {
                case .running: self.announceSound(s)
                case .denied: self.sendText(.streamText(stream: "sound", text: .audioOff(reason: "denied")))
                default: self.sendText(.streamText(stream: "sound", text: .audioOff(reason: "none")))
                }
            }
        })
    }

    private func announceSound(_ s: Session) {
        guard !s.soundAnnounced else { return }
        s.soundAnnounced = true
        sendText(.streamText(stream: "sound", text: .audio(codec: "opus", rate: PhoneMicRules.rate, channels: HelperSoundRules.channels)))
    }

    private func onSoundSamples(_ samples: [Float], _ host: Double, session s: Session) {
        guard session === s, let opus = s.soundOpus else { return }
        announceSound(s)
        for (block, start) in s.soundBlocker.push(samples, hostSeconds: host) {
            guard let packet = opus.encode(block) else { continue }
            let wire = WifiCamWire.frameHeaderBytes(kind: .opus, timestampMicros: s.clock.agentMicros(hostSeconds: start)) + packet
            _ = send(HelperFraming.media(.sound, frame: wire), true)
        }
    }

    private func startInputLog(in s: Session) {
        let logger = platform.makeInputLogger()
        s.logger = logger
        let activity = s.activity
        logger.watchInput { activity?.input(at: $0) }
        let started = logger.start(display: platform.displayFrame) { [weak self] input in
            self?.q.async {
                guard let self, self.session === s else { return }
                // A click on the menu bar item is written nowhere (CR35).
                if input.kind == .click, let x = input.x, let y = input.y, self.indicator != nil,
                   self.platform.isOnIndicator(HelperInputRules.globalPoint(x: x, y: y, display: self.platform.displayFrame)) { return }
                if input.kind == .click, let x = input.x, let y = input.y { s.activity?.click(x: x, y: y, hostSeconds: input.hostSeconds) }
                let t = s.clock.agentMicros(hostSeconds: input.hostSeconds)
                self.sendText(.relay(.inputEvent(t: t, kind: input.kind, x: input.x, y: input.y, button: input.button, key: input.key, down: input.down, modifiers: input.modifiers)))
            }
        }
        s.escapeWorks = started
        if !started { s.refused.insert("input") }
        report("input", started ? .running : .denied, started ? nil : "Input Monitoring is off for Greenroom Lab Helper (System Settings \u{2192} Privacy & Security \u{2192} Input Monitoring).")
    }

    private func makeActivity(in s: Session) -> ActivityRecorder {
        let platform = platform
        return ActivityRecorder(probe: platform.makeActivityProbe(), display: { platform.displayFrame }, webPID: { platform.web.pid },
                                stamp: { s.clock.agentMicros(hostSeconds: $0) }, now: { CMClockGetTime(CMClockGetHostTimeClock()).seconds }, leftOut: platform.leftOutPID) { [weak self, weak s] event in
            self?.q.async {
                guard let self, let s, self.session === s else { return }
                self.sendText(.relay(.activity(event)))
            }
        }
    }

    /// Screens go quiet when nothing changes; a new viewer (or a key frame request) still needs a picture, and a
    /// live stream that goes silent looks dead. Re-encode the last picture: after 1 s idle, or at once (250 ms) when
    /// a key frame is waiting.
    private func startIdleTimer() {
        idleTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 0.25, repeating: 0.25)
        t.setEventHandler { [weak self] in
            guard let self, let s = self.session else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            for pipe in s.pictures.values where pipe.stream == .screen {
                guard let pixels = pipe.lastPixels, let enc = pipe.encoder else { continue }
                let idle = now - pipe.lastFrameAt
                if idle > 1.0 || (enc.keyframePending && idle > 0.25) {
                    pipe.lastFrameAt = now
                    enc.encode(pixels, hostSeconds: now)
                }
            }
        }
        t.resume()
        idleTimer = t
    }

    private func stopEverything(announce: Bool) {
        idleTimer?.cancel(); idleTimer = nil
        endGaze(.cut)
        finishDone()
        if let s = session {
            s.activity?.stop(); s.activity = nil
            for work in s.pending.values { work.cancel() }
            s.pending = [:]
            for (stream, pipe) in s.pictures {
                pipe.source.stop()
                pipe.encoder?.flush()
                pipe.encoder?.invalidate()
                if announce { report(stream.jsonName, .stopped) }
            }
            if let mic = s.mic { mic.stop(); if announce { report("mic", .stopped) } }
            if let sound = s.sound { sound.stop(); if announce { report("sound", .stopped) } }
            if let logger = s.logger { logger.stop(); if announce { report("input", .stopped) } }
        }
        session = nil
        platform.setup.setSessionActive(false)
        if talkOn, announce { report("speaker", .stopped) }
        talkOn = false; talkOffAt = -Double.infinity
        closeSpeaker()
        gate.endAll()
        releaseHeld()
        board = MarkBoard()
        pointerTrail = PointerTrail()
        overlay?.hide()
    }

    // MARK: A permission arrived

    /// Starts again, mid-session, whatever was refused for a permission that is now allowed. (Screen Recording and Input
    /// Monitoring are usually only seen by a new process: the set-up coordinator restarts the helper, and the service
    /// sends `capture.start` again.)
    private func resumeGranted(_ p: HelperPermissions) {
        guard let s = session, !s.preview else { return }
        if p.screen, s.refused.remove("screen") != nil { restart("screen", in: s) }
        if p.camera, s.refused.remove("camera") != nil { restart("camera", in: s) }
        if p.mic, s.refused.remove("mic") != nil {
            restart("mic", in: s)
        }
        if p.screen, s.refused.remove("sound") != nil {
            restart("sound", in: s)
        }
        if p.input, s.refused.remove("input") != nil {
            s.logger?.stop()
            startInputLog(in: s)
        }
    }

    // MARK: A stream that stopped by itself (PROTOCOL.md 6.20)

    /// Listens to a new source for stopping or pausing on its own; returns which source of the device this is.
    private func watch(_ source: AnyObject, device: String, in s: Session) -> Int {
        let generation = (s.generation[device] ?? 0) + 1
        s.generation[device] = generation
        (source as? InterruptibleSource)?.onInterrupt = { [weak self] kind, why in
            self?.q.async {
                guard let self, self.session === s, s.generation[device] == generation else { return }
                self.interrupted(device, kind, why, in: s)
            }
        }
        return generation
    }

    private func interrupted(_ device: String, _ kind: CaptureInterruption, _ why: String, in s: Session) {
        switch kind {
        case .interrupted:
            guard s.lost.insert(device).inserted else { return }
            change(device, .unavailable, why, code: kind.code, resuming: true)
        case .interruptionEnded:
            if s.lost.contains(device), s.pending[device] == nil { scheduleResume(device, in: s) }
        case .userStopped, .failed:
            let resuming = kind == .failed || s.resumeAfterUserStop
            tearDown(device, in: s)
            s.lost.insert(device)
            change(device, .unavailable, why, code: kind.code, resuming: resuming)
            if resuming { scheduleResume(device, in: s) }
            else { audioOff(device, "none", in: s) }
        }
    }

    /// What a source says. False: a failed attempt to start, already dealt with.
    @discardableResult
    private func sourceState(_ device: String, _ status: HelperCaptureStatus, _ detail: String?, in s: Session) -> Bool {
        if status == .denied { s.refused.insert(device) }
        guard s.lost.contains(device) else {
            // Started while the display was off: there is no screen until it wakes, so this is tried again too.
            if status == .unavailable, device == "screen" || device == "sound" {
                interrupted(device, .failed, detail ?? "The \(device) could not be captured.", in: s)
                return false
            }
            report(device, status, detail)
            return true
        }
        switch status {
        case .running:
            s.lost.remove(device)
            s.resume[device, default: ResumeState()].running(now: ProcessInfo.processInfo.systemUptime)
            change(device, .running, detail, code: "resumed", resuming: false)
        case .denied:
            // The permission was taken away: say so. The crew ask for it if they want it (6.19).
            report(device, status, detail)
        default:
            log("Starting \(device) again failed: \(detail ?? status.rawValue)")
            tearDown(device, in: s)
            scheduleResume(device, in: s)
            return false
        }
        return true
    }

    private func scheduleResume(_ device: String, in s: Session) {
        s.pending[device]?.cancel()
        let delay = s.resume[device, default: ResumeState()].nextDelay(now: ProcessInfo.processInfo.systemUptime, rules: resumeRules)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.session === s else { return }
            self.restart(device, in: s)
        }
        s.pending[device] = work
        q.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Stops a device's source and forgets it, so nothing of it is streamed (or repeated by the idle timer).
    private func tearDown(_ device: String, in s: Session) {
        s.generation[device, default: 0] += 1
        switch device {
        case "mic":
            s.mic?.stop(); s.mic = nil
        case "sound":
            s.sound?.stop(); s.sound = nil
        default:
            guard let stream = HelperStream(jsonName: device), let old = s.pictures.removeValue(forKey: stream) else { return }
            old.source.stop()
            old.encoder?.flush()
            old.encoder?.invalidate()
        }
    }

    /// A new source in place of whatever the device had.
    private func restart(_ device: String, in s: Session) {
        s.pending.removeValue(forKey: device)?.cancel()
        tearDown(device, in: s)
        switch device {
        case "mic":
            s.micBlocker = OpusBlocker()
            startMic(in: s)
        case "sound":
            s.soundBlocker = OpusBlocker(); s.soundBlocker.channels = HelperSoundRules.channels
            startSound(in: s)
        default:
            guard let stream = HelperStream(jsonName: device) else { return }
            let source = stream == .camera ? platform.makeCamera() : platform.makeScreen(excludingWindow: { [weak self] in self?.overlay?.windowID })
            startPicture(stream, in: s, device: device, source: source)
        }
    }

    /// An audio stream that is not coming back by itself; if it ever does, it is announced afresh.
    private func audioOff(_ device: String, _ reason: String, in s: Session) {
        if device == "mic" { s.micAnnounced = false } else if device == "sound" { s.soundAnnounced = false } else { return }
        sendText(.streamText(stream: device, text: .audioOff(reason: reason)))
    }

    private func change(_ device: String, _ status: HelperCaptureStatus, _ detail: String?, code: String, resuming: Bool) {
        sendText(.captureChange(device: device, status: status, detail: detail, code: code, resuming: resuming))
    }

    // MARK: Volume, brightness and Bluetooth

    /// The levels as soon as the link is up, then whenever they change (keys on this Mac, another app, a new output).
    private func startLevels() {
        stopLevels()
        guard !platform.thisMac else { return }     // volume, brightness and Bluetooth are not offered on This Mac
        publishLevels()
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + levelPollSeconds, repeating: levelPollSeconds)
        t.setEventHandler { [weak self] in self?.publishLevels() }
        t.resume()
        levelTimer = t
    }

    private func stopLevels() {
        levelTimer?.cancel(); levelTimer = nil
        sentLevels = nil
    }

    func publishLevels() {
        let now = platform.readLevels()
        guard LevelRules.changed(from: sentLevels, to: now) else { return }
        sentLevels = now
        sendText(.relay(now.message))
    }

    // MARK: Which display

    /// Streams another display (nil: the main one). The stream restarts with a new `config`; marks, input and the
    /// click log follow.
    func selectDisplay(_ id: UInt32?) {
        platform.selectedDisplayID = id
        overlay?.setDisplay(id)
        guard let s = session else { return }
        if let old = s.pictures.removeValue(forKey: .screen) {
            old.source.stop()
            old.encoder?.flush()
            old.encoder?.invalidate()
            startPicture(.screen, in: s, device: "screen", source: platform.makeScreen(excludingWindow: { [weak self] in self?.overlay?.windowID }))
        }
        if let logger = s.logger {
            logger.stop()
            startInputLog(in: s)
            if let run = gaze, run.canSkip {
                s.logger?.listenForEscape { [weak self, weak run] in
                    self?.q.async { if let self, let run, self.gaze === run { self.endGaze(.skipped) } }
                }
            }
        }
    }

    // MARK: Forwarded host messages

    private func forward(_ m: HostMessage) {
        // In a preview the tester's Mac is only looked at (and may be talked to).
        if session?.preview == true {
            switch m {
            // Volume, brightness and Bluetooth need no session at all, so a preview does not stop them either.
            case .talkOn, .talkOff, .controlEnd, .deviceSetVolume, .deviceSetBrightness, .deviceSetBluetooth: break
            default: return
            }
        }
        switch m {
        case .markBegin, .markPoints, .markEnd, .markErase, .markClear:
            if board.apply(m) { overlay?.update(board) }
        case .pointerMove, .pointerClick, .pointerHide:
            let now = ProcessInfo.processInfo.systemUptime
            switch m {
            case let .pointerMove(x, y): pointerTrail.move(x: x, y: y, at: now)
            case let .pointerClick(x, y): pointerTrail.click(x: x, y: y, at: now)
            default: pointerTrail.hide()
            }
            overlay?.showPointer(pointerTrail)
        case .talkOn:
            guard platform.capabilities.speaker, !talkOn else { return }
            speakerClose?.cancel(); speakerClose = nil
            // Echo cancellation opens the microphone, which a preview never does.
            // Without the microphone permission there is nothing to cancel, and voice processing would need it to play.
            let vp = session?.preview != true && platform.setup.permissions.mic && platform.needsEchoCancellation()
            if speakerOpen == nil || speakerWantedEchoCancellation != vp { openSpeaker(echoCancelled: vp) }
            talkOn = speakerOpen != nil
            guard let open = speakerOpen else { report("speaker", .unavailable, "The speaker could not start."); return }
            if platform.outputIsSilent() { report("speaker", .unavailable, TalkRules.silentWords) }
            else { report("speaker", .running, open == .echoCancelled ? "Echo cancellation on" : (vp ? "Echo cancellation could not start" : "Headset")) }
        case .talkOff:
            guard talkOn else { return }
            talkOn = false
            talkOffAt = ProcessInfo.processInfo.systemUptime
            let close = DispatchWorkItem { [weak self] in self?.closeSpeaker() }
            speakerClose = close
            q.asyncAfter(deadline: .now() + talkLingerSeconds, execute: close)
            report("speaker", .stopped)
        case .controlStart(let id):
            let inj = injector ?? platform.makeInjector()
            injector = inj
            releaseHeld()
            sendText(.relay(gate.start(controlID: id, trusted: platform.capabilities.inputInject && inj.isTrusted)))
        case .controlEnd(let id):
            gate.end(controlID: id)
            if !gate.isActive { releaseHeld() }
        case .controlClick, .controlMove, .controlScroll, .controlKey:
            guard gate.isActive, let injector else { return }     // input outside a start...end pair is ignored
            injector.post(mouse.actions(for: m, display: platform.displayFrame, now: ProcessInfo.processInfo.systemUptime, doubleClickInterval: NSEvent.doubleClickInterval))
        case let .deviceSetVolume(level, muted):
            guard let level = LevelRules.clamp(level) else { return }
            platform.setVolume(level, muted: muted)
            publishLevels()
        case let .deviceSetBrightness(level):
            guard let level = LevelRules.clamp(level) else { return }
            platform.setBrightness(level)
            publishLevels()
        case let .deviceSetBluetooth(on):
            platform.setBluetooth(on)
            publishLevels()
            // The controller follows a moment later, or not at all. Say what it really is, even if nothing changed,
            // so the host's switch does not keep a wish.
            q.asyncAfter(deadline: .now() + LevelRules.bluetoothSettleSeconds) { [weak self] in
                guard let self, self.levelTimer != nil else { return }
                self.sentLevels = nil
                self.publishLevels()
            }
        case let .gazeCalibrate(id, points, dwellMs):
            startGaze(id: id, points: points, dwellMs: dwellMs)
        default:
            break
        }
    }

    /// Control is over: a button still down would leave this Mac dragging.
    private func releaseHeld() {
        let up = mouse.releaseAll()
        if !up.isEmpty { injector?.post(up) }
    }

    private func openSpeaker(echoCancelled: Bool) {
        closeSpeaker()
        let sp = speaker ?? platform.makeSpeaker()
        speaker = sp
        let s = session
        let asked = ProcessInfo.processInfo.systemUptime
        talkAskedAt = asked
        defer { log("talk: speaker ready in \(Int((ProcessInfo.processInfo.systemUptime - asked) * 1000)) ms, echo cancellation \(micFromSpeaker || speakerOpen == .echoCancelled ? "on" : "off")") }
        let outcome = sp.start(voiceProcessing: echoCancelled, onMic: echoCancelled ? { [weak self] samples, host in
            if let s { self?.onMicSamples(samples, host, session: s, fromSpeaker: true) }
        } : nil)
        guard outcome != .failed else { return }
        speakerOpen = outcome
        speakerWantedEchoCancellation = echoCancelled
        micFromSpeaker = outcome == .echoCancelled && s?.mic != nil
    }

    private func closeSpeaker() {
        speakerClose?.cancel(); speakerClose = nil
        if speakerOpen != nil {
            if let t = speaker?.takeStats(), t != TalkStats() {
                log("talk: at most \(t.mostQueuedMs) ms waiting, \(t.leftOutMs) ms of quiet left out, shortened by \(t.shortenedMs) ms, microphone pieces \(t.micChunkMs) ms")
            }
            speaker?.stop()
        }
        speakerOpen = nil; micFromSpeaker = false
    }

    // MARK: Gaze calibration (experimental, R44)

    /// The calibration: an intro card counting 3-2-1, the screen dimmed with one dot at a time, a done card, and Esc to skip.
    /// Needs a running session (the dot times are on the agent clock) and the overlay; without either the host gets an empty,
    /// uncompleted answer at once so it never waits.
    private func startGaze(id: String, points: [UnitPoint], dwellMs: Int) {
        endGaze(.cut)
        finishDone()
        guard let s = session, platform.capabilities.overlay, let sequence = GazeSequence(points: points, dwellMs: dwellMs) else {
            sendText(.relay(.gazeCalibrated(calibrationID: id, dots: [], completed: false)))
            return
        }
        let o = ensureOverlay()
        let run = GazeRun(tracker: GazeRunTracker(id: id, sequence: sequence, startedAt: CMClockGetTime(CMClockGetHostTimeClock()).seconds), session: s, canSkip: s.escapeWorks)
        gaze = run
        if run.canSkip {
            s.logger?.listenForEscape { [weak self, weak run] in
                self?.q.async { if let self, let run, self.gaze === run { self.endGaze(.skipped) } }
            }
        }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(2))
        t.setEventHandler { [weak self, weak run] in
            guard let self, let run, self.gaze === run else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            switch run.tracker.advance(now: now) {
            case .intro(let left):
                if run.shownIntro != left {
                    run.shownIntro = left
                    self.showTransient(.calibrationIntro(CalibrationIntroCard(secondsLeft: left, canSkip: run.canSkip)), seconds: nil)
                }
            case .dot(let dot):
                if !run.introGone { run.introGone = true; self.clearTransient() }     // the intro card leaves as the dim comes up
                o.showCalibration(CalibrationScene(dot: dot, total: dot.total, canSkip: run.canSkip))
            case .over:
                self.endGaze(.completed)
            }
        }
        run.timer = t
        t.resume()
    }

    /// Ends the run (if any) and tells the host which dots were shown. Finished: the dim stays for the done card, then lifts.
    /// Skipped (Esc): the host is told so ("Ana skipped calibration"), then the dim lifts at once. Cut (a new run, capture stop): the same, quietly.
    private func endGaze(_ how: GazeEnd) {
        guard let run = gaze else { return }
        gaze = nil
        run.timer?.cancel(); run.timer = nil
        run.session.logger?.listenForEscape(nil)
        if how != .completed { run.tracker.cut(now: CMClockGetTime(CMClockGetHostTimeClock()).seconds) }
        let dots = run.tracker.shown.map {
            HostGazeDot(x: $0.x, y: $0.y, start: run.session.clock.agentMicros(hostSeconds: $0.start), end: run.session.clock.agentMicros(hostSeconds: $0.end))
        }
        if how == .skipped { sendText(.relay(.gazeSkipped(calibrationID: run.tracker.id))) }
        sendText(.relay(.gazeCalibrated(calibrationID: run.tracker.id, dots: dots, completed: how == .completed && run.tracker.completed)))
        if how == .completed, let o = overlay {
            o.showCalibration(CalibrationScene(dot: nil, total: run.tracker.sequence.points.count, canSkip: false))
            showTransient(.calibrationDone, seconds: nil)
            let work = DispatchWorkItem { [weak self] in self?.finishDone() }
            doneTimer = work
            q.asyncAfter(deadline: .now() + Double(GazeRules.doneCardMs) / 1000, execute: work)
        } else {
            clearTransient()
            overlay?.showCalibration(nil)
        }
    }

    /// The done card is over (or something cut in): it leaves and the dim lifts.
    private func finishDone() {
        guard doneTimer != nil else { return }
        doneTimer?.cancel(); doneTimer = nil
        clearTransient()
        overlay?.showCalibration(nil)
    }
}
