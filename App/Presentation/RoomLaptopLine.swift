//
//  RoomLaptopLine.swift
//  Greenroom Rooms
//
//  The second line to a presenter\u{2019}s page, for the audience screen\u{2019}s picture: its own connection, so the one their
//  screen comes up on is not touched. The page offers (receive only), this answers and sends one H.264 track, as
//  `HopPeer` sends a picture. Its words go over the first connection\u{2019}s `control` channel.
//

import CoreMedia
import CoreVideo
import Foundation
import WebRTC

final class RoomLaptopRTC: NSObject, RoomLaptopWire, @unchecked Sendable {
    private static let factory: RTCPeerConnectionFactory = {
        _ = PresenterPeer.factory   // libwebrtc is set up there
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
    }()
    private static let maxBitrate = 8_000_000

    private let say: (String) -> Void
    private let lock = NSLock()
    private var connection: RTCPeerConnection?
    private var source: RTCVideoSource?
    private var capturer: RTCVideoCapturer?
    private var waiting: [RTCIceCandidate] = []
    private var described = false, answered = false, failed = false, closed = false, short = false
    private var askedAt: TimeInterval = 0
    private let born = ProcessInfo.processInfo.systemUptime

    init(say: @escaping (String) -> Void) { self.say = say }

    private func read<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var ready: Bool { read { answered && !failed } }
    /// A page that never offers or answers in 10 s is asked again.
    var dead: Bool { read { failed || (!answered && ProcessInfo.processInfo.systemUptime - born > 10) } }
    var weak: Bool { askStats(); return read { short } }

    func heard(_ word: StagePictureWord) {
        switch word {
        case .offer(let sdp): offer(sdp)
        case .ice(let candidate, let mid, let line):
            guard !candidate.isEmpty else { return }
            let c = RTCIceCandidate(sdp: candidate, sdpMLineIndex: Int32(line), sdpMid: mid)
            lock.lock()
            if described, let connection { connection.add(c) { _ in } } else { waiting.append(c) }
            lock.unlock()
        }
    }

    private func offer(_ sdp: String) {
        guard read({ !closed && connection == nil }) else { return }
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = [RTCIceServer(urlStrings: StageSignalRules.iceServerURLs)]
        config.bundlePolicy = .maxBundle
        config.continualGatheringPolicy = .gatherContinually
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let made = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self) else { return fail() }
        lock.lock(); connection = made; lock.unlock()
        // Chrome offers H.264 at level 3.1 (720p), and the encoder then sends nothing at all at 1080: read as level 5.1.
        let asked = sdp.replacingOccurrences(of: "profile-level-id=42e01f", with: "profile-level-id=42e033")
        made.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: asked)) { [weak self] error in
            guard let self, error == nil, self.read({ !self.closed }),
                  let line = made.transceivers.first(where: { $0.mediaType == .video }) else { self?.fail(); return }
            let source = Self.factory.videoSource(forScreenCast: true)
            line.sender.track = Self.factory.videoTrack(with: source, trackId: "audience")
            line.sender.streamIds = ["audience"]
            var direction: NSError?
            line.setDirection(.sendOnly, error: &direction)
            let parameters = line.sender.parameters
            for e in parameters.encodings { e.maxBitrateBps = NSNumber(value: Self.maxBitrate); e.maxFramerate = 30 }
            line.sender.parameters = parameters
            self.lock.lock()
            self.source = source; self.capturer = RTCVideoCapturer(delegate: source)
            self.described = true
            for c in self.waiting { made.add(c) { _ in } }
            self.waiting = []
            self.lock.unlock()
            made.answer(for: constraints) { [weak self] answer, error in
                guard let self, let answer, error == nil else { self?.fail(); return }
                made.setLocalDescription(answer) { [weak self] error in
                    guard let self, error == nil else { self?.fail(); return }
                    guard self.read({ !self.closed }) else { return }
                    self.say(StageControlWords.picture(answer: answer.sdp))
                    self.lock.lock(); self.answered = true; self.lock.unlock()
                }
            }
        }
    }

    func send(_ buffer: CVPixelBuffer) {
        lock.lock(); let source = source, capturer = capturer; lock.unlock()
        guard let source, let capturer else { return }
        source.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: buffer), rotation: ._0,
                                                            timeStampNs: Int64(ProcessInfo.processInfo.systemUptime * 1e9)))
    }

    /// Once a second: is the encoder held back by the network? The first seconds are the ramp up, not a weak link.
    private func askStats() {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let connection = now - born > 5 && now - askedAt >= 1 ? self.connection : nil
        if connection != nil { askedAt = now }
        lock.unlock()
        connection?.statistics { [weak self] report in
            let held = report.statistics.values.contains {
                $0.type == "outbound-rtp" && ($0.values["qualityLimitationReason"] as? String) == "bandwidth"
            }
            guard let self else { return }
            self.lock.lock(); self.short = held; self.lock.unlock()
        }
    }

    private func fail() { lock.lock(); failed = true; lock.unlock() }

    func close() {
        lock.lock()
        closed = true
        let old = connection
        connection = nil; source = nil; capturer = nil; waiting = []
        lock.unlock()
        old?.delegate = nil
        old?.close()
    }
}

extension RoomLaptopRTC: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        guard read({ !closed }) else { return }
        say(StageControlWords.picture(ice: candidate.sdp, mid: candidate.sdpMid, line: Int(candidate.sdpMLineIndex)))
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        if newState == .failed { fail() }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
