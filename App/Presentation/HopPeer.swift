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
    private var sentFrames = 0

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
            control?.delegate = nil; control?.close(); control = nil
            track = nil; source = nil; capturer = nil
            pc?.delegate = nil
            pc?.close()
            pc = nil
        }
    }

    // MARK: The picture out

    /// A finished Projector frame. Dropped until the link is up, and above `HopRules.maxFPS`.
    func send(_ buffer: CVPixelBuffer, at time: CMTime) {
        queue.async { [self] in
            guard !closed, connected, let source, let capturer else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard HopRules.shouldSend(now: now, lastSent: lastSent) else { return }
            lastSent = now
            let stamp = time.isValid ? Int64(CMTimeGetSeconds(time) * 1_000_000_000) : Int64(now * 1_000_000_000)
            source.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: buffer), rotation: ._0, timeStampNs: stamp))
            sentFrames += 1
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

    /// The page offered a receive-only video line: our track goes on it (libwebrtc reuses that line for a track added after
    /// the offer was applied, so the answer says send-only). The source is a screencast one: slides keep their sharpness and
    /// give up frames, not size, when the link is short.
    private func attachVideo(to connection: RTCPeerConnection) {
        guard track == nil else { return }
        let factory = PresenterPeer.factory
        let made = factory.videoSource(forScreenCast: true)
        let video = factory.videoTrack(with: made, trackId: "hop-projector")
        source = made; track = video; capturer = RTCVideoCapturer(delegate: made)
        guard let sender = connection.add(video, streamIds: ["hop"]) else { log("no video line to send on"); return }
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
            case .connected, .completed: connected = true; lastSent = nil; onEvent(.connected)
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
        // The page says hello once; nothing else it says changes what the Mac does.
        guard !buffer.isBinary, let text = String(data: buffer.data, encoding: .utf8), HopRules.isHello(text) else { return }
        log("the hop device\u{2019}s page said hello")
    }
}
