//
//  LabRealAgent.swift
//
//  A grlab on the lab network, as the control room sees it (docs/specs/lab.md R34 to R40). It gives the Devices screen its
//  `status()` and is a `LabAgentConnection` (frames and audio in, commands out), the seam the screens and the recorder
//  talk to (tests put a stand-in behind it).
//
//  One mutual-TLS control connection (`LabTLSChannel`) carries JSON: hello, a clock ping every second, session start and stop,
//  marks, talk on and off, take control, and what the device reports. While a session runs there is one more
//  connection per stream (screen, camera, mic, sound) coming in and `talk` going out. The agent's stamps are mapped onto the host's
//  take clock with the minimum-RTT offset (`LabOffsetEstimator`); pictures and sound go through `LabAgentFeed`, which wraps
//  Greenroom's own `WifiCamDecoder` and `WifiMicIngest`. The Rust reference host is Lab/Agent/src/client.rs.
//
//  Rules kept here (PROTOCOL.md): a link that drops is retried with
//  backoff and, if the agent still has our session, picked up again; the host sends a ping at least once a second.
//  Everything below runs on one serial queue; `status()` reads a locked snapshot.
//
import Foundation
import Network

/// What a real agent needs from the app: who we are and whom we trust.
struct LabAgentEnvironment {
    var identity: () throws -> LabHostIdentity
    var trust: LabTrustStore
    var hostName: () -> String = { LabHostIdentity.hostName }
    var connectTimeout: TimeInterval = LabTLSChannel.connectTimeout
    /// A lab laptop this Mac never paired with (CR39): this Mac is a member of the lab's session, and speaks the
    /// browser's messages on the control stream (PROTOCOL.md 18).
    var member: LabMemberLink? = nil
}

final class LabRealAgent: LabAgentConnection, LabCommanding, @unchecked Sendable {
    let deviceID: String
    var deviceName: String { snapshotLock.lock(); defer { snapshotLock.unlock() }; return snapshot.name }

    /// Called (on any queue) when what `status()` would say changed.
    var onChange: (() -> Void)?

    /// Called (on the agent's queue) when the tester pressed Esc during a gaze calibration (`gaze.skipped`), with that calibration's
    /// id (the one `LabHostCommand.gazeCalibrate` was sent with). The tile says "<tester> skipped calibration". The ordinary
    /// `LabDeviceSignal.gazeCalibrated(completed: false)` follows it. See `LabGazeSkipReporting`.
    var onGazeSkipped: ((_ calibrationID: String) -> Void)?

    /// Called (on the agent's queue) with what the device says about an update: its steps, a failure, and the version in
    /// each `hello` while an update is wanted.
    var onUpdate: ((LabUpdateEvent) -> Void)?

    private struct Snapshot {
        var name: String
        var reachable = false
        var linked = false
        var system = ""
        var agentVersion = ""
        var permissions: HelperPermissions?
        var capabilities = LabCapabilities()
        var info: LabDeviceInfo?
        var network: LabNetworkReport?
        var holder: String?
        /// When the device was last heard, while it is not answering (and until it is linked again).
        var silentSince: Double?
    }

    private let env: LabAgentEnvironment
    private let queue: DispatchQueue
    private let snapshotLock = NSLock()
    private var snapshot: Snapshot

    // MARK: State (queue only)

    private var endpoint: NWEndpoint?
    private var sink: LabMediaSink?
    private var feed: LabAgentFeed?
    private var wantsLink = false
    /// A short link only to read the version off `hello` (Devices), and the link an update holds open across the restart.
    private var peeking = false
    /// "Show setup" was pressed while there was no link: send it on the next `hello`.
    private var pendingSetup = false
    private var updating = false
    private var pendingUpdate: LabAgentRelease?
    private var updateGeneration = 0
    private var control: LabTLSChannel?
    private var hello: LabHello?
    /// What the agent's `hello` says it runs, for the words about it (`LabPlatformCopy`).
    private var osFamily: LabOSFamily { LabDeviceLabelRules.family(os: hello?.os) }
    private var lastFatal: (code: String, message: String)?
    /// A Wi-Fi switch was just asked for: the next reconnect waits until the machine has moved.
    private var switching = false
    private var attempt = 0
    private var reconnect: DispatchWorkItem?
    private var helloTimeout: DispatchWorkItem?
    private var pingTimer: DispatchSourceTimer?
    private var pingsSent = 0
    private var pings = LabPingTracker()
    private var clock = LabOffsetEstimator()
    private var livenessTimer: DispatchSourceTimer?
    private var lastHeard = 0.0, lastCheck = 0.0
    /// The linked device has been silent for `LabLivenessRules.quietAfter`.
    private var quiet = false
    /// Keeps control input, pointer moves and talk audio from piling up while `quiet` (they would all land at once).
    private var inputGate = LabInputGate()

    private var wantsSession = false
    /// The wanted (and running) session is a grid preview: screen only, small and slow.
    private var previewSession = false
    private var fullFps = 30, fullMaxDimension = 1920
    /// The running (or asked for) session went out with `preview: true`: no marks, control or gaze there.
    private var sentPreview = false
    private lazy var commands = LabCommandChannel(queue: queue)
    private var sessionID: String?
    /// The kind of session last asked for (`sessionMode`): after a gap, only the same kind is taken up again.
    private var askedMode = ""
    private var startPending = false
    private var sessionRunning = false
    /// The `web.open` not answered yet.
    private var pendingWeb: String?
    private var activeStreams: [String] = []
    private var media: [String: LabTLSChannel] = [:]
    private var mediaReady: Set<String> = []
    private var mediaRetries: [String: Int] = [:]
    private var markWire = LabMarkWire()
    private var talking = false
    /// What lab.log has already said about the pointer since it was last put away.
    private var pointerDropLogged = false, pointerSentLogged = false
    /// Talk packets waiting for the talk stream to open (20 ms each, so about a second), oldest dropped first.
    private var talkPending: [Data] = []
    static let talkPendingLimit = 50
    private let talkTally = LabTally("talk send")
    private let receiveTally = LabTally("media received")
    private var controlID: String?
    private var controlActive = false
    private var controlCounter = 0
    private var sessionCounter = 0
    // MARK: A member's link (PROTOCOL.md 18)

