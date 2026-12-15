// Off-screen render of the Stage console (stage-mode S10) from the real StageConsoleView, SAMPLE data only: flat colour stand-ins for
// the recording picture and the slides, made-up questions. No real frame, no app launch, nothing shown on a display.
import AppKit
import SwiftUI

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

/// A flat 16:9 stand-in for the recording: a white slide with title bars and a small person-less camera box.
func picture(width: CGFloat = 1280, withQuestion: Bool = false) -> NSImage {
    let size = NSSize(width: width, height: width * 9 / 16)
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
    NSColor(srgbRed: 0.18, green: 0.34, blue: 0.20, alpha: 1).setFill()
    NSRect(x: size.width * 0.06, y: size.height * 0.74, width: size.width * 0.5, height: size.height * 0.08).fill()
    NSColor(white: 0.72, alpha: 1).setFill()
    for i in 0..<4 { NSRect(x: size.width * 0.06, y: size.height * (0.58 - CGFloat(i) * 0.1), width: size.width * (0.55 - CGFloat(i) * 0.06), height: size.height * 0.035).fill() }
    NSColor(srgbRed: 0.62, green: 0.48, blue: 0.40, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: size.width * 0.70, y: size.height * 0.08, width: size.width * 0.26, height: size.height * 0.34), xRadius: 18, yRadius: 18).fill()
    if withQuestion {
        NSColor(white: 0.1, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: size.width * 0.2, y: size.height * 0.05, width: size.width * 0.6, height: size.height * 0.16), xRadius: 14, yRadius: 14).fill()
    }
    image.unlockFocus()
    return image
}

func question(_ id: String, _ text: String, _ name: String, _ votes: Int, _ status: QuestionStatus, _ created: String) -> AudienceQuestion {
    AudienceQuestion(id: id, text: text, name: name, votes: votes, status: status, created: created)
}

let sampleQuestions = [
    question("1", "How do you decide which slides to cut when the talk runs long?", "Priya", 7, .shown, "2026-12-15T10:04:00Z"),
    question("2", "Will the recording be shared with everyone afterwards?", "", 4, .new, "2026-12-15T10:06:00Z"),
    question("3", "Can you go back to the slide with the diagram?", "Marcus", 2, .new, "2026-12-15T10:07:00Z"),
    question("4", "What camera setup are you using for this talk?", "Lee", 1, .answered, "2026-12-15T10:01:00Z"),
]

func cards(twoCameras: Bool = false) -> [RecordLayoutRules.Card] {
    RecordLayoutRules.cards(RecordArrangement(), RecordCombo(twoCameras: twoCameras, screen: true))
}

func baseModel() -> StageConsoleModel {
    var m = StageConsoleModel()
    m.elapsed = { _ in 754 }
    m.code = "K7XQ4M"
    m.phase = .slides(current: 3, count: 12)
    m.presentation = StageConsoleRules.presentationTile(m.phase, isSource: true)
    m.layoutCards = cards()
    m.screenPicture = picture(width: 480)
    m.questions = sampleQuestions
    m.hasQuestionsLink = true
    m.cameras = StageConsoleRules.cameraTiles(sources: [("a", "FaceTime HD Camera", "laptopcomputer"), ("b", "Sam\u{2019}s iPhone", "iphone")], selected: ["a"])
    m.screenSlot = .presentation
    m.microphones = [("m1", "MacBook Pro Microphone"), ("m2", "Shure MV7")]
    m.micSelection = "m2"
    m.micName = "Shure MV7"
    m.levels = ["microphone": 0.55, "macSound": 0.2]
    m.sounds = StageConsoleRules.soundRows(recordsMacSound: true)
    m.showJoinCard = true
    m.shownQuestion = sampleQuestions[0]
    return m
}

