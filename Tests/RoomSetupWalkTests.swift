import XCTest

/// A Mac with devices that come and go. Opening takes what the room brings and leaves the rest as the Mac\u{2019}s Settings
/// have it; what a room borrows goes back when it closes.
@MainActor private final class Mac: FakeRoom, RoomSetupEngine, RoomBarEngine, RoomSayingEngine, RoomListEngine {
    var cameras: Set<String> = ["cam1", "cam2"]
    var mics: Set<String> = ["mic1", "mic2", "mic3"]
    /// The Mac\u{2019}s own Settings.
    let settings = (camera: "cam1", mic: "mic1", extras: ["mic3"])
    var camera = "cam1"
    var mic = "mic1"
    var extraMicUIDs = ["mic3"]
    var cameraIsOff = false
    /// What is borrowed for the open room; the app\u{2019}s own are `appCountdown` and `appBackground`.
    var countdown = 3
    var background = RoomBackground()
    var ownBackgroundPicture: String? = "custom-1"

    override func openRoom(_ opening: RoomOpening) -> Bool {
        guard super.openRoom(opening) else { return false }
        (camera, mic, extraMicUIDs) = (settings.camera, settings.mic, settings.extras)
        if let uid = opening.micToUse(present: Array(mics)) { mic = uid }
        if let uid = opening.cameraUID, cameras.contains(uid) { camera = uid }
        if let own = opening.extraMicUIDs { extraMicUIDs = own }
        (countdown, background) = (opening.countdown ?? appCountdown, opening.background ?? appBackground)
        cameraIsOff = opening.withoutCamera
        return true
    }
    override func closeRoom() {
        super.closeRoom()
        (camera, mic, extraMicUIDs) = (settings.camera, settings.mic, settings.extras)
        (countdown, background) = (appCountdown, appBackground)
    }
    override func chooseRoomCountdown(_ seconds: Int) { if roomFacts.isOpen { countdown = seconds } }
    func chooseRoomBackground(_ next: RoomBackground) {
        if roomFacts.isOpen, CameraBackground(roomKind: next.kind) != nil { background = next }
    }

    func chooseRoomCamera(_ uid: String) {
        guard roomFacts.isOpen, RoomEngineRules.takesCamera(uid, listed: Array(cameras)) else { return }
        camera = uid; cameraIsOff = false
    }
    func useSettingsCamera() { camera = settings.camera; cameraIsOff = false }
    func chooseRoomMic(_ uid: String) { if roomFacts.isOpen { mic = uid } }
    func useSettingsMic() { mic = settings.mic }
    func chooseRoomSpeaker(_ uid: String) {}
    func useSettingsSpeaker() {}
    func chooseRoomExtraMics(_ uids: [String]) { if roomFacts.isOpen { extraMicUIDs = uids } }
    func applyRoomExtraMics() {}
    func setRoomMic(on: Bool) {}
    func setRoomCamera(on: Bool) { cameraIsOff = !on }
    func startRoomShare() -> Bool { true }
    func retryRoomOff() {}
    func retryRoomSound() {}
    func nameRoomSession(_ name: String) {}
    func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool { false }
}

/// What a room was told of its devices, written down as each choice is made.
private struct Told: Equatable {
    var camera: String?
    var mic: String?
    var extras: [String]?
    var countdown: Int?
    var background: RoomBackground?
    /// The screens told "Not now".
    var alone: Set<String> = []
    /// Who had the audience screen on their laptop.
    var laptop: String?
}