    private var memberCount = 0
    private var memberGranted = false
    private var held = LabHeld()
    private var holdTimer: DispatchSourceTimer?
    private var heatInput = true
    /// A new laptop learns the crew with its poll: `not_paired` is tried again every second for a while.
    private var memberWaits = 0
    static let memberWaitLimit = 20

    /// What the device last said about its volume, brightness and Bluetooth on this link.
    private var levels: LabDeviceLevels?

    init(deviceID: String, name: String, env: LabAgentEnvironment) {
        self.deviceID = deviceID
        self.env = env
        self.snapshot = Snapshot(name: name)
        self.queue = DispatchQueue(label: "greenroom.lab.agent.\(deviceID.prefix(8))")
    }

    // MARK: Status

    func status() -> LabAgentStatus {
        snapshotLock.lock(); defer { snapshotLock.unlock() }
        return LabAgentStatus(reachable: snapshot.reachable || snapshot.linked, linked: snapshot.linked, system: snapshot.system,
                              agentVersion: snapshot.agentVersion, permissions: snapshot.permissions,
                              capabilities: snapshot.capabilities, info: snapshot.info, holder: snapshot.holder,
                              silentSince: snapshot.silentSince, network: snapshot.network)
    }

    /// The hub tells the agent where Bonjour found it; nil when it is gone.
    func setEndpoint(_ e: NWEndpoint?) {
        queue.async { [self] in
            // Also called when discovery changes and the address has not: that is a moment to try again.
            let moved = e != endpoint
            endpoint = e
            let linked = linkedNow
            updateSnapshot { $0.reachable = e != nil; if e == nil { $0.holder = nil; if !linked { $0.silentSince = nil } } }
            guard e != nil, wantsControl else { return }
            // A silent link still looks open. Bonjour naming the device again is the moment to give it up and start over.
            if quiet, linkedNow, let dead = control {
                log("found again while silent: reconnecting")
                controlClosed(dead, .network("silent"))
            }
            if let pending = control, !pending.isReady,
               moved || LabReconnectRules.isStale(age: pending.startedAt.map { Double(DispatchTime.now().uptimeNanoseconds - $0.uptimeNanoseconds) / 1e9 } ?? 0) {
                pending.close()
                control = nil
            }
            if control == nil { reconnect?.cancel(); reconnect = nil; attempt = 0; openControl() }
        }
    }

    /// The lab's permit was renewed: the laptop is sent it, or, if it had already closed the link, is called again.
    func renewPermit() {
        queue.async { [self] in
            guard let permit = env.member?.permit() else { return }
            if linkedNow { say(LabWire.permit(permit)) }
            else if wantsControl, control == nil { reconnect?.cancel(); reconnect = nil; attempt = 0; openControl() }
        }
    }

    /// For tests: how many clock exchanges the offset rests on, and the offset (agent minus host, microseconds).
    func clockSnapshot() -> (samples: Int, offsetUs: Int64?) { queue.sync { (clock.count, clock.offsetUs) } }

    /// The shortest recent round trip to the device, nil before the first clock exchange.
    var roundTripMs: Int? { queue.sync { linkedNow ? clock.best.map { Int(($0.rttUs + 500) / 1000) } : nil } }

    /// For tests: the media streams that are open and have said which they are.
    func readyStreams() -> Set<String> { queue.sync { mediaReady } }

    // MARK: LabAgentConnection

    func connect(sink: LabMediaSink) {
        queue.async { [self] in
            self.sink = sink
            feed = makeFeed(sink)
            dropPeek()
            wantsLink = true
            if control == nil { reconnect?.cancel(); reconnect = nil; attempt = 0; openControl() }
            else if linkedNow {
                sink.labSignal(.connected, device: deviceID)
                if let levels { sink.labSignal(.levels(levels), device: deviceID) }
            }
        }
    }

    func disconnect() {
        queue.async { [self] in
            wantsLink = false
            wantsSession = false
            peeking = false
            if env.member == nil, let control, linkedNow, let sid = sessionID, sessionRunning || startPending { control.send(text: LabWire.sessionStop(id: sid)) }
            if !updating {
                reconnect?.cancel(); reconnect = nil
                teardownLink()
                control?.close(); control = nil
                hello = nil
                updateSnapshot { $0.linked = false; $0.silentSince = nil }
            }
            sessionID = nil; sessionRunning = false; startPending = false; talking = false; controlID = nil; controlActive = false; pendingWeb = nil
            markWire.reset()
            feed?.reset(); feed = nil
            sink = nil
        }
    }

    // MARK: Version and update

    /// Reads the agent's version with a short link of its own, when nothing else holds one.
    func refreshVersion() {
        queue.async { [self] in
            guard !wantsControl, control == nil, endpoint != nil else { return }
            peeking = true
            openControl()
        }
    }

    /// Sends `agent.update`, now or on the next `hello`, and keeps the link until `endUpdate`.
    func update(_ release: LabAgentRelease) {
        queue.async { [self] in
            updateGeneration += 1
            dropPeek()
            updating = true
            // The device refuses an update while a session runs.
            if sessionRunning || startPending { wantsSession = false; stopRunningSession() }
            if linkedNow { control?.send(text: LabWire.agentUpdate(release)) }
            else {
                pendingUpdate = release
                if control == nil { attempt = 0; openControl() }
            }
        }
    }

    /// The update is over. The link stays two more seconds (a rolled-back device says why right after its `hello`), then
    /// closes if the control room does not want it; `now` for a device that is being removed.
    func endUpdate(now: Bool = false) {
        queue.async { [self] in
            let generation = updateGeneration
            let end = { [weak self] in
                guard let self, self.updating, self.updateGeneration == generation else { return }
                self.updating = false
                self.pendingUpdate = nil
                if self.wantsLink { self.reconcileSession() } else { self.closeQuietly() }
            }
            if now { end() } else { queue.asyncAfter(deadline: .now() + 2, execute: end) }
        }
    }

    private var wantsControl: Bool { wantsLink || peeking || updating }

    /// A peek's link has no pings and no session, so whoever wants a real one starts afresh.
    private func dropPeek() {
        guard peeking else { return }
        peeking = false
        closeQuietly()
    }

    private func closeQuietly() {
        reconnect?.cancel(); reconnect = nil
        helloTimeout?.cancel(); helloTimeout = nil
        teardownLink()
        control?.close(); control = nil
        hello = nil
        updateSnapshot { $0.linked = false }
    }

    func send(_ command: LabHostCommand) {
        queue.async { [self] in handle(command) }
    }

