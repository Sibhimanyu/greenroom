//
//  HopPeer.swift
//  Greenroom
//
//  One WebRTC connection to the hop device's page (docs/specs/stage-hop.md). The page offers (a receive-only video line and a
//  data channel `control`); this answers and SENDS a video track: the picture the Projector window would draw, handed in
//  frame by frame with `send`. Over the same Wi-Fi, so it stays simple: one track, one control channel (a `beat` every two
//  seconds, so the page can tell a dead link from a still picture). All state lives on `queue`. The signalling is
//  `HopProjector`'s; the sharing of libwebrtc's factory is `PresenterPeer.factory`.
//
import CoreMedia
import CoreVideo
import Foundation
import WebRTC

final class HopPeer: NSObject, @unchecked Sendable {
    enum Event { case connected, disconnected, failed }

    private let queue = DispatchQueue(label: "greenroom.stage.hop", qos: .userInitiated)
    private let onSignal: (StageSignal.Payload) -> Void
    private let onEvent: (Event) -> Void
    private let log: (String) -> Void

    private var pc: RTCPeerConnection?
    private var source: RTCVideoSource?
    private var track: RTCVideoTrack?
    private var capturer: RTCVideoCapturer?
    private var control: RTCDataChannel?
    private var beatTimer: DispatchSourceTimer?
    private var pendingCandidates: [RTCIceCandidate] = []
    private var hasRemoteDescription = false
    private var closed = false
    private var connected = false
    private var lastSent: TimeInterval?
    private var fed = 0, capDropped = 0          // frames handed in / dropped by the 30 fps cap (the stats line)
    private var lastBuffer: CVPixelBuffer?       // the newest picture, resent by the keep-alive and on the page's `frame`
    private var keepAliveTimer: DispatchSourceTimer?
    private var statsTimer: DispatchSourceTimer?
    private var lastOutbound: (at: TimeInterval, sample: HopRules.OutboundSample)?

    init(onSignal: @escaping (StageSignal.Payload) -> Void, onEvent: @escaping (Event) -> Void, log: @escaping (String) -> Void) {
        self.onSignal = onSignal; self.onEvent = onEvent; self.log = log
        super.init()
    }

    // MARK: Signalling in