/// Room A, room B beside it, and everything a person and the Mac can do to A, over a folder of its own.
@MainActor private final class Hall {
    let home: URL
    let mac = Mac()
    let desk = FakeDesk()
    var visit: RoomVisit!
    var screens: RoomAudienceScreens!
    var actions = RoomActions()
    var page = RoomsPage.rooms
    var a: UUID!
    var b: UUID!
    var told = Told()
    /// "Control from the web", as last pressed.
    var web = true
    /// The recording layout, as last picked: with or without a screen, it is what the room keeps and uses.
    var layout = RoomRecordingMode.auto
    var story: [String] = []
    let line = FakeLaptopLine()
    var laptops: RoomLaptops!
    /// How often the kept recording layout was put back over the visit\u{2019}s.
    var restored = 0
    private var other: SavedRoom!

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("setup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var library = RoomLibrary(folder: home, firstName: "A")
        a = library.rooms[0].id
        b = library.add(name: "B").id
        library.update(b) { $0.setup = RoomSetup() }
        library.update(a) { $0.setup = RoomSetup() }
        other = library.room(b)
        build(library)
    }

    func remove() { try? FileManager.default.removeItem(at: home) }

    var room: SavedRoom { visit.library.room(a)! }
    var isOpen: Bool { visit.openID != nil }

    /// The app as it starts: nothing but what is in the folder.
    private func build(_ library: RoomLibrary) {
        visit = RoomVisit(engine: mac, library: library)
        screens = RoomAudienceScreens(desk: desk)
        screens.keep = { [unowned self] id, change in visit.library.keep(id, change) }
        desk.audience = { [unowned self] in screens.audienceScreens }
        let list = RoomListPresses(engine: mac, visit: visit)
        let setup = RoomSetupPresses(engine: mac, visit: visit, list: list)
        setup.page = { [unowned self] in page }
        setup.apply = { [unowned self] setup, swapped in screens.apply(setup, swapped: swapped); desk.pass(1) }
        setup.applyRecording = { [unowned self] _ in restored += 1 }
        let bar = RoomBarPresses(engine: mac, visit: visit)
        let saying = RoomSaying(engine: mac, visit: visit)
        saying.micIsThere = { [unowned self] in mac.mics.contains($0) }
        saying.otherMic = { [unowned self] in
            mac.mics.sorted().first { $0 != mac.mic }.map { RoomDeviceChoice(id: $0, name: $0) }
        }
        saying.shown = { [unowned self] in
            var model = RoomModel(room: room)
            model.problem = RoomProblem(kind: .micSilent, text: "", button: "Use")
            return model
        }
        saying.presses = { [unowned self] in actions }
        laptops = RoomLaptops(engine: mac, line: line, visit: visit)
        laptops.screen = { [unowned self] in
            var mine = RoomAudience()
            screens.write(into: &mine)
            return mine
        }
        actions = RoomActions()
        saying.wire(&actions)
        bar.wire(&actions)
        screens.wire(&actions.audience)
        setup.wire(&actions)
        laptops.wire(&actions)
        cameBack = { bar.cameBack(cameras: $0, mics: $1) }
        openList = { [unowned self] in actions.setup.openFor(a) }
        keep = [list, setup, bar, saying]
        mac.roomLaptopAsked = true
        // Room settings over the list, where a closed room\u{2019}s choices are made.
        openList()
    }
    private var keep: [AnyObject] = []
    private var cameBack: (Set<String>, Set<String>) -> Void = { _, _ in }
    private var openList: () -> Void = {}

    func open() {
        mac.up()
        mac.roomFacts.isOpen = false
        XCTAssertTrue(visit.open(a))
        XCTAssertTrue(visit.start(room))
        mac.up()
        page = .roomSettings
        desk.roomIsOpen = true
        screens.open(a, setup: room.setup ?? RoomSetup())
        screens.follow(up: true)
        desk.pass(1)
        laptops.stepCable()
    }

    /// A presenter\u{2019}s laptop joins or leaves; one that can shows the audience screen.
    func laptop(_ slot: Int, _ name: String) {
        if line.presenters.contains(where: { $0.slot == slot }) {
            line.leave(slot)
            line.bigReports[slot] = nil
        } else {
            line.join(slot, name)
            line.bigReports[slot] = StageBigReport(can: true, second: true, state: .idle)
        }
        beat()
    }
    func beat() { if isOpen { laptops.stepCable() } }

