// Chat (step 20 C) on made-up messages: the card, the chat's own window, the pill and the bar.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let asked = (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").split(separator: " ").map(String.init)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let store = SampleRoomStore(state: "room-chat")
    guard let base = store.current else { return }
    var actions = store.actions

    func said(_ id: String, _ name: String, _ text: String, _ minute: Int, mine: Bool = false, to: String? = nil,
              quiet: Bool = false, quote: String? = nil, file: RoomChatFile? = nil) -> RoomChatLine {
        var line = RoomChatLine(id: id, name: mine ? "You" : name, text: text)
        line.at = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 10, minute: minute))
        line.mine = mine
        line.privateWith = to
        line.partner = to.map { $0 == "Omar" ? "zoom:1" : "crew:" + $0 }
        line.toEveryone = to == nil
        line.quiet = quiet
        if quiet { line.name = "Greenroom Rooms" }
        line.quote = quote
        line.file = file
        line.canReply = !quiet
        return line
    }
    let talk = [
        said("1", "Nila", "Can you see my slides?", 2),
        said("2", "Nila", "https://example.com/slides", 2),
        said("3", "", "Yes, all good.", 3, mine: true, quote: "Nila: Can you see my slides?"),
        said("4", "", "Ask a question: https://example.com/ask", 4, mine: true, quiet: true),
        said("5", "Omar", "\u{1F44D}", 5),
        said("6", "Omar", "Could you send me the notes after?", 6, to: "Omar"),
        said("7", "", "Of course.", 7, mine: true, to: "Omar"),
    ]
    let files = [
        said("f1", "Nila", "", 8, file: RoomChatFile(name: "Field trip photos and notes.pdf", size: "2.4 MB", state: .offered)),
        said("f2", "Omar", "", 9, file: RoomChatFile(name: "diagram.png", size: "310 KB", state: .saved(out))),
        said("f3", "", "", 10, mine: true, file: RoomChatFile(name: "handout.pdf", size: "1 MB", state: .busy(percent: 40))),
    ]

    func model(_ lines: [RoomChatLine], _ change: (inout RoomModel) -> Void = { _ in }) -> RoomModel {
        var m = base
        m.chat = lines
        m.chatPanel = RoomChatPanel(people: [RoomChatPerson(id: "zoom:1", name: "Omar", role: "Participant")], sendsFiles: true)
        change(&m)
        return m
    }

    @MainActor func write(_ name: String, _ size: CGSize, _ view: AnyView) {
        guard asked.isEmpty || asked.contains(name) else { return }
        RoomsRender.write(view, size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }

    @MainActor func card(_ m: RoomModel) -> AnyView {
        AnyView(PeoplePanel(model: m, actions: actions).padding(8).background(Brand.ground).roomsBase())
    }
    let window = RoomChatPlacement.size
    let side = CGSize(width: 376, height: 640)

    // The conversations (day 27): everyone; private with a moderator; unread in two others; ten people; somebody
    // who left; a private one not written in yet. Wide and narrow.
    let priya = RoomChatPerson(id: "crew:Priya", name: "Priya Nair", role: "Moderator")
    let ravi = RoomChatPerson(id: "crew:Ravi", name: "Ravi", role: "Operator")
    let omar = RoomChatPerson(id: "zoom:1", name: "Omar", role: "Participant")
    let privately = [
        said("p1", "Priya Nair", "Two questions are waiting.", 8, to: "Priya"),
        said("p2", "", "Put the first one up after this slide.", 9, mine: true, to: "Priya"),
        said("p3", "Priya Nair", "Will do.", 9, to: "Priya"),
    ]
    func chats(_ to: RoomChatPerson?, _ others: [(RoomChatPerson, Int)], people: [RoomChatPerson]) -> RoomModel {
        model(talk + privately) {
            $0.chatPanel = RoomChatPanel(to: to, people: people,
                                         conversations: others.map { RoomChatConversation(person: $0.0, unread: $0.1) },
                                         sendsFiles: true)
        }
    }
    let everybody = [priya, ravi, omar]
    // A presenter (day 27): as `RoomPresenterChat` hands it over, one conversation for the team.
    let maya = RoomChatPerson(id: "present:Maya", name: "Maya", role: "Presenter", shared: true)
    let team = [("t1", "You", "Five minutes left."), ("t2", "Priya Nair (Moderator)", "Two questions are waiting for you."),
                ("t3", "Maya", "Thanks. I will take them after this slide.")].enumerated().map { n, it in
        var line = said("present:Maya:" + it.0, it.1, it.2, 20 + n, mine: n == 0)
        line.name = it.1
        line.partner = maya.id
        line.toEveryone = false
        line.canReply = false
        line.team = true
        return line
    }
    let ten = ["Anika", "Bala", "Chitra", "Dev", "Esha", "Farid", "Gita", "Hari", "Ila", "Jai"].map {
        RoomChatPerson(id: "crew:" + $0, name: $0, role: "Moderator")
    }
    let cases: [(String, RoomModel)] = [
        ("conv-everyone", chats(nil, [(priya, 0), (omar, 0)], people: everybody)),
        ("conv-private", chats(priya, [(priya, 0), (omar, 0)], people: everybody)),
        ("conv-unread", chats(nil, [(priya, 2), (omar, 1)], people: everybody)),
        ("conv-ten", chats(ten[8], ten.enumerated().map { ($0.element, $0.offset == 2 ? 3 : 0) }, people: ten)),
        ("conv-left", chats(priya, [(priya, 0), (omar, 0)], people: [ravi, omar])),
        ("conv-empty", chats(ravi, [(ravi, 0), (priya, 0)], people: everybody)),
    ]
    let presenter = model(talk + team) {
        $0.chatPanel = RoomChatPanel(to: maya, people: [maya] + everybody,
                                     conversations: [maya, priya].map { RoomChatConversation(person: $0, unread: 0) })
    }
    write("conv-presenter-window", window, AnyView(ChatWindowPage(model: presenter, actions: actions).roomsBase()))
    write("conv-presenter-card", side, card(presenter))
    for (suffix, size, cardSize) in [("", window, side), ("-narrow", RoomChatPlacement.smallest, CGSize(width: 320, height: 480))] {
        for (name, m) in cases {
            write(name + "-window" + suffix, size, AnyView(ChatWindowPage(model: m, actions: actions).roomsBase()))
            write(name + "-card" + suffix, cardSize, card(m))
        }
    }

    // Pictures and videos (day 28): came, coming, going, not sent, to be fetched, gone, and waiting over the box.
    func drawn(_ w: Int, _ h: Int, _ hue: CGFloat) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(NSColor(hue: hue, saturation: 0.45, brightness: 0.85, alpha: 1).cgColor)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(NSColor.white.cgColor)
        c.fillEllipse(in: CGRect(x: w / 3, y: h / 3, width: w / 3, height: h / 3))
        return c.makeImage()!
    }
    func media(_ kind: RoomChatMediaKind, _ w: Int, _ h: Int, _ state: RoomChatFile.State, gone: Bool = false) -> RoomChatFile {
        var file = RoomChatFile(name: kind == .video ? "clip.mp4" : "photo.jpg", size: "2.4 MB", state: state)
        file.media = RoomChatMedia(id: UUID().uuidString, name: file.name, kind: kind, type: "", bytes: 2_400_000,
                                   width: w, height: h, seconds: kind == .video ? 42 : nil)
        if !gone {
            file.data = Data([0])
            file.poster = drawn(w, h, kind == .video ? 0.6 : 0.1)
        }
        return file
    }
    let pictures: [(String, [RoomChatLine])] = [
        ("media-came", [said("m1", "Nila", "The board", 8, file: media(.picture, 800, 500, .sent)),
                        said("m2", "Nila", "", 8, file: media(.video, 600, 900, .sent))]),
        ("media-going", [said("m3", "", "", 9, mine: true, file: media(.picture, 800, 600, .busy(percent: 40))),
                         said("m4", "", "", 9, mine: true, to: "Omar", file: media(.picture, 900, 600, .failed("Not sent")))]),
        ("media-fetch", [said("m5", "Omar", "", 10, file: media(.video, 640, 360, .offered, gone: false)),
                         said("m6", "Omar", "", 10, file: media(.picture, 640, 480, .busy(percent: 70), gone: true))]),
        ("media-gone", [said("m7", "Omar", "", 11, to: "Omar", file: media(.picture, 640, 480, .failed(RoomChatMediaRules.goneWords), gone: true)),
                        said("m8", "Nila", "", 11, file: media(.picture, 640, 480, .saved(out)))]),
    ]
    for (name, lines) in pictures {
        write(name, window, AnyView(ChatWindowPage(model: model(lines), actions: actions).roomsBase()))
        write(name + "-card", side, card(model(lines)))
    }
    write("media-waiting", side, card(model(talk) {
        let draft = RoomChatDraft()
        draft.files = [RoomChatPending(name: "photo.jpg", kind: .picture, bytes: 1, poster: drawn(200, 200, 0.3)),
                       RoomChatPending(name: "clip.mp4", kind: .video, bytes: 1, poster: drawn(300, 200, 0.55)),
                       RoomChatPending(name: "notes.pdf", kind: .file, bytes: 1)]
        $0.chatPanel.draft = draft
    }))

    // Day 30: what the audience screen shows, said once; the dots and their menu; a line taken off; the screen off.
    let four = [said("h1", "", "hi", 1, mine: true), said("h2", "Priya Nair", "Hello, can everyone hear me?", 2),
                said("h3", "", "Hello", 3, mine: true), said("h4", "Priya Nair", "Starting in a minute.", 4)]
        .map { line in var line = line; line.partner = nil; return line }
    func onScreen(_ on: Bool, removed: Set<String> = []) -> RoomModel {
        model(four) {
            var audience = RoomAudience()
            audience.isOn = on
            audience.chatShown = true
            audience.chatLines = four.filter { !removed.contains($0.id) }
            audience.chatRemoved = removed
            $0.audience = audience
        }
    }
    func page(_ m: RoomModel, pointed: String? = nil) -> AnyView {
        AnyView(ChatWindowPage(model: m, actions: actions).environment(\.roomsOnGlass, true)
            .environment(\.roomChatPointed, pointed).roomsMenuHost().roomsBase())
    }
    for (suffix, size) in [("", window), ("-narrow", RoomChatPlacement.smallest)] {
        write("d30-on" + suffix, size, page(onScreen(true)))
        write("d30-taken-off" + suffix, size, page(onScreen(true, removed: ["h3"])))
    }
    write("d30-screen-off", window, page(onScreen(false, removed: ["h3"])))
    for (name, id, words, y) in [("d30-menu", "h2", RoomChatLineButton.takeOff, 0.0), ("d30-menu-back", "h3", .putBack, 1.0)] {
        guard asked.isEmpty || asked.contains(name) else { continue }
        let at = (ProcessInfo.processInfo.environment["MENU_AT_\(Int(y))"] ?? "300,300").split(separator: ",").compactMap { Double($0) }
        RoomsMenus.shared.show(name: "More for this message",
                               rows: [RoomsMenuRow(title: words.words(four[0]), icon: words.icon)],
                               from: CGRect(x: at[0], y: at[1], width: 28, height: 28))
        write(name, window, page(onScreen(true, removed: id == "h3" ? ["h3"] : []), pointed: id))
        RoomsMenus.shared.close()
    }

    // Day 30: replies, with what they answer inside them.
    let long = "Could you go back to the slide with the three ways of asking, and say which one you would start with on Monday?"
    let asked2 = said("r1", "Priya Nair", "Can you see my slides?", 2)
    let mineSaid = said("r3", "", "We start at ten.", 3, mine: true)
    let photo = said("r6", "Omar", "", 6, file: media(.picture, 800, 500, .sent))
    func reply(_ id: String, _ name: String, _ text: String, _ minute: Int, to: RoomChatLine, mine: Bool = false,
               quote: String) -> RoomChatLine {
        var line = said(id, name, text, minute, mine: mine, quote: quote)
        line.answersID = to.id
        return line
    }
    let replies = [
        asked2,
        reply("r2", "Omar", "Me too, all of them.", 2, to: asked2, quote: "Priya Nair: Can you see my slides?"),
        mineSaid,
        reply("r4", "", "Yes, all good.", 4, to: asked2, mine: true, quote: "Priya Nair: Can you see my slides?"),
        reply("r5", "Priya Nair", "Great, thanks.", 5, to: mineSaid, quote: "You: We start at ten."),
    ]
    let more = [
        said("r8", "Priya Nair", long, 7),
        reply("r9", "", "The second.", 8, to: asked2, mine: true, quote: "Priya Nair: " + String(long.prefix(90)) + "\u{2026}"),
        photo,
        reply("r7", "", "Lovely.", 9, to: photo, mine: true, quote: "Omar: Picture"),
        reply("r10", "Nila", "\u{1F44D}", 10, to: mineSaid, quote: "You: We start at ten."),
    ]
    func writing(_ lines: [RoomChatLine]) -> RoomModel {
        model(lines) {
            $0.chatPanel.replyingTo = RoomChatReply(id: "r1", name: "Priya Nair", snippet: "Can you see my slides?")
            let draft = RoomChatDraft()
            draft.text = "I can, yes"
            $0.chatPanel.draft = draft
        }
    }
    write("d30r-replies", window, page(model(replies)))
    write("d30r-replies-card", side, card(model(replies)))
    write("d30r-long-and-picture", CGSize(width: window.width, height: 780), page(model(more)))
    write("d30r-writing-window", window, page(writing([asked2, mineSaid])))
    write("d30r-writing-card", side, card(writing([asked2, mineSaid])))

    var onScreenLines = [asked2, replies[3], replies[4]]
    onScreenLines[1].name = "You"
    var content = AudienceScreenContent(parts: [.chat], questionTakesPage: false, roomName: "Design class")
    content.page = CGSize(width: 1920, height: 1080)
    content.chat = onScreenLines
    write("d30r-audience", content.page, AnyView(AudienceScreenView(content: content, layer: .under).roomsBase()))
    if asked.isEmpty || asked.contains("d30r-own-layout") {
        let art = RoomPanelArt.chat([
            RoomPanelLine(id: "1", name: "Priya Nair", text: "Can you see my slides?", tint: .honey),
            RoomPanelLine(id: "2", name: "Host", text: "Yes, all good.", tint: .sage,
                          quote: "Priya Nair: Can you see my slides?", quoteTint: .honey),
            RoomPanelLine(id: "3", name: "Priya Nair", text: "Great, thanks.", tint: .honey,
                          quote: "Host: " + long, quoteTint: .sage),
        ], size: CGSize(width: 760, height: 700))!
        try? NSBitmapImageRep(cgImage: art).representation(using: .png, properties: [:])!
            .write(to: out.appendingPathComponent("d30r-own-layout.png"))
    }

    write("chat-card", side, card(model(talk)))
    write("chat-card-empty", side, card(model([])))
    write("chat-card-out", side, card(model(talk) { $0.chatPanel.isOut = true }))
    write("chat-card-private-refused", side, card(model(talk) {
        $0.chatPanel.to = RoomChatPerson(id: "zoom:1", name: "Omar", role: "Participant")
        $0.chatPanel.replyingTo = RoomChatReply(id: "6", name: "Omar", snippet: "Could you send me the notes after?")
        $0.chatPanel.problem = RoomChatRules.refusedWords("Omar")
    }))
    write("chat-window", window, AnyView(ChatWindowPage(model: model(talk), actions: actions).roomsBase()))
    write("chat-window-files", window, AnyView(ChatWindowPage(model: model(files), actions: actions).roomsBase()))
    // Lines from guests that can be made questions: two that look like one, one that does not, one already there.
    let asks = [("a1", "Nila", "Can you see my slides?"), ("a2", "Omar", "Lovely, thank you"),
                ("a3", "Nila", "how do I get the notes"), ("a4", "Omar", "Is this recorded?")].enumerated().map { n, it in
        var line = said(it.0, it.1, it.2, 11 + n)
        line.canAsk = it.0 != "a4"
        line.inQuestions = it.0 == "a4"
        return line
    }
    // Alone: no guests, what was written stays in the chat.
    func alone(_ lines: [RoomChatLine], _ panel: RoomChatPanel = RoomChatPanel()) -> RoomModel {
        model(lines) {
            $0.people = $0.people.filter { !$0.isRemote }
            $0.chatPanel = panel
        }
    }
    let own = [said("o1", "", "We start at ten.", 1, mine: true), said("o2", "", "The notes are on the screen.", 2, mine: true)]
    for (suffix, size, cardSize) in [("", window, side), ("-small", RoomChatPlacement.smallest, CGSize(width: 320, height: 420))] {
        write("chat-window-asks" + suffix, size, AnyView(ChatWindowPage(model: model(asks), actions: actions).roomsBase()))
        write("chat-card-asks" + suffix, cardSize, card(model(asks)))
        write("chat-window-alone" + suffix, size, AnyView(ChatWindowPage(model: alone(own), actions: actions).roomsBase()))
        write("chat-window-people" + suffix, size, AnyView(ChatWindowPage(model: model(talk), actions: actions).roomsBase()))
    }
    write("chat-window-alone-left", window, AnyView(ChatWindowPage(model: alone(own, RoomChatPanel(
        to: RoomChatPerson(id: "zoom:1", name: "Omar", role: "Participant"), problem: RoomChatRules.refusedWords("Omar"))),
        actions: actions).roomsBase()))
    write("chat-pill", CGSize(width: 440, height: 120), AnyView(VStack(spacing: 12) {
        RoomChatPill(panel: RoomChatPanel(unread: 1, preview: "Nila: Can you see my slides?"), open: {})
        RoomChatPill(panel: RoomChatPanel(unread: 3), open: {})
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Brand.ground).roomsBase()))
    write("chat-bar", CGSize(width: 720, height: 220), AnyView(
        SharingBar(model: model(talk) {
            $0.chatPanel.unread = 1
            $0.chatPanel.preview = "Nila: Can you see my slides?"
        }, actions: actions, picture: SamplePicture(model: base))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(8).roomsBase()))
}
