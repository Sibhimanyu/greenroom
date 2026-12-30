// The live "Describe it" page off screen: pictures, frame strips, a silent film and the frame times, all on scripted
// words. scripts/render/rooms-live.sh
import AppKit
import AVFoundation
import SwiftUI

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let what = (ProcessInfo.processInfo.environment["ROOMS_LIVE"] ?? "").split(separator: " ").map(String.init)

@MainActor final class Stand: RoomHearingSource {
    func availability() async -> RoomHearingAvailability { .ready }
    func download(progress: @escaping (RoomHearingAvailability) -> Void) async {}
    func start() async -> AsyncStream<RoomHearingEvent>? { AsyncStream { _ in } }
    func stop() {}
}

/// One page in one window nobody sees, kept so that it can be stepped and drawn many times.
@MainActor final class Page {
    let model: RoomLiveModel
    let size: CGSize
    private let host: NSHostingView<AnyView>
    private let window: NSWindow

    init(size: CGSize = RoomsLayout.window, draft: RoomSpokenDraft = RoomSpokenDraft(), assistant: RoomAssistant? = nil) {
        self.size = size
        let model = RoomLiveModel(draft: draft, hearing: Stand(), assistant: assistant, pause: .zero, patience: .seconds(600), rest: .zero)
        self.model = model
        let view = RoomLivePage(model: model, actions: SampleRoomStore().actions, ticks: false, close: {})
            .roomsMenuHost().frame(width: size.width, height: size.height).background(Brand.ground).roomsBase()
            .environment(\.roomsSolid, true).environment(\.roomsWindowDots, true).environment(\.colorScheme, .light)
        host = NSHostingView(rootView: AnyView(view))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        spin(0.2)
    }

    func spin(_ seconds: Double = 0.004) {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        host.layoutSubtreeIfNeeded()
    }

    func layout() { RunLoop.main.run(until: Date()); host.layoutSubtreeIfNeeded() }

    func image() -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    func save(_ name: String) {
        spin(0.05)
        try! image().representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
    }

    func advance(_ seconds: Double) {
        var left = seconds
        while left > 0 { model.step(min(left, 1.0 / 60)); left -= 1.0 / 60 }
        spin()
    }

    func rest() { advance(3) }

    /// A sentence heard word by word, each step `pace` apart, then settled. `frame` is called as time passes.
    func speak(_ sentence: String, pace: Double = 0.26, fps: Double = 30, frame: (() -> Void)? = nil) {
        let words = sentence.split(separator: " ").map(String.init)
        for n in words.indices {
            model.hear(.partial(words[0...n].joined(separator: " ")))
            model.hear(.level(0.3 + 0.5 * Double((n * 7) % 10) / 10))
            pass(pace, fps: fps, frame: frame)
        }
        model.hear(.final(sentence))
        pass(0.9, fps: fps, frame: frame)
    }

    func pass(_ seconds: Double, fps: Double = 30, frame: (() -> Void)? = nil) {
        for _ in 0..<max(1, Int((seconds * fps).rounded())) {
            model.step(1 / fps)
            spin(0.001)
            frame?()
        }
    }

    func listen() async { await model.look(); model.pressMicrophone(); spin(0.05) }
}

/// Frames side by side, each at half size, with its time.
@MainActor func strip(_ name: String, _ frames: [(NSBitmapImageRep, Double)], size: CGSize) {
    let w = size.width * 0.4, h = size.height * 0.4
    let columns = 4, rows = (frames.count + columns - 1) / columns
    let canvas = NSImage(size: NSSize(width: CGFloat(columns) * (w + 8), height: CGFloat(rows) * (h + 28)))
    canvas.lockFocus()
    NSColor.white.setFill()
    NSRect(origin: .zero, size: canvas.size).fill()
    for (i, frame) in frames.enumerated() {
        let x = CGFloat(i % columns) * (w + 8), y = canvas.size.height - CGFloat(i / columns + 1) * (h + 28)
        frame.0.draw(in: NSRect(x: x, y: y, width: w, height: h))
        NSString(string: String(format: "%.0f ms", frame.1 * 1000))
            .draw(at: NSPoint(x: x + 4, y: y + h + 4), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
    }
    canvas.unlockFocus()
    let rep = NSBitmapImageRep(data: canvas.tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}

/// Eight frames from the moment `act` is done.
@MainActor func strip(_ name: String, _ page: Page, at times: [Double], _ act: () -> Void) {
    act()
    page.layout()
    var frames: [(NSBitmapImageRep, Double)] = [], now = 0.0
    for time in times {
        while now < time - 0.0001 { page.model.step(min(1.0 / 120, time - now)); now += 1.0 / 120 }
        page.spin(0.01)
        frames.append((page.image(), time))
    }
    strip(name, frames, size: page.size)
}

/// A silent film.
@MainActor final class Film {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var count: Int64 = 0
    private let size: CGSize

    init(_ name: String, size: CGSize) {
        self.size = size
        let url = out.appendingPathComponent(name + ".mp4")
        try? FileManager.default.removeItem(at: url)
        writer = try! AVAssetWriter(outputURL: url, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ])
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32ARGB),
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
    }

    func add(_ rep: NSBitmapImageRep) {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: Int(size.width), height: Int(size.height),
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!),
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
        context.draw(rep.cgImage!, in: CGRect(origin: .zero, size: size))
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
        adaptor.append(buffer!, withPresentationTime: CMTime(value: count, timescale: 30))
        count += 1
    }

    func end() {
        input.markAsFinished()
        var done = false
        writer.finishWriting { done = true }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    NSApp.setActivationPolicy(.accessory)
    NSApp.appearance = NSAppearance(named: .aqua)
}

