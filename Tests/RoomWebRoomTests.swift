import XCTest

/// An operator\u{2019}s page on the web: the layouts and displays drawn, what Share offers, the room\u{2019}s own menus.
@MainActor final class RoomWebRoomTests: XCTestCase {
    private typealias Command = CoHostRules.RoomCommand

    private var did: [String] = []
    private var actions: RoomActions {
        var a = RoomActions()
        a.audience.give = { self.did.append("give \($0) \($1.word)") }
        a.audience.useLaptop = { self.did.append("laptop \($0.map(String.init) ?? "-")") }
        a.shareStep = { self.did.append("share \($0)") }
        a.closeWindowChooser = { self.did.append("close chooser") }
        a.personMenu = { self.did.append("person \($0) \($1)") }
        a.chooseCountdown = { self.did.append("countdown \($0)") }
        a.chooseMic = { self.did.append("mic \($0)") }
        a.chooseCamera = { self.did.append("camera \($0)") }
        a.chooseSecondCamera = { self.did.append("second \($0 ?? "-")") }
        a.chooseLook = { self.did.append("look \($0)") }
        return a
    }

    private func own(_ name: String, _ roles: [RoomLayoutRole] = [.screen, .chat, .me]) -> RoomOwnLayout {
        RoomOwnLayout(name: name, parts: roles.enumerated().map {
            RoomLayoutPart(role: $0.element, rect: UnitRect(x: Double($0.offset) * 0.3, y: 0.1, w: 0.28, h: 0.8))
        })
    }