    func handleOffer(sdp: String) {
        queue.async { [self] in
            guard !closed else { return }
            let connection = pc ?? makeConnection()
            guard let connection else { log("could not make a peer connection"); onEvent(.failed); return }
            pc = connection
            connection.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: sdp)) { [weak self] error in
                self?.queue.async {
                    guard let self, !self.closed else { return }
                    if let error { self.log("offer refused: \(error.localizedDescription)"); self.onEvent(.failed); return }
                    self.hasRemoteDescription = true
                    self.attachVideo(to: connection)
                    for c in self.pendingCandidates { connection.add(c) { _ in } }
                    self.pendingCandidates = []
                    connection.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { [weak self] answer, error in
                        self?.queue.async {
                            guard let self, !self.closed else { return }
                            guard let answer, error == nil else { self.log("no answer: \(error?.localizedDescription ?? "?")"); self.onEvent(.failed); return }
                            connection.setLocalDescription(answer) { [weak self] error in
                                self?.queue.async {
                                    guard let self, !self.closed else { return }
                                    if let error { self.log("answer not set: \(error.localizedDescription)"); self.onEvent(.failed); return }
                                    self.onSignal(.answer(sdp: answer.sdp))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func addRemoteCandidate(candidate: String, sdpMid: String?, sdpMLineIndex: Int) {
        queue.async { [self] in
            guard !closed, !candidate.isEmpty else { return }
            let c = RTCIceCandidate(sdp: candidate, sdpMLineIndex: Int32(sdpMLineIndex), sdpMid: sdpMid)
            if hasRemoteDescription, let pc { pc.add(c) { _ in } } else { pendingCandidates.append(c) }
        }
    }

    func close() {
        queue.sync { [self] in
            guard !closed else { return }
            closed = true
            beatTimer?.cancel(); beatTimer = nil
            keepAliveTimer?.cancel(); keepAliveTimer = nil
            statsTimer?.cancel(); statsTimer = nil
            lastBuffer = nil
            control?.delegate = nil; control?.close(); control = nil
            track = nil; source = nil; capturer = nil
            pc?.delegate = nil
            pc?.close()
            pc = nil
        }
    }

    // MARK: The picture out

    /// A finished Projector frame. Dropped until the link is up, and above `HopRules.maxFPS`. The newest one is kept: the keep-alive
    /// sends it again when nothing new comes (H13), so a still picture reaches a page that connected after the last real frame.
    func send(_ buffer: CVPixelBuffer, at time: CMTime) {
        queue.async { [self] in
            guard !closed else { return }
            lastBuffer = buffer
            guard connected else { return }
            fed += 1
            let now = ProcessInfo.processInfo.systemUptime
            guard HopRules.shouldSend(now: now, lastSent: lastSent) else { capDropped += 1; return }
            deliver(buffer, now: now, time: time)
        }
    }

    /// On `queue`.
    private func deliver(_ buffer: CVPixelBuffer, now: TimeInterval, time: CMTime? = nil) {
        guard let source, let capturer else { return }
        lastSent = now
        let stamp = time.map { $0.isValid ? Int64(CMTimeGetSeconds($0) * 1_000_000_000) : Int64(now * 1_000_000_000) } ?? Int64(now * 1_000_000_000)
        source.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: buffer), rotation: ._0, timeStampNs: stamp))
    }

    /// On `queue`, every 0.5 s while connected: the last frame goes out again when nothing was sent for a second.
    private func keepAliveTick() {
        guard !closed, connected, let buffer = lastBuffer else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if HopRules.keepAliveDue(now: now, lastSent: lastSent) { deliver(buffer, now: now) }
    }

    /// The page said `frame`: its picture has not played yet. Resend the last frame now.
    private func resendNow() {
        guard !closed, connected, let buffer = lastBuffer else { return }
        log("the hop device\u{2019}s page asked for a fresh picture; sent the last frame again")
        deliver(buffer, now: ProcessInfo.processInfo.systemUptime)
    }

    private func startTimers() {
        guard keepAliveTimer == nil else { return }
        let k = DispatchSource.makeTimerSource(queue: queue)
        k.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(50))
        k.setEventHandler { [weak self] in self?.keepAliveTick() }
        k.resume(); keepAliveTimer = k
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + HopRules.statsEvery, repeating: HopRules.statsEvery)
        t.setEventHandler { [weak self] in self?.pollStats() }
        t.resume(); statsTimer = t
    }

    /// On `queue`: one "sent ..." line every `statsEvery` s while connected (the page's side is in its console).
    private func pollStats() {
        guard !closed, connected, let pc else { return }
        let fedNow = fed, droppedNow = capDropped
        pc.statistics { [weak self] report in
            self?.queue.async {
                guard let self, !self.closed else { return }
                guard let out = report.statistics.values.first(where: { $0.type == "outbound-rtp" && ($0.values["kind"] as? String ?? $0.values["mediaType"] as? String) == "video" }) else {
                    self.log("sent: no outbound video in the stats (the picture has no line to go on)"); return
                }
                func num(_ k: String) -> Double { (out.values[k] as? NSNumber)?.doubleValue ?? 0 }
                var sample = HopRules.OutboundSample(frames: num("framesSent"), framesEncoded: num("framesEncoded"), bytes: num("bytesSent"),
                                                     width: Int(num("frameWidth")), height: Int(num("frameHeight")))
                sample.encoder = out.values["encoderImplementation"] as? String ?? ""
                sample.limit = out.values["qualityLimitationReason"] as? String ?? ""
                if let id = out.values["codecId"] as? String, let c = report.statistics[id] { sample.codec = c.values["mimeType"] as? String ?? "" }
                let now = ProcessInfo.processInfo.systemUptime
                let before = self.lastOutbound
                self.lastOutbound = (now, sample)
                self.log(HopRules.outboundLine(sample, before: before?.sample, seconds: before.map { now - $0.at } ?? HopRules.statsEvery, framesFed: fedNow, framesDropped: droppedNow))
            }
        }
    }

    // MARK: The connection

    private func makeConnection() -> RTCPeerConnection? {
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = [RTCIceServer(urlStrings: StageSignalRules.iceServerURLs)]
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        config.continualGatheringPolicy = .gatherContinually
        return PresenterPeer.factory.peerConnection(with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: self)
    }

    /// The page offered a receive-only video line. Our track goes on THAT transceiver, chosen explicitly (not left to
    /// `add(_:streamIds:)`'s reuse rule, which would silently make a second, unnegotiated line if it ever did not match): the
    /// sender gets the track and the direction becomes send-only, before the answer is made. The source is a screencast one:
    /// slides keep their sharpness and give up frames, not size, when the link is short.
    private func attachVideo(to connection: RTCPeerConnection) {
        guard track == nil else { return }
        let factory = PresenterPeer.factory
        let made = factory.videoSource(forScreenCast: true)
        let video = factory.videoTrack(with: made, trackId: "hop-projector")
        source = made; track = video; capturer = RTCVideoCapturer(delegate: made)
        let sender: RTCRtpSender
        if let line = connection.transceivers.first(where: { $0.mediaType == .video && !$0.isStopped }) {
            line.sender.track = video
            line.sender.streamIds = ["hop"]
            var error: NSError?
            line.setDirection(.sendOnly, error: &error)
            if let error { log("could not set the video line to send-only: \(error.localizedDescription)") }
            sender = line.sender
            log("answer: video line mid \(line.mid.isEmpty ? "?" : line.mid) set to send-only (\(connection.transceivers.count) transceivers)")
        } else if let added = connection.add(video, streamIds: ["hop"]) {
            sender = added
            log("answer: no video line in the offer; added a new one (the page will not play it)")
        } else { log("no video line to send on"); return }
        let params = sender.parameters
        for e in params.encodings { e.maxBitrateBps = NSNumber(value: HopRules.maxBitrateBps); e.maxFramerate = NSNumber(value: Int(HopRules.maxFPS)) }
        sender.parameters = params
    }

    // MARK: The control channel

    private func adopt(_ channel: RTCDataChannel) {
        guard channel.label == "control" else { channel.close(); return }
        channel.delegate = self
        control = channel
        if channel.readyState == .open { controlOpened() }
    }

    private func controlOpened() {
        send(text: HopRules.hello(width: Int(DirectorRules.programSize.width), height: Int(DirectorRules.programSize.height)))
        beatTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + HopRules.beatEvery, repeating: HopRules.beatEvery)
        t.setEventHandler { [weak self] in self?.send(text: HopRules.beat) }
        t.resume()
        beatTimer = t
    }

