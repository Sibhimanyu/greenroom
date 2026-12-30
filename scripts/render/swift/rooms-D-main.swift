// Worker D: the bar, folded bar, More menu and sheets, where the window puts them. Owned by worker D.
import SwiftUI

MainActor.assumeIsolated {
    // Day 19: a panel in a window of its own, and the room behind it.
    if ProcessInfo.processInfo.environment["ROOMS_STATES"] == "day19b" { return poppedOut() }
    if ProcessInfo.processInfo.environment["ROOMS_STATES"] == "day21" { return board() }
    RoomsRender.run(["room-on-your-own", "room-recording", "room-hall-with-questions", "room-remote-people",
                     "room-folded", "displays-you-share-your-screen", "room-close-sheet", "room-more-menu", "room-more-menu-on-a-call"]) { store in
        guard let model = store.current else { return AnyView(Text("no room")) }
        if store.page == .folded {
            return AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
        }
        return AnyView(VStack(spacing: 0) {
            RoomTitleBar(model: model, actions: store.actions)
            Spacer(minLength: 0)
            RoomControls(model: model, actions: store.actions)
                .padding(.bottom, 42)
        }
        .overlay { RoomOverlays(model: model, actions: store.actions) })
    }

    if (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").isEmpty { extras() }
}

@MainActor func extras() {
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    func draw(_ name: String, state: String, menu: RoomBarControl? = nil, change: (inout RoomModel) -> Void = { _ in }) {
        let store = SampleRoomStore(state: state)
        guard var model = store.current else { return }
        change(&model)
        let view = AnyView(VStack(spacing: 0) {
            Spacer(minLength: 0)
            RoomControls(model: model, actions: store.actions, startMenu: menu)
                .padding(.bottom, 42)
        }
        .overlay { RoomOverlays(model: model, actions: store.actions) })
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let small = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(view, size: size, dark: false, to: out.appendingPathComponent("extra-" + name + small + ".png"))
        }
    }
    for recording in [false, true] {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        guard var model = store.current else { break }
        if !recording { model.recording = nil }
        RoomShareWatch.sayRefused(&model)
        let view = AnyView(ZStack(alignment: .bottom) {
            SampleSlide()
            SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
        })
        RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                          to: out.appendingPathComponent("extra-share-refused\(recording ? "-recording" : "").png"))
    }
    // Day 1: frost while sharing. A render can't blur, so what is behind stays sharp under the same sand.
    do {
        let store = SampleRoomStore(state: "open-a-few-rooms")
        let view = AnyView(ZStack {
            SampleSlide()
            VStack(alignment: .leading, spacing: RoomsSpace.x4) {
                RoundedRectangle(cornerRadius: RoomsCorner.panel).fill(Brand.green).frame(width: 420, height: 260)
                RoundedRectangle(cornerRadius: RoomsCorner.panel).fill(Brand.honey).frame(width: 640, height: 200)
            }
            RoomsFrost.sand
            RoomsScreen(store: store).environment(\.roomsFrostable, true)
        })
        RoomsRender.write(view, size: RoomsLayout.window, dark: false, to: out.appendingPathComponent("extra-day1-frost.png"))
    }
    // Day 2: the pen on the bar, and the bar as drawing tools (the frost itself shows only in a real window).
    for (name, tool, recording) in [("pen-button", RoomDrawTool?.none, false), ("drawing-bar", .pen, false),
                                    ("drawing-bar-recording", nil, true)] {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        guard var model = store.current else { break }
        model.iAmSharing = true
        model.canDraw = true
        model.recording = recording ? RoomTake(seconds: 4210) : nil
        if name != "pen-button" {
            let colors = [("Red", 1.0, 0.29, 0.31), ("Yellow", 1.0, 0.8, 0.15), ("Green", 0.2, 0.82, 0.4),
                          ("Blue", 0.29, 0.56, 1.0), ("White", 1, 1, 1), ("Black", 0.07, 0.09, 0.14)]
            model.drawing = RoomDrawing(tool: tool, colors: colors.map { RoomDrawColor(name: $0.0, red: $0.1, green: $0.2, blue: $0.3) },
                                        color: 0, hasMarks: tool != nil)
        }
        let view = AnyView(ZStack(alignment: .bottom) {
            SampleSlide()
            SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
        })
        RoomsRender.write(view, size: RoomsLayout.smallestWindow, dark: false, to: out.appendingPathComponent("extra-\(name).png"))
    }
    // A low battery while recording: the bar's card.
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        if var model = store.current {
            model.problem = RoomProblem(kind: .batteryLow, text: "Battery at 9%. Plug in to keep recording.", button: "OK")
            let view = AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
            RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                              to: out.appendingPathComponent("extra-battery.png"))
        }
    }
    // The slide show offer (controls): the bar's card and the room's line.
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        if var model = store.current {
            model.slideShowOffer = true
            let view = AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
            RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                              to: out.appendingPathComponent("extra-slide-show-bar.png"))
        }
        RoomsRender.write(AnyView(SlideShowOffer(actions: store.actions)), size: RoomsLayout.smallestWindow, dark: false,
                          to: out.appendingPathComponent("extra-slide-show-room.png"))
    }
    // A laptop shares while you do: asked once, in the bar and in the room.
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        if var model = store.current {
            model.laptopAsking = "Maya"
            let view = AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
            RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                              to: out.appendingPathComponent("extra-laptop-asks-bar.png"))
        }
        RoomsRender.write(AnyView(LaptopOffer(name: "Maya", actions: store.actions)), size: RoomsLayout.smallestWindow, dark: false,
                          to: out.appendingPathComponent("extra-laptop-asks-room.png"))
    }
    // A laptop that was in the picture is gone (day 18): one line, which goes by itself.
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        if var model = store.current {
            model.toast = RoomToast(text: "Maya\u{2019}s screen is no longer shown or recorded.", button: "OK")
            let view = AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
            RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                              to: out.appendingPathComponent("extra-laptop-gone-bar.png"))
        }
    }
    // The audience screen: this Mac\u{2019}s, or a presenter\u{2019}s laptop (day 13).
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        AudiencePanel.livePreview = { AnyView(SampleSlide()) }
        func row(_ slot: Int?, _ title: String, _ detail: String, _ selected: Bool = false, chrome: Bool = false) -> RoomLaptopPanel.Row {
            RoomLaptopPanel.Row(slot: slot, title: title, detail: detail, selected: selected, needsChrome: chrome)
        }
        let maya = "Maya\u{2019}s laptop"
        func panel(_ name: String, _ laptop: RoomLaptopPanel, size: CGSize = CGSize(width: 380, height: 860)) {
            guard var model = store.current else { return }
            var audience = RoomAudience()
            audience.isOn = true
            audience.isCardOpen = true
            audience.displays = [RoomAudienceDisplay(id: "1", name: "LG TV")]
            audience.displayID = "1"
            audience.laptop = laptop
            model.audience = audience
            RoomsRender.write(AnyView(AudiencePanel(model: model, actions: store.actions)), size: size, dark: false,
                              to: out.appendingPathComponent("extra-screen-\(name).png"))
        }
        panel("choose", RoomLaptopPanel(rows: [row(nil, "My Mac", "LG TV, showing now", true),
                                               row(1, maya, "A second screen is plugged in there")]))
        panel("waiting", RoomLaptopPanel(rows: [row(nil, "My Mac", "Plug it in here to switch back"),
                                                row(1, maya, "Waiting for Maya to press the button", true)], waiting: "Maya"))
        panel("live", RoomLaptopPanel(rows: [row(nil, "My Mac", "Plug it in here to switch back"),
                                             row(1, maya, "Showing now", true)], live: "Maya"))
        panel("came-off", RoomLaptopPanel(rows: [row(nil, "My Mac", "Switch back to LG TV"),
                                                 row(1, maya, "The cable came out", true)], lost: "It came off \(maya)."))
        panel("needs-chrome", RoomLaptopPanel(rows: [row(nil, "My Mac", "LG TV, showing now", true),
                                                     row(1, maya, "Needs Chrome or Edge", chrome: true),
                                                     row(2, "Sam\u{2019}s laptop", "Plug it in there")]))
        AudiencePanel.livePreview = nil
        if var model = store.current {
            model.cableAsking = "Maya"
            let view = AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
            RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                              to: out.appendingPathComponent("extra-screen-asks-bar.png"))
        }
        RoomsRender.write(AnyView(CableOffer(name: "Maya", actions: store.actions)), size: RoomsLayout.smallestWindow, dark: false,
                          to: out.appendingPathComponent("extra-screen-asks-room.png"))
    }
    // "Same as recording" (day 16): the seven tiles, and the page it makes.
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        // Stands in for the engine\u{2019}s recorded picture.
        let recorded = { AnyView(Text("The recorded picture").font(.rooms(.body, .semibold)).foregroundStyle(Brand.onAct)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Brand.deep)) }
        AudiencePanel.livePreview = recorded
        func panel(_ name: String, lit: Set<RoomAudiencePart>, offered: [RoomAudiencePart]) {
            guard var model = store.current else { return }
            var audience = RoomAudience()
            audience.isOn = true
            audience.isCardOpen = true
            audience.displays = [RoomAudienceDisplay(id: "1", name: "LG TV")]
            audience.displayID = "1"
            audience.lit = lit
            audience.offered = offered
            model.audience = audience
            RoomsRender.write(AnyView(AudiencePanel(model: model, actions: store.actions)),
                              size: CGSize(width: 320, height: 860), dark: false,
                              to: out.appendingPathComponent("extra-same-\(name).png"))
        }
        panel("tiles", lit: [.recording], offered: RoomAudiencePart.allCases)
        panel("tiles-no-questions", lit: [.sharedScreen], offered: [.sharedScreen, .recording, .people, .chat, .code])
        AudiencePanel.livePreview = nil
        for (name, panels, main) in [("page", false, RoomAudiencePart.recording), ("page-beside", true, .recording),
                                     ("shared-beside", true, .sharedScreen)] {
            var content = AudienceScreenContent()
            content.parts = panels ? [main, .questions, .chat] : [main]
            content.screenAspect = 16.0 / 9
            content.questions = store.current?.questions ?? []
            content.chat = [RoomChatLine(id: "1", name: "Nila", text: "Sound is clear here."),
                            RoomChatLine(id: "2", name: "Omar", text: "Can you make the text bigger?")]
            content.page = CGSize(width: 1920, height: 1200)
            let place = content.places.screen ?? .zero
            RoomsRender.write(AnyView(ZStack(alignment: .topLeading) {
                AudienceScreenView(content: content, layer: .under)
                // What the engine puts there: the recorded picture.
                Text(main == .recording ? "The recorded picture" : "The shared screen").font(AudienceScreenView.font(72, 600)).foregroundStyle(Brand.onAct)
                    .frame(width: place.width, height: place.height).background(Brand.deep)
                    .offset(x: place.minX, y: place.minY)
            }), size: content.page, dark: false, to: out.appendingPathComponent("extra-same-\(name).png"))
        }
    }
    // The call has not confirmed the mute (controls): the button, then the line.
    draw("turning-off", state: "room-on-your-own") { $0.micOn = false; $0.micTurningOff = true }
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        if var model = store.current {
            model.micOn = false
            model.micTurningOff = true
            model.problem = RoomProblem(kind: .stillHeard, text: "Guests may still hear you.", button: "Try again")
            let view = AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
            RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                              to: out.appendingPathComponent("extra-still-heard-bar.png"))
        }
    }
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        if var model = store.current {
            model.problem = RoomProblem(kind: .recordFailed, text: "Recording didn\u{2019}t start.", button: "Try again", second: "OK")
            let view = AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
            RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                              to: out.appendingPathComponent("extra-record-failed-bar.png"))
        }
    }
    // Several at the door (controls): the bar, the room's card, another page's card.
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        if var model = store.current {
            let names = ["Asha", "Omar", "Mei", "Jonah", "Priya", "Luis"]
            model.knocks = names.map { RoomKnock(id: $0, name: $0, detail: "Waiting to come in") }
            let view = AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
            RoomsRender.write(view, size: RoomsLayout.window, dark: false, to: out.appendingPathComponent("extra-let-all-bar.png"))
            RoomsRender.write(AnyView(PeoplePanel(model: model, actions: store.actions).frame(width: 340, height: 640)),
                              size: RoomsLayout.smallestWindow, dark: false, to: out.appendingPathComponent("extra-let-all-card.png"))
            // The same side panel with one at the door, beside the list: both are honey from top to bottom.
            var alone = model
            alone.knocks = [model.knocks[0]]
            RoomsRender.write(AnyView(HStack(spacing: RoomsSpace.x6) {
                PeoplePanel(model: alone, actions: store.actions).frame(width: 340)
                PeoplePanel(model: model, actions: store.actions).frame(width: 340)
            }.frame(height: 600)), size: RoomsLayout.window, dark: false, to: out.appendingPathComponent("extra-let-all-beside-one.png"))
            let forty = (1...40).map { RoomKnock(id: "g\($0)", name: "Guest \($0)", detail: "") }
            RoomsRender.write(AnyView(VStack(spacing: RoomsSpace.x6) {
                DoorNotice(knock: model.knocks[0], actions: store.actions, several: model.knocks)
                DoorNotice(knock: forty[0], actions: store.actions, several: forty)
                DoorList(knocks: forty, letIn: { _ in }, notNow: { _ in }, letAll: { _ in }, startsOpen: true).frame(width: 340)
            }), size: RoomsLayout.window, dark: false, to: out.appendingPathComponent("extra-let-all-forty.png"))
        }
    }
    // A guest's sound stopped arriving (controls).
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        if var model = store.current {
            model.problem = RoomProblem(kind: .guestStopped, text: "Omar\u{2019}s sound has stopped.", button: "")
            let view = AnyView(ZStack(alignment: .bottom) {
                SampleSlide()
                SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
            })
            RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                              to: out.appendingPathComponent("extra-guest-stopped-bar.png"))
        }
    }
    // Day 4, part C: the bar with its button, and the small G.
    do {
        let store = SampleRoomStore(state: "displays-you-share-your-screen")
        if var model = store.current {
            model.recording = RoomTake(seconds: 312)
            model.knocks = []
            model.micOn = true
            func g(_ words: String, _ change: (inout RoomModel) -> Void) -> AnyView {
                var m = model
                m.recording = nil
                change(&m)
                return AnyView(VStack(spacing: RoomsSpace.x2) {
                    RoomBarSmall(shows: RoomBarG(m), open: {})
                    Text(words).font(.rooms(.small))
                })
            }
            let knocks = [RoomKnock(id: "a", name: "Noor", detail: ""), RoomKnock(id: "b", name: "Ravi", detail: "")]
            var drawing = model
            drawing.canDraw = true
            drawing.iAmSharing = true
            drawing.drawing = RoomDrawing(tool: .pen, colors: [RoomDrawColor(name: "Red", red: 0.8, green: 0.2, blue: 0.2)],
                                          color: 0, hasMarks: true)
            var full = model
            full.canDraw = true
            full.iAmSharing = true
            let states = [g("Normal") { _ in }, g("Recording") { $0.recording = RoomTake(seconds: 312) },
                          g("Paused") { $0.recording = RoomTake(seconds: 312, paused: true) },
                          g("Someone waiting") { $0.knocks = knocks },
                          g("Mic off") { $0.micOn = false },
                          g("Needs you") { $0.problem = RoomProblem(kind: .batteryLow, text: "Battery.", button: "OK") },
                          g("Drawing") { $0.drawing = drawing.drawing },
                          g("Everything") {
                              $0.recording = RoomTake(seconds: 4210); $0.knocks = knocks; $0.micOn = false
                              $0.drawing = drawing.drawing
                          }]
            let view = AnyView(VStack(spacing: RoomsSpace.x8) {
                SharingBar(model: full, actions: store.actions, picture: SamplePicture(model: full), setSmall: { _ in })
                SharingBar(model: drawing, actions: store.actions, picture: SamplePicture(model: drawing), setSmall: { _ in })
                HStack(alignment: .top, spacing: RoomsSpace.x8) { ForEach(states.indices, id: \.self) { states[$0] } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SampleSlide()))
            RoomsRender.write(view, size: RoomsLayout.window, dark: false,
                              to: out.appendingPathComponent("extra-day4-small-g.png"))
        }
    }
    draw("mic-menu", state: "room-on-your-own", menu: .mic)
    draw("camera-menu", state: "room-on-your-own", menu: .camera)
    draw("record-menu", state: "room-recording", menu: .record)
    draw("countdown", state: "room-on-your-own") { $0.countdown = 3 }
    draw("busy-paused-off", state: "room-recording") {
        $0.isBusy = "Saving the last recording."; $0.recording?.paused = true; $0.micOn = false; $0.cameraOn = false
    }
    draw("widest", state: "room-hall-with-questions") { $0.recording = RoomTake(seconds: 4210); $0.iAmSharing = true }
    draw("stop-sheet", state: "room-recording") {
        $0.sheet = .stopRecording(title: "Stop recording?", text: "What you have recorded so far is saved.")
    }
}

