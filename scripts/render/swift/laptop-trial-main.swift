// The Mac side of the trial for "the same audience screen on a presenter's laptop" (day 29, part 1). Draws audience
// pages with the real renderer, leaves the laptop's screen out, puts the mark under, and sends them with libwebrtc to
// a headless Chrome. No window, no screen capture. Run by scripts/laptop-picture-trial/run.sh; drive.js talks to it
// in lines of JSON on stdin and stdout.
import AppKit
import CoreImage
import SwiftUI
import WebRTC

let trialOut = URL(fileURLWithPath: CommandLine.arguments[1])
let trialContext = CIContext()
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }
func say(_ object: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: object)
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}
func writePNG(_ image: CIImage, _ name: String) {
    try! trialContext.writePNGRepresentation(of: image, to: trialOut.appendingPathComponent(name), format: .RGBA8, colorSpace: sRGB)
}
func cpuSeconds() -> Double {
    var use = rusage()
    getrusage(RUSAGE_SELF, &use)
    func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return s(use.ru_utime) + s(use.ru_stime)
}

/// One connection, as `HopPeer` sends a picture: H.264 where the page asks for it first.
final class Link: NSObject, RTCPeerConnectionDelegate {
    let factory: RTCPeerConnectionFactory
    var pc: RTCPeerConnection!
    var source: RTCVideoSource!
    var capturer: RTCVideoCapturer!

    override init() {
        RTCInitializeSSL()
        factory = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
        super.init()
    }

