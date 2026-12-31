// Worker B: the room's frame, picture and strip. The panel and bar are other workers', so plain stand-ins fill
// their places. Owned by worker B.
import CoreImage
import SwiftUI

struct StandIn: View {
    let label: String
    var body: some View {
        Text(label).font(.rooms(.small)).foregroundStyle(Brand.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .roomsPanel()
    }
}

MainActor.assumeIsolated {
    // Day 18, asked for by name: `rooms.sh B day18`.
    if ProcessInfo.processInfo.environment["ROOMS_STATES"] == "day18" { day18(); return }
    if ProcessInfo.processInfo.environment["ROOMS_STATES"] == "day19" { day19(); return }   // the audience screen
    if ProcessInfo.processInfo.environment["ROOMS_STATES"] == "day20" { day20(); return }   // room settings
    if ProcessInfo.processInfo.environment["ROOMS_STATES"] == "day22" { day22(); return }   // same as the room
    if ProcessInfo.processInfo.environment["ROOMS_STATES"] == "day23" { day23(); return }   // nobody twice
    // Not one of the sample states: drawn alone, first, as `run` stops at a name it does not know.
    if ProcessInfo.processInfo.environment["ROOMS_STATES"] == "recording-panel" {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        return recordingPanel()
    }
    RoomsRender.run(["room-on-your-own", "room-remote-people", "room-add-people", "room-hall-with-questions",
                     "room-recording", "room-just-stopped", "see-recording", "see-remote-people", "see-audience-screen",
                     "see-you", "room-everyone", "room-code-only", "displays-laptop-only", "trouble-camera-blocked", "trouble-no-account", "trouble-waiting", "trouble-no-internet",
                     "trouble-phone-dropped", "trouble-screen-mirrored", "trouble-disk-nearly-full"]) { store in
        guard let model = store.current else { return AnyView(Text("no room")) }
        return AnyView(RoomView(model: model, actions: store.actions,
                                picture: { SamplePicture(model: model) },
                                card: { StandIn(label: "Card") },
                                bar: { StandIn(label: "Controls").frame(width: 360, height: 64) }))
    }

    if (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").isEmpty { edgeLabel(); recordingPanel() }
}

/// "Recording this picture" on the red edge (controls): both sizes on one sheet, and paused.
@MainActor func edgeLabel() {
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    let store = SampleRoomStore(state: "room-recording")
    guard let model = store.current else { return }
    func room(_ model: RoomModel, _ size: CGSize) -> some View {
        RoomView(model: model, actions: store.actions,
                 picture: { SamplePicture(model: model) },
                 card: { StandIn(label: "Card") },
                 bar: { RoomControls(model: model, actions: store.actions) })
            .frame(width: size.width, height: size.height)
    }
    let both = AnyView(VStack(spacing: RoomsSpace.x6) {
        room(model, RoomsLayout.window)
        room(model, RoomsLayout.smallestWindow)
    })
    RoomsRender.write(both, size: CGSize(width: RoomsLayout.window.width,
                                         height: RoomsLayout.window.height + RoomsLayout.smallestWindow.height + RoomsSpace.x6),
                      dark: false, to: out.appendingPathComponent("extra-recording-label.png"))
    var paused = model
    paused.recording?.paused = true
    RoomsRender.write(AnyView(room(paused, RoomsLayout.smallestWindow)), size: RoomsLayout.smallestWindow, dark: false,
                      to: out.appendingPathComponent("extra-recording-label-paused.png"))
    var warned = model
    warned.problem = RoomProblem(kind: .batteryLow, text: "Battery at 9%. Plug in to keep recording.", button: "OK")
    RoomsRender.write(AnyView(room(warned, RoomsLayout.smallestWindow)), size: RoomsLayout.smallestWindow, dark: false,
                      to: out.appendingPathComponent("extra-recording-label-notice.png"))
}

/// A separate recording layout (controls, day 5): beside your view, popped out, and what More lists.
@MainActor func recordingPanel() {
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    let store = SampleRoomStore(state: "room-recording")
    guard var model = store.current else { return }
    let names = ["Maya", "Omar", "Li", "Ravi", "Lena", "Noor", "Sam", "Ana"]
    let tints: [RoomTint] = [.honey, .terracotta, .oat, .wheat, .sage]
    let people = names.enumerated().map {
        RoomRecordingView.Person(id: UInt32($0.offset + 1), name: $0.element, tint: tints[$0.offset % 5], onScreen: $0.offset < 6)
    }
    model.separate = RoomRecordingView(sentence: "Omar and Li are talking over Maya\u{2019}s screen", screen: true, people: people)
    func recorded(_ model: RoomModel) -> some View { SamplePicture(model: model) }
    let beside = RoomView(model: model, actions: store.actions,
                          picture: { recorded(model) },
                          card: { RoomRecordingPanel(model: model, actions: store.actions) { recorded(model) }.roomsPanel() },
                          bar: { RoomControls(model: model, actions: store.actions) })
        .frame(width: RoomsLayout.window.width, height: RoomsLayout.window.height)
    var poppedModel = model
    poppedModel.separate?.screen = false
    poppedModel.separate?.sentence = "Omar and Li are talking"
    let popped = RoomRecordingPanel(model: poppedModel, actions: store.actions, floating: true) { recorded(poppedModel) }
        .frame(width: RoomRecordingViewRules.windowSize.width, height: RoomRecordingViewRules.windowSize.height)
        .background(Brand.quiet)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    let small = RoomView(model: model, actions: store.actions,
                         picture: { recorded(model) },
                         card: { RoomRecordingPanel(model: model, actions: store.actions) { recorded(model) }.roomsPanel() },
                         bar: { RoomControls(model: model, actions: store.actions) })
        .frame(width: RoomsLayout.smallestWindow.width, height: RoomsLayout.smallestWindow.height)
    let size = CGSize(width: RoomsLayout.window.width + RoomRecordingViewRules.windowSize.width + 40,
                      height: RoomsLayout.window.height + RoomsLayout.smallestWindow.height + 40)
    RoomsRender.write(AnyView(VStack(alignment: .leading, spacing: 40) {
        HStack(alignment: .top, spacing: 40) { beside; popped }
        small
    }), size: size, dark: false, to: out.appendingPathComponent("extra-recording-panel.png"))
    // Your view is recorded: no layouts. And a layout is chosen, with one of the user's own beside the ready-made ones.
    var same = model
    same.separate = nil
    var mine = model
    var lesson = RoomOwnLayout(name: "Screen + chat", parts: [])
    _ = lesson.add(.screen); _ = lesson.add(.chat)
    mine.room.setup = mine.room.setup ?? RoomSetup()
    mine.room.setup?.ownLayouts = [lesson]
    for (name, model) in [("same", same), ("mine", mine)] {
        RoomsRender.write(AnyView(RoomRecordingPanel(model: model, actions: store.actions) { recorded(model) }.roomsPanel()
            .padding(20).background(Brand.surface)),
                          size: CGSize(width: 420, height: 720), dark: false, to: out.appendingPathComponent("extra-panel-\(name).png"))
    }
    // The menus' heights: rows with answers, segments with drawings, switches and a line.
    func segment(_ title: String, _ call: RoomCallCameras, _ on: Bool) -> RoomsSegments.Item {
        .init(title: title, isChosen: on, drawing: AnyView(RoomsCallDrawing(call: call)), action: {})
    }
    let choice = RoomsMenuRow.Choices { [RoomsMenuRow(title: "MacBook Pro", isChosen: true, action: {})] }
    var camera = RoomsMenuRow(title: "Camera", answer: "MacBook Pro", action: {}); camera.choices = choice
    var second = RoomsMenuRow(title: "Second camera", answer: "iPhone", action: {}); second.choices = choice
    var call = RoomsMenuRow(title: RoomCallCameras.heading, action: {})
    call.segments = [segment("Side by side", .sideBySide, true), segment("Corner", .corner, false), segment("First only", .firstOnly, false)]
    var behind = RoomsMenuRow(title: "Background", answer: "Blurred", action: {}); behind.choices = choice
    var questions = RoomsMenuRow(title: "Questions", action: {}); questions.isOn = true
    let more = [questions, RoomsMenuRow(title: "Recording layout", action: {}), RoomsMenuRow(title: "Audience screen", action: {}),
                RoomsMenuRow(title: "Room settings", startsGroup: true, action: {}), RoomsMenuRow(title: "Close room", action: {})]
    for (name, rows) in [("camera", [camera, second, call, behind]), ("more", more)] {
        RoomsMenus.shared.show(name: name, rows: rows, from: CGRect(x: 60, y: 380, width: 300, height: 40))
        RoomsRender.write(AnyView(Color.clear.frame(width: 420, height: 440).background(Brand.quiet).roomsMenuHost()),
                          size: CGSize(width: 420, height: 440), dark: false, to: out.appendingPathComponent("extra-menu-\(name).png"))
        RoomsMenus.shared.close()
    }
    // Popped out, narrow, with one other: the tiles go on below, and "Make your own" is plainly a button.
    var pair = poppedModel
    pair.separate?.screen = true
    pair.separate?.people = Array(people.prefix(1))
    let smallest = RoomRecordingViewRules.windowSmallest
    for (index, size) in [smallest, CGSize(width: smallest.width, height: smallest.height + 160)].enumerated() {
        RoomsRender.write(AnyView(RoomRecordingPanel(model: pair, actions: store.actions, floating: true) { recorded(pair) }
            .background(Brand.quiet).environment(\.roomsOnCard, true)), size: size, dark: false,
                          to: out.appendingPathComponent("extra-recording-panel-pair-\(index).png"))
    }
    // More with forty people: beside the picture, and in the panel's own narrow window.
    var crowd = model
    crowd.separate?.people = (1...40).map {
        let name = $0 == 2 ? "Venkatanarasimharaju Subrahmanyam Chandrasekharan Iyer" : "\(names[$0 % names.count]) \($0)"
        return RoomRecordingView.Person(id: UInt32($0), name: name, tint: tints[$0 % 5], onScreen: $0 < 7)
    }
    let panel = RoomRecordingPanel(model: crowd, actions: store.actions) { recorded(crowd) }
    for (index, size) in [CGSize(width: 380, height: 700), RoomRecordingViewRules.windowSmallest].enumerated() {
        RoomsRender.write(AnyView(panel.roomsPanel().padding(10).roomsMenuHost()), size: size, dark: false,
                          to: out.appendingPathComponent("extra-recording-panel-crowd-\(index).png"))
    }
}

/// One made-up room on one page.
@MainActor final class Day18Store: RoomStore {
    let rooms: [SavedRoom] = []
    let current: RoomModel?
    let page: RoomsPage
    var list: RoomsList
    let recordings: [RoomRecording]
    let watch: RoomWatch?
    var actions: RoomActions { RoomActions() }
    var roomRecordings: [RoomRecording] { [] }
    var send: RoomSend? { nil }
    var deleteQuestion: RoomDeleteQuestion? { nil }
    let layoutDoor = RoomLayoutDoor()
    func open(_ id: SavedRoom.ID) {}
    func close() {}

    init(_ model: RoomModel, page: RoomsPage) {
        let after = SampleRoomStore(state: "after-all-recordings")
        recordings = after.recordings
        after.actions.watch("r1")
        watch = after.watch
        list = after.list
        current = model
        self.page = page
    }
}

/// Day 18: the bar's warning, the take on other pages, "Saved" over a panel, what closing says, and the screen's
/// question under one, two and four lines in the smallest window.
@MainActor func day18() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    guard var base = SampleRoomStore(state: "room-remote-people").current else { return }
    base.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true)]
    func write(_ name: String, _ model: RoomModel, _ page: RoomsPage, _ size: CGSize) {
        // Scrolled to the end, where the door's card must be clear of the last control.
        RoomsRender.write(AnyView(RoomsScreen(store: Day18Store(model, page: page)).roomsMenuHost()
                                    .defaultScrollAnchor(.bottom)), size: size,
                          dark: false, to: out.appendingPathComponent("day18-\(name).png"))
    }
    let sizes = [("", RoomsLayout.window), ("-small", RoomsLayout.smallestWindow)]
    let full = RoomProblem(kind: .diskNearlyFull, text: RoomRecordingRules.nearlyFullWords(12),
                           button: "Free up space", second: "Later")

    var bar = base
    bar.knocks = [RoomKnock(id: "sam", name: "Sam", detail: "From your invite link")]
    bar.problem = RoomProblem(kind: .recordFailed, text: RoomRecordingRules.fullWords, button: "OK")
    write("bar-stopped-and-door", bar, .folded, RoomsLayout.window)

    for (suffix, size) in sizes {
        var rolling = base
        rolling.recording = RoomTake(seconds: 12)
        for (name, page) in [("recordings", RoomsPage.recordings), ("watch", .watch), ("settings", .settings)] {
            write("take-on-\(name)\(suffix)", rolling, page, size)
        }
        var warned = rolling
        warned.problem = full
        warned.chatPanel.unread = 2
        for (name, page) in [("recordings", RoomsPage.recordings), ("watch", .watch), ("settings", .settings)] {
            write("take-warned-on-\(name)\(suffix)", warned, page, size)
        }
        var stopped = base
        stopped.problem = RoomProblem(kind: .diskNearlyFull, text: RoomRecordingRules.fullWords, button: "OK")
        stopped.chatPanel.unread = 2
        for (name, page) in [("recordings", RoomsPage.recordings), ("watch", .watch), ("settings", .settings)] {
            write("take-stopped-on-\(name)\(suffix)", stopped, page, size)
        }
        var saved = base
        saved.justSaved = RoomSavedTake(seconds: 12, line: "Monday class, today 10:16", id: "x")
        saved.add = RoomAddState(panel: .choose)
        write("saved-over-panel\(suffix)", saved, .room, size)
        var closing = base
        closing.people.append(RoomPerson(id: "zoom:1", name: "Maya", tint: .wheat, place: "Guest", isRemote: true))
        closing.waitingQuestions = RoomSessionRules.waitingWords(3, go: true)
        closing.sheet = .close
        write("close-room\(suffix)", closing, .room, size)
    }

    var screen = base
    var audience = RoomAudience()
    audience.ask = DisplayAsk(id: "lg", name: "LG TV")
    screen.audience = audience
    let lines: [(Int, (inout RoomModel) -> Void)] = [
        (1, { $0.problem = full }),
        (2, { $0.problem = full; $0.slideShowOffer = true }),
        (4, { $0.problem = full; $0.slideShowOffer = true; $0.laptopAsking = "Maya"
              $0.toast = RoomToast(text: "Screen sharing stopped.", button: "OK") }),
    ]
    for (count, change) in lines {
        var model = screen
        change(&model)
        for (suffix, size) in sizes { write("screen-question-\(count)-lines\(suffix)", model, .room, size) }
    }
}