    private func log(_ message: String) { LabLog.log("\(deviceName) [\(deviceID.prefix(8))]: \(message)") }

    private func sendTalk(_ packet: Data) {
        guard mediaReady.contains("talk"), let ch = media["talk"] else {
            talkPending.append(packet)
            talkTally.add("buffered")
            if talkPending.count > Self.talkPendingLimit { talkPending.removeFirst(); talkTally.add("droppedNotReady") }
            return
        }
        ch.send(binary: LabWire.opusFrame(packet, hostMicros: LabClockRules.hostMicros(LabTakeClock.hostNow())))
        talkTally.add("sent")
    }

    /// Identify (R-UX4): the device shows its name and `testerLabel` on its screen for 3 s. Goes out only on a live control link.
    func identify(testerLabel: String) {
        queue.async { [self] in
            guard linkedNow else { return }
            say(LabWire.identify(testerLabel: testerLabel))
        }
    }

    /// Allow, lock or switch the machine's Wi-Fi (6.22), over the live link only.
    func network(_ request: LabNetworkRequest) {
        queue.async { [self] in
            guard linkedNow, let control else { return }
            if case .switchTo = request { switching = true }
            control.send(text: LabWire.network(request))
        }
    }

    /// Opens the set-up window on the device's own screen, over the live link or a short one of its own.
    func showSetup() {
        queue.async { [self] in
            if linkedNow {
                if previewSession, sessionRunning || startPending { wantsSession = false; stopRunningSession() }
                control?.send(text: LabWire.setupShow); return
            }
            pendingSetup = true
            // A link already wanted stays a real one: marked as a peek it would be closed right after `hello`.
            if control == nil, endpoint != nil { peeking = !wantsLink; openControl() }
        }
    }

    // MARK: Machine controls (PROTOCOL.md 6.14)

