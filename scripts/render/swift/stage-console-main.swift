// Off-screen render of the Stage console PAGE (stage-mode S10) from the real StageConsoleSidebar / Content / Bar, SAMPLE data only: flat colour stand-ins for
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

let sampleLong = "When the talk runs long and the room is already restless, how do you decide which slides to cut, and do you ever tell people up front that you are going to skip some of them?"
let sampleQuestions = [
    question("1", "How do you decide which slides to cut when the talk runs long?", "Priya", 7, .shown, "2026-12-15T10:04:00Z"),
    question("2", "Will the recording be shared with everyone afterwards?", "", 4, .new, "2026-12-15T10:06:00Z"),
    question("3", "Can you go back to the slide with the diagram?", "Marcus", 2, .new, "2026-12-15T10:07:00Z"),
    question("4", "What camera setup are you using for this talk?", "Lee", 1, .answered, "2026-12-15T10:01:00Z"),
    question("5", sampleLong, "Anaya", 5, .new, "2026-12-15T10:08:00Z"),
    with(question("6", "Is there a version of this for people who teach in two languages?", "Jo", 3, .new, "2026-12-15T10:05:00Z"), reply: "Yes, I will share the notes for it after."),
    with(question("7", "Can I try the tool myself tonight?", "", 0, .new, "2026-12-15T10:09:00Z"), author: "Host"),
    question("8", "Does it work with a second display?", "Sam", 2, .answered, "2026-12-15T10:02:00Z"),
    question("9", "How long did the first version take to build?", "Ines", 6, .answered, "2026-12-15T10:03:00Z"),
]

func with(_ q: AudienceQuestion, reply: String = "", author: String = "") -> AudienceQuestion {
    var m = q; m.reply = reply; m.author = author; return m
}

/// Answered moments (in recording time) and the time the question on screen has been up.
func sampleMoments() -> QuestionMoments {
    var m = QuestionMoments()
    m.answered["4"] = AnsweredMoment(at: Date().addingTimeInterval(-900), take: 214)
    m.answered["8"] = AnsweredMoment(at: Date().addingTimeInterval(-500), take: 530)
    m.answered["9"] = AnsweredMoment(at: Date().addingTimeInterval(-120), take: 695)
    m.shownSince["1"] = Date().addingTimeInterval(-125)
    return m
}

func cards(twoCameras: Bool = false) -> [StageLayoutRules.Card] {
    StageLayoutRules.cards(.init(screen: true, cameras: twoCameras ? ["a", "b"] : ["a"]), chosen: nil, overrides: StageLayoutRules.Overrides())
}