    private func send(text: String) {
        guard let control, control.readyState == .open else { return }
        control.sendData(RTCDataBuffer(data: Data(text.utf8), isBinary: false))
    }
}

extension HopPeer: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        queue.async { [self] in
            guard !closed, peerConnection === pc else { return }
            switch newState {
            case .connected, .completed:
                connected = true; lastSent = nil; startTimers()
                if let buffer = lastBuffer { deliver(buffer, now: ProcessInfo.processInfo.systemUptime) }   // the first picture, at once
                onEvent(.connected)
            case .disconnected: connected = false; onEvent(.disconnected)
            case .failed: connected = false; onEvent(.failed)
            default: break
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        queue.async { [self] in
            guard !closed, peerConnection === pc else { return }
            onSignal(.ice(candidate: candidate.sdp, sdpMid: candidate.sdpMid, sdpMLineIndex: Int(candidate.sdpMLineIndex), usernameFragment: nil))
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        queue.async { [self] in if !closed, peerConnection === pc { adopt(dataChannel) } }
    }
}

extension HopPeer: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        queue.async { [self] in
            guard !closed, dataChannel === control else { return }
            if dataChannel.readyState == .open { controlOpened() }
            else if dataChannel.readyState == .closed { beatTimer?.cancel(); beatTimer = nil }
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard !buffer.isBinary, let text = String(data: buffer.data, encoding: .utf8) else { return }
        if HopRules.isHello(text) { log("the hop device\u{2019}s page said hello") }
        else if HopRules.isFrameRequest(text) { queue.async { [self] in resendNow() } }
    }
}
