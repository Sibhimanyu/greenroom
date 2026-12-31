// The direct connection checked in one process (scripts/guest-link-check.sh): the real DirectPeer against a stand-in
// for the page, over 127.0.0.1, with tones and made-up pictures. No camera, microphone, speaker or window.
import CoreVideo
import Foundation
import WebRTC

final class Tone {
    let hz: Double
    private var at = 0.0
    private let lock = NSLock()
    private var heard: [Int16] = []
    init(_ hz: Double) { self.hz = hz }
    func next() -> [Int16] {
        defer { at += 480 }
        return (0..<480).map { Int16(8000 * sin(2 * .pi * hz * (at + Double($0)) / 48_000)) }
    }
    func take(_ block: [Int16]) { lock.withLock { heard += block } }
    func level(_ f: Double) -> Double {
        let tail = lock.withLock { Array(heard.suffix(48_000)) }
        guard tail.count == 48_000 else { return 0 }
        var re = 0.0, im = 0.0
        for (i, v) in tail.enumerated() { let a = 2 * .pi * f * Double(i) / 48_000; re += Double(v) * cos(a); im += Double(v) * sin(a) }
        return 2 * (re * re + im * im).squareRoot() / 48_000
    }
}

final class Count { private let lock = NSLock(); private var n = 0; func add() { lock.withLock { n += 1 } }; var value: Int { lock.withLock { n } } }

/// What the page does, natively: a data channel first, then voice, camera and screen on the same connection.
final class FakePage: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate, RTCVideoRenderer {
    let device = GuestAudioDevice()
    let factory: RTCPeerConnectionFactory
    var pc: RTCPeerConnection!
    var channel: RTCDataChannel!
    var send: (String) -> Void = { _ in }
    var sendCandidate: (RTCIceCandidate) -> Void = { _ in }
    var open = false, answers = 0
    let pictures = Count()
    var theirs: [RTCVideoTrack] = []
    var camera: RTCVideoSource!
    var capturer: RTCVideoCapturer!
    override init() {
        factory = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory(), audioDevice: device)
        super.init()
        let options = RTCPeerConnectionFactoryOptions(); options.ignoreLoopbackNetworkAdapter = false; factory.setOptions(options)
        let config = RTCConfiguration(); config.sdpSemantics = .unifiedPlan; config.iceServers = []; config.bundlePolicy = .maxBundle
        pc = factory.peerConnection(with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: self)
        channel = pc.dataChannel(forLabel: "room", configuration: RTCDataChannelConfiguration()); channel.delegate = self
    }
    func offer() {
        pc.offer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { [self] d, _ in
            pc.setLocalDescription(d!) { _ in self.send(d!.sdp) }
        }
    }
    func addMedia() {
        camera = factory.videoSource(); capturer = RTCVideoCapturer(delegate: camera)
        let both = RTCRtpTransceiverInit(); both.direction = .sendRecv
        pc.addTransceiver(with: factory.audioTrack(withTrackId: "mic"), init: both)
        pc.addTransceiver(with: factory.videoTrack(with: camera, trackId: "cam"), init: both)
        let out = RTCRtpTransceiverInit(); out.direction = .sendOnly
        pc.addTransceiver(of: .video, init: out)
    }
    func take(answer: String) {
        answers += 1
        pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer)) { [self] e in
            if let e { print("answer refused", e) }
            if theirs.isEmpty { theirs = pc.transceivers.compactMap { $0.mediaType == .video ? $0.receiver.track as? RTCVideoTrack : nil }; theirs.forEach { $0.add(self) } }
        }
    }
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) { if frame != nil { pictures.add() } }
    func dataChannelDidChangeState(_ c: RTCDataChannel) { if c.readyState == .open { open = true } }
    func dataChannel(_ c: RTCDataChannel, didReceiveMessageWith b: RTCDataBuffer) {}
    func peerConnection(_ p: RTCPeerConnection, didChange s: RTCSignalingState) {}
    func peerConnection(_ p: RTCPeerConnection, didAdd s: RTCMediaStream) {}
    func peerConnection(_ p: RTCPeerConnection, didRemove s: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ p: RTCPeerConnection) {}
    func peerConnection(_ p: RTCPeerConnection, didChange s: RTCIceConnectionState) {}
    func peerConnection(_ p: RTCPeerConnection, didChange s: RTCIceGatheringState) {}
    func peerConnection(_ p: RTCPeerConnection, didGenerate c: RTCIceCandidate) { sendCandidate(c) }
    func peerConnection(_ p: RTCPeerConnection, didRemove c: [RTCIceCandidate]) {}
    func peerConnection(_ p: RTCPeerConnection, didOpen d: RTCDataChannel) {}
}