/// Day 19, the audience screen: each set of things, composed as the projector composes it (the video's places
/// filled by stand-ins), the chat's states, and the panel with each set of tiles.
@MainActor func day19() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    let context = CIContext()
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let full = CGSize(width: 1920, height: 1080)
    let names = ["You", "Maya", "Omar", "Nila"]
    let tints: [RoomTint] = [.sage, .honey, .terracotta, .wheat]
    let slide = RoomAudienceFeed.picture(of: SampleSlide().frame(width: 1600, height: 900), size: CGSize(width: 1600, height: 900))!
    let faces = tints.map { tint in
        RoomAudienceFeed.picture(of: ZStack {
            tint.color
            Circle().fill(Brand.paper.opacity(0.6)).frame(width: 260, height: 260)
        }.frame(width: 640, height: 480), size: CGSize(width: 640, height: 480))!
    }
    let chat = [("Maya", "Can you show the last slide?"), ("Omar", "Yes please"), ("Nila", "That helped, thank you")]
        .enumerated().map { RoomChatLine(id: "\($0.offset)", name: $0.element.0, text: $0.element.1) }
    let questions = [RoomQuestionLine(id: "1", text: "Can I join from a phone?", asker: "Ravi", votes: 14, isOnScreen: true),
                     RoomQuestionLine(id: "2", text: "Is each mic separate?", asker: "Sana", votes: 9)]

    func content(_ parts: Set<RoomAudiencePart>, chat lines: [RoomChatLine], page: CGSize = full) -> AudienceScreenContent {
        var c = AudienceScreenContent(parts: parts, roomName: "Office catch-up")
        c.page = page
        c.screenAspect = 16.0 / 9
        c.link = "https://example.com/ask/482913"; c.code = "482 913"; c.address = "example.com/ask"
        c.questions = questions
        c.chat = lines
        c.tints = Dictionary(uniqueKeysWithValues: zip(names, tints))
        let everyone = zip(names, tints).map { RoomPeopleScreenPerson(id: $0.0, name: $0.0, hasCamera: true, tint: $0.1) }
        if parts.contains(.people) {
            let beside = !parts.isDisjoint(with: [.sharedScreen, .recording])
            c.people = beside ? Array(everyone.prefix(AudienceScreenLayout.faces(parts))) : everyone
        }
        if let rect = c.places.chat {
            c.chat = AudienceText.rooms.newest(lines, in: AudienceText.rooms.chat(AudienceText.rooms.panel(rect), full: false))
        } else if c.places.page == .chat {
            c.chat = AudienceText.rooms.newest(lines, in: AudienceText.rooms.chat(AudienceText.rooms.full(page), full: true))
        }
        return c
    }
    /// What the projector is handed: the page, the live pictures' places, and the names over them.
    func handed(_ c: AudienceScreenContent) -> RoomAudienceFeed.Content {
        let places = c.places
        var slots: [RoomAudienceFeed.Slot] = []
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: c.page.height - r.maxY, width: r.width, height: r.height) }
        if let rect = places.screen { slots.append(.init(rect: flip(rect), source: .picture(slide))) }
        for (person, rect) in zip(c.people, places.people) {
            slots.append(.init(rect: flip(rect), source: .picture(faces[names.firstIndex(of: person.name) ?? 0])))
        }
        return RoomAudienceFeed.Content(key: "room",
                                        under: RoomAudienceFeed.picture(of: AudienceScreenView(content: c, layer: .under), size: c.page)!,
                                        slots: slots,
                                        over: places.people.isEmpty ? nil
                                            : RoomAudienceFeed.picture(of: AudienceScreenView(content: c, layer: .over), size: c.page)!,
                                        size: c.page)
    }
    func save(_ image: CIImage, _ name: String) {
        try? context.writePNGRepresentation(of: image, to: out.appendingPathComponent("day19-\(name).png"),
                                            format: .RGBA8, colorSpace: space)
    }
    func shoot(_ name: String, _ c: AudienceScreenContent) {
        save(RoomAudienceFeed.compose(handed(c), screen: nil, me: nil), name)
    }
    let sets: [(String, Set<RoomAudiencePart>)] = [
        ("screen-people", [.sharedScreen, .people]), ("screen-chat", [.sharedScreen, .chat]),
        ("people-chat", [.people, .chat]), ("screen-people-chat", [.sharedScreen, .people, .chat]),
        ("screen-chat-questions", [.sharedScreen, .chat, .questions]), ("people-questions", [.people, .questions]),
        ("all", [.sharedScreen, .people, .chat, .questions, .code]), ("screen-code", [.sharedScreen, .code]),
        ("chat-questions-code", [.chat, .questions, .code]), ("people", [.people]), ("code", [.code]), ("rest", []),
    ]
    for (name, parts) in sets { shoot("mix-\(name)", content(parts, chat: chat)) }
    shoot("mix-tall-all", content(sets[6].1, chat: chat, page: CGSize(width: 1080, height: 1920)))
    shoot("mix-4x3-all", content(sets[6].1, chat: chat, page: CGSize(width: 1440, height: 1080)))
    let many = (1...30).map { RoomChatLine(id: "\($0)", name: names[1 + $0 % 3], text: "Message number \($0), said in the room.") }
    for (name, lines) in [("none", [RoomChatLine]()), ("1", Array(many.prefix(1))), ("4", Array(many.prefix(4))), ("30", many)] {
        shoot("chat-\(name)", content([.chat], chat: lines))
    }
    shoot("chat-beside", content([.sharedScreen, .chat], chat: many))
    // People, then Chat, faded as the projector fades it: nothing of People is left.
    let feed = RoomAudienceFeed()
    for turn in 0..<8 {
        let c = handed(content(turn % 2 == 0 ? [.people] : [.chat], chat: chat))
        let composed = RoomAudienceFeed.compose(c, screen: nil, me: nil)
        _ = feed.faded(composed, key: "\(turn % 2)", at: Double(turn) * 10)
        if turn == 7 { save(feed.faded(composed, key: "\(turn % 2)", at: Double(turn) * 10 + 1), "chat-after-people") }
    }
    // What one frame costs: compose and render, the busiest set.
    let busy = handed(content([.sharedScreen, .people, .chat], chat: chat))
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(full.width), Int(full.height), kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &buffer)
    for (name, frame) in [("share alone", handed(content([.sharedScreen], chat: []))), ("share, a face and chat", busy)] {
        var times: [Double] = []
        for _ in 0..<60 {
            let start = ProcessInfo.processInfo.systemUptime
            context.render(RoomAudienceFeed.compose(frame, screen: nil, me: nil), to: buffer!,
                           bounds: CGRect(origin: .zero, size: full), colorSpace: space)
            times.append(ProcessInfo.processInfo.systemUptime - start)
        }
        print(String(format: "cost %@: %.1f ms a frame (median of 60)", name, times.sorted()[30] * 1000))
    }

    // The panel.
    AudiencePanel.livePreview = nil
    guard let base = SampleRoomStore(state: "room-remote-people").current else { return }
    let tiles: [(String, [RoomAudiencePart], Set<RoomAudiencePart>)] = [
        ("nothing", [], []), ("camera", [.people], [.people]), ("share", [.sharedScreen], [.sharedScreen]),
        ("share-chat", [.sharedScreen, .chat], [.sharedScreen, .chat]),
        ("all", RoomAudiencePart.allCases, [.sharedScreen, .people, .chat]),
    ]
    for (name, offered, lit) in tiles {
        var audience = RoomAudience()
        audience.isCardOpen = true
        audience.isOn = true
        audience.displays = [RoomAudienceDisplay(id: "lg", name: "LG TV")]
        audience.displayID = "lg"
        audience.offered = offered
        audience.lit = lit
        var model = base
        model.knocks = []
        model.waiting = []
        model.audience = audience
        for (suffix, size) in [("", RoomsLayout.window), ("-small", RoomsLayout.smallestWindow)] {
            RoomsRender.write(AnyView(RoomsScreen(store: Day18Store(model, page: .room)).roomsMenuHost()), size: size,
                              dark: false, to: out.appendingPathComponent("day19-panel-\(name)\(suffix).png"))
        }
    }
}