let theirs = [
    "I want a room in which I open and one is my audience screen where I show my screen share, my chat, and a cutout of my own face, my camera view.",
    "So actually, this is for the recording.",
    "The screen share, the chat, and my face is for the recording, and the audience screen should be the same as that but without the cutout of my camera because they're going to be in front of me either way.",
    "So yeah, that's what I want.",
    "Questions can stay off.",
    "I think that's it.",
]
let recording = "The recording shows my screen, the chat on the right and me in the corner."
let audience = "There is going to be an audience screen with my screen and the chat."

@MainActor func run() async {
    if what.contains("try") { trying() }
    if what.contains("jitter") { await jitter() }
    if what.contains("second") {
        let page = scene(["Okay, so I want to make um, a room where the audience screen has the chat, um, and...",
                          "Um, the chat should only be to the right side.", "Uh, little small.",
                          "The rest of the screen should be taken up by the screen chair that I am sharing.",
                          "Um, and my cutout should be placed on the right bottom.",
                          "All of what I just said is for the audience group.", "Audience screen."])
        page.save("users-second")
    }
    if what.contains("pictures") { await pictures() }
    if what.contains("strips") { strips() }
    if what.contains("film") { await film() }
    if what.contains("time") { times() }
    if what.contains("model") { if #available(macOS 26.0, *) { await models() } }
}

/// Forty clauses to the on-device model: how long to its first line, and what it adds to or breaks in what the words
/// alone made of them.
@available(macOS 26.0, *)
@MainActor func models() async {
    guard RoomLiveAppleModel.isAvailable else { return print("model: not available on this Mac") }
    let clauses = theirs + [recording, audience,
        "A presenter brings their own laptop.", "Share my screen when it opens.", "Questions off.", "Blur my background.",
        "I also have a second monitor just for me with the chat.", "Record it as soon as the room opens.",
        "Count down five seconds first.", "People can join from home.", "Nobody needs to see me on the big screen.",
        "Keep a copy of the whole thing with just the slides.", "My students sit in front of a television.",
        "I want the messages beside my slides for them.", "Put a code up so they can ask things.",
        "Only my face in the video.", "The projector gets my keynote and nothing else.",
        "I don't want my camera in the file.", "Let them ask questions from their phones.",
        "The second display is for me, with everyone's faces.", "Show who joined on the screen at the front.",
        "I teach on Thursdays.", "Make sure I can be seen when it is saved.", "No countdown.",
        "The audience should see the logo until we begin.", "Start sharing by itself.",
        "Messages stay private to me.", "We are twenty in the hall.", "It's a physics lecture.",
        "Put the slides and me side by side in the recording.", "Thanks, that will do.",
        "Faces of everyone next to the slides for the video."]
    var first: [Double] = [], whole: [Double] = [], parsed = 0, bad = 0
    for (n, clause) in clauses.prefix(40).enumerated() {
        var draft = RoomSpokenDraft()
        let id = draft.say(clause)
        let before = draft.state()
        let start = Date()
        var lines: [String] = []
        for await line in RoomLiveAppleModel().lines(for: clause, room: "") {
            if lines.isEmpty { first.append(Date().timeIntervalSince(start) * 1000) }
            lines.append(line)
            draft.add(line: line, to: id)
        }
        whole.append(Date().timeIntervalSince(start) * 1000)
        parsed += lines.filter { RoomSpokenCommand.parse($0) != nil }.count
        bad += draft.dropped
        let after = draft.state()
        if after.now.room != before.now.room || after.screens != before.screens {
            print("model changed \(n + 1): \(clause)\n  lines: \(lines.joined(separator: " | "))\n  words: \(say(before))\n  both:  \(say(after))")
        }
    }
    func line(_ name: String, _ v: [Double]) -> String {
        let s = v.sorted()
        return s.isEmpty ? "\(name): none" : String(format: "\(name): median %.0f ms, worst %.0f ms (%d)", s[s.count / 2], s.last!, s.count)
    }
    print(line("model first line", first))
    print(line("model whole answer", whole))
    print("model lines parsed \(parsed), dropped \(bad)")
}

@MainActor func say(_ state: RoomSpokenDraft.State) -> String {
    let screens = RoomLiveScreen.allCases.compactMap { screen in
        state.screens[screen].map { "\(screen.rawValue)[\($0.map { String(format: "%@ %.2f,%.2f %.2fx%.2f", $0.role, $0.rect.x, $0.rect.y, $0.rect.w, $0.rect.h) }.joined(separator: "; "))]" }
    }
    let pills = RoomLivePill.pills(state, facts: .forBuilder(), editing: false).map(\.title)
    return "\(screens.joined(separator: " ")) pills=\(pills) notice=\(state.notice ?? "-") ask=\(state.question?.words ?? "-")"
}

@MainActor func trying() {
    let lines = ProcessInfo.processInfo.environment["ROOMS_SAY"].map { $0.components(separatedBy: "/") }
        ?? theirs + ["|", recording, audience, "Make the chat a bit bigger.", "Switch the sides.", "Move me to the left.", "Undo."]
    var draft = RoomSpokenDraft()
    for line in lines {
        if line == "|" { draft = RoomSpokenDraft(); print("---"); continue }
        draft.say(line)
        print("> \(line)\n  \(say(draft.state()))")
    }
    print("changes: \(draft.changes.map { "\($0)".prefix(60) })")
}

@MainActor func scene(_ sentences: [String], size: CGSize = RoomsLayout.window) -> Page {
    let page = Page(size: size)
    for sentence in sentences { page.model.type(sentence); page.model.submit(); page.layout(); page.rest() }
    return page
}

@MainActor func pictures() async {
    scene([]).save("01-empty")
    scene([recording]).save("02-one-screen")
    scene([recording, audience, "Share my screen when it opens. Questions can stay off."]).save("03-two-screens")
    let three = [recording, audience, "A presenter brings their own laptop.", "Share my screen when it opens. Questions off. Blur my background."]
    scene(three).save("04-three-screens")
    scene(three + ["I also have a second monitor just for me with the chat."]).save("05-four-screens")
    let mid = scene([recording])
    mid.model.type(audience); mid.model.submit(); mid.layout(); mid.advance(0.17)
    mid.save("06-mid-movement")
    let listening = scene([recording])
    await listening.listen()
    listening.model.hear(.partial("and the audience screen should show the chat"))
    listening.model.hear(.level(0.7)); listening.model.hear(.level(0.8)); listening.layout(); listening.rest()
    listening.save("07-listening")
    scene([recording, "I want the thing on the left."]).save("08-not-understood")
    scene([recording, audience, "Move the chat to the left a lot and the recording too."]).save("09-moved")
    scene([recording + " " + audience, "Make the chat bigger."]).save("10-asked-which")
    let narrow = RoomsLayout.smallestWindow
    scene(three, size: narrow).save("11-narrow-three")
    scene([], size: narrow).save("12-narrow-empty")
    scene([recording, audience], size: CGSize(width: 1440, height: 900)).save("13-wide-two")
    let four = three + ["I also have a second monitor just for me with the chat."]
    let large = CGSize(width: 2560, height: 1400)
    scene([recording, audience, "A presenter brings their own laptop.", "It\u{2019}s our Friday demo.", "No audience screen."]).save("23-named-no-audience")
    let stay = scene([recording])
    await stay.listen()
    stay.model.hear(.partial("questions can stay")); stay.layout(); stay.rest()
    stay.save("24-can-stay")
    scene([recording], size: narrow).save("14-smallest-one")
    scene([recording, audience], size: narrow).save("15-smallest-two")
    scene(four, size: narrow).save("16-smallest-four")
    let chips = four + ["Start recording when it opens. Count down five seconds. People can join from elsewhere."]
    scene(chips, size: narrow).save("21-smallest-two-rows")
    scene(chips).save("22-two-rows")
    scene([recording], size: large).save("17-largest-one")
    scene(four, size: large).save("18-largest-four")
    for (name, size) in [("19-ring-four", RoomsLayout.window), ("20-ring-smallest", narrow)] {
        let ring = scene(four, size: size)
        ring.model.type("Make the chat a little bigger on the recording."); ring.model.submit(); ring.layout(); ring.advance(0.7)
        ring.save(name)
    }
}

@MainActor func strips() {
    let arrive = scene([recording])
    strip("strip-2-screen-arrives", arrive, at: [0.02, 0.09, 0.16, 0.23, 0.31, 0.39, 0.5, 0.8]) {
        arrive.model.type("There is an audience screen too."); arrive.model.submit()
    }
    let parts = scene(["There is an audience screen."])
    strip("strip-3-parts-arrive", parts, at: [0.02, 0.07, 0.12, 0.17, 0.22, 0.29, 0.4, 0.7]) {
        parts.model.type("The audience screen shows my screen, the chat and the questions."); parts.model.submit()
    }
    let nudge = scene([recording])
    strip("strip-4-nudge", nudge, at: [0.01, 0.05, 0.1, 0.15, 0.2, 0.28, 0.38, 0.6]) {
        nudge.model.type("The chat a bit to the left."); nudge.model.submit()
    }
    let swap = scene([recording])
    strip("strip-5-switch-sides", swap, at: [0.01, 0.06, 0.11, 0.16, 0.21, 0.28, 0.38, 0.65]) {
        swap.model.type("Switch the sides."); swap.model.submit()
    }
    let gone = scene([recording, audience])
    strip("strip-6-taken-away", gone, at: [0.02, 0.08, 0.14, 0.2, 0.26, 0.32, 0.4, 0.7]) {
        gone.model.type("No audience screen."); gone.model.submit()
    }
    let cut = scene([recording])
    var turned = false
    cut.model.type("Switch the sides."); cut.model.submit(); cut.layout()
    var frames: [(NSBitmapImageRep, Double)] = [], now = 0.0
    for time in [0.04, 0.09, 0.14, 0.18, 0.23, 0.3, 0.42, 0.7] {
        while now < time - 0.0001 {
            // Half-way, a change of mind.
            if now >= 0.14 && !turned { turned = true; cut.model.type("Switch the sides back."); cut.model.submit(); cut.layout() }
            cut.model.step(1.0 / 120); now += 1.0 / 120
        }
        cut.spin(0.01)
        frames.append((cut.image(), time))
    }
    strip("strip-interrupted", frames, size: cut.size)
}

@MainActor func film() async {
    let page = Page()
    let film = Film("their-description", size: page.size)
    await page.listen()
    let add = { film.add(page.image()) }
    page.pass(0.8, frame: add)
    for sentence in theirs { page.speak(sentence, pace: 0.24, frame: add) }
    for sentence in ["Make the chat a bit bigger on both.", "Switch the sides of the audience screen.", "No, undo that."] {
        page.speak(sentence, pace: 0.24, frame: add)
    }
    page.pass(1.5, frame: add)
    film.end()
    page.save("14-after-their-description")
    print("film: \(say(page.model.state))")
}

@MainActor func times() {
    func ms(_ body: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }
    func report(_ name: String, _ values: [Double]) {
        let sorted = values.sorted()
        print(String(format: "%@: median %.1f ms, 95th %.1f, worst %.1f (%d)", name, sorted[sorted.count / 2],
                     sorted[min(sorted.count - 1, sorted.count * 95 / 100)], sorted.last!, sorted.count))
    }
    // A word heard to the picture changed: the words read, the scene aimed and the page laid out again.
    let page = Page()
    var heard: [Double] = []
    for sentence in [recording, audience, "Make the chat a bit bigger.", "Share my screen when it opens."] + theirs {
        let words = sentence.split(separator: " ").map(String.init)
        for n in words.indices {
            heard.append(ms { page.model.hear(.partial(words[0...n].joined(separator: " "))); page.layout() })
        }
        page.model.hear(.final(sentence)); page.layout(); page.rest()
    }
    report("word heard to page laid out", heard)
    var fold: [Double] = []
    for _ in 0..<20 { fold.append(ms { _ = page.model.draft.state() }) }
    report("of it, the room worked out from everything said", fold)
    // A frame while things move.
    var step: [Double] = [], lay: [Double] = [], draw: [Double] = []
    for sentence in ["A presenter brings their own laptop.", "I also have a second monitor just for me with the chat.", "Switch the sides.", "Move me up a bit.", "Switch the sides."] {
        page.model.type(sentence); page.model.submit(); page.layout()
        for i in 0..<30 {
            step.append(ms { page.model.step(1.0 / 60) })
            lay.append(ms { page.layout() })
            if i % 3 == 0 { draw.append(ms { _ = page.image() }) }
        }
        page.rest()
    }
    report("frame: springs stepped", step)
    report("frame: view updated and laid out", lay)
    report("frame: the whole window drawn in software (not how the screen draws it)", draw)
    print("idle: moving=\(page.model.moving)")
}

Task { @MainActor in
    await run()
    exit(0)
}
RunLoop.main.run()