func baseModel() -> StageConsoleModel {
    var m = StageConsoleModel()
    m.sessionName = "Design Elements, Part Two"
    m.elapsed = { _ in 768 }
    m.code = "202222"
    m.teamCode = "481903"
    m.phase = .streaming   // presenting is a screen share on the room screen: no slides
    m.presentation = StageConsoleRules.presentationTile(m.phase, isSource: true)
    m.layoutCards = cards()
    m.slideCards = [OwnSlideRules.Card(id: OwnSlideRules.presenterID, title: OwnSlideRules.presenterTitle, onAir: true, isPresenter: true), OwnSlideRules.Card(id: "s1", title: "Intro \u{00B7} 1", onAir: false), OwnSlideRules.Card(id: "s2", title: "Intro \u{00B7} 2", onAir: false)]
    m.presenterThumbnail = sampleScreen()   // the presenter card's live picture (a drawn stand-in, never a real frame)
    m.questions = sampleQuestions
    m.moments = sampleMoments()
    m.hasQuestionsLink = true
    m.cameras = StageConsoleRules.cameraTiles(sources: [CameraSource(id: "a", name: "MacBook Pro Camera", kind: .builtIn), CameraSource(id: "b", name: "Sam\u{2019}s iPhone", kind: .continuity)], selected: ["a"])
    m.microphones = [("m1", "MacBook Pro Microphone"), ("m2", "Shure MV7")]
    m.micSelection = ""
    m.micName = "MacBook Pro Microphone"
    m.levels = ["microphone": 0.55, "macSound": 0.2]
    m.sounds = StageConsoleRules.soundRows(recordsMacSound: true)
    m.showJoinCard = true
    m.shownQuestion = sampleQuestions[0]
    m.noteStamp = "12:48"
    m.notesSaved = 2
    // The crew's notes thread and private messages (made-up people).
    func sampleNote(_ text: String, by: NoteAuthor?, at: Int, minute: Int, take: Bool = true, reactions: [String: [NoteReactor]]? = nil) -> NoteLine {
        var n = ScreenroomNote(atMs: at, text: text, markedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(minute) * 60))
        n.by = by; n.timedFrom = take ? nil : "session"; n.crewId = by == nil ? nil : "n\(minute)"; n.reactions = reactions
        return NoteByline.line(for: n, live: true, timeZone: TimeZone(identifier: "UTC")!)
    }
    let ravi = NoteAuthor(id: "c1", name: "Ravi K", role: "operator"), zoya = NoteAuthor(id: "c2", name: "Zoya M", role: "moderator")
    m.noteLines = [
        sampleNote("Slide 4 text is cut off on the projector.", by: ravi, at: 252_000, minute: 3,
                   reactions: ["+1": [NoteReactor(id: "host", name: "Meera"), NoteReactor(id: "c2", name: "Zoya M")], "on-it": [NoteReactor(id: "c1", name: "Ravi K")]]),
        sampleNote("Good pace, keep going.", by: zoya, at: 300_000, minute: 4, take: false, reactions: ["important": [NoteReactor(id: "c1", name: "Ravi K")]]),
        sampleNote("Remember to mention the handout.", by: nil, at: 330_000, minute: 5),
    ]
    func message(_ seq: Int, from: String, to: String, _ text: String) -> CrewRules.Message {
        CrewRules.Message(seq: seq, id: "m\(seq)", from: .init(id: from, name: from == "host" ? "Meera" : (from == "c1" ? "Ravi K" : "Zoya M"), role: from == "host" ? "host" : (from == "c1" ? "operator" : "moderator")),
                          to: to, text: text, at: 1_700_000_000_000 + Int64(seq) * 60_000)
    }
    let all = [message(1, from: "c1", to: "host", "Projector is fine now."), message(2, from: "host", to: "c1", "Thanks, keep an eye on slide 4."),
               message(3, from: "c1", to: "host", "Will do. Can I switch to the wide layout at the break?"), message(4, from: "c2", to: "host", "Question 3 is a duplicate of question 1.")]
    let people = [CrewRules.Who(id: "c1", name: "Ravi K", role: "operator"), CrewRules.Who(id: "c2", name: "Zoya M", role: "moderator"), CrewRules.Who(id: "c3", name: "Asha P", role: "moderator")]
    m.messages = CrewMessagesState(rows: CrewMessagesRules.rows(messages: all, people: people, peopleKnown: true, readSeq: ["c1": 2]),
                                   messages: CrewMessagesRules.hostMessages(all), connected: true)
    return m
}

final class OffscreenWindow: NSWindow { override var canBecomeKey: Bool { true } }

/// The page as the window draws it: the system sidebar column on the left (a flat stand-in for its material), the toolbar
/// over the detail column (title, subtitle and the bar's controls), then the page on the window's own backdrop.
struct PageStandIn: View {
    let model: StageConsoleModel
    let program: ProgramPreviewFeed
    @State var draft: String
    var body: some View {
        HStack(spacing: 0) {
            StageConsoleSidebar(model: model)
                .frame(width: 300)
                .background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Greenroom").font(.system(size: 13, weight: .semibold))
                        Text(StageConsoleRules.subtitle(sessionName: model.sessionName, questionsOpen: model.sessionStarted))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16).frame(height: 52)
                StageConsoleContent(model: model, program: program, draft: $draft)
                StageConsoleBar(model: model)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(Brand.green)
    }
}

func render<V: View>(_ view: V, size: NSSize, dark: Bool, _ name: String) {
    let hosting = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
    hosting.sizingOptions = []
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = OffscreenWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    let want = NSAppearance(named: dark ? .darkAqua : .aqua)
    NSAppearance.current = want
    window.appearance = want
    window.contentView = hosting
    window.orderBack(nil)
    RunLoop.main.run(until: Date().addingTimeInterval(0.8))
    hosting.layoutSubtreeIfNeeded()
    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    want!.performAsCurrentDrawingAppearance { hosting.cacheDisplay(in: hosting.bounds, to: rep) }
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    window.orderOut(nil)
}

@MainActor func page(_ m: StageConsoleModel) -> PageStandIn {
    let feed = ProgramPreviewFeed()
    feed.image = picture()
    return PageStandIn(model: m, program: feed, draft: "")
}