@MainActor func day22() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    guard var model = SampleRoomStore(state: "room-remote-people").current else { return }
    model.knocks = []
    model.waiting = []
    AudiencePanel.livePreview = nil
    // The tiles by the app\u{2019}s own rule, for what is in the room.
    func audience(_ wanted: Set<RoomAudiencePart>, _ facts: RoomAudienceFacts) -> RoomAudience {
        let there = RoomAudienceRules.there(facts)
        var a = RoomAudience(displays: [RoomAudienceDisplay(id: "lg", name: "LG UltraFine")])
        a.lit = RoomAudienceRules.shown(wanted, there)
        (a.offered, a.waiting) = RoomAudienceRules.tiles(wanted, there, RoomAudienceNow(), separate: facts.separateRecording)
        a.displayID = "lg"
        a.isCardOpen = true; a.isOn = true
        return a
    }
    let off = "Questions are off."
    let plain = RoomAudienceFacts(roomPicture: true, people: true, askReason: off)
    let full = RoomAudienceFacts(roomPicture: true, sharing: true, separateRecording: true, people: true, chat: true,
                                 questionsOn: true, questionWaits: true)
    var laptop = audience([.room, .chat], RoomAudienceFacts(roomPicture: true, people: true, chat: true, askReason: off))
    laptop.isOn = false
    laptop.laptop = RoomLaptopPanel(rows: [RoomLaptopPanel.Row(slot: 0, title: "Maya\u{2019}s laptop", detail: "Plugged in there", selected: true)],
                                    live: "Maya")
    var setup = RoomSetup()
    setup.screens = [ScreenAnswer(identity: ScreenIdentity(uuid: "tv", name: "LG TV"), show: .audience(layout: RoomAudienceLayout.room.word))]
    setup.uses = RoomScreenUses(audience: true)
    var both = setup
    both.separateRecording = true
    both.audience.wanted = [.room, .chat]
    for (suffix, size) in [("", RoomsLayout.window), ("-small", RoomsLayout.smallestWindow)] {
        for (name, a) in [("panel-plain", audience([.room], plain)), ("panel-chosen", audience([.room, .chat], plain)),
                          ("panel-everything", audience([.room, .chat], full)), ("panel-laptop", laptop),
                          ("panel-off", { var a = audience([.room], plain); a.isOn = false; return a }())] {
            var shown = model
            shown.audience = a
            RoomsRender.write(AnyView(RoomsScreen(store: Day18Store(shown, page: .room)).roomsMenuHost()), size: size,
                              dark: false, to: out.appendingPathComponent("day22-\(name)\(suffix).png"))
        }
        let width: CGFloat = suffix.isEmpty ? RoomsLayout.panelMax : 320
        let views = HStack(alignment: .top, spacing: 20) {
            ForEach(Array([setup, both].enumerated()), id: \.0) { _, one in
                RoomSettingsView(page: RoomSetupPage(room: {
                    var room = model.room
                    room.setup = one
                    return room
                }()), actions: RoomActions(), part: .audience, onClose: {})
                    .frame(width: width, height: size.height)
            }
        }
        .padding(20)
        .roomsGround()
        RoomsRender.write(AnyView(views), size: CGSize(width: width * 2 + 60, height: size.height + 40), dark: false,
                          to: out.appendingPathComponent("day22-settings\(suffix).png"))
    }
}

