//
//  DirectPeer.swift
//  Greenroom Rooms
//
//  One direct guest's connection. The page always offers. Before the host's Let in only the data channel is answered
//  (the page's try); after it the guest's voice, camera and screen come in, and the room's picture and their mix go
//  back. This network only: no STUN, no relay.
//
import CoreVideo
import Foundation
import WebRTC

final class DirectPeer: NSObject, @unchecked Sendable {
    enum Event {
        case answer(String)
        case candidate([String: Any])
        case channelOpen
        case message(GuestLinkRules.PageMessage)
        /// Their `files` channel (`GuestFileDesk`): open, one frame of it, room to send more, gone.
        case filesOpen
        case fileFrame(Data, binary: Bool)
        case filesDrained
        case filesClosed
        case connection(up: Bool)
        /// A new picture of the guest's camera (`screen` false) or shared screen, planar 4:2:0.
        case picture(CVPixelBuffer, screen: Bool)
    }

    /// Only the in-process checks set it: connections over 127.0.0.1 and nothing else, so no local network is touched.
    nonisolated(unsafe) static var loopbackOnly = false
    private static func allowed(_ candidate: String) -> Bool {
        !loopbackOnly || candidate.contains(" 127.0.0.1 ") || candidate.contains(" ::1 ")
    }

    let device = GuestAudioDevice()
    var onEvent: (Event) -> Void = { _ in }

    private var factory: RTCPeerConnectionFactory?
    private let loopbackToo: Bool
    private let queue = DispatchQueue(label: "greenroom.guest.peer")
    private var pc: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private var files: RTCDataChannel?
    private var admitted = false
    private var closed = false
    private var videoOut: RTCVideoSource?
    private var capturer: RTCVideoCapturer?
    private var renderers: [PictureSink] = []
    /// Kept: a track's wrapper takes its renderers with it when it goes.
    private var tracks: [RTCVideoTrack] = []
    private var attached = false
    /// The page's addresses that came before its offer.
    private var held: [RTCIceCandidate] = []

    /// `loopbackToo`: only the in-process check connects over 127.0.0.1.
    init(loopbackToo: Bool = false) {
        self.loopbackToo = loopbackToo
        super.init()
    }

