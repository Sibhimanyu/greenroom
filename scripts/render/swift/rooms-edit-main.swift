// The editor's states with made-up words and sound, in the mockups' order (sheet3 and sheet4).
import SwiftUI

@MainActor private func sample() -> RoomEditState {
    var s = RoomEditState()
    s.name = "Monday class"
    s.duration = 2900
    s.kept = 2510
    s.playhead = 860
    s.shown = 724
    s.canUndo = true
    s.canSendPart = true
    s.soundRead = true
    s.startsAt = 140
    s.endsAt = 2890
    s.bars = (0..<150).map { i in
        (58...66).contains(i) ? 0.04 : Float(0.2 + 0.75 * abs(sin(Double(i) * 1.7) * sin(Double(i) / 9)))
    }
    s.removed = [0...140, 1150...1310]
    var t = 141.0
    var words: [RoomEditWord] = []
    func say(_ who: String, _ line: String, pause: Double = 0.4) {
        for word in line.split(separator: " ") {
            words.append(RoomEditWord(text: String(word), start: t, end: t + 0.35, speaker: who))
            t += 0.4
        }
        t += pause
    }
    say("Sibhimanyu", "Okay, is this on? Can you hear me? Right.", pause: 1)
    let gone = t
    say("Sibhimanyu", "Good morning everyone. Today Maya is here to talk about um, attention, and how a room feels.", pause: 1)
    say("Maya", "Thank you. I want to start with the hardest hour of the day.", pause: 6)
    let asked = t - 0.2
    say("Maya", "Honestly, I stop talking. I tried louder slides and they made it worse, and then the projector broke, which was a whole story. People wake up when it is their turn to do something. So I give them two minutes and a question.")
    s.words = words
    s.removed = [0...gone - 0.2, words.first { $0.text == "um," }.map { $0.start - 0.05...$0.end + 0.05 } ?? 0...0, 1150...1310]
    s.questions = [RoomEditQuestion(at: asked, name: "Priya", text: "How do you keep a class awake after lunch?")]
    s.changes = [
        RoomEditRow(id: UUID(), title: "Start removed", detail: "2:37"),
        RoomEditRow(id: UUID(), title: "14 quiet parts removed", detail: "2:38"),
        RoomEditRow(id: UUID(), title: "31 ums and repeats removed", detail: "1:15"),
        RoomEditRow(id: UUID(), title: "Only Maya in the picture", detail: "14:02 to 14:31"),
        RoomEditRow(id: UUID(), title: "Something hidden", detail: "22:10 to 22:18"),
    ]
    return s
}

@MainActor private func picked(_ s: inout RoomEditState) {
    let first = s.words.firstIndex { $0.text == "I" && $0.speaker == "Maya" && $0.start > 165 + 5 } ?? 0
    let start = s.words.indices.first { s.words[$0].text == "tried" }.map { $0 - 1 } ?? first
    let end = s.words.firstIndex { $0.text == "story." } ?? start
    s.pickedWords = start...end
    s.picked = 1480...1810
    s.playhead = 1480
}

private let cast = RoomEditCast(hasYou: true, hasScreen: true, hasShare: false,
                                people: [.init(id: 7, name: "Maya")], hasVoices: true)

@MainActor private func state(_ name: String) -> RoomEditState {
    var s = sample()
    switch name {
    case "editpick": picked(&s)
    case "tidy":
        let found = [
            RoomEditRules.Found(kind: .before, title: "Before you started", detail: "\u{201C}Okay, is this on?\u{201D}", ranges: [0...42]),
            RoomEditRules.Found(kind: .after, title: "After you finished", detail: "Nobody speaking", ranges: [2785...2900]),
            RoomEditRules.Found(kind: .quiet, title: "Long quiet parts", detail: "14 places over 3 seconds", ranges: [200...358]),
            RoomEditRules.Found(kind: .ums, title: "Ums and repeats", detail: "31 words", ranges: [400...475]),
        ]
        s.card = .tidy(RoomEditTidy(found: found, ticked: Set(found.map(\.kind)), after: 2120))
    case "editpic":
        picked(&s)
        s.card = .picture(RoomEditPictureCard(line: "From 14:02 to 14:31. The same choices as in the room.", cast: cast,
                                              offered: RoomPictureChoice.offered(cast), chosen: .just(7), wholeRecording: false))
        s.people = [RoomEditBox(who: "person.7", x: 0, y: 0, width: 1, height: 1)]
    case "editpic-none":
        s.card = .picture(RoomEditPictureCard(line: "The whole recording. The same choices as in the room.", cast: RoomEditCast(),
                                              offered: [], chosen: nil, wholeRecording: true,
                                              unavailable: "This recording kept only the finished picture, so the picture can\u{2019}t be changed."))
    case "addthing":
        s.marks = [RoomEditMark(id: UUID(), isText: false, text: "", rect: RoomEditRect(x: 0.35, y: 0.4, width: 0.3, height: 0.16))]
        s.playheadOnMark = true
    case "covered":
        // The picture changed under a hidden area, on a recording whose link people already have; redo has something.
        s.covered = RoomEditCovered(mark: UUID(), at: 1330, picture: "screen")
        s.earlierShown = true
        s.canRedo = true
    case "cantread":
        // The longer of the two sentences, with the way out under it.
        s.problem = "This recording's edit was made by a newer Greenroom or is damaged. Update Greenroom and open it again."
        s.canStartAgain = true
        s.canSendPart = false
    case "changes-old":
        s.card = .changes
        s.changes = [
            RoomEditRow(id: RoomEditState.oldRow, title: "Changes made in the old editor",
                        detail: "Taking it back shows what was cut or blurred there."),
            RoomEditRow(id: RoomEditState.hiddenRow, title: "Hidden in the old editor",
                        detail: "Taking it back shows 2 messages and 1 reaction again."),
            RoomEditRow(id: UUID(), title: "Start removed", detail: "2:37"),
        ]
        s.problem = RoomEditState.hiddenStaysLine
    case "addtext": s.card = .text("Attention")
    case "changes": s.card = .changes
    case "clip":
        picked(&s)
        s.sendPart = RoomEditSendPart(seconds: 29, name: "Maya on loud slides", words: true, tall: false)
    case "wordsfailed": s.wordsState = .failed("The words could not be written. Try again. The recording added could not be read.")
    case "stopadding": s.asksStopAdding = true
    case "writing": s.words = []; s.wordsState = .writing; s.changes = []; s.canUndo = false; s.removed = []; s.startsAt = 0; s.endsAt = s.duration
    case "nowords": s.words = []; s.wordsState = .none("No speech was found in this recording.")
    case "askwords": s.words = []; s.wordsState = .ask
    default: break
    }
    return s
}