    func close() {
        screens.close()
        desk.roomIsOpen = false
        mac.closeRoom()
        visit.leave()
        page = .rooms
        openList()
    }

    /// Quit and start again.
    func restart() {
        build(RoomLibrary(folder: home, firstName: "A"))
    }

    func plug(camera: String) { mac.cameras.insert(camera); cameBack([camera], []) }
    func plug(mic: String) { mac.mics.insert(mic); cameBack([], [mic]) }
    func unplug(camera: String) { mac.cameras.remove(camera) }
    func unplug(mic: String) { mac.mics.remove(mic) }

    func screensMoved() { screens.screensMoved(); desk.pass(1) }

    /// Nil, or the rule that does not hold.
    func rules() -> String? {
        if visit.library.room(b) != other { return "the other room changed" }
        let kept = Told(camera: room.cameraUID, mic: room.micUID, extras: room.setup?.extraMics)
        var all = kept
        (all.countdown, all.background, all.laptop) = (room.setup?.countdown, room.setup?.background, room.setup?.laptop)
        all.alone = Set(RoomSetupRules.leftAlone(room.setup ?? RoomSetup()).map(\.id))
        if all != told { return "kept \(all), told \(told)" }
        if (room.webControl != false) != web { return "Control from the web did not stay \(web)" }
        let chosen = room.setup?.recordingLayout ?? .auto
        if chosen != layout { return "the layout \(layout) was picked and \(chosen) is kept" }
        for screen in [false, true] where chosen.needsScreen {
            var auto = RoomAuto()
            var inputs = RoomAuto.Inputs()
            (inputs.mode, inputs.screen) = (chosen, screen)
            let result = auto.step(inputs, now: 1)
            if result.backToAuto { return "\(chosen) was thrown away for want of a screen" }
            if (result.picture.kind == .screen) != screen { return "\(chosen) with screen \(screen) shows \(result.picture)" }
        }
        guard isOpen else { return nil }
        if mac.countdown != told.countdown { return "counts \(mac.countdown), the room\u{2019}s is \(told.countdown ?? -1)" }
        if mac.background != told.background { return "behind is \(mac.background), the room\u{2019}s is \(told.background as Any)" }
        if let used = [screens.rules.on, screens.rules.peopleOn].compactMap({ $0 }).first(where: told.alone.contains) {
            return "\(used) was told Not now and is used"
        }
        if let asked = screens.rules.question, told.alone.contains(asked) { return "asked about \(asked) again" }
        // An audience screen up on this Mac wins for what is shown now (day 29); what the room keeps is checked above.
        if told.laptop != nil, !line.presenters.isEmpty, visit.state.cable.chosen == nil, !visit.state.cable.screen.showing {
            return "the room keeps a laptop for the audience screen and none has it"
        }
        if let camera = told.camera, mac.cameras.contains(camera), !mac.cameraIsOff, mac.camera != camera {
            return "the room\u{2019}s camera \(camera) is there and \(mac.camera) is used"
        }
        if let mic = told.mic, mic.isEmpty || mac.mics.contains(mic), mac.mic != mic {
            return "the room\u{2019}s microphone \"\(mic)\" is there and \"\(mac.mic)\" is used"
        }
        let extras = told.extras ?? mac.settings.extras
        if mac.extraMicUIDs != extras { return "extra microphones \(mac.extraMicUIDs), the room\u{2019}s are \(extras)" }
        return nil
    }
}

@MainActor final class RoomSetupWalkTests: XCTestCase {
    private var hall: Hall!

    override func setUp() async throws { hall = try Hall() }
    override func tearDown() async throws { hall.remove() }

    private func assertRules(file: StaticString = #filePath, line: UInt = #line) {
        if let why = hall.rules() { XCTFail(why, file: file, line: line) }
    }