@MainActor func day23() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    guard var model = SampleRoomStore(state: "room-remote-people").current else { return }
    model.knocks = []
    model.waiting = []
    AudiencePanel.livePreview = nil
    // Each picture is one more press on the one before, by the app\u{2019}s own rules.
    let there = RoomAudienceRules.there(RoomAudienceFacts(roomPicture: true, sharing: true, people: true, askReason: "off"))
    var show = RoomAudienceShow(), now = RoomAudienceNow()
    var setup = RoomSetup()
    setup.uses = RoomScreenUses(audience: true)
    for (name, part) in [("1-room", nil), ("2-pressed-people", RoomAudiencePart.people), ("3-pressed-shared", .sharedScreen),
                         ("4-pressed-room", .room)] as [(String, RoomAudiencePart?)] {
        if let part {
            RoomAudienceRules.press(part, &show, &now, there: there)
            RoomSetupRules.press(part, &setup)
        }
        var audience = RoomAudience(displays: [RoomAudienceDisplay(id: "lg", name: "LG UltraFine")])
        audience.lit = RoomAudienceRules.shown(show.wanted, there, now)
        (audience.offered, audience.waiting) = RoomAudienceRules.tiles(show.wanted, there, now, separate: false)
        audience.displayID = "lg"
        audience.isCardOpen = true; audience.isOn = true
        var shown = model
        shown.audience = audience
        for (suffix, size) in [("", RoomsLayout.window), ("-small", RoomsLayout.smallestWindow)] {
            RoomsRender.write(AnyView(RoomsScreen(store: Day18Store(shown, page: .room)).roomsMenuHost()), size: size,
                              dark: false, to: out.appendingPathComponent("day23-panel-\(name)\(suffix).png"))
        }
        var room = model.room
        room.setup = setup
        RoomsRender.write(AnyView(RoomSettingsView(page: RoomSetupPage(room: room), actions: RoomActions(), part: .audience,
                                                   onClose: {})
                              .frame(width: RoomsLayout.panelMax, height: 640).padding(20).roomsGround()),
                          size: CGSize(width: RoomsLayout.panelMax + 40, height: 680), dark: false,
                          to: out.appendingPathComponent("day23-settings-\(name).png"))
    }
}