    /// Made at the page's first offer, not before: someone who will come by the call never sends one, and a class of
    /// them would each hold a factory and its threads for nothing. On `queue`.
    private func connect() {
        guard pc == nil, !closed else { return }
        RTCInitializeSSL()
        let factory = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                               decoderFactory: RTCDefaultVideoDecoderFactory(), audioDevice: device)
        self.factory = factory
        if loopbackToo || Self.loopbackOnly {
            let options = RTCPeerConnectionFactoryOptions()
            options.ignoreLoopbackNetworkAdapter = false
            factory.setOptions(options)
        }
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = []
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        config.continualGatheringPolicy = .gatherContinually
        pc = factory.peerConnection(with: config, constraints: Self.none, delegate: self)
    }

    private static let none = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)

    func admit() { queue.async { self.admitted = true } }

    /// Your phone: its camera and microphone are one thing, held together (`PhoneTiming.oneStream`).
    private var paired = false
    func pairSoundWithPicture() { queue.async { self.paired = true } }

    func take(offer sdp: String) {
        queue.async { [self] in
            guard !closed, GuestLinkRules.mayAnswer(sdp: sdp, admitted: admitted) else { return }
            connect()
            guard let pc else { return }
            let offer = paired ? PhoneTiming.oneStream(offer: sdp) : sdp
            pc.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: offer)) { [weak self] error in
                guard let self, error == nil else { return }
                self.queue.async {
                    for candidate in self.held { self.pc?.add(candidate) { _ in } }
                    self.held = []
                    self.answer()
                }
            }
        }
    }

    private func answer() {
        guard !closed, let pc else { return }
        attachOwnMedia()
        pc.answer(for: Self.none) { [weak self] description, _ in
            guard let self, let description else { return }
            pc.setLocalDescription(description) { [weak self] error in
                if error == nil { self?.onEvent(.answer(description.sdp)) }
            }
        }
    }

    /// Once the page's offer carries media (voice, camera, screen, in that order): our mix and the room's picture go
    /// into the first two, and theirs are read.
    private func attachOwnMedia() {
        guard !attached, admitted, let pc, let factory else { return }
        let transceivers = pc.transceivers
        guard let voice = transceivers.first(where: { $0.mediaType == .audio }) else { return }
        let videos = transceivers.filter { $0.mediaType == .video }
        guard !videos.isEmpty else { return }
        attached = true
        // The mix is already the right one: WebRTC is to leave it alone.
        let plain = RTCMediaConstraints(mandatoryConstraints: ["googEchoCancellation": "false", "googAutoGainControl": "false",
                                                               "googNoiseSuppression": "false", "googHighpassFilter": "false"],
                                        optionalConstraints: nil)
        voice.sender.track = factory.audioTrack(with: factory.audioSource(with: plain), trackId: "room-voice")
        voice.setDirection(.sendRecv, error: nil)
        let source = factory.videoSource()
        videoOut = source
        capturer = RTCVideoCapturer(delegate: source)
        videos[0].sender.track = factory.videoTrack(with: source, trackId: "room-picture")
        videos[0].setDirection(.sendRecv, error: nil)
        for (index, video) in videos.prefix(2).enumerated() {
            guard let track = video.receiver.track as? RTCVideoTrack else { continue }
            let sink = PictureSink { [weak self] buffer in self?.onEvent(.picture(buffer, screen: index == 1)) }
            renderers.append(sink)
            tracks.append(track)
            track.add(sink)
        }
    }

    func add(candidate: [String: Any]) {
        guard let sdp = candidate["candidate"] as? String, Self.allowed(sdp) else { return }
        let made = RTCIceCandidate(sdp: sdp, sdpMLineIndex: Int32(candidate["sdpMLineIndex"] as? Int ?? 0),
                                   sdpMid: candidate["sdpMid"] as? String)
        queue.async { [self] in
            connect()
            guard !closed, let pc else { return }
            if pc.remoteDescription == nil { if held.count < 50 { held.append(made) } } else { pc.add(made) { _ in } }
        }
    }

    func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        queue.async { [self] in _ = channel?.sendData(RTCDataBuffer(data: data, isBinary: false)) }
    }

    /// One frame on their `files` channel. False when it did not go.
    func sendFile(_ data: Data, binary: Bool) -> Bool {
        queue.sync { files?.readyState == .open && files?.sendData(RTCDataBuffer(data: data, isBinary: binary)) == true }
    }

    var filesBuffered: Int { queue.sync { Int(files?.bufferedAmount ?? 0) } }

    /// The room's picture, one frame.
    func show(_ frame: CVPixelBuffer, at nanoseconds: Int64) {
        queue.async { [self] in
            guard let videoOut, let capturer, !closed else { return }
            videoOut.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: frame),
                                                                  rotation: ._0, timeStampNs: nanoseconds))
        }
    }

    /// The packets of their voice and camera that have arrived so far; nil for one that isn't counted.
    func arrived(_ done: @escaping @Sendable (_ sound: Int?, _ picture: Int?) -> Void) {
        queue.async { [self] in
            guard let pc, !closed, attached else { return done(nil, nil) }
            // The camera is the first video they send; the second is their screen.
            let camera = pc.transceivers.first { $0.mediaType == .video }?.mid
            pc.statistics { report in
                var sound: Int?, picture: Int?
                for entry in report.statistics.values where entry.type == "inbound-rtp" {
                    let count = (entry.values["packetsReceived"] as? NSNumber)?.intValue
                    switch entry.values["kind"] as? String {
                    case "audio": sound = count
                    case "video" where entry.values["mid"] as? String == camera: picture = count
                    default: break
                    }
                }
                done(sound, picture)
            }
        }
    }

    /// The jitter buffers\u{2019} totals for their voice and camera, the round trip, and how far apart the two are
    /// playing by the sender\u{2019}s own clock.
    func timing(_ done: @escaping @Sendable (PhoneTiming.Sample) -> Void) {
        queue.async { [self] in
            guard let pc, !closed, attached else { return }
            let camera = pc.transceivers.first { $0.mediaType == .video }?.mid
            pc.statistics { report in
                var sample = PhoneTiming.Sample()
                var heard: Double?, seen: Double?
                for entry in report.statistics.values {
                    func number(_ name: String) -> Double? { (entry.values[name] as? NSNumber)?.doubleValue }
                    if entry.type == "candidate-pair", (entry.values["nominated"] as? NSNumber)?.boolValue == true {
                        sample.roundTrip = number("currentRoundTripTime")
                    }
                    guard entry.type == "inbound-rtp" else { continue }
                    switch entry.values["kind"] as? String {
                    case "audio":
                        sample.soundDelay = number("jitterBufferDelay") ?? 0
                        sample.soundCount = number("jitterBufferEmittedCount") ?? 0
                        heard = number("estimatedPlayoutTimestamp")
                    case "video" where entry.values["mid"] as? String == camera:
                        sample.pictureDelay = number("jitterBufferDelay") ?? 0
                        sample.pictureCount = number("jitterBufferEmittedCount") ?? 0
                        seen = number("estimatedPlayoutTimestamp")
                    default: break
                    }
                }
                if let heard, let seen { sample.apart = seen - heard }
                done(sample)
            }
        }
    }

    func close() {
        queue.async { [self] in
            guard !closed else { return }
            closed = true
            tracks = []
            renderers = []
            videoOut = nil
            capturer = nil
            channel?.delegate = nil
            channel = nil
            files?.delegate = nil
            files = nil
            pc?.close()
            pc = nil
        }
    }
}