/// STAGE_UI=1 (scripts/render/stage-ui.sh): only the left rail and the Questions card on their own, at real and stress widths.
@MainActor func focused() {
    var rail = baseModel()
    rail.hopPlace = .presenterLaptop; rail.phase = .waiting
    rail.presentation = StageConsoleRules.presentationTile(.waiting, isSource: true)
    var fresh = baseModel()
    fresh.questions = []; fresh.shownQuestion = nil
    for dark in [false, true] {
        let tag = dark ? "dark" : "light"
        for w in [280, 340, 230] {
            render(StageConsoleSidebar(model: rail).frame(width: CGFloat(w)).background(Color(nsColor: .underPageBackgroundColor)).tint(Brand.green),
                   size: NSSize(width: w, height: 1100), dark: dark, "rail-\(w)-\(tag)")
        }
        for (name, m) in [("empty", fresh), ("full", baseModel())] {
            for w in [380, 300, 240] {
                render(QuestionsCardView(model: m).padding(12).frame(width: CGFloat(w), height: 520, alignment: .top)
                        .background(Color(nsColor: .windowBackgroundColor)).tint(Brand.green),
                       size: NSSize(width: w, height: 520), dark: dark, "questions-\(name)-\(w)-\(tag)")
            }
        }
    }
}