    func testControlFromTheWebIsOnUntilSwitchedOff() throws {
        let old = try JSONDecoder().decode(SavedRoom.self, from: Data(#"{"id":"\#(UUID().uuidString)","name":"A"}"#.utf8))
        XCTAssertNil(old.webControl)
        hall.actions.setup.webControl()
        XCTAssertEqual(hall.room.webControl, false)
        hall.restart()
        XCTAssertEqual(hall.room.webControl, false)
        hall.actions.setup.webControl()
        XCTAssertNil(hall.room.webControl)
    }

    func testSameAsTheMacIsKept() {
        hall.open()
        hall.actions.chooseMic("")
        XCTAssertEqual(hall.room.micUID, "")
        hall.close()
        hall.open()
        XCTAssertEqual(hall.mac.mic, "", "Same as the Mac came back as the Settings\u{2019} microphone")
    }

    func testExtraMicrophonesAreTheRoomsOwn() {
        hall.open()
        hall.actions.setExtraMic("mic2", true)
        XCTAssertEqual(hall.room.setup?.extraMics, ["mic3", "mic2"])
        hall.close()
        hall.restart()
        hall.actions.setup.extraMic("mic3", false)
        XCTAssertEqual(hall.room.setup?.extraMics, ["mic2"])
        hall.open()
        XCTAssertEqual(hall.mac.extraMicUIDs, ["mic2"])
        // Changed in Room settings, in the open room: it counts at once.
        hall.actions.setup.extraMic("mic3", true)
        XCTAssertEqual(hall.mac.extraMicUIDs, ["mic2", "mic3"])
        XCTAssertNil(hall.visit.library.room(hall.b)?.setup?.extraMics)
    }

    func testTheSilentMicrophonesFixDoesNotForgetOneThatIsAway() {
        hall.open()
        hall.actions.chooseMic("mic2")
        hall.unplug(mic: "mic2")
        hall.actions.fixProblem()
        XCTAssertNotEqual(hall.mac.mic, "mic2", "the press did nothing")
        XCTAssertEqual(hall.room.micUID, "mic2")
        hall.plug(mic: "mic2")
        XCTAssertEqual(hall.mac.mic, "mic2")
    }

    func testAMicrophoneThatIsThereIsReplacedByTheFix() {
        hall.open()
        hall.actions.chooseMic("mic2")
        hall.actions.fixProblem()
        XCTAssertEqual(hall.room.micUID, "mic1")
    }

    func testADeviceThatComesBackIsUsedAtOnce() {
        hall.open()
        hall.actions.chooseCamera("cam2")
        hall.actions.chooseMic("mic2")
        hall.close()
        hall.unplug(camera: "cam2")
        hall.unplug(mic: "mic2")
        hall.open()
        XCTAssertEqual([hall.mac.camera, hall.mac.mic], ["cam1", "mic1"])
        hall.plug(camera: "cam2")
        hall.plug(mic: "mic2")
        XCTAssertEqual([hall.mac.camera, hall.mac.mic], ["cam2", "mic2"])
    }

    func testACameraTurnedOffStaysOffWhenOneComesBack() {
        hall.open()
        hall.actions.chooseCamera("cam2")
        hall.unplug(camera: "cam2")
        hall.actions.setCamera(false)
        hall.plug(camera: "cam2")
        XCTAssertTrue(hall.mac.cameraIsOff)
    }

    func testOnlyARecordingChoiceIsPutBackOverTheVisits() {
        hall.open()
        hall.actions.setup.guests()
        hall.actions.setup.questions()
        hall.actions.setup.recordOnOpen()
        hall.actions.setup.camera("cam2")
        hall.actions.setup.use(.audience, true)
        XCTAssertEqual(hall.restored, 0, "Record only them would be undone")
        hall.actions.setup.separate(true)
        hall.actions.setup.layout(.everyone)
        hall.actions.setup.includeMe()
        XCTAssertEqual(hall.restored, 3)
    }

    func testRoomSettingsShowsTheMicrophoneChoicesByTheirNames() {
        var room = SavedRoom(name: "A")
        room.micUID = ""
        let mics = [RoomDeviceChoice(id: "built", name: "MacBook Pro Microphone"),
                    RoomDeviceChoice(id: "usb", name: "USB Microphone")]
        var page = RoomModel.setupPage(room, cameras: [], microphones: mics, macMic: "usb", macExtras: ["usb"],
                                       systemMic: "built")
        // Beside the main one, which is the Mac\u{2019}s; ticked as the Mac has it while the room was never told.
        XCTAssertEqual(page.extraMics.map(\.name), ["Also USB"])
        XCTAssertEqual(page.extraMics.map(\.isChosen), [true])
        XCTAssertEqual(RoomSetupRules.youLine(page), "Same as the Mac")
        room.micUID = nil
        room.setup = RoomSetup()
        room.setup?.extraMics = ["built"]
        page = RoomModel.setupPage(room, cameras: [], microphones: mics, macMic: "usb", systemMic: "built")
        XCTAssertEqual(page.extraMics.map(\.name), ["Also MacBook Pro"])
        XCTAssertEqual(page.extraMics.map(\.isChosen), [true])
        XCTAssertEqual(RoomSetupRules.youLine(page), "Also MacBook Pro")
    }

    /// The Mac\u{2019}s own list is borrowed like its other settings: back after a close, and after a crash.
    func testTheExtraMicrophonesGoBack() throws {
        let name = "room-setup-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("[\"mine\"]".utf8), forKey: "extraMicUIDs")
        RoomSettingsSnapshot.hold(in: defaults)
        defaults.set(Data("[\"theirs\"]".utf8), forKey: "extraMicUIDs")
        RoomSettingsSnapshot.mark(["extraMicUIDs"], in: defaults)
        RoomSettingsSnapshot.restoreAtLaunch(defaults)
        XCTAssertEqual(defaults.data(forKey: "extraMicUIDs"), Data("[\"mine\"]".utf8))
    }

    func testAnOlderFileAndAnOlderAppAreNotHurt() throws {
        let old = try JSONDecoder().decode(RoomSetup.self, from: Data("{}".utf8))
        XCTAssertNil(old.extraMics)
        // Never chosen is never written, so an older app sees the file it knows.
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("extraMics"))
        var chosen = old
        chosen.extraMics = []
        XCTAssertEqual(try JSONDecoder().decode(RoomSetup.self, from: JSONEncoder().encode(chosen)).extraMics, [])
    }

