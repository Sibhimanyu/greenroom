// The Mac side of the trial through the real wiring (day 29, part 2): the app's own `RoomLaptopFeed`, `RoomLaptopSend` and
// `RoomLaptopRTC`, told what the real presenter page says on `control`. No window, no capture. Run by
// scripts/laptop-picture-trial/real.sh; real.js talks to it in lines of JSON.
import AppKit
import CoreImage
import SwiftUI
import WebRTC

let trialOut = URL(fileURLWithPath: CommandLine.arguments[1])
let trialContext = CIContext()
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// What `RoomLaptopRTC` takes of the presenter's own connection.
enum PresenterPeer {
    static let factory: RTCPeerConnectionFactory = { RTCInitializeSSL(); return RTCPeerConnectionFactory() }()
}

func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }
let speaking = NSLock()
func say(_ object: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: object)
    speaking.lock(); FileHandle.standardOutput.write(data + Data("\n".utf8)); speaking.unlock()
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

/// The pages here hold pictures, never a guest by number.
enum ProjectorRenderer {
    static func withGuests(_ content: RoomAudienceFeed.Content, frames: [UInt32: PeopleFrame],
                           held: inout [UInt32: (time: Int64, picture: CIImage)],
                           second: () -> CVPixelBuffer?) -> RoomAudienceFeed.Content {
        var out = content
        for index in out.slots.indices {
            if case .person = out.slots[index].source { out.slots[index].source = .picture(Trial.face(at: ProcessInfo.processInfo.systemUptime)) }
        }
        return out
    }
}

/// The real line, with the moment of every picture noted.
final class Logged: RoomLaptopWire {
    let line = RoomLaptopRTC(say: { say(["say": $0]) })
    var ready: Bool { line.ready }
    var dead: Bool { line.dead }
    var weak: Bool { line.weak }
    func heard(_ word: StagePictureWord) { line.heard(word) }
    func send(_ buffer: CVPixelBuffer) { say(["sent": nowMs()]); line.send(buffer) }
    func close() { say(["closed": true]); line.close() }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    NSApp.setActivationPolicy(.prohibited)
    Trial.prepare()
}
signal(SIGPIPE, SIG_IGN)
let layouts = MainActor.assumeIsolated { Trial.layouts }
var sender: RoomLaptopSend?
var shown: (index: Int, yours: Bool)?
var moving = true
let slide = CIImage(contentsOf: trialOut.appendingPathComponent("slide.png"))!
let sources = RoomLaptopSources(screen: { slide }, people: { [:] }, second: { nil })
let queue = DispatchQueue(label: "trial.mac")

func show() {
    guard let now = shown else { return }
    var content = layouts[now.index].content
    // Something gliding moves, so the picture goes at 30; a still one at 15.
    content.glides = moving
    RoomLaptopFeed.shared.show(content, onlyScreen: layouts[now.index].onlyScreen, yours: now.yours, sources: sources)
}
let beat = DispatchSource.makeTimerSource(queue: queue)
beat.schedule(deadline: .now(), repeating: 1.0 / 30)
beat.setEventHandler { show() }
beat.resume()

Thread.detachNewThread {
    while let text = readLine() {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], let cmd = o["cmd"] as? String else { continue }
        queue.sync {
            switch cmd {
            case "layout": shown = (o["i"] as! Int, o["yours"] as? Bool ?? true); show()
            case "moving": moving = o["on"] as? Bool ?? true; show()
            case "clear": shown = nil; RoomLaptopFeed.shared.clear()
            case "page":
                // As `PresenterPeer` hears the page.
                switch StageControlMessage.parse(o["text"] as! String) {
                case .big(let report):
                    if RoomLaptopPictureRules.links(wanted: true, report: report) {
                        if sender == nil {
                            let made = RoomLaptopSend(make: { Logged() }, say: { say(["say": $0]) })
                            sender = made; made.start()
                        }
                    } else { sender?.stop(); sender = nil }
                    say(["big": o["text"] as! String])
                case .audience(let word): sender?.heard(word)
                default: break
                }
            case "floats":
                var floats = RoomFloats()
                for (n, emoji) in ["\u{1F44D}", "\u{2764}\u{FE0F}", "\u{1F44F}", "\u{1F389}", "\u{1F602}"].enumerated() {
                    floats.add(id: "f\(o["n"] as! Int)-\(n)", emoji: emoji, at: ProcessInfo.processInfo.systemUptime + Double(n) * 0.2)
                }
                if let words = RoomLaptopFloats.words(floats.risen, at: ProcessInfo.processInfo.systemUptime, page: Trial.page,
                                                      parts: RoomFloatParts(), still: false) { say(["say": words]) }
            case "cards":
                var over = RoomOverlayRules.Show()
                if o["on"] as? Bool == true {
                    over.question = .init(text: "Where do the clips go afterwards?", name: "Sana")
                    over.join = .init(address: "greenroom.example/ask", code: "482 913",
                                      qrPNG: QRCodeImage.pngData("https://greenroom.example/ask/482913"))
                }
                say(["say": StageControlWords.cards(over)])
            // The page\u{2019}s link to the Mac dropped: the sender goes with it, as `PresenterPeer` does.
            case "drop": sender?.stop(); sender = nil
            // The very picture about to be sent, to hold beside what the laptop shows.
            case "dump":
                if let shown = RoomLaptopFeed.shared.picture(), let buffer = sender?.buffer(for: shown, height: 1080) {
                    try? CIContext().writePNGRepresentation(of: CIImage(cvPixelBuffer: buffer), to: trialOut.appendingPathComponent("\(o["name"] as? String ?? "sent").png"),
                                                            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
                }
            case "cpu": say(["cpu": cpuSeconds()])
            case "quit": exit(0)
            default: break
            }
        }
    }
    exit(0)
}
RunLoop.main.run()