    /// Sends one command over the live link and waits for its result (10 s; the test runs 60 s from their last step).
    /// A command the device does not list is answered `unsupported` here, without being sent.
    func run(_ command: LabCommand, progress: (@Sendable (LabTestProgress) -> Void)? = nil) async -> LabCommandResult {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let name = deviceName
                guard linkedNow else {
                    continuation.resume(returning: .failure(command.name, code: "not_connected", reason: "\(name) is not connected."))
                    return
                }
                guard hello?.capabilities.supports(command) == true else {
                    continuation.resume(returning: .failure(command.name, code: "unsupported", reason: "\(name) cannot do this. Its agent may need an update."))
                    return
                }
                if env.member != nil, case .askPermission(let permission) = command {
                    say(LabMemberRules.permissionAsk(permission.wireName))
                    continuation.resume(returning: CommandOutcome(requestID: "", name: command.name, ok: true, text: "prompted"))
                    return
                }
                commands.run(command, send: { self.say($0) }, progress: progress) { continuation.resume(returning: $0) }
            }
        }
    }

    // MARK: Session commands

    private func handle(_ command: LabHostCommand) {
        switch command {
        case let .sessionStart(_, preview, fps, maxDimension):
            log("session start wanted preview=\(preview) (linked=\(linkedNow) running=\(sessionRunning) pending=\(startPending) runningPreview=\(previewSession))")
            // The protocol has no way to change a running session, so the other kind or another size is a new one.
            let resized = !preview && (fps != fullFps || maxDimension != fullMaxDimension)
            if preview != previewSession || resized, sessionRunning || startPending { stopRunningSession() }
            if !preview { fullFps = fps; fullMaxDimension = maxDimension }
            previewSession = preview
            wantsSession = true
            reconcileSession()
        case .sessionStop:
            log("session stop wanted")
            wantsSession = false
            reconcileSession()
        case let .recordingState(on, screen, camera, mic, sound):
            guard linkedNow, hello?.capabilities.names.contains(LabRecordingStateWords.capability) == true else { return }
            control?.send(text: LabWire.recordingState(on: on, screen: screen, camera: camera, mic: mic, sound: sound))
        case .marks(let state):
            let messages = markWire.messages(to: state)
            guard sessionRunning, !sentPreview else { return }
            for m in messages { sendHost(m) }
        case .pointer(let message):
            // Hiding still goes, so no dot is left behind when the link recovers.
            if quiet, message != .pointerHide { return }
            sendPointer(message)
        case let .webOpen(testID, url, salt):
            let why: String?
            if !linkedNow { why = "\(deviceName) is not connected." }
            else if hello?.capabilities.names.contains(LabWebCapability.web) != true { why = LabWebWords.tooOld(deviceName) }
            else if !sessionRunning || sentPreview { why = LabWebWords.noSession(deviceName) }
            else { why = nil }
            if let why { sink?.labWeb(.state(testID: testID, state: "failed", reason: why), device: deviceID); return }
            pendingWeb = testID
            control?.send(text: LabWire.webOpen(testID: testID, url: url, salt: salt))
        case .webClose(let testID):
            guard linkedNow, hello?.capabilities.names.contains(LabWebCapability.web) == true else { return }
            control?.send(text: LabWire.webClose(testID: testID))
        case .talk(let on):
            talking = on
            env.member?.talk(on)
            if !on {
                if !talkPending.isEmpty { log("talk ended before the talk stream was ready, \(talkPending.count) packets dropped") }
                talkPending = []
                talkTally.flush()
            }
            guard sessionRunning else { log("talk.\(on ? "on" : "off") waits: no session running"); return }
            log("talk.\(on ? "on" : "off") sent (talk stream ready=\(mediaReady.contains("talk")))")
            sendHost(on ? .talkOn : .talkOff)
        case .talkAudio(let packet):
            if quiet { talkTally.add("droppedSilent"); return }
            sendTalk(packet)
        case .control(let on):
            if let member = env.member {
                // The server's word: asked for there, and granted by `setGranted`.
                if !on { releaseHeld() }
                member.control(on)
                return
            }
            if on {
                guard sessionRunning, !sentPreview else { sink?.labSignal(.controlDenied("\(deviceName) has no session running yet."), device: deviceID); return }
                controlCounter += 1
                inputGate.reset()
                let id = "c\(controlCounter)"
                controlID = id; controlActive = false
                sendHost(.controlStart(controlID: id))
            } else {
                if let id = controlID, sessionRunning { sendHost(.controlEnd(controlID: id)) }
                controlID = nil; controlActive = false
            }
        case .controlInput(let input):
            guard controlActive, inputGate.admit(input, quiet: quiet) else { return }
            sendHost(input.message)
            if env.member != nil { noteHeld(input) }
        case let .setVolume(level, muted):
            guard linkedNow, levels?.volume != nil else { return }
            sendHost(.deviceSetVolume(level: LabLevelRules.clamp(level), muted: muted))
        case let .setBrightness(level):
            guard linkedNow, levels?.brightness != nil else { return }
            sendHost(.deviceSetBrightness(level: LabLevelRules.clamp(level)))
        case let .setBluetooth(on):
            guard linkedNow, levels?.bluetooth != nil else { return }
            sendHost(.deviceSetBluetooth(on: on))
        case let .gazeCalibrate(id, points, dwellMs):
            if env.member != nil { say(LabMemberRules.calibrate); return }
            guard sessionRunning, !sentPreview else { sink?.labSignal(.gazeCalibrated(id: id, dots: [], completed: false), device: deviceID); return }
            sendHost(.gazeCalibrate(calibrationID: id, points: points, dwellMs: dwellMs))
        }
    }

    private func sendHost(_ message: HostMessage) { say(LabWire.host(message)) }

    /// A member numbers and times everything it says.
    private func say(_ text: String) {
        guard let control else { return }
        guard env.member != nil else { control.send(text: text); return }
        memberCount += 1
        control.send(text: LabMemberRules.stamp(text, n: memberCount, atMs: Int(LabTakeClock.hostNow() * 1000)))
    }

    /// Says once, per time the tool is on, that it went out or why it did not (`pointer.hide` ends that time).
    private func sendPointer(_ message: HostMessage) {
        let why = LabObserverPointerRules.dropReason(sessionRunning: sessionRunning, preview: sentPreview,
                                                     capable: hello?.capabilities.has(.pointer) == true)
        let hide = message == .pointerHide
        if let why {
            if !pointerDropLogged { log("pointer dropped: \(why)"); pointerDropLogged = true }
        } else {
            sendHost(message)
            if !hide, !pointerSentLogged { log("pointer sending to the device"); pointerSentLogged = true }
        }
        if hide { pointerDropLogged = false; pointerSentLogged = false }
    }

    // MARK: Control in a lab's session

    /// The server gave this Mac control, or took it away.
    func setGranted(_ on: Bool, because: String? = nil) {
        queue.async { [self] in
            guard env.member != nil, on != memberGranted else { return }
            memberGranted = on
            if on {
                inputGate.reset()
                controlActive = true
                sink?.labSignal(.controlStarted, device: deviceID)
            } else {
                releaseHeld()
                controlActive = false
                if let because { sink?.labSignal(.controlDenied(because), device: deviceID) }
            }
        }
    }

    private func noteHeld(_ input: LabControlInput) {
        switch input {
        case let .button(_, _, button, action): held.button(button.rawValue, down: action == .down)
        case let .key(name, down, _): held.key(name, down: down)
        case .move, .scroll: return
        }
        if held.isEmpty { holdTimer?.cancel(); holdTimer = nil; return }
        guard holdTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + LabHeld.every, repeating: LabHeld.every)
        timer.setEventHandler { [weak self] in
            guard let self, !self.held.isEmpty else { return }
            self.say(self.held.message)
        }
        holdTimer = timer
        timer.resume()
    }

    private func releaseHeld() {
        holdTimer?.cancel(); holdTimer = nil
        if !held.isEmpty { say(LabHeld.releaseAll) }
        held.clear()
    }

    // MARK: What only a member is told

    private func handle(_ says: LabMemberSays) {
        switch says {
        case let .ready(caps, commands):
            guard var h = hello else { return }
            h.capabilities = LabCapabilities(LabMemberRules.capabilities(caps: caps, commands: commands))
            hello = h
            updateSnapshot { $0.capabilities = h.capabilities }
            if caps.contains("heat") { say(LabMemberRules.heatOn) }
            sink?.labSignal(.connected, device: deviceID)
            reconcileSession()
        case let .state(camera, mic, screen):
            for (source, value) in [("camera", camera), ("mic", mic), ("screen", screen)] where value != nil && value != "ok" {
                sink?.labSignal(.source(name: source, connected: false, detail: LabAgentWords.sourceLost(device: source, reason: value ?? "", name: deviceName, family: osFamily)), device: deviceID)
            }
        case .bye(let reason):
            log("bye \(reason)")
            lastFatal = ("access_ended", reason)
        case let .denied(of, reason): log("denied \(of) \(reason)")
        case .heatState(let blocked):
            if blocked, heatInput { sink?.labSignal(.source(name: "input", connected: false, detail: nil), device: deviceID) }
            heatInput = !blocked
        case let .heatPoint(_, x, y): sink?.labInput(LabInputEvent(kind: .move(x: x, y: y), hostTime: LabTakeClock.hostNow()), device: deviceID)
        case let .heatClick(_, x, y): sink?.labInput(LabInputEvent(kind: .click(x: x, y: y), hostTime: LabTakeClock.hostNow()), device: deviceID)
        case let .heatSum(t, columns, rows, pointer):
            let start = LabTakeClock.hostNow() - t / 1000
            for p in LabMemberRules.pointer(pointer, columns: columns, rows: rows) {
                sink?.labInput(LabInputEvent(kind: .move(x: p.x, y: p.y), hostTime: start), device: deviceID)
            }
        case let .heatClicks(t, clicks):
            let now = LabTakeClock.hostNow()
            for c in clicks where c.count == 3 {
                sink?.labInput(LabInputEvent(kind: .click(x: c[0], y: c[1]), hostTime: now - max(0, t - c[2]) / 1000), device: deviceID)
            }
        case .heatReset, .alive: break
        }
    }

    // MARK: The control connection

    private var linkedNow: Bool { hello != nil && control != nil }

    private func updateSnapshot(_ change: (inout Snapshot) -> Void) {
        snapshotLock.lock()
        let before = snapshot
        change(&snapshot)
        let changed = snapshot.reachable != before.reachable || snapshot.linked != before.linked || snapshot.system != before.system
            || snapshot.name != before.name || snapshot.agentVersion != before.agentVersion || snapshot.permissions != before.permissions
            || snapshot.capabilities != before.capabilities || snapshot.info != before.info || snapshot.holder != before.holder
            || snapshot.silentSince != before.silentSince
        snapshotLock.unlock()
        if changed { onChange?() }
    }

    private func makeFeed(_ sink: LabMediaSink) -> LabAgentFeed {
        let f = LabAgentFeed(device: deviceID, sink: sink)
        f.onNeedKeyframe = { [weak self] track in self?.queue.async { self?.media[track.rawValue]?.send(text: LabWire.keyframe) } }
        f.onNeedRestart = { [weak self] track in self?.queue.async { self?.media[track.rawValue]?.send(text: LabWire.restart) } }
        return f
    }

    private func openControl() {
        guard wantsControl, control == nil, let endpoint else { return }
        guard let fingerprint = env.trust.fingerprint(for: deviceID) else {
            sink?.labSignal(.problem("\(deviceName) is not paired with this Mac any more. Pair it again."), device: deviceID)
            return
        }
        let identity: LabHostIdentity
        do { identity = try env.identity() } catch {
            sink?.labSignal(.problem("This Mac could not make its identity for the lab network: \(error)"), device: deviceID)
            return
        }
        lastFatal = nil
        let ch = LabTLSChannel(endpoint: endpoint, identity: identity.identity, pin: .fingerprint(fingerprint), queue: queue,
                               connectTimeout: env.connectTimeout)
        control = ch
        ch.onReady = { [weak self, weak ch] in
            guard let self, let ch, self.control === ch else { return }
            ch.send(text: LabWire.open(stream: "control", hostID: identity.hostID, hostName: self.env.hostName(), permit: self.env.member?.permit()))
            let t = DispatchWorkItem { [weak self, weak ch] in
                guard let self, let ch, self.control === ch, self.hello == nil else { return }
                self.controlClosed(ch, .network("no hello"))
            }
            self.helloTimeout = t
            self.queue.asyncAfter(deadline: .now() + 5, execute: t)
        }
        ch.onFrame = { [weak self, weak ch] frame in
            guard let self, let ch, self.control === ch else { return }
            self.heard()
            guard case .text(let text) = frame else { return }
            if self.env.member != nil, let says = LabMemberSays.parse(text) { self.handle(says); return }
            guard let message = LabAgentMessage.parse(text) else { return }
            self.handle(message)
        }
        ch.onClose = { [weak self, weak ch] why in
            guard let self, let ch else { return }
            self.controlClosed(ch, why)
        }
        ch.start()
    }

    private func controlClosed(_ ch: LabTLSChannel, _ why: LabTLSChannel.Failure) {
        guard control === ch else { return }
        control = nil
        ch.close()
        if !wantsLink {
            // A peek or an update's own link: nothing to tell the control room.
            helloTimeout?.cancel(); helloTimeout = nil
            hello = nil
            teardownLink()
            peeking = false
            updateSnapshot { $0.linked = false }
            if updating, lastFatal.map({ LabReconnectRules.shouldRetry(afterErrorCode: $0.code) }) ?? true { scheduleReconnect() }
            return
        }
        let wasLinked = hello != nil
        let wentQuiet = quiet
        // A silent link (or a retry after one) keeps counting; a reason a person must act on replaces it.
        if why == .pinMismatch || lastFatal.map({ $0.code != "silent" }) == true { updateSnapshot { $0.silentSince = nil } }
        let stillSilent = status().silentSince != nil
        helloTimeout?.cancel(); helloTimeout = nil
        hello = nil
        teardownLink()
        sessionRunning = false; startPending = false; controlActive = false; controlID = nil; pendingWeb = nil
        updateSnapshot { $0.linked = false }
        let reason: String
        if env.member != nil, let fatal = lastFatal, ["not_paired", "access_ended"].contains(fatal.code) { reason = LabAgentWords.labClosed(name: deviceName) }
        else if let fatal = lastFatal { reason = LabAgentWords.error(code: fatal.code, message: fatal.message, name: deviceName) }
        else if why == .pinMismatch { reason = "\(deviceName) showed a different key than the one it paired with. Remove it here and pair it again." }
        else if wentQuiet { reason = "\(deviceName) stopped responding." }
        else if wasLinked { reason = "The link to \(deviceName) was lost." }
        else { reason = LabAgentWords.refused(name: deviceName) }
        if wantsLink {
            // While it is silent, a retry that fails is expected: no new words for it.
            if wasLinked { sink?.labSignal(.lost(reason: reason), device: deviceID) }
            else if !stillSilent { sink?.labSignal(.problem(reason), device: deviceID) }
        }
        guard wantsLink else { return }
        if env.member != nil, lastFatal?.code == "not_paired", memberWaits < Self.memberWaitLimit {
            memberWaits += 1
            attempt = 0
            scheduleReconnect()
            return
        }
        if let fatal = lastFatal, !LabReconnectRules.shouldRetry(afterErrorCode: fatal.code) { return }
        if why == .pinMismatch { return }
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        reconnect?.cancel()
        // The machine hangs up just before it moves: calling back at once would reach it on the old network.
        let delay = max(LabReconnectRules.delay(attempt: attempt), switching ? LabReconnectRules.afterSwitch : 0)
        switching = false
        attempt += 1
        let item = DispatchWorkItem { [weak self] in self?.openControl() }
        reconnect = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// Stops what belongs to one link: the ping timer, the media connections.
    private func teardownLink() {
        pingTimer?.cancel(); pingTimer = nil
        livenessTimer?.cancel(); livenessTimer = nil
        quiet = false
        inputGate.reset()
        talkPending = []
        pingsSent = 0
        levels = nil
        holdTimer?.cancel(); holdTimer = nil
        held.clear()
        memberGranted = false
        memberCount = 0
        commands.failAll("The link to \(deviceName) was lost.")
        updateSnapshot { $0.capabilities = []; $0.info = nil; $0.network = nil }
        for (_, ch) in media { ch.close() }
        media = [:]; mediaReady = []; mediaRetries = [:]
        feed?.reset()
    }

    // MARK: Control messages

    private func handle(_ message: LabAgentMessage) {
        let name = deviceName
        switch message {
        case .hello(let h): handleHello(h)
        case .status(let helper, let session, let permissions, let capabilities):
            updateSnapshot { $0.permissions = permissions; if hello != nil { $0.capabilities = capabilities } }
            guard var h = hello else { return }
            h.helperConnected = helper; h.sessionID = session; h.capabilities = capabilities
            hello = h
            // A grid session started before the device said it has previews: ask again, as a preview.
            if previewSession, !sentPreview, sessionRunning, capabilities.has(.preview) { stopRunningSession() }
            reconcileSession()
        case .deviceInfo(let info):
            if hello != nil { updateSnapshot { $0.info = info } }
        case .error(let code, let text, let fatal, let holder):
            if code == "busy" { updateSnapshot { $0.holder = holder } }
            log("agent error \(code): \(text)\(fatal ? " (fatal)" : "")")
            if fatal { lastFatal = (code, text); return }
            // An agent from before R45 does not know the message.
            if updating, code == "unknown_type", text.contains("agent.update") {
                onUpdate?(.failed("Its agent is too old to update itself. Run the install command on it once."))
                return
            }
            // A refused `web.open` is answered with an error that names no test (6.23): it is the one still waiting.
            if let testID = pendingWeb, ["no_session", "unsupported", "invalid"].contains(code) {
                pendingWeb = nil
                let why = code == "no_session" ? LabWebWords.noSession(deviceName) : text
                sink?.labWeb(.state(testID: testID, state: "failed", reason: why), device: deviceID)
                control?.send(text: LabWire.webClose(testID: testID))
                if code != "no_session" { return }
            }
            startPending = false
            // Our stop for a session it had already ended: nothing is left over, so ours may start.
            if code == "no_session", hello?.sessionID != nil, hello?.sessionID != sessionID { hello?.sessionID = nil; reconcileSession() }
            let words = LabAgentWords.error(code: code, message: text, name: name)
            switch code {
            case "no_session", "session_active": break
            default: sink?.labSignal(.problem(words), device: deviceID)
            }
        case .clockPong(let id, _, let t2, let t3):
            let t4 = LabClockRules.hostMicros(LabTakeClock.hostNow())
            if let s = pings.pong(id: id, t2: t2, t3: t3, t4: t4) { clock.add(s, nowHostUs: t4) }
        case .sessionStarted(let id, let streams, _):
            log("session.started \(id) streams=\(streams)")
            guard id == sessionID else { return }
            sessionStarted(streams: streams)
        case .sessionStopped(let id, let reason):
            log("session.stopped \(id) reason=\(reason)")
            guard id == sessionID else { if hello?.sessionID == id { hello?.sessionID = nil; reconcileSession() }; return }
            sessionRunning = false; startPending = false; controlActive = false; controlID = nil
            for (_, ch) in media { ch.close() }
            media = [:]; mediaReady = []
            feed?.reset()
            if wantsSession, reason != "host_stopped", reason != "replaced" {
                sink?.labWeb(.sessionLost, device: deviceID)
                sink?.labSignal(.problem("\(name) ended the session (\(reason))."), device: deviceID)
            }
        case .relayed(let host): handleRelayed(host)
        case .network(let report):
            // A refused switch leaves the link up; only one that moves the machine drops it.
            updateSnapshot { $0.network = report }
        case let .notice(kind, detail, offSeconds, age):
            if LabResumeRules.networkKinds.contains(kind) { switching = false }
            log("device.notice \(kind): \(detail)")
            if LabResumeRules.networkKinds.contains(kind) { sink?.labSignal(.networkRestored(detail: detail, offSeconds: offSeconds, ageSeconds: age), device: deviceID) }
        case .updateProgress(let step): if let step = LabUpdateStep(rawValue: step) { onUpdate?(.progress(step)) }
        case .updateFailed(let reason): onUpdate?(.failed(reason))
        case let .webState(testID, state, reason):
            if pendingWeb == testID { pendingWeb = nil }
            sink?.labWeb(.state(testID: testID, state: state, reason: reason), device: deviceID)
        case let .webEvent(testID, event):
            let host = clock.hostSeconds(forAgentUs: UInt64(max(0, event.t))) ?? LabTakeClock.hostNow()
            let answered = event.of.flatMap { clock.hostSeconds(forAgentUs: UInt64(max(0, $0))) }
            sink?.labWeb(.event(testID: testID, event: event, host: host, answeredHost: answered), device: deviceID)
        case .activity(let event):
            let host = clock.hostSeconds(forAgentUs: UInt64(max(0, event.t))) ?? LabTakeClock.hostNow()
            sink?.labWeb(.activity(event: event, host: host), device: deviceID)
        case .pairSpake, .pairConfirm, .pairPaired, .pairFailed, .pairWaiting, .unknown: break
        }
    }

    private func handleHello(_ h: LabHello) {
        helloTimeout?.cancel(); helloTimeout = nil
        if pendingSetup { pendingSetup = false; control?.send(text: LabWire.setupShow) }
        if peeking {
            // Just long enough to hear the version (and, right behind it, a rollback the device still has to report).
            updateSnapshot { $0.agentVersion = h.agentVersion; $0.permissions = h.permissions; if !h.name.isEmpty { $0.name = h.name } }
            queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.dropPeek()
            }
            return
        }
        hello = h
        attempt = 0
        clock.reset(); pings = LabPingTracker(); pingsSent = 0
        startPinging()
        startLivenessChecks()
        updateSnapshot {
            $0.agentVersion = h.agentVersion
            $0.permissions = h.permissions
            $0.linked = true; $0.reachable = true; $0.system = LabInputWords.system(os: h.os)
            $0.capabilities = h.capabilities; $0.holder = nil; $0.silentSince = nil
            if !h.name.isEmpty { $0.name = h.name }
        }
        sink?.labSignal(.connected, device: deviceID)
        if env.member != nil { memberWaits = 0 }
        if env.member == nil, let running = h.sessionID {
            if running == sessionID, wantsSession, askedMode == sessionMode {
                // The agent kept our session through the gap: take it up again.
                sessionStarted(streams: activeStreams.isEmpty ? ["screen", "camera", "mic", "talk"] : activeStreams, fresh: false)
            } else {
                control?.send(text: LabWire.sessionStop(id: running))
                // Ours, but no longer the kind wanted: the next one has a new id and waits for `session.stopped`, so the
                // late answer to this stop cannot end it.
                if running == sessionID { sessionID = nil }
            }
        }
        // After the stop above: the device refuses an update while a session is left over.
        if updating {
            if let release = pendingUpdate { pendingUpdate = nil; control?.send(text: LabWire.agentUpdate(release)) }
            else { onUpdate?(.hello(h.agentVersion)) }
        }
        reconcileSession()
    }

    private var sessionMode: String { previewSession ? "preview" : "full \(fullFps) \(fullMaxDimension)" }

    private func reconcileSession() {
        // No session while the device is replacing its agent.
        guard !updating, let control, let h = hello else { return }
        if let member = env.member {
            // The session is the lab's: only its pictures and sound are opened and closed here.
            if wantsSession, !sessionRunning {
                sessionID = member.session
                sentPreview = previewSession
                sessionStarted(streams: previewSession ? ["screen"] : ["screen", "camera", "mic", "sound", "talk"])
            } else if !wantsSession, sessionRunning {
                stopRunningSession()
            }
            return
        }
        if wantsSession, !sessionRunning, !startPending {
            if let stale = h.sessionID, stale != sessionID { return }       // its own stop is on the way
            sessionCounter += 1
            let sid = sessionID ?? "s\(Int(Date().timeIntervalSince1970))-\(sessionCounter)"
            sessionID = sid
            startPending = true
            askedMode = sessionMode
            sentPreview = previewSession && h.capabilities.has(.preview)
            log("session.start \(sid) preview=\(previewSession) sentPreviewFlag=\(sentPreview) sound=\(!previewSession && h.capabilities.has(.systemAudio))")
            control.send(text: previewSession
                         ? LabWire.sessionStart(id: sid, camera: false, mic: false, fps: LabStreamRules.previewFps, maxDimension: LabStreamRules.previewMaxDimension,
                                                preview: sentPreview)
                         : LabWire.sessionStart(id: sid, camera: true, fps: fullFps, maxDimension: fullMaxDimension,
                                                sound: h.capabilities.has(.systemAudio)))
        } else if !wantsSession, sessionRunning || startPending {
            stopRunningSession()
        }
    }

    private func stopRunningSession() {
        if env.member == nil, let sid = sessionID { log("session.stop \(sid)"); control?.send(text: LabWire.sessionStop(id: sid)) }
        sessionRunning = false; startPending = false
        for (_, ch) in media { ch.close() }
        media = [:]; mediaReady = []; mediaRetries = [:]
        controlActive = false; controlID = nil
        sessionID = nil
    }

    private func sessionStarted(streams: [String], fresh: Bool = true) {
        sessionRunning = true; startPending = false
        activeStreams = streams
        feed?.reset()
        for name in streams where ["screen", "camera", "mic", "sound", "talk"].contains(name) { openMedia(name) }
        if !sentPreview { for m in markWire.resync() { sendHost(m) } }
        // A member's screen-only link is the same session: drawing and control still go on it.
        if env.member != nil { sentPreview = false }
        if talking { log("talk.on sent with the new session"); sendHost(.talkOn) }
        sink?.labSignal(.sessionStreams(streams), device: deviceID)
        sink?.labSignal(.streaming(preview: previewSession), device: deviceID)
        if !sentPreview, let has = hello?.capabilities.names, has.contains(LabWebCapability.web) || has.contains(LabWebCapability.activity) { sink?.labWeb(.ready(fresh: fresh), device: deviceID) }
    }

    private func startPinging() {
        pingTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: LabClockRules.warmupInterval)
        timer.setEventHandler { [weak self] in
            guard let self, let control = self.control, self.hello != nil else { return }
            let (id, t1) = self.pings.nextPing(nowHostUs: LabClockRules.hostMicros(LabTakeClock.hostNow()))
            control.send(text: LabWire.clockPing(id: id, t1: t1))
            self.pingsSent += 1
            if self.pingsSent == LabClockRules.warmupPings {
                self.pingTimer?.schedule(deadline: .now() + LabClockRules.pingInterval, repeating: LabClockRules.pingInterval)
            }
        }
        pingTimer = timer
        timer.resume()
    }

    // MARK: Liveness (`LabLivenessRules`)

    /// Anything inbound is proof of life. The pings above make sure there is something to hear every second.
    private func heard() {
        lastHeard = LabTakeClock.hostNow()
        guard quiet else { return }
        quiet = false
        log("answering again")
        updateSnapshot { $0.silentSince = nil }
    }

    private func startLivenessChecks() {
        livenessTimer?.cancel()
        quiet = false
        lastHeard = LabTakeClock.hostNow(); lastCheck = lastHeard
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + LabLivenessRules.checkInterval, repeating: LabLivenessRules.checkInterval)
        timer.setEventHandler { [weak self] in self?.checkLiveness() }
        livenessTimer = timer
        timer.resume()
    }

    private func checkLiveness() {
        guard wantsLink, linkedNow, let control else { return }
        let now = LabTakeClock.hostNow()
        if LabLivenessRules.stalled(sinceLastCheck: now - lastCheck) { lastHeard = now }
        lastCheck = now
        switch LabLivenessRules.state(silence: now - lastHeard) {
        case .alive: break
        case .notResponding:
            guard !quiet else { return }
            quiet = true
            log("not responding")
            let since = lastHeard
            updateSnapshot { $0.silentSince = since }
        case .dead:
            log("silent for \(Int(now - lastHeard)) s: closing the link")
            controlClosed(control, .network("silent"))
        }
    }

    private func handleRelayed(_ host: HostMessage) {
        let name = deviceName
        switch host {
        case .commandResult(let outcome): commands.result(outcome)
        case .testProgress(let step): commands.progress(step)
        case .controlStarted(let id):
            guard id == controlID else { return }
            controlActive = true
            sink?.labSignal(.controlStarted, device: deviceID)
        case .controlDenied(let id, let reason):
            guard id == controlID else { return }
            controlID = nil; controlActive = false
            sink?.labSignal(.controlDenied(LabAgentWords.controlDenied(reason: reason, name: name, family: osFamily),
                                           missing: reason == "accessibility_not_granted" && LabPlatformCopy.isMacLike(osFamily) ? .accessibility : nil), device: deviceID)
        case let .inputEvent(t, kind, x, y, button, key, down, modifiers):
            let hostTime = clock.hostSeconds(forAgentUs: t) ?? LabTakeClock.hostNow()
            switch kind {
            case .click:
                if let x, let y { sink?.labInput(LabInputEvent(kind: .click(x: x, y: y), hostTime: hostTime, button: button?.rawValue), device: deviceID) }
            case .key:
                if let key, down ?? true { sink?.labInput(LabInputEvent(kind: .key(LabInputWords.keyDisplay(key: key, modifiers: modifiers)), hostTime: hostTime), device: deviceID) }
            case .move:
                if let x, let y { sink?.labInput(LabInputEvent(kind: .move(x: x, y: y), hostTime: hostTime), device: deviceID) }
            case .scroll: break
            }
        case let .gazeCalibrated(id, dots, completed):
            // Agent-clock microseconds to host seconds; a dot whose time cannot be placed is left out (the estimate then has fewer).
            let shown = dots.compactMap { d -> LabGazeShownDot? in
                guard let s = clock.hostSeconds(forAgentUs: d.start), let e = clock.hostSeconds(forAgentUs: d.end) else { return nil }
                return LabGazeShownDot(x: d.x, y: d.y, startHost: s, endHost: e)
            }
            sink?.labSignal(.gazeCalibrated(id: id, dots: shown, completed: completed && shown.count == dots.count), device: deviceID)
        case .gazeSkipped(let id):
            onGazeSkipped?(id)
        case let .deviceLevels(volume, muted, brightness, bluetooth):
            let new = LabDeviceLevels(volume: volume, muted: muted, brightness: brightness, bluetooth: bluetooth)
            levels = new
            sink?.labSignal(.levels(new), device: deviceID)
        case .deviceConnected(let device, let detail, let code):
            log("device.connected \(device) \(detail ?? "") \(code ?? "")")
            if device == "helper" { hello?.helperConnected = true }
            sink?.labSignal(code == LabResumeRules.resumedCode ? .resumed(name: device) : .source(name: device, connected: true, detail: detail), device: deviceID)
        case .deviceLost(let device, let reason, let code, let resuming):
            log("device.lost \(device): \(reason) \(code ?? "") resuming=\(resuming)")
            // The device is starting it again: not a fault to put on the card.
            if resuming { sink?.labSignal(.interrupted(name: device, code: code), device: deviceID); break }
            if LabSourceRules.isBenign(source: device, reason: reason) { break }
            if device == "helper" { hello?.helperConnected = false }
            sink?.labSignal(.source(name: device, connected: false, detail: LabAgentWords.sourceLost(device: device, reason: reason, name: name, family: osFamily)), device: deviceID)
        default: break
        }
    }

    // MARK: Media connections

    private func openMedia(_ stream: String) {
        guard let sid = sessionID, let endpoint, let fingerprint = env.trust.fingerprint(for: deviceID), let identity = try? env.identity() else { return }
        media[stream]?.close()
        mediaReady.remove(stream)
        let ch = LabTLSChannel(endpoint: endpoint, identity: identity.identity, pin: .fingerprint(fingerprint), queue: queue)
        media[stream] = ch
        log("stream \(stream) opening")
        ch.onReady = { [weak self, weak ch] in
            guard let self, let ch, self.media[stream] === ch else { return }
            ch.send(text: LabWire.open(stream: stream, hostID: identity.hostID, hostName: self.env.hostName(), sessionID: sid, permit: self.env.member?.permit()))
            self.mediaReady.insert(stream)
            self.mediaRetries[stream] = 0
            self.log("stream \(stream) ready")
            if stream == "talk" {
                let waiting = self.talkPending
                self.talkPending = []
                waiting.forEach(self.sendTalk)
            }
        }
        ch.onFrame = { [weak self, weak ch] frame in
            guard let self, let ch, self.media[stream] === ch else { return }
            self.handleMedia(stream, frame)
        }
        ch.onClose = { [weak self, weak ch] why in
            guard let self, let ch, self.media[stream] === ch else { return }
            self.log("stream \(stream) closed: \(why)")
            self.media[stream] = nil
            self.mediaReady.remove(stream)
            guard self.sessionRunning, self.linkedNow, self.sessionID == sid else { return }
            let tries = (self.mediaRetries[stream] ?? 0) + 1
            self.mediaRetries[stream] = tries
            guard tries <= 5 else { return }
            self.queue.asyncAfter(deadline: .now() + LabReconnectRules.delay(attempt: tries)) { [weak self] in
                // Not into a newer session: it may not have this stream (a preview has no microphone).
                guard let self, self.sessionRunning, self.sessionID == sid, self.activeStreams.contains(stream), self.media[stream] == nil else { return }
                self.openMedia(stream)
            }
        }
        ch.start()
    }

    private func handleMedia(_ stream: String, _ frame: HelperFrame) {
        heard()
        guard let feed else { return }
        switch frame {
        case .text(let text):
            switch WifiCamWire.parsePhoneMessage(text) {
            case .config(let cfg):
                if stream == "screen" { feed.screen.configure(cfg) } else if stream == "camera" { feed.camera.configure(cfg) }
            case .audio(let cfg): log("stream \(stream) audio config"); if stream == "mic" { feed.mic.configure(cfg) } else if stream == "sound" { feed.sound.configure(cfg) }
            case .audioOff(let why):
                log("stream \(stream) audio off: \(why)")
                if stream == "mic" || stream == "sound", !LabSourceRules.isBenign(source: stream, reason: why) { sink?.labSignal(.source(name: stream, connected: false, detail: LabAgentWords.sourceLost(device: stream, reason: why, name: deviceName, family: osFamily)), device: deviceID) }
            default: if stream == "talk" { log("talk stream said: \(text.prefix(200))") }
            }
        case .binary(let data):
            guard let header = WifiCamWire.parseFrameHeader(data) else { receiveTally.add("\(stream) badFrames \(deviceID.prefix(8))"); return }
            if stream == "mic" || stream == "sound" { receiveTally.add("\(stream)Packets \(deviceID.prefix(8))") }
            let payload = Data(data.dropFirst(WifiCamWire.FrameHeader.payloadOffset))
            let host = clock.hostSeconds(forAgentUs: header.timestampMicros)
            switch stream {
            case "screen": feed.submitVideo(.screen, header: header, payload: payload, hostSeconds: host)
            case "camera": feed.submitVideo(.camera, header: header, payload: payload, hostSeconds: host)
            case "mic", "sound":
                // The block's stamp, moved onto the host clock, goes to `PhoneAudioAligner` in place of the agent's.
                var stamped = header
                if let host { stamped = WifiCamWire.FrameHeader(kind: header.kind, timestampMicros: LabClockRules.hostMicros(host)) }
                if stream == "mic" { feed.mic.submit(stamped, payload) } else { feed.sound.submit(stamped, payload) }
            default: break
            }
        }
    }
}