    func offer(_ sdp: String) {
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        config.continualGatheringPolicy = .gatherContinually
        pc = factory.peerConnection(with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: self)!
        // Chrome offers H.264 at level 3.1 (720p). This Mac's encoder then sends nothing at all at 1080: the offer is
        // read as level 5.1, which every desktop Chrome and Edge decodes.
        let asked = sdp.replacingOccurrences(of: "profile-level-id=42e01f", with: "profile-level-id=42e033")
        pc.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: asked)) { [self] error in
            if let error { say(["error": error.localizedDescription]); return }
            source = factory.videoSource(forScreenCast: true)
            capturer = RTCVideoCapturer(delegate: source)
            let track = factory.videoTrack(with: source, trackId: "audience")
            let line = pc.transceivers.first { $0.mediaType == .video }!
            line.sender.track = track
            line.sender.streamIds = ["audience"]
            var failed: NSError?
            line.setDirection(.sendOnly, error: &failed)
            let parameters = line.sender.parameters
            for e in parameters.encodings { e.maxBitrateBps = 8_000_000; e.maxFramerate = 30 }
            line.sender.parameters = parameters
            pc.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { [self] answer, _ in
                pc.setLocalDescription(answer!) { _ in say(["answer": answer!.sdp]) }
            }
        }
    }

    func stats() {
        pc.statistics { report in
            var out: [String: Any] = [:]
            for s in report.statistics.values where s.type == "outbound-rtp" {
                for key in ["encoderImplementation", "framesEncoded", "bytesSent", "frameWidth", "frameHeight", "qualityLimitationReason", "totalEncodeTime", "codecId"] {
                    if let v = s.values[key] { out[key] = v }
                }
                if let id = out["codecId"] as? String, let codec = report.statistics[id] {
                    out["codec"] = "\(codec.values["mimeType"] ?? "" as NSString) \(codec.values["sdpFmtpLine"] ?? "" as NSString)"
                }
            }
            say(["stats": out])
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        say(["ice": candidate.sdp, "mid": candidate.sdpMid ?? "0", "line": Int(candidate.sdpMLineIndex)])
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) { say(["state": newState.rawValue]) }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

/// Draws and sends at a steady rate, or only draws (to tell the drawing's cost from the encoder's).
final class Sender {
    let link: Link
    let queue = DispatchQueue(label: "trial.send", qos: .userInitiated)
    var timer: DispatchSourceTimer?
    var layouts: [Trial.Layout] = []
    var cycle: [Int] = []
    var every = 0.0, started = 0.0
    var frame = 0, picture = 0, sends = true, height = 1080
    /// Drift only: a flat colour of the layout's own where the screen goes, so the pixels themselves say the place.
    var paintPlace = false
    static let colours: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0), (0, 1, 1),
                                                         (0.5, 0, 0.5), (1, 0.5, 0), (0, 0.5, 0.5)]
    var composeMs: [Double] = []
    var log: [[Double]] = []   // frame, composed at, layout, picture
    var pool: CVPixelBufferPool?
    var poolSize = CGSize.zero

    init(link: Link) { self.link = link }

    func start(fps: Int, cycle: [Int], everyMs: Double, sends: Bool, height: Int) {
        stop()
        queue.sync {
            self.cycle = cycle; every = everyMs; self.sends = sends; self.height = height
            started = nowMs(); composeMs = []; log = []
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: 1.0 / Double(fps), leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    func stop() { queue.sync { timer?.cancel(); timer = nil } }

    private func buffer(_ size: CGSize) -> CVPixelBuffer {
        if poolSize != size {
            let attributes: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                              kCVPixelBufferWidthKey: Int(size.width), kCVPixelBufferHeightKey: Int(size.height),
                                              kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            poolSize = size
        }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool!, &out)
        return out!
    }

    private func tick() {
        let at = nowMs()
        let index = cycle.count == 1 || every <= 0 ? cycle[0] : cycle[min(Int((at - started) / every), cycle.count - 1)]
        if log.last.map({ Int($0[2]) != index }) ?? true { picture = index }
        var layout = layouts[index]
        // The speaker moves.
        layout.content.slots = layout.content.slots.map { slot in
            var slot = slot
            if case .picture = slot.source { slot.source = .picture(Trial.face(at: at / 1000)) }
            return slot
        }
        frame += 1
        let size = RoomLaptopPictureDraw.sent(Trial.page, height: height)
        let mark = RoomLaptopMark(layout.mode, picture: picture, frame: frame)!
        var drawn = RoomLaptopPictureDraw.withoutScreen(layout.content)
        if paintPlace, case .around(let place) = layout.mode {
            let (r, g, b) = Self.colours[index]
            let rect = CGRect(x: place.rect.minX * Trial.page.width, y: (1 - place.rect.maxY) * Trial.page.height,
                              width: place.rect.width * Trial.page.width, height: place.rect.height * Trial.page.height)
            drawn = CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: sRGB)!).cropped(to: rect).composited(over: drawn)
        }
        let image = RoomLaptopPictureDraw.marked(drawn, mark: mark, size: size)
        let out = buffer(size)
        trialContext.render(image, to: out, bounds: CGRect(origin: .zero, size: size), colorSpace: sRGB)
        PictureKit.saysItsColours(out, true)
        composeMs.append(nowMs() - at)
        log.append([Double(frame & 0xFFFF), at, Double(index), Double(picture)])
        guard sends else { return }
        link.source.capturer(link.capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: out), rotation: ._0,
                                                                      timeStampNs: Int64(ProcessInfo.processInfo.systemUptime * 1e9)))
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    NSApp.setActivationPolicy(.prohibited)
    Trial.prepare()
}

signal(SIGPIPE, SIG_IGN)   // a socket libwebrtc loses must not end the run
let link = Link()
let sender = Sender(link: link)
let layouts = MainActor.assumeIsolated { Trial.layouts }
sender.layouts = layouts.filter { $0.mode != .own }   // nothing is sent for their screen alone

Thread.detachNewThread {
    while let line = readLine() {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], let cmd = o["cmd"] as? String else { continue }
        switch cmd {
        case "offer": link.offer(o["sdp"] as! String)
        case "ice": link.pc.add(RTCIceCandidate(sdp: o["sdp"] as! String, sdpMLineIndex: Int32(o["line"] as! Int), sdpMid: o["mid"] as? String)) { _ in }
        case "start":
            sender.queue.sync { sender.paintPlace = o["paint"] as? Bool ?? false }
            sender.start(fps: o["fps"] as! Int, cycle: o["cycle"] as! [Int], everyMs: (o["every"] as? NSNumber)?.doubleValue ?? 0,
                         sends: o["sends"] as? Bool ?? true, height: o["height"] as? Int ?? 1080)
        case "stop": sender.stop(); say(["stopped": sender.queue.sync { ["log": sender.log, "compose": sender.composeMs] }])
        case "cpu": say(["cpu": cpuSeconds()])
        case "stats": link.stats()
        case "quit": exit(0)
        default: break
        }
    }
    exit(0)
}
RunLoop.main.run()