extension DirectPeer: RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        switch newState {
        case .connected, .completed: onEvent(.connection(up: true))
        case .disconnected, .failed, .closed: onEvent(.connection(up: false))
        default: break
        }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        guard Self.allowed(candidate.sdp) else { return }
        onEvent(.candidate(["candidate": candidate.sdp, "sdpMLineIndex": Int(candidate.sdpMLineIndex),
                            "sdpMid": candidate.sdpMid ?? ""]))
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        queue.async { [self] in
            dataChannel.delegate = self
            guard dataChannel.label != "files" else {
                files = dataChannel
                return onEvent(.filesOpen)
            }
            channel = dataChannel
            onEvent(.channelOpen)
        }
    }
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        if dataChannel.label == "files", dataChannel.readyState == .closed { onEvent(.filesClosed) }
    }
    func dataChannel(_ dataChannel: RTCDataChannel, didChangeBufferedAmount amount: UInt64) {
        if dataChannel.label == "files", amount < 262_144 { onEvent(.filesDrained) }
    }
    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard dataChannel.label != "files" else { return onEvent(.fileFrame(buffer.data, binary: buffer.isBinary)) }
        if let message = GuestLinkRules.pageMessage(buffer.data) { onEvent(.message(message)) }
    }
}

/// A received track's frames as the planar pictures the room's program draws (`PeopleFrame`).
private final class PictureSink: NSObject, RTCVideoRenderer {
    private let deliver: (CVPixelBuffer) -> Void
    private var pool: CVPixelBufferPool?
    private var size = (0, 0)

    init(deliver: @escaping (CVPixelBuffer) -> Void) { self.deliver = deliver }
    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        let planes = frame.buffer.toI420()
        let width = Int(planes.width), height = Int(planes.height)
        if (width, height) != size || pool == nil {
            size = (width, height)
            let attributes: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8Planar,
                                             kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                                             kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        }
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let out = made else { return }
        CVPixelBufferLockBaseAddress(out, [])
        let sources = [(planes.dataY, Int(planes.strideY), width, height),
                       (planes.dataU, Int(planes.strideU), (width + 1) / 2, (height + 1) / 2),
                       (planes.dataV, Int(planes.strideV), (width + 1) / 2, (height + 1) / 2)]
        for (plane, source) in sources.enumerated() {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(out, plane) else { continue }
            let stride = CVPixelBufferGetBytesPerRowOfPlane(out, plane)
            for row in 0..<min(source.3, CVPixelBufferGetHeightOfPlane(out, plane)) {
                memcpy(base + row * stride, source.0 + row * source.1, min(source.2, stride))
            }
        }
        CVPixelBufferUnlockBaseAddress(out, [])
        deliver(out)
    }
}