MainActor.assumeIsolated {
    if ProcessInfo.processInfo.environment["STAGE_UI"] != nil { focused(); return }
    let size = NSSize(width: 1512, height: 945)
    for dark in [false, true] {
        let tag = dark ? "dark" : "light"
        // The session up with a take rolling, a question on the screen, a presenter knocking.
        var live = baseModel()
        live.knock = Knock(id: "k1", label: "Priya")
        render(page(live), size: size, dark: dark, "console-\(tag)-1512x945")
        // The Room screen card and the bar's room screen words, in each state (stage-hop H1 to H12).
        @MainActor func room(_ name: String, place: HopRules.Place, display: RoomScreenChoice.DisplayState, open: Bool = false, link: HopRules.Link = .off, knock: Bool = false) {
            var m = baseModel()
            m.hopPlace = place; m.roomDisplay = display; m.projectorWindowOpen = open; m.hopLink = link
            m.hopCode = "481903"
            if knock { m.hopKnock = Knock(id: "h1", label: "Room laptop", browser: "Chrome") }
            m.projector = RoomScreenChoice.bar(place: place, windowOpen: open, display: display, link: link, displayName: "DELL U2720Q")
            render(page(m), size: size, dark: dark, "room-screen-\(name)-\(tag)-1512x945")
        }
        room("laptop", place: .presenterLaptop, display: .none)
        // Hot switch (stage-webrtc S28): three presenters in the Screen row, Marcus on air; the knock card says which slot Allow takes.
        @MainActor func picker(_ name: String, onAir: Int, ownSlideOnAir: Bool = false, laptop: Bool = false) {
            var m = baseModel()
            let place: HopRules.Place = laptop ? .presenterLaptop : .thisMac
            m.hopPlace = place; m.roomDisplay = laptop ? .none : .ready; m.projectorWindowOpen = !laptop
            m.switchHint = HotSwitchRules.laptopHint(place: place, presenterCount: 3)
            m.projector = RoomScreenChoice.bar(place: place, windowOpen: !laptop, display: laptop ? .none : .ready, link: .off, displayName: "DELL U2720Q")
            let tiles = HotSwitchRules.tiles([.init(slot: 1, name: "Priya"), .init(slot: 2, name: "Marcus"), .init(slot: 3, name: "Lena")], onAir: onAir)
            m.slideCards = OwnSlideRules.cards([.init(id: "s1", name: "Intro", file: "s1.png")], onAir: ownSlideOnAir ? .init(id: "s1") : nil, presenters: tiles, presenterOnAir: onAir)
            m.presenterImages = [1: sampleScreen(tint: 0.0) ?? sampleScreen()!, 2: sampleScreen(tint: 0.25) ?? sampleScreen()!, 3: sampleScreen(tint: 0.5) ?? sampleScreen()!]
            m.knock = Knock(id: "k2", label: "Dev")
            m.knockAllowTitle = HotSwitchRules.allowTitle(place: .thisMac, occupied: [1, 2, 3])
            render(page(m), size: size, dark: dark, "screen-picker-\(name)-\(tag)-1512x945")
        }
        picker("marcus-on-air", onAir: 2)
        picker("priya-on-air", onAir: 1)
        picker("laptop-priya-on-air", onAir: 1, laptop: true)
        picker("own-slide-on-air", onAir: 1, ownSlideOnAir: true)
        room("thismac-on", place: .thisMac, display: .ready, open: true)
        room("thismac-off", place: .thisMac, display: .ready)
        room("thismac-nodisplay", place: .thisMac, display: .none)
        room("thismac-mirrored", place: .thisMac, display: .mirrored)
        room("hop-waiting", place: .hopDevice, display: .none, link: .waiting, knock: true)
        room("hop-live", place: .hopDevice, display: .none, link: .live)
        var votes = baseModel()
        votes.everyoneSees = true
        render(page(votes), size: size, dark: dark, "console-everyone-sees-\(tag)-1512x945")
        // The session up and nothing recording: Record button, questions waiting for the session to start.
        var idle = baseModel()
        idle.recording = false
        idle.notesBlock = NotesRules.startRecordingReason
        idle.sessionStarted = false
        idle.questions = []
        idle.shownQuestion = nil
        idle.showJoinCard = false
        idle.phase = .waiting
        idle.presentation = StageConsoleRules.presentationTile(.waiting, isSource: true)
        idle.levels = ["microphone": 0.1, "macSound": 0]
        render(page(idle), size: size, dark: dark, "console-not-recording-\(tag)-1512x945")
        // The Questions card (stage-questions Q1, Q4): votes on, the Answered pile, the add box with a reply open, notes folded with an Undo.
        render(page(votes), size: size, dark: dark, "questions-open-votes-\(tag)-1512x945")
        var answered = baseModel()
        answered.questionsStart.pile = .answered
        render(page(answered), size: size, dark: dark, "questions-answered-\(tag)-1512x945")
        var adding = baseModel()
        adding.questionsStart.adding = true
        adding.questionsStart.replyingTo = "7"
        adding.questionsStart.expanded = ["5"]
        render(page(adding), size: size, dark: dark, "questions-add-reply-\(tag)-1512x945")
        var folded = baseModel()
        folded.recording = false
        folded.notesBlock = NotesRules.startRecordingReason
        folded.moments.answered = [:]
        folded.questionsStart.undo = QuestionsCardRules.Undo(id: "2", until: Date().addingTimeInterval(3600))
        render(page(folded), size: size, dark: dark, "questions-notes-folded-\(tag)-1512x945")
        // The Messages panel (C9): the list with unread counts, then one thread.
        var inbox = baseModel()
        inbox.messagesStart = (true, nil)
        render(page(inbox), size: size, dark: dark, "console-messages-list-\(tag)-1512x945")
        var thread = baseModel()
        thread.messagesStart = (true, "c1")
        render(page(thread), size: size, dark: dark, "console-messages-thread-\(tag)-1512x945")
        // End session asked (the toolbar's two-step).
        var ending = baseModel()
        ending.endAsk = .init(kind: .endSession, title: StageSessionRules.endSessionWords(recording: true).title, keep: "Keep going", confirm: "End session", detail: "", startedAt: Date(), timeout: 6)
        render(page(ending), size: size, dark: dark, "console-end-asked-\(tag)-1512x945")
    }
}

/// A made-up presenter screen: a dark editor with a few coloured lines.
func sampleScreen(tint: CGFloat = 0) -> CGImage? {
    let w = 320, h = 180
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.setFillColor(CGColor(red: 0.06 + tint * 0.3, green: 0.09, blue: 0.16 + (0.5 - tint) * 0.2, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let lines: [(CGFloat, CGFloat, CGFloat, CGColor)] = [(28, 140, 70, CGColor(red: 0.47, green: 0.75, blue: 0, alpha: 1)), (40, 124, 110, CGColor(red: 0.49, green: 0.83, blue: 0.99, alpha: 1)),
                                                      (40, 108, 84, CGColor(red: 0.99, green: 0.9, blue: 0.54, alpha: 1)), (28, 92, 50, CGColor(red: 0.47, green: 0.75, blue: 0, alpha: 1)),
                                                      (40, 76, 130, CGColor(red: 0.49, green: 0.83, blue: 0.99, alpha: 1)), (40, 60, 96, CGColor(red: 0.98, green: 0.66, blue: 0.83, alpha: 1))]
    for (x, y, len, color) in lines { c.setFillColor(color); c.fill(CGRect(x: x, y: y, width: len, height: 6)) }
    return c.makeImage()
}