    func testARoomFromBeforeStartsFromTheAppsCountdownAndBackgroundAndKeepsThem() {
        hall.mac.appCountdown = 5
        hall.mac.appBackground = RoomBackground(kind: "blur", picture: "studio")
        hall.open()
        XCTAssertEqual(hall.room.setup?.countdown, 5)
        XCTAssertEqual(hall.room.setup?.background, hall.mac.appBackground)
        hall.actions.setup.countdown(10)
        hall.actions.setup.background("ocean")
        XCTAssertEqual([hall.mac.countdown, hall.mac.appCountdown], [10, 5])
        XCTAssertEqual(hall.mac.background, RoomBackground(kind: "image", picture: "ocean"))
        hall.close()
        XCTAssertEqual(hall.mac.countdown, 5, "the app\u{2019}s own came back")
        hall.mac.appCountdown = 0
        hall.restart()
        hall.open()
        XCTAssertEqual(hall.mac.countdown, 10)
        XCTAssertNil(hall.visit.library.room(hall.b)?.setup?.countdown)
    }

    func testTheRoomsLookIsBorrowedFromTheApp() throws {
        let name = "room-look-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("normal", forKey: "cameraBackground")
        defaults.set(3, forKey: "recordingCountdownSeconds")
        RoomSettingsSnapshot.hold(in: defaults)
        defaults.set("blur", forKey: "cameraBackground")
        defaults.set(10, forKey: "recordingCountdownSeconds")
        RoomSettingsSnapshot.mark(["cameraBackground", "recordingCountdownSeconds"], in: defaults)
        RoomSettingsSnapshot.restoreAtLaunch(defaults)
        XCTAssertEqual(defaults.string(forKey: "cameraBackground"), "normal")
        XCTAssertEqual(defaults.integer(forKey: "recordingCountdownSeconds"), 3)
    }