func local(_ sdp: String) -> Bool { sdp.contains(" 127.0.0.1 ") || sdp.contains(" ::1 ") }
func picture() -> CVPixelBuffer {
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
    return made!
}
var failures = 0
func check(_ ok: Bool, _ what: String) { print("\(ok ? "ok  " : "FAIL") \(what)"); if !ok { failures += 1 } }

signal(SIGPIPE, SIG_IGN); setvbuf(stdout, nil, _IONBF, 0)
RTCInitializeSSL()
DirectPeer.loopbackOnly = true   // never anything but 127.0.0.1
let page = FakePage(), mac = DirectPeer(loopbackToo: true)
let guestVoice = Tone(400), roomMix = Tone(700)
page.device.toGuest = { guestVoice.next() }        // what the guest says
page.device.fromGuest = { roomMix.take($0) }       // what the guest hears
let macHears = Tone(0), macSends = Tone(700)
mac.device.toGuest = { macSends.next() }
mac.device.fromGuest = { macHears.take($0) }
let cameraFrames = Count()
var held: [[String: Any]] = [], answered = false
let gate = NSLock()
page.send = { mac.take(offer: $0) }
page.sendCandidate = { c in if local(c.sdp) { mac.add(candidate: ["candidate": c.sdp, "sdpMLineIndex": Int(c.sdpMLineIndex), "sdpMid": c.sdpMid ?? ""]) } }
mac.onEvent = { event in
    switch event {
    case .answer(let sdp): page.take(answer: sdp); gate.lock(); answered = true; let all = held; held = []; gate.unlock()
        for c in all { page.pc.add(RTCIceCandidate(sdp: c["candidate"] as! String, sdpMLineIndex: Int32(c["sdpMLineIndex"] as! Int), sdpMid: c["sdpMid"] as? String)) { _ in } }
    case .candidate(let c):
        guard local(c["candidate"] as! String) else { return }
        gate.lock(); defer { gate.unlock() }
        if answered { page.pc.add(RTCIceCandidate(sdp: c["candidate"] as! String, sdpMLineIndex: Int32(c["sdpMLineIndex"] as! Int), sdpMid: c["sdpMid"] as? String)) { _ in } } else { held.append(c) }
    case .picture(let buffer, let screen):
        if !screen, CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8Planar { cameraFrames.add() }
    default: break
    }
}
func wait(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

page.offer(); wait(3)
check(page.open, "the page's try connects with nothing but a data channel")
page.addMedia(); page.offer(); wait(2)
check(page.answers == 1, "before Let in an offer with voice and picture is not answered")
page.pc.setLocalDescription(RTCSessionDescription(type: .rollback, sdp: "")) { _ in }
wait(0.5)
// As your phone is: its sound and camera given one stream in the offer, which the page does not do itself.
mac.pairSoundWithPicture()
mac.admit(); page.offer()
let frame = picture()
for _ in 0..<180 {
    let now = Int64(DispatchTime.now().uptimeNanoseconds)
    page.camera.capturer(page.capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: frame), rotation: ._0, timeStampNs: now))
    mac.show(frame, at: now)
    wait(0.033)
}
check(page.answers == 2, "after Let in it is")
check(macHears.level(400) > 2000, "the Mac hears the guest (\(Int(macHears.level(400))))")
check(roomMix.level(700) > 2000, "the guest hears the mix (\(Int(roomMix.level(700))))")
check(roomMix.level(400) < 300, "and not their own voice (\(Int(roomMix.level(400))))")
check(cameraFrames.value > 20, "the guest's camera arrives as planar pictures (\(cameraFrames.value))")
check(page.pictures.value > 20, "the room's picture arrives at the page (\(page.pictures.value))")
var timed = PhoneTiming.Take()
var samples: [PhoneTiming.Sample] = []
for _ in 0..<4 {
    mac.timing { sample in gate.lock(); samples.append(sample); gate.unlock() }
    for _ in 0..<30 {
        page.camera.capturer(page.capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: frame), rotation: ._0, timeStampNs: Int64(DispatchTime.now().uptimeNanoseconds)))
        wait(0.033)
    }
}
gate.lock(); samples.forEach { timed.add($0) }; let last = samples.last ?? PhoneTiming.Sample(); gate.unlock()
check(last.soundCount > 0 && last.pictureCount > 0, "the connection says how long sound and picture were held")
check(last.roundTrip != nil, "and the round trip")
print("     \(timed.line ?? "no line")  apart: \(last.apart.map { "\($0)" } ?? "not told")")
mac.close()
print(failures == 0 ? "GUEST LINK CHECK OK" : "GUEST LINK CHECK FAILED")
exit(failures == 0 ? 0 : 1)