@MainActor func day20() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    guard var model = SampleRoomStore(state: "room-remote-people").current else { return }
    model.knocks = []
    model.waiting = []
    var setup = RoomSetup()
    setup.uses = RoomScreenUses(audience: true, second: true, pieces: [.everyone, .recording, .chat])
    setup.audience.wanted = [.sharedScreen, .chat]
    setup.separateRecording = true
    setup.recordingLayout = .activeSpeaker
    setup.screens = [ScreenAnswer(identity: ScreenIdentity(uuid: "tv", name: "LG TV"), show: .audience(layout: RoomAudienceLayout.room.word)),
                     ScreenAnswer(identity: ScreenIdentity(uuid: "d", name: "Dell"), show: .mine(SecondPiece.first, own: nil))]
    model.room.name = "Monday review"
    model.room.setup = setup
    var page = RoomSetupPage(room: model.room)
    page.cameras = [RoomDeviceChoice(id: "a", name: "MacBook Pro Camera", isChosen: false),
                    RoomDeviceChoice(id: "b", name: "Studio Display Camera", isChosen: false)]
    page.mics = [RoomDeviceChoice(id: "m", name: "MacBook Pro Microphone", isChosen: false)]
    model.setupPage = page

    func sheet(_ name: String, _ size: CGSize, _ pages: [RoomSetupPage]) {
        let parts: [RoomSetupPart] = [.main, .audience, .second, .recording, .you]
        let views = HStack(alignment: .top, spacing: 20) {
            ForEach(Array(zip(parts.indices, parts)), id: \.0) { i, part in
                RoomSettingsView(page: pages[min(i, pages.count - 1)], actions: RoomActions(), part: part, onClose: {})
                    .frame(width: size.width, height: size.height)
            }
        }
        .padding(20)
        .roomsGround()
        RoomsRender.write(AnyView(views), size: CGSize(width: size.width * 5 + 120, height: size.height + 40), dark: false,
                          to: out.appendingPathComponent("day20-\(name).png"))
    }
    sheet("pages", CGSize(width: RoomsLayout.panelMax, height: 940), [model.settingsPage])
    sheet("pages-small", CGSize(width: 320, height: 500), [model.settingsPage])
    var untold = model
    untold.setupPage?.room.setup = RoomSetup()
    untold.room.setup = RoomSetup()
    sheet("pages-untold", CGSize(width: RoomsLayout.panelMax, height: 940), [untold.settingsPage])

    for (suffix, size) in [("", RoomsLayout.window), ("-small", RoomsLayout.smallestWindow)] {
        RoomsRender.write(AnyView(RoomsScreen(store: Day18Store(model, page: .roomSettings)).roomsMenuHost()), size: size,
                          dark: false, to: out.appendingPathComponent("day20-in-room\(suffix).png"))
        let store = Day18Store(model, page: .rooms)
        store.list = SampleRoomStore(state: "rooms").list
        store.list.settingsOf = page
        RoomsRender.write(AnyView(RoomsScreen(store: store).roomsMenuHost()), size: size, dark: false,
                          to: out.appendingPathComponent("day20-over-list\(suffix).png"))
    }
    // The notice when a screen came on by itself, and the card after Stop.
    var noticed = model
    noticed.toast = RoomToast(text: "Audience screen is on LG UltraFine 27 inch.", button: "Turn off", second: "Swap")
    var saved = model
    saved.justSaved = RoomSavedTake(seconds: 734, line: "Monday review, today 10:16, 12:14", id: "r1")
    var broken = saved
    broken.justSaved?.problem = .damaged
    for (suffix, size) in [("", RoomsLayout.window), ("-small", RoomsLayout.smallestWindow)] {
        for (name, shown) in [("notice", noticed), ("saved", saved), ("saved-damaged", broken)] {
            RoomsRender.write(AnyView(RoomsScreen(store: Day18Store(shown, page: .room)).roomsMenuHost()), size: size,
                              dark: false, to: out.appendingPathComponent("day20-\(name)\(suffix).png"))
        }
    }
}