    func testLeftAsItIsIsRememberedForThatRoomAndDisplay() {
        hall.open()
        hall.desk.plugged = ["a"]
        hall.screensMoved()
        XCTAssertEqual(hall.screens.rules.question, "a")
        hall.actions.audience.showOn("a", .nothing)
        hall.close()
        hall.restart()
        hall.open()
        XCTAssertNil(hall.screens.rules.question)
        XCTAssertFalse(hall.screens.rules.hasNewScreen)
        XCTAssertNil(hall.room.setup?.uses, "the room was told nothing")
        XCTAssertEqual(RoomSetupRules.leftAlone(hall.room.setup!).map(\.id), ["a"])
        hall.actions.setup.askAbout("a")
        hall.desk.pass(1)
        XCTAssertEqual(hall.screens.rules.question, "a", "asked again, as it was taken back")
        hall.actions.audience.displayNotNow("a")
        hall.desk.pass(1)
        XCTAssertNil(hall.screens.rules.question)
        XCTAssertEqual(hall.room.setup?.screens, [], "not now keeps nothing")
    }

    /// Room settings over the list: a remembered display is changed and forgotten in the closed room.
    func testARememberedDisplayIsChangedOverTheList() {
        hall.open()
        hall.desk.plugged = ["a"]
        hall.screensMoved()
        hall.actions.audience.showOn("a", .audience(layout: "room"))
        hall.desk.pass(1)
        hall.close()
        hall.actions.audience.showOn("a", .mine([.chat], own: nil))
        XCTAssertEqual(hall.room.setup?.screens.map(\.show), [.mine([.chat], own: nil)])
        hall.actions.audience.forgetDisplay("a")
        XCTAssertEqual(hall.room.setup?.screens, [])
    }

    func testTheAudienceScreenOnALaptopComesOnByItselfNextTime() {
        hall.open()
        hall.laptop(1, "Maya")
        hall.actions.audience.useLaptop(1)
        XCTAssertEqual(hall.room.setup?.laptop, "Maya")
        hall.close()
        hall.restart()
        hall.line.leave(1)
        hall.open()
        hall.laptop(2, "Asha")
        XCTAssertEqual(hall.visit.state.cable.chosen, 2, "any laptop that can, while Maya is not here")
        XCTAssertNil(hall.visit.state.cable.asking)
        hall.actions.setup.laptop(false)
        hall.beat()
        XCTAssertNil(hall.visit.state.cable.chosen)
        XCTAssertNil(hall.room.setup?.laptop)
    }

    func testAnOlderPageOrOneThatCannotIsNeverGivenTheAudienceScreen() {
        var cable = RoomLaptopCable()
        _ = cable.step([.init(slot: 1, name: "Maya", report: nil),
                        .init(slot: 2, name: "Asha", report: StageBigReport(can: false, second: false, state: .idle))],
                       screen: .init(), onAir: nil, remembered: "Maya")
        XCTAssertNil(cable.chosen)
    }

    // MARK: The walk

    /// Choices at random in the room and in its settings, devices and screens coming and going, the room closed, the
    /// app started again. `SETUP_WALKS=2000 ROOM_SEED=7 bash scripts/rooms-test.sh RoomSetupWalkTests` for more.
    func testARoomComesBackTheSame() throws {
        let environment = ProcessInfo.processInfo.environment
        let walks = environment["SETUP_WALKS"].flatMap(Int.init) ?? 150
        let first = environment["ROOM_SEED"].flatMap(UInt64.init) ?? 1
        for seed in first..<(first + UInt64(walks)) {
            let hall = try Hall()
            defer { hall.remove() }
            var dice = SetupDice(seed)
            for _ in 0..<60 {
                if let why = step(hall, &dice) ?? hall.rules() {
                    return XCTFail("seed \(seed): \(why)\nsteps: \(hall.story.joined(separator: " | "))")
                }
            }
        }
    }

