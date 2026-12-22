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
//   * `keyframe` forces a key frame; `forward` carries marks, talk and take-control messages;
//   * `capture.stop`, or the link closing, stops everything and ends control.
//
import CoreGraphics
import CoreMedia
import Foundation

final class HelperController {
    /// How the controller reaches the service. `droppable` frames may be dropped under back-pressure; the result says
    /// whether the message was queued.
    typealias Sender = (HelperFrame, _ droppable: Bool) -> Bool

    private let platform: HelperPlatform
    private let send: Sender
    private let log: (String) -> Void
    private let q = DispatchQueue(label: "greenroom.lab.helper.controller")

    private var overlay: OverlayPresenting?
    private var board = MarkBoard()
    private var gate = ControlGate()
    private var injector: InputInjecting?
    private var speaker: TalkPlaying?
    private var talkOn = false
    private var micFromSpeaker = false
    private var session: Session?
    private var idleTimer: DispatchSourceTimer?
    private var pairingCard: PairingCard?
    private var pairingExpiry: DispatchWorkItem?
    private var gaze: GazeRun?

    /// A calibration run in progress: the tracker and its 30 Hz timer.
    private final class GazeRun {
        var tracker: GazeRunTracker
        let session: Session
        var timer: DispatchSourceTimer?
        init(tracker: GazeRunTracker, session: Session) { self.tracker = tracker; self.session = session }
    }

    private final class PicturePipe {
        let stream: HelperStream
        let source: PictureSource
        var encoder: H264Encoder?
        var lastPixels: CVPixelBuffer?
        var lastFrameAt = 0.0
        init(stream: HelperStream, source: PictureSource) { self.stream = stream; self.source = source }
    }

    private final class Session {
        let id: String
        let clock: AgentClockMap
        let fps: Int
        let maxDimension: Int?
        var pictures: [HelperStream: PicturePipe] = [:]
        var mic: MicSource?
        var micBlocker = OpusBlocker()
        var opus: OpusEncoder?
        var micAnnounced = false
        var logger: InputLogging?
        init(id: String, clock: AgentClockMap, fps: Int, maxDimension: Int?) { self.id = id; self.clock = clock; self.fps = fps; self.maxDimension = maxDimension }
    }