func render<V: View>(_ view: V, size: NSSize, _ name: String) {
    let hosting = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
    hosting.sizingOptions = []
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = OffscreenWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    let want = NSAppearance(named: .darkAqua)
    NSAppearance.current = want
    window.appearance = want
    window.backgroundColor = NSColor(white: 0.14, alpha: 1)
    window.contentView = hosting
    window.orderBack(nil)
    RunLoop.main.run(until: Date().addingTimeInterval(0.8))
    hosting.layoutSubtreeIfNeeded()
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    want!.performAsCurrentDrawingAppearance { hosting.cacheDisplay(in: hosting.bounds, to: rep) }
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    window.orderOut(nil)
}
final class OffscreenWindow: NSWindow { override var canBecomeKey: Bool { true } }

/// The window's own backdrop behind the console, as the dark window draws it.
@MainActor func console(_ m: StageConsoleModel, withQuestion: Bool = false) -> some View {
    let feed = ProgramPreviewFeed()
    feed.image = picture(withQuestion: withQuestion)
    return StageConsoleView(model: m, program: feed).tint(Brand.green)
        .background(Color(white: 0.14))
}

MainActor.assumeIsolated {
for (w, h) in [(1280, 800), (1000, 640)] {
    let size = NSSize(width: w, height: h)
    render(console(baseModel(), withQuestion: true), size: size, "console-\(w)x\(h)")
    // Quiet: waiting for the presenter, no questions, one camera, join card off, nothing shown.
    var quiet = baseModel()
    quiet.phase = .waiting
    quiet.presentation = StageConsoleRules.presentationTile(.waiting, isSource: true)
    quiet.screenPicture = nil
    quiet.questions = []
    quiet.shownQuestion = nil
    quiet.showJoinCard = false
    quiet.paused = true
    quiet.levels = ["microphone": 0, "macSound": 0]
    render(console(quiet), size: size, "console-quiet-\(w)x\(h)")
    // End armed, a streamed link, two cameras.
    var armed = baseModel()
    armed.phase = .streaming
    armed.presentation = StageConsoleRules.presentationTile(.streaming, isSource: true)
    armed.layoutCards = cards(twoCameras: true)
    armed.cameras = StageConsoleRules.cameraTiles(sources: [("a", "FaceTime HD Camera", "laptopcomputer"), ("b", "Sam\u{2019}s iPhone", "iphone")], selected: ["a", "b"])
    armed.endAsk = .init(title: "End the recording?", keep: "Keep recording", confirm: "End and save", detail: "Ends the take and saves it.", startedAt: Date(), timeout: 6)
    render(console(armed), size: size, "console-armed-\(w)x\(h)")
    // A presenter knocks (S12.4): "<label> wants to present" with Allow and Decline in the top bar.
    var knocking = baseModel()
    knocking.phase = .waiting
    knocking.presentation = StageConsoleRules.presentationTile(.waiting, isSource: true)
    knocking.knock = Knock(id: "k1", label: "Maya (Chrome on Mac)")
    render(console(knocking), size: size, "console-knock-\(w)x\(h)")
    // S14: the session is up and nothing records: Record button, "Not recording", Questions waiting for Start Session.
    var idle = baseModel()
    idle.recording = false
    idle.sessionStarted = false
    idle.questions = []
    idle.shownQuestion = nil
    idle.showJoinCard = false
    render(console(idle), size: size, "console-not-recording-\(w)x\(h)")
    // S14.4: End session asked with no take, and Stop recording asked with one rolling.
    var endingSession = idle
    endingSession.endAsk = .init(kind: .endSession, title: StageSessionRules.endSessionWords(recording: false).title, keep: "Keep going", confirm: "End session", detail: "", startedAt: Date(), timeout: 6)
    render(console(endingSession), size: size, "console-end-session-\(w)x\(h)")
    var stopping = baseModel()
    stopping.endAsk = .init(kind: .stopRecording, title: StageSessionRules.stopRecordingWords().title, keep: "Keep recording", confirm: "Stop and save", detail: "", startedAt: Date(), timeout: 6)
    render(console(stopping), size: size, "console-stop-recording-\(w)x\(h)")
}
}