/// The room after a pop out, pressed as a person would leave it: its side panel open, then popped out.
// The room's whiteboard, with a drawn stand-in for the engine's canvas.
@MainActor func board() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    RoomBoard.live = { _ in
        AnyView(Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            var line = Path()
            line.move(to: CGPoint(x: size.width * 0.1, y: size.height * 0.6))
            line.addCurve(to: CGPoint(x: size.width * 0.9, y: size.height * 0.4),
                          control1: CGPoint(x: size.width * 0.35, y: size.height * 0.1),
                          control2: CGPoint(x: size.width * 0.6, y: size.height * 0.9))
            context.stroke(line, with: .color(.red), lineWidth: max(2, size.width / 220))
        })
    }
    func draw(_ name: String, _ change: (inout RoomModel) -> Void) {
        let store = SampleRoomStore(state: "room-remote-people")
        guard var model = store.current else { return }
        model.knocks = []
        model.iAmSharing = true
        model.hides.insert(.fold)
        model.sharedKind = .whiteboard
        model.canDraw = true
        model.drawing = RoomDrawing(tool: .pen, colors: [("Red", 1.0, 0.29, 0.31), ("Yellow", 1, 0.8, 0.15), ("Green", 0.2, 0.82, 0.4),
                                                        ("Blue", 0.29, 0.56, 1), ("Black", 0.07, 0.09, 0.14)]
            .map { RoomDrawColor(name: $0.0, red: $0.1, green: $0.2, blue: $0.3) }, color: 0, hasMarks: true)
        change(&model)
        let shown = PoppedStore(inner: store, current: model)
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let small = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(AnyView(RoomsScreen(store: shown).roomsMenuHost()), size: size, dark: false,
                              to: out.appendingPathComponent("board-" + name + small + ".png"))
        }
    }
    draw("up") { _ in }
    // The room around what the program really drew (`RoomBoardPictureTests`), the board at its own place.
    for people in [2, 5] {
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/tmp/day21-stage/board-program-\(people)")
        guard let program = NSImage(contentsOf: base.appendingPathExtension("png")),
              let said = try? String(contentsOf: base.appendingPathExtension("box"), encoding: .utf8) else { continue }
        let n = said.split(separator: " ").compactMap { Double($0) }
        let box = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
        let store = SampleRoomStore(state: "room-remote-people")
        guard var model = store.current else { continue }
        model.knocks = []; model.iAmSharing = true; model.sharedKind = .whiteboard; model.canDraw = true
        model.hides.insert(.fold)
        model.drawing = RoomDrawing(tool: .pen, colors: [("Red", 1.0, 0.29, 0.31), ("Yellow", 1, 0.8, 0.15), ("Green", 0.2, 0.82, 0.4),
                                                        ("Blue", 0.29, 0.56, 1), ("Black", 0.07, 0.09, 0.14)]
            .map { RoomDrawColor(name: $0.0, red: $0.1, green: $0.2, blue: $0.3) }, color: 0, hasMarks: true)
        let stroke = RoomBoard.live
        RoomBoard.live = { _ in
            AnyView(GeometryReader { area in
                let place = RoomBoardPlace.frame(box: box, alone: false, in: area.size)
                stroke?(false).frame(width: place.width, height: place.height)
                    .clipShape(RoundedRectangle(cornerRadius: area.size.width * 32 / 1920, style: .continuous))
                    .position(x: place.midX, y: place.midY)
            })
        }
        let shown = PoppedStore(inner: store, current: model)
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let small = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(AnyView(RoomsScreen(store: shown, picture: { _ in AnyView(Image(nsImage: program).resizable()) }).roomsMenuHost()),
                              size: size, dark: false, to: out.appendingPathComponent("board-\(people)-people" + small + ".png"))
        }
        RoomBoard.live = stroke
    }
    draw("people") { $0.cardOpen = true }
    draw("chat") { $0.cardOpen = true; $0.tab = .chat }
    draw("recording") { $0.recording = RoomTake(seconds: 312); $0.recordingCardOpen = true }
}