    private func step(_ hall: Hall, _ dice: inout SetupDice) -> String? {
        let cameras = ["cam1", "cam2"], mics = ["mic1", "mic2", "mic3"]
        func pick<T>(_ list: [T]) -> T { list[dice.roll(list.count)] }
        func say(_ words: String) { hall.story.append(words) }
        let open = hall.isOpen
        defer { hall.beat() }
        switch dice.roll(32) {
        case 0:
            guard open, let uid = hall.mac.cameras.sorted().randomPick(&dice) else { break }
            say("camera \(uid) from the room"); hall.actions.chooseCamera(uid); hall.told.camera = uid
        case 1:
            guard open else { break }
            let uid = pick([""] + hall.mac.mics.sorted())
            say("mic \"\(uid)\" from the room"); hall.actions.chooseMic(uid); hall.told.mic = uid
        case 2:
            let uid = pick([nil] + hall.mac.cameras.sorted().map(Optional.some))
            say("camera \(uid ?? "as Settings") in settings"); hall.actions.setup.camera(uid); hall.told.camera = uid
        case 3:
            let uid = pick([nil, ""] + hall.mac.mics.sorted().map(Optional.some))
            say("mic \(uid ?? "as Settings") in settings"); hall.actions.setup.mic(uid); hall.told.mic = uid
        case 4:
            guard let uid = hall.mac.mics.sorted().randomPick(&dice) else { break }
            let on = dice.roll(2) == 0, inRoom = open && dice.roll(2) == 0
            say("extra \(uid) \(on) \(inRoom ? "from the room" : "in settings")")
            if inRoom { hall.actions.setExtraMic(uid, on) } else { hall.actions.setup.extraMic(uid, on) }
            let had = hall.told.extras ?? hall.mac.settings.extras
            hall.told.extras = had.filter { $0 != uid } + (on ? [uid] : [])
        case 5: say("guests"); hall.actions.setup.guests()
        case 6: say("questions"); hall.actions.setup.questions()
        case 7: say("record by itself"); hall.actions.setup.recordOnOpen()
        case 8:
            let on = dice.roll(2) == 0
            say("separate \(on)"); hall.actions.setup.separate(on)
        case 9:
            let mode = pick([RoomRecordingMode.auto, .activeSpeaker, .everyone, .justMe, .screenOnly, .screenAndSpeaker])
            say("layout \(mode)"); hall.actions.setup.layout(mode); hall.layout = mode
        case 10: say("include me"); hall.actions.setup.includeMe()
        case 11:
            let use = pick([ScreenUse.audience, .people]), on = dice.roll(2) == 0
            say("use \(use) \(on)"); hall.actions.setup.use(use, on)
        case 12:
            let part = pick(RoomAudiencePart.allCases)
            say("part \(part)"); hall.actions.setup.part(part)
        case 13:
            let piece = pick(SecondPiece.allCases)
            say("piece \(piece)"); hall.actions.setup.piece(piece)
        case 14:
            guard RoomSetupRules.canSwap(hall.room.setup ?? RoomSetup()) else { break }
            say("swap"); hall.actions.setup.swap()
        case 15:
            let id = pick(FakeDesk.externals)
            if hall.desk.plugged.remove(id) == nil { hall.desk.plugged.insert(id); say("screen \(id) in") }
            else { say("screen \(id) out") }
            if open { hall.screensMoved() }
        case 16:
            guard open, let id = hall.screens.rules.question else { break }
            let use = pick([ScreenUse.audience, .people])
            hall.told.alone.remove(id)
            if use == .audience {
                say("screen \(id) is the audience\u{2019}s")
                hall.told.laptop = nil
                hall.actions.audience.turnOn(id)
            } else { say("screen \(id) is mine"); hall.actions.audience.showOn(id, .mine(SecondPiece.first, own: nil)) }
            hall.desk.pass(1)
        case 17:
            let uid = pick(cameras)
            if hall.mac.cameras.contains(uid) { say("unplug \(uid)"); hall.unplug(camera: uid) }
            else { say("plug \(uid)"); hall.plug(camera: uid) }
        case 18:
            let uid = pick(mics)
            if hall.mac.mics.contains(uid) { say("unplug \(uid)"); hall.unplug(mic: uid) }
            else { say("plug \(uid)"); hall.plug(mic: uid) }
        case 19:
            guard open, let other = hall.mac.mics.sorted().first(where: { $0 != hall.mac.mic }) else { break }
            say("the silent line\u{2019}s Use")
            let away = hall.told.mic.map { !$0.isEmpty && !hall.mac.mics.contains($0) } ?? false
            hall.actions.fixProblem()
            if !away { hall.told.mic = other }
        case 20:
            guard open else { break }
            let on = dice.roll(2) == 0
            say("camera button \(on)"); hall.actions.setCamera(on)
        case 21: say("web control"); hall.actions.setup.webControl(); hall.web.toggle()
        case 22:
            let seconds = pick(RoomSetupRules.countdowns)
            say("count down \(seconds)"); hall.actions.setup.countdown(seconds); hall.told.countdown = seconds
        case 23:
            let choice = pick(["normal", "blur", "ocean", "own"])
            var next = hall.told.background ?? hall.mac.appBackground
            if choice == "normal" || choice == "blur" { next.kind = choice }
            else { next = RoomBackground(kind: "image", picture: choice == "own" ? "custom-1" : choice) }
            say("behind \(choice)"); hall.actions.setup.background(choice); hall.told.background = next
        case 24:
            guard open, let id = hall.screens.rules.question else { break }
            say("leave \(id) as it is"); hall.actions.audience.showOn(id, .nothing); hall.desk.pass(1)
            hall.told.alone.insert(id)
        case 25:
            guard let id = hall.told.alone.sorted().randomPick(&dice) else { break }
            say("\(id) may be used again"); hall.actions.setup.askAbout(id); hall.desk.pass(1)
            hall.told.alone.remove(id)
        case 26:
            let slot = pick([1, 2])
            say("laptop \(slot) comes or goes"); hall.laptop(slot, slot == 1 ? "Maya" : "Asha")
        case 27:
            guard open, let slot = hall.line.presenters.map(\.slot).sorted().randomPick(&dice) else { break }
            say("audience screen on laptop \(slot)"); hall.actions.audience.useLaptop(slot)
            hall.told.laptop = hall.line.presenters.first { $0.slot == slot }?.name
        case 28:
            let on = dice.roll(2) == 0
            say("laptop switch \(on)"); hall.actions.setup.laptop(on)
            hall.told.laptop = on ? (hall.told.laptop ?? "") : nil
        case 29:
            guard open else { break }
            say("turn off the laptop\u{2019}s"); hall.actions.audience.turnOffLaptop(); hall.told.laptop = nil
        default:
            if open {
                say("close")
                let before = hall.room
                hall.close()
                hall.restart()
                var after = hall.room
                after.lastUsed = before.lastUsed
                if after != before { return "the room came back different: \(before) then \(after)" }
            } else {
                say("open")
                hall.told.countdown = hall.told.countdown ?? hall.mac.appCountdown
                hall.told.background = hall.told.background ?? hall.mac.appBackground
                hall.open()
            }
        }
        return nil
    }
}

/// SplitMix64: the same walk for the same seed.
private struct SetupDice {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func roll(_ sides: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(sides))
    }
}

private extension Array {
    func randomPick(_ dice: inout SetupDice) -> Element? { isEmpty ? nil : self[dice.roll(count)] }
}