    init(platform: HelperPlatform, log: @escaping (String) -> Void = { _ in }, send: @escaping Sender) {
        self.platform = platform
        self.send = send
        self.log = log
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
                if self.talkOn, let header = WifiCamWire.parseFrameHeader(wire), header.kind == .opus {
                    self.speaker?.play(opus: wire.dropFirst(WifiCamWire.FrameHeader.payloadOffset))
                }
            }
        }
    }

    /// The socket closed: nobody is listening, so nothing keeps running.
    func linkClosed() { q.sync { self.stopEverything(announce: false); self.hidePairing() } }

    // MARK: Messages (controller queue)

    private func handle(_ message: ToHelper) {
        switch message {
        case .serviceHello:
            _ = send(.text(HelperJSON.encode(FromHelper.helperHello(
                v: HelperIPC.version, helperVersion: platform.helperVersion, uid: UInt32(getuid()), capabilities: platform.capabilities,
                displayWidth: Int(platform.displayPixels.width), displayHeight: Int(platform.displayPixels.height)))), false)
        case let .captureStart(sessionID, screen, camera, mic, fps, maxDimension, agentClock):
            startCapture(id: sessionID, screen: screen, camera: camera, mic: mic, fps: fps, maxDimension: maxDimension, agentClockUS: agentClock)
        case .captureStop:
            stopEverything(announce: true)
        case .keyframe(let name):
            guard let stream = HelperStream(jsonName: name) else { return }
            session?.pictures[stream]?.encoder?.requestKeyframe()
        case .forward(let host):
            forward(host)
        case let .pairingShow(code, hostName, expiresAt):
            showPairing(PairingCard(code: code, hostName: PairingCardRules.cleanHostName(hostName), expiresAt: Date(timeIntervalSince1970: TimeInterval(expiresAt))))
        case .pairingHide:
            hidePairing()
        }
    }

    // MARK: Pairing card

    /// The code the control room asked for appears on this screen (and only here). It comes down by itself when it runs out.
    private func showPairing(_ card: PairingCard) {
        guard platform.capabilities.overlay, !PairingCardRules.isExpired(card, now: Date()) else { return }
        pairingExpiry?.cancel()
        pairingCard = card
        let o = overlay ?? platform.makeOverlay()
        overlay = o
        o.showPairing(card)
        let work = DispatchWorkItem { [weak self] in self?.hidePairing() }
        pairingExpiry = work
        q.asyncAfter(deadline: .now() + max(0, card.expiresAt.timeIntervalSinceNow), execute: work)
    }

    private func hidePairing() {
        pairingExpiry?.cancel(); pairingExpiry = nil
        guard pairingCard != nil else { return }
        pairingCard = nil
        overlay?.hidePairing()
    }

    private func report(_ device: String, _ status: HelperCaptureStatus, _ detail: String? = nil) {
        _ = send(.text(HelperJSON.encode(FromHelper.captureState(device: device, status: status, detail: detail))), false)
    }

    // MARK: Capture

    private func startCapture(id: String, screen: Bool, camera: Bool, mic: Bool, fps: Int?, maxDimension: Int?, agentClockUS: UInt64) {
        stopEverything(announce: false)
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let s = Session(id: id, clock: AgentClockMap(agentAtAnchorUS: agentClockUS, anchorHostSeconds: now), fps: VideoSizeRules.clampedFPS(fps), maxDimension: maxDimension)
        session = s
        let caps = platform.capabilities

        if caps.overlay {
            let o = overlay ?? platform.makeOverlay()
            overlay = o
            o.show()
        }
        if screen {
            if caps.screen { startPicture(.screen, in: s, device: "screen", source: platform.makeScreen(excludingWindow: { [weak self] in self?.overlay?.windowID })) }
            else { report("screen", .unavailable, "This device cannot capture its screen.") }
        }
        if camera {
            if caps.camera { startPicture(.camera, in: s, device: "camera", source: platform.makeCamera()) }
            else { report("camera", .unavailable, "This device has no camera helper.") }
        }
        if mic {
            if caps.mic { startMic(in: s) }
            else { report("mic", .unavailable, "This device cannot capture its microphone.") }
        }
        if caps.inputLog { startInputLog(in: s) }
        startIdleTimer()
    }

    private func startPicture(_ stream: HelperStream, in s: Session, device: String, source: PictureSource) {
        let pipe = PicturePipe(stream: stream, source: source)
        s.pictures[stream] = pipe
        source.start(maxDimension: s.maxDimension, fps: s.fps, onFrame: { [weak self] pixels, host in
            self?.onPicture(pipe, session: s, pixels: pixels, hostSeconds: host)
        }, onState: { [weak self] status, detail in
            self?.q.async { if self?.session === s { self?.report(device, status, detail) } }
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
            pipe.encoder = enc
            if enc == nil { q.async { self.report(pipe.stream.jsonName, .unavailable, "The video encoder could not start.") }; return }
        }
        pipe.lastPixels = pixels
        pipe.lastFrameAt = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        pipe.encoder?.encode(pixels, hostSeconds: hostSeconds)
    }

    private func sendText(_ m: FromHelper) { _ = send(.text(HelperJSON.encode(m)), false) }

    private func startMic(in s: Session) {
        guard let opus = OpusEncoder() else { report("mic", .unavailable, "The Opus encoder is not available."); sendText(.streamText(stream: "mic", text: .audioOff(reason: "unsupported"))); return }
        s.opus = opus
        let source = platform.makeMic()
        s.mic = source
        source.start(onSamples: { [weak self] samples, host in
            self?.onMicSamples(samples, host, session: s, fromSpeaker: false)
        }, onState: { [weak self] status, detail in
            self?.q.async {
                guard let self, self.session === s else { return }
                self.report("mic", status, detail)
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
            for (block, start) in s.micBlocker.push(samples, hostSeconds: host) {
                guard let packet = opus.encode(block) else { continue }
                let wire = WifiCamWire.frameHeaderBytes(kind: .opus, timestampMicros: s.clock.agentMicros(hostSeconds: start)) + packet
                _ = self.send(HelperFraming.media(.mic, frame: wire), true)
            }
        }
    }

    private func startInputLog(in s: Session) {
        let logger = platform.makeInputLogger()
        s.logger = logger
        let started = logger.start(display: platform.displayFrame) { [weak self] input in
            self?.q.async {
                guard let self, self.session === s else { return }
                let t = s.clock.agentMicros(hostSeconds: input.hostSeconds)
                self.sendText(.relay(.inputEvent(t: t, kind: input.kind, x: input.x, y: input.y, button: input.button, key: input.key, down: input.down, modifiers: input.modifiers)))
            }
        }
        report("input", started ? .running : .denied, started ? nil : "Input Monitoring is off for Greenroom Lab Helper (System Settings \u{2192} Privacy & Security \u{2192} Input Monitoring).")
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
        endGaze(completedNormally: false)
        if let s = session {
            for (stream, pipe) in s.pictures {
                pipe.source.stop()
                pipe.encoder?.flush()
                pipe.encoder?.invalidate()
                if announce { report(stream.jsonName, .stopped) }
            }
            if let mic = s.mic { mic.stop(); if announce { report("mic", .stopped) } }
            if let logger = s.logger { logger.stop(); if announce { report("input", .stopped) } }
        }
        session = nil
        if talkOn { speaker?.stop(); talkOn = false; micFromSpeaker = false; if announce { report("speaker", .stopped) } }
        gate.endAll()
        board = MarkBoard()
        overlay?.hide()
    }

    // MARK: Forwarded host messages

    private func forward(_ m: HostMessage) {
        switch m {
        case .markBegin, .markPoints, .markEnd, .markErase, .markClear:
            if board.apply(m) { overlay?.update(board) }
        case .talkOn:
            guard platform.capabilities.speaker, !talkOn else { return }
            let sp = speaker ?? platform.makeSpeaker()
            speaker = sp
            let vp = platform.needsEchoCancellation()
            let s = session
            let ok = sp.start(voiceProcessing: vp, onMic: vp ? { [weak self] samples, host in
                if let s { self?.onMicSamples(samples, host, session: s, fromSpeaker: true) }
            } : nil)
            talkOn = ok
            micFromSpeaker = ok && vp && s?.mic != nil
            report("speaker", ok ? .running : .unavailable, ok ? (vp ? "Echo cancellation on" : "Headset") : "The speaker could not start.")
        case .talkOff:
            guard talkOn else { return }
            speaker?.stop(); talkOn = false; micFromSpeaker = false
            report("speaker", .stopped)
        case .controlStart(let id):
            let inj = injector ?? platform.makeInjector()
            injector = inj
            sendText(.relay(gate.start(controlID: id, trusted: platform.capabilities.inputInject && inj.isTrusted)))
        case .controlEnd(let id):
            gate.end(controlID: id)
        case .controlClick, .controlMove, .controlScroll, .controlKey:
            guard gate.isActive, let injector else { return }     // input outside a start...end pair is ignored
            injector.post(InjectRules.actions(for: m, display: platform.displayFrame))
        case let .gazeCalibrate(id, points, dwellMs):
            startGaze(id: id, points: points, dwellMs: dwellMs)
        default:
            break
        }
    }

    // MARK: Gaze calibration (experimental, R44)

    /// Shows the dots one at a time. Needs a running session (the times are on the agent clock) and the overlay; without
    /// either the host gets an empty, uncompleted answer at once so it never waits.
    private func startGaze(id: String, points: [UnitPoint], dwellMs: Int) {
        endGaze(completedNormally: false)
        guard let s = session, platform.capabilities.overlay, let sequence = GazeSequence(points: points, dwellMs: dwellMs) else {
            sendText(.relay(.gazeCalibrated(calibrationID: id, dots: [], completed: false)))
            return
        }
        let o = overlay ?? platform.makeOverlay()
        overlay = o
        let run = GazeRun(tracker: GazeRunTracker(id: id, sequence: sequence, startedAt: CMClockGetTime(CMClockGetHostTimeClock()).seconds), session: s)
        gaze = run
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(2))
        t.setEventHandler { [weak self, weak run] in
            guard let self, let run, self.gaze === run else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            let display = run.tracker.advance(now: now)
            o.showGaze(display)
            if run.tracker.finished { self.endGaze(completedNormally: true) }
        }
        run.timer = t
        t.resume()
    }

    /// Ends the run (if any), takes the dot down and tells the host which dots were shown.
    private func endGaze(completedNormally: Bool) {
        guard let run = gaze else { return }
        gaze = nil
        run.timer?.cancel(); run.timer = nil
        if !completedNormally { run.tracker.cut(now: CMClockGetTime(CMClockGetHostTimeClock()).seconds) }
        overlay?.showGaze(nil)
        let dots = run.tracker.shown.map {
            HostGazeDot(x: $0.x, y: $0.y, start: run.session.clock.agentMicros(hostSeconds: $0.start), end: run.session.clock.agentMicros(hostSeconds: $0.end))
        }
        sendText(.relay(.gazeCalibrated(calibrationID: run.tracker.id, dots: dots, completed: completedNormally && run.tracker.completed)))
    }
}