/// Two hours of made-up words (150 a minute), for timing the page. Nothing is written.
@MainActor private func long(_ count: Int) -> RoomEditState {
    var s = sample()
    s.duration = Double(count) * 0.4 + 600
    s.words = (0..<count).map { i in
        let t = Double(i) * 0.4 + Double(i / 40) * 1.6
        return RoomEditWord(text: i % 11 == 10 ? "attention." : "word", start: t, end: t + 0.35, speaker: i / 400 % 2 == 0 ? "Maya" : "Sibhimanyu")
    }
    s.removed = [40...55, 900...940]
    return s
}

/// The app's toast is a window of its own: a render shows none.
enum ToastController { static func show(_ title: String, detail: String) {} }

private final class Holder: ObservableObject { @Published var state = RoomEditState() }

private struct Held: View {
    @ObservedObject var holder: Holder
    var body: some View { RoomEditPage(state: holder.state, actions: RoomEditActions(), picture: AnyView(Color.black)) }
}

@MainActor private func measure(_ count: Int) {
    let holder = Holder()
    holder.state = long(count)
    let size = RoomsLayout.window
    func timed(_ work: () -> Void) -> Double {
        let start = Date()
        work()
        return Date().timeIntervalSince(start) * 1000
    }
    var host: NSHostingView<AnyView>!
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    func settle() {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date())
        host.layoutSubtreeIfNeeded()
    }
    let first = timed {
        host = NSHostingView(rootView: AnyView(Held(holder: holder).frame(width: size.width, height: size.height).roomsBase()))
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        settle()
    }
    print("measure \(count) words: first layout \(Int(first)) ms")
    fflush(stdout)
    let ticks = 20
    let all = timed {
        for i in 1...ticks {
            holder.state.playhead = 860 + Double(i) / 10
            settle()
        }
    }
    print("measure \(count) words: one playhead step \(String(format: "%.1f", all / Double(ticks))) ms")
    fflush(stdout)
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    let asked = (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").split(separator: " ").map(String.init)
    let all = ["edit", "editpick", "tidy", "editpic", "editpic-none", "addthing", "covered", "addtext", "changes", "clip", "writing",
               "nowords", "askwords", "wordsfailed", "stopadding", "cantread", "changes-old", "watch2"]
    for name in asked.isEmpty ? all : asked {
        if name.hasPrefix("measure") { measure(Int(name.dropFirst(7)) ?? 18_000); continue }
        if name == "watch2" {
            // Watch of an edited recording. The file is made up and never opens: the picture stays dark.
            let door = RoomsEditorDoor.shared
            door.page = { _, _, _, _ in AnyView(EmptyView()) }
            door.isEdited = { _ in true }
            door.item = { _ in try await Task.sleep(nanoseconds: 60_000_000_000); throw CancellationError() }
            let store = SampleRoomStore(state: "after-all-recordings")
            store.actions.watch("r1")
            guard var watch = store.watch else { continue }
            watch.file = URL(fileURLWithPath: "/nonexistent/made-up.mp4")
            for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
                let file = name + (size == RoomsLayout.window ? "" : "-small") + ".png"
                RoomsRender.write(AnyView(RoomWatchPage(watch: watch, actions: store.actions)), size: size, dark: false,
                                  to: out.appendingPathComponent(file))
            }
            continue
        }
        let picture = AnyView(HStack(spacing: 0) { RoomsPhotoFill(index: 3); RoomsPhotoFill(index: 2) })
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let file = name + (size == RoomsLayout.window ? "" : "-small") + ".png"
            RoomsRender.write(AnyView(RoomEditPage(state: state(name), actions: RoomEditActions(), picture: picture)),
                              size: size, dark: false, to: out.appendingPathComponent(file))
        }
    }
}
