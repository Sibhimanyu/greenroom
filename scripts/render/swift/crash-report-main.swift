// Off-screen render of the crash prompt: the real CrashReportSheetContent, with the text the
// real CrashSummary builds from a synthetic run (sample names, a made-up crash).
import SwiftUI
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

let t0 = Date(timeIntervalSince1970: 1_795_000_000)
func stamp(_ s: Double) -> String {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: t0.addingTimeInterval(s))
}

func sampleSummary() -> String {
    var digest = CrashDigest()
    digest.appVersion = "1.8.4"; digest.build = "52"
    digest.capturedAt = t0.addingTimeInterval(1260)
    digest.exceptionType = "EXC_BAD_ACCESS"; digest.signal = "SIGSEGV"
    digest.crashedThread = "com.apple.main-thread"
    digest.abortMessages = []
    digest.frames = [
        "0  Greenroom  -[ZoomVideoRenderer drawFrame:] + 120",
        "1  Greenroom  ParticipantGridView.body.getter + 884",
        "2  SwiftUI  ViewGraph.updateOutputs() + 404",
        "3  AppKit  -[NSView displayIfNeeded] + 1400",
    ]
    digest.appImageUUID = "31213e10-a10b-317e-b94c-0e5e0f28dfb1"
    let run = RunMarker(launchedAt: t0, lastAlive: t0.addingTimeInterval(1240), version: "1.8.4", build: "52", pid: 4242, os: "macOS 27.2.1")
    var session = [
        stamp(4) + " Starting your scheduled meeting as host\u{2026}",
        stamp(9) + " Selected \u{201C}Physics 101 with Ms Rao\u{201D} (82345678901).",
        stamp(15) + " Meeting status: InMeeting (error 101, end reason 0)",
        stamp(16) + " Meeting is live \u{2014} you\u{2019}re hosting from Greenroom.",
        stamp(17) + " Recording\u{2026} (screen + webcam composite)",
        stamp(40) + " Ana Ruiz is waiting to join.",
        stamp(41) + " Admitted everyone waiting",
        stamp(300) + " Invite https://zoom.us/j/82345678901?pwd=AbCdEf123 copied",
        stamp(900) + " Screen: Cliq \u{2013} (9) ana.ruiz@example.com is on another desktop or full screen; following it there.",
    ]
    for i in 0..<30 { session.append(stamp(1000 + Double(i) * 8) + " Meeting video: 640x480: 25.0 fps achieved (asked for 25), 0.8 ms per frame on average.") }
    session.append(stamp(1255) + " Meeting video: view 3 refused, wait over (dataType=0)")
    let video = (0..<20).map { stamp(1100 + Double($0) * 8) + " View window: slot \($0 % 4) request=setResolution tier=360p rc=0" }
    return CrashSummary.build(CrashSummaryInput(run: run, nextLaunch: t0.addingTimeInterval(1500), digest: digest,
                                                sessionLog: session, videoLog: video, takeFile: "2026-11-29 21-09-16.mp4"))
}

@MainActor func shoot(_ file: String, summary: String, phase: CrashSendPhase, included: Bool, dark: Bool) {
    let view = CrashReportSheetContent(summary: summary, phase: phase, showIncluded: included, send: {}, notNow: {}, done: {})
        .background(Color(nsColor: .windowBackgroundColor))
    let host = NSHostingView(rootView: view)
    let size = host.fittingSize
    host.frame = NSRect(origin: .zero, size: size)
    let win = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil); spin(0.5)
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    win.orderOut(nil)
}

MainActor.assumeIsolated {
    let text = sampleSummary()
    try? text.write(toFile: "\(outDir)/summary.txt", atomically: true, encoding: .utf8)
    shoot("prompt-light", summary: text, phase: .idle, included: false, dark: false)
    shoot("included-light", summary: text, phase: .idle, included: true, dark: false)
    shoot("included-dark", summary: text, phase: .idle, included: true, dark: true)
    shoot("sending-light", summary: text, phase: .sending, included: false, dark: false)
    shoot("failed-light", summary: text, phase: .failed("Couldn\u{2019}t reach the server. Check your connection."), included: false, dark: false)
    shoot("sent-light", summary: text, phase: .sent, included: false, dark: false)
}