@MainActor func poppedOut() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    func draw(_ name: String, _ change: (inout RoomModel) -> Void) {
        let store = SampleRoomStore(state: "room-remote-people")
        guard var model = store.current else { return }
        model.knocks = []
        change(&model)
        let shown = PoppedStore(inner: store, current: model)
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let small = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(AnyView(RoomsScreen(store: shown).roomsMenuHost()), size: size, dark: false,
                              to: out.appendingPathComponent("out-" + name + small + ".png"))
        }
    }
    // The audience screen's window, at the height it asks for.
    func window(_ name: String, width: CGFloat, smallest: CGSize, page: (RoomModel, RoomActions) -> AnyView,
                change: (inout RoomModel) -> Void) {
        let store = SampleRoomStore(state: "room-remote-people")
        guard var model = store.current else { return }
        change(&model)
        var height: CGFloat = 620
        let framed = AnyView(page(model, store.actions).roomsBase().background(Brand.quiet))
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 900)
        // Three turns of what the window does: draw, hear how far off it is, follow.
        for _ in 0..<3 {
            var short: CGFloat = 0
            let host = NSHostingView(rootView: AnyView(framed.environment(\.roomsFitWindow) { short = $0 }))
            let tried = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless],
                                 backing: .buffered, defer: false)
            host.sizingOptions = []
            tried.contentView = host
            host.frame = NSRect(x: 0, y: 0, width: width, height: height)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            height = RoomChatPlacement.fitted(CGRect(x: 0, y: 0, width: width, height: height), height: height + short,
                                              screen: screen, smallest: smallest).height
        }
        print("window \(name): \(Int(height))")
        RoomsRender.write(framed, size: CGSize(width: width, height: height), dark: false,
                          to: out.appendingPathComponent("window-" + name + ".png"))
    }
    func screenOn(_ on: Bool) -> (inout RoomModel) -> Void {
        { model in
            var audience = RoomAudience(displays: [RoomAudienceDisplay(id: "lg", name: "LG TV")])
            audience.displayID = "lg"
            audience.isOn = on
            if on { audience.offered = RoomAudiencePart.allCases; audience.questionIsUp = true }
            model.audience = audience
        }
    }
    for on in [true, false] {
        window("audience-" + (on ? "on" : "off"), width: 368, smallest: CGSize(width: 320, height: 240),
               page: { AnyView(RoomPanelWindowPage(panel: .audience, model: $0, actions: $1)) }, change: screenOn(on))
    }
    draw("audience") {
        var audience = RoomAudience(displays: [RoomAudienceDisplay(id: "lg", name: "LG TV")])
        audience.displayID = "lg"
        audience.isOn = true
        audience.isCardOpen = true
        audience.asked = true
        $0.audience = audience
        $0.cardOpen = false
        $0.windowsOut = [.audience]
    }
    draw("chat") { $0.cardOpen = true; $0.tab = .chat; $0.chatPanel.isOut = true }
    draw("people") { $0.cardOpen = true; $0.tab = .people; $0.peopleIsOut = true }
    // The toolbar holds only what has something behind it: the room, then the bar over other apps.
    func bar(_ name: String, _ change: (inout RoomModel) -> Void) {
        draw("tools-" + name, change)
        let store = SampleRoomStore(state: "room-remote-people")
        guard var model = store.current else { return }
        change(&model)
        RoomsRender.write(AnyView(SharingBar(model: model, actions: store.actions, picture: SamplePicture(model: model))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, RoomsSpace.x5)
            .background(SampleSlide())), size: CGSize(width: 920, height: 240), dark: false,
                          to: out.appendingPathComponent("bar-tools-" + name + ".png"))
    }
    func alone(_ model: inout RoomModel) {
        model.people = model.people.filter(\.isYou)
        model.knocks = []; model.waiting = []; model.chat = []; model.audienceCount = 0
        model.room.questionsOn = false; model.cardOpen = false; model.chatPanel.unread = 0
    }
    bar("alone") { alone(&$0) }
    bar("questions-on") { alone(&$0); $0.room.questionsOn = true }
    bar("one-guest") { $0.knocks = []; $0.room.questionsOn = false; $0.cardOpen = false }
    bar("at-the-door") {
        alone(&$0)
        $0.knocks = [RoomKnock(id: "a", name: "Noor", detail: "From your guest link")]
        $0.doorSeen = ["a"]
    }
    // The widest it gets: sharing, drawing, recording and everyone.
    bar("widest") {
        $0.room.questionsOn = true; $0.cardOpen = false; $0.iAmSharing = true; $0.canDraw = true
        $0.recording = RoomTake(seconds: 4210)
    }
    bar("everything") {
        $0.room.questionsOn = true; $0.cardOpen = false
        $0.knocks = [RoomKnock(id: "a", name: "Noor", detail: "From your guest link")]
        $0.doorSeen = ["a"]
    }
}

/// The sample store with one room put over it.
@MainActor private final class PoppedStore: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let inner: SampleRoomStore
    var current: RoomModel?
    init(inner: SampleRoomStore, current: RoomModel) { self.inner = inner; self.current = current }
    var list: RoomsList { inner.list }
    var recordings: [RoomRecording] { inner.recordings }
    var watch: RoomWatch? { inner.watch }
    var rooms: [SavedRoom] { inner.rooms }
    var actions: RoomActions { inner.actions }
    var page: RoomsPage { inner.page }
    var roomRecordings: [RoomRecording] { inner.roomRecordings }
    var send: RoomSend? { inner.send }
    var deleteQuestion: RoomDeleteQuestion? { inner.deleteQuestion }
    func open(_ id: SavedRoom.ID) {}
    func close() {}
}