    private func room(others: Int = 2, sharing: Bool = true, chosen: RoomRecordingMode? = .auto,
                      layouts: [RoomOwnLayout] = []) -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.phase = .live
        m.iAmSharing = sharing
        m.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true)]
            + (0..<others).map { RoomPerson(id: "zoom:\($0)", name: "Guest \($0)", tint: .oat, place: "Participant", isRemote: true) }
        var setup = RoomSetup()
        setup.ownLayouts = layouts
        m.room.setup = setup
        let view = RoomRecordingView(mode: chosen ?? .auto, screen: sharing,
                                     people: (0..<others).map { .init(id: UInt32($0 + 1), name: "Guest \($0)") }, own: layouts)
        if chosen != nil { m.separate = view } else { m.layoutPanel = view }
        return m
    }

    /// What the Mac\u{2019}s panel draws, as ids.
    private func panel(_ m: RoomModel) -> [String] {
        let own = m.room.setup?.ownLayouts ?? []
        let offer = RoomRecordingViewRules.offer(.of(m), chosen: m.separate?.mode, own: own,
                                                 people: m.recordingLayoutPanel?.people.count ?? 0)
        return RoomRecordingViewRules.inOrder(offer.cards, own: offer.own).map { RoomWebControls.layoutID($0.mode) }
    }

    func testTheWebListsExactlyTheRecordingPanelAndNothingTwice() {
        let mine = [own("Auto"), own("Lecture"), own("Lecture")]
        for others in [0, 1, 2, 5] {
            for sharing in [false, true] {
                for chosen in [nil, .auto, .screenOnly, .justMe, .everyone, .person(1)] as [RoomRecordingMode?] {
                    for layouts in [[], mine] {
                        let m = room(others: others, sharing: sharing, chosen: chosen, layouts: layouts)
                        let listed = RoomWebControls.layouts(m)
                        let what = "\(others) \(sharing) \(String(describing: chosen)) \(layouts.count)"
                        XCTAssertEqual(Set(listed.map(\.id)).count, listed.count, what)
                        XCTAssertEqual(Set(listed.map(\.title)).count, listed.count, what + " \(listed.map(\.title))")
                        let cards = listed.dropFirst().filter { !$0.id.hasPrefix("person.") }.map(\.id)
                        XCTAssertEqual(cards, panel(m), what)
                        XCTAssertEqual(listed.first?.id, "same", what)
                        XCTAssertTrue(listed.allSatisfy { ($0.tiles?.count ?? 99) <= 12 }, what)
                    }
                }
            }
        }
    }

    func testPeopleStandInMoreOnlyWhenThereAreSeveral() {
        let many = RoomWebControls.layouts(room(others: 2)).filter { $0.id.hasPrefix("person.") }
        XCTAssertEqual(many.map(\.group), ["more", "more"])
        XCTAssertEqual(RoomWebControls.layouts(room(others: 1)).filter { $0.id.hasPrefix("person.") }.map(\.group), ["main"])
    }

    func testDrawingsSayWhatEachPartIs() {
        let layouts = RoomWebControls.layouts(room(others: 2, layouts: [own("Mine", [.screen, .chat, .me, .question])]))
        XCTAssertEqual(layouts.first { $0.title == "Mine" }?.tiles?.map(\.k), ["screen", "chat", "you", "questions"])
        XCTAssertEqual(layouts.first { $0.id == "justMe" }?.tiles?.map(\.k), ["you"])
        XCTAssertEqual(layouts.first { $0.id == "auto" }?.tiles?.map(\.k), ["auto"])
    }

    // MARK: Displays

    private func withDisplays() -> RoomModel {
        var m = room(layouts: [own("Lecture")])
        var audience = RoomAudience()
        audience.displays = [RoomAudienceDisplay(id: "tv", name: "LG TV"), RoomAudienceDisplay(id: "desk", name: "Desk")]
        audience.known = [DisplayKnown(id: "desk", name: "Desk", show: .audience(layout: "room"), isHere: true),
                          DisplayKnown(id: "old", name: "Old", show: .nothing)]
        audience.ask = DisplayAsk(id: "tv", name: "LG TV")
        audience.laptop = RoomLaptopPanel(rows: [.init(slot: nil, title: "My Mac", detail: ""),
                                                 .init(slot: 1, title: "Sam\u{2019}s laptop", detail: "")])
        m.audience = audience
        return m
    }

    func testEveryDisplayHereWithTheNewOneFirst() throws {
        let shown = RoomWebControls.displays(withDisplays())
        XCTAssertEqual(shown.displays.map(\.id), ["tv", "desk", "laptop.1"])
        let tv = shown.displays[0], desk = shown.displays[1]
        XCTAssertEqual(tv.show.kind, "new")
        XCTAssertEqual(tv.show.title, "What is this display?")
        XCTAssertEqual(desk.show.kind, "audience")
        XCTAssertNotNil(desk.show.layout)
        XCTAssertFalse(desk.show.tiles.isEmpty)
        let table = Dictionary(uniqueKeysWithValues: shown.choices.map { ($0.id, $0) })
        for display in shown.displays {
            XCTAssertTrue(display.choices.allSatisfy { table[$0] != nil }, display.name)
        }
        // The room\u{2019}s screens, by role, and Nothing: never a layout or a device.
        let titles = tv.choices.compactMap { table[$0]?.title }
        XCTAssertEqual(titles, ["Audience screen", "My screen", "New screen for me", "Nothing"])
        XCTAssertTrue(shown.choices.allSatisfy { $0.tiles.count <= 12 })
    }

    func testAPressOnADisplayGoesTheDisplaysPagesWay() {
        let m = withDisplays()
        func press(_ id: String, _ choice: String) -> CoHostRules.RoomOutcome {
            did = []
            return RoomWebControls.perform(.display(id, choice), from: .init(role: "operator"), model: m, hostName: "Ada",
                                           share: nil, actions: actions)
        }
        let shown = RoomWebControls.displays(m)
        XCTAssertEqual(press("tv", shown.displays[0].choices.last!), .done)
        XCTAssertEqual(did, ["give tv nothing"], "the one being asked about is answered from the web")
        XCTAssertEqual(press("desk", shown.displays[1].show.layout!), .done)
        XCTAssertEqual(did, [], "what it shows already")
        XCTAssertEqual(press("laptop.1", shown.displays[2].choices[0]), .done)
        XCTAssertEqual(did, ["laptop 1"])
        XCTAssertEqual(press("gone", "nothing"), .refused(RoomWebControls.changed))
        XCTAssertEqual(press("tv", "audience:parts:nobody"), .refused(RoomWebControls.changed))
        XCTAssertEqual(did, [])
    }

    // MARK: Share

    private let more = RoomWebMore(
        share: RoomShareFacts(
            displays: [RoomShareDisplay(id: "d1", name: "Built-in", isMain: true), RoomShareDisplay(id: "tv", name: "TV")],
            windows: [RoomWindowChoice(id: "11", app: "Keynote", title: "Salaries 2027", appID: "com.apple.keynote"),
                      RoomWindowChoice(id: "12", app: "Keynote", title: "Other", appID: "com.apple.keynote"),
                      RoomWindowChoice(id: "13", app: "Safari", title: "Bank", appID: "com.apple.safari")],
            taken: ["tv"]),
        looks: [RoomDeviceChoice(id: "normal", name: "None", isChosen: true), RoomDeviceChoice(id: "blur", name: "Blur", isChosen: false)])

    private func sharingRoom() -> RoomModel {
        var m = room(sharing: false)
        m.people.append(RoomPerson(id: "laptop:1", name: "Sam", tint: .oat, place: "Presenter", menu: [.showScreen, .remove]))
        return m
    }

    private func press(_ command: Command, in m: RoomModel, role: String = "operator") -> CoHostRules.RoomOutcome {
        did = []
        return RoomWebControls.perform(command, from: .init(role: role), model: m, hostName: "Ada", share: nil, more: more,
                                       actions: actions)
    }

    func testShareOffersScreensAppsByNameWhiteboardAndLaptops() throws {
        let m = sharingRoom()
        let out = RoomWebControls.make(m, hostName: "Ada", share: nil, more: more)
        let shares = try XCTUnwrap(out.shares)
        XCTAssertEqual(shares.map(\.name), ["Built-in", "Whiteboard", "Sam", "Keynote", "Safari"])
        XCTAssertEqual(shares.map(\.kind), ["screen", "whiteboard", "laptop", "window", "window"])
        let sent = String(data: try JSONEncoder().encode(out), encoding: .utf8)!
        XCTAssertFalse(sent.contains("Salaries"), "a window\u{2019}s title never goes out")
        XCTAssertEqual(press(.roomShare(shares[0].id), in: m), .done)
        XCTAssertEqual(did, ["share screen(\"d1\")"])
        XCTAssertEqual(press(.roomShare(shares[3].id), in: m), .done)
        XCTAssertEqual(did, ["share window(\"11\")", "close chooser"], "the app\u{2019}s front window")
        XCTAssertEqual(press(.roomShare("whiteboard"), in: m), .done)
        XCTAssertEqual(did, ["share whiteboard"])
        XCTAssertEqual(press(.roomShare("laptop:1"), in: m), .done)
        XCTAssertEqual(did, ["person laptop:1 showScreen"])
        XCTAssertEqual(press(.roomShare("app.gone"), in: m), .refused(RoomWebControls.changed))
    }

    func testWithoutScreenRecordingNothingThatWouldAskIsOffered() {
        var facts = more.share
        facts.allowed = false
        XCTAssertEqual(RoomWebControls.shares(room(sharing: false), facts).map(\.kind), ["whiteboard"])
    }

    // MARK: The room\u{2019}s own menus

    private func menus() -> RoomModel {
        var m = room(sharing: false)
        m.micChoices = [RoomDeviceChoice(id: "", name: "Same as the Mac", isChosen: true),
                        RoomDeviceChoice(id: "usb mic/1", name: "Yeti", isChosen: false)]
        m.cameraChoices = [RoomDeviceChoice(id: "cam1", name: "FaceTime", isChosen: true),
                           RoomDeviceChoice(id: "cam2", name: "Logi", isChosen: false)]
        m.secondCamera = RoomSecondCamera(choices: [RoomDeviceChoice(id: "cam2", name: "Logi", isChosen: false)])
        return m
    }

    func testCountdownMicCameraSecondCameraAndBackground() {
        let m = menus()
        let out = RoomWebControls.make(m, hostName: "Ada", share: nil, more: more)
        for word in ["countdown", "micPick", "cameraPick", "secondCamera", "sharePick"] {
            XCTAssertTrue(out.can.contains(word), word)
        }
        XCTAssertFalse(out.can.contains("pause"), "nothing is recording")
        XCTAssertEqual(out.secondCameras?.map(\.id), ["", "cam2"])
        for (command, expected) in [(Command.countdown(3), "countdown 3"), (.micPick("usb mic/1"), "mic usb mic/1"), (.micPick(""), "mic "),
                                    (.cameraPick("cam2"), "camera cam2"), (.secondCamera("cam2"), "second cam2")] {
            XCTAssertEqual(press(command, in: m), .done, expected)
            XCTAssertEqual(did, [expected])
        }
        XCTAssertEqual(press(.secondCamera(""), in: m), .done)
        XCTAssertEqual(did, [], "already off")
        for gone: Command in [.countdown(59), .micPick("x"), .cameraPick("x"), .secondCamera("x")] {
            XCTAssertEqual(press(gone, in: m), .refused(RoomWebControls.changed))
            XCTAssertEqual(did, [])
        }
        var recording = m
        recording.recording = RoomTake(seconds: 1, paused: false)
        let while_ = RoomWebControls.make(recording, hostName: "Ada", share: nil, more: more)
        XCTAssertTrue(while_.can.contains("pause"))
        XCTAssertNil(while_.countdown)
    }

    func testAModeratorIsRefusedEveryOne() {
        for command: Command in [.display("tv", "nothing"), .roomShare("whiteboard"), .countdown(3), .micPick(""),
                                 .cameraPick("cam1"), .secondCamera(""), .background("blur")] {
            XCTAssertEqual(press(command, in: withDisplays(), role: "moderator"), .refused(RoomWebControls.operatorOnly))
            XCTAssertEqual(did, [])
        }
    }

    func testTheHostIsToldWhoDidWhat() {
        let m = withDisplays()
        XCTAssertEqual(RoomWebControls.helperLine(.layout("auto"), by: "Maya", model: m), "Maya changed the recording layout.")
        XCTAssertEqual(RoomWebControls.helperLine(.display("tv", "nothing"), by: "Maya", model: m), "Maya changed what LG TV shows.")
        XCTAssertNil(RoomWebControls.helperLine(.chat("Hi"), by: "Maya", model: m))
    }

    // MARK: The size

    /// A full room: 40 people, 6 displays, 20 layouts of the room\u{2019}s own, 24 things to share, a full chat.
    func testAFullRoomFitsTheServicesLimit() throws {
        let roles: [RoomLayoutRole] = [.screen, .chat, .me, .question]
        var m = room(others: 40, sharing: false, layouts: (0..<20).map { own("A layout with a longer name \($0)", roles) })
        m.recording = nil
        var audience = RoomAudience()
        audience.displays = (0..<6).map { RoomAudienceDisplay(id: "6F1C2A90-1111-2222-3333-00000000000\($0)", name: "Display number \($0)") }
        m.audience = audience
        m.micChoices = menus().micChoices
        m.cameraChoices = menus().cameraChoices
        m.chat = (0..<40).map { RoomChatLine(id: "line-\($0)", name: "Guest \($0)", text: String(repeating: "word ", count: 100), toEveryone: true) }
        var full = more
        full.share.windows = (0..<30).map { RoomWindowChoice(id: "\($0)", app: "Application \($0)", title: "t", appID: "com.example.app\($0)") }
        let web = RoomWebControls.make(m, hostName: "Ada", share: nil, more: full)
        XCTAssertEqual(web.shares?.count, 24)
        XCTAssertEqual(web.displays?.count, 6)

        var input = CoHostRules.Input()
        input.room = true
        input.web = web
        let snapshot = CoHostRules.snapshot(input, clock: nil, nowMs: 0, thumbs: [:])
        let whole = try JSONEncoder().encode(snapshot)
        var quiet = web
        quiet.chat = []
        print("SNAPSHOT BYTES: whole \(whole.count), without chat \(try JSONEncoder().encode(quiet).count), limit \(CoHostRules.stateMaxBytes)")
        let parts = try XCTUnwrap(JSONSerialization.jsonObject(with: whole) as? [String: Any])
        for (key, value) in parts.sorted(by: { $0.key < $1.key }) {
            let size = (try? JSONSerialization.data(withJSONObject: [value]).count) ?? 0
            if size > 800 { print("SNAPSHOT PART: \(key) \(size)") }
        }
        let body = try XCTUnwrap(CoHostRules.encode(snapshot, rev: 1))
        XCTAssertLessThanOrEqual(body.count, CoHostRules.stateMaxBytes + 40)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let state = try XCTUnwrap(sent["state"] as? [String: Any])
        let layouts = try XCTUnwrap(state["layouts"] as? [[String: Any]])
        print("SNAPSHOT SENT: \(body.count), drawings kept \(layouts.contains { $0["tiles"] != nil }), chat \((state["chat"] as? [Any])?.count ?? 0)")
        XCTAssertTrue(layouts.contains { $0["tiles"] != nil }, "old chat goes before the drawings")
    }
}
