import XCTest

/// A camera another app holds does not open.
private final class BusyOpener: SecondCameraOpener {
    let made = SecondCameraTests.FakeOpener()
    var busy: Set<String> = []
    var tries = 0
    var opened: [(uid: String, capture: SecondCameraTests.FakeCapture)] { made.opened }
    func open(uid: String, wantsPersonMask: Bool) -> SecondCameraOpening {
        tries += 1
        return busy.contains(uid) ? .failed("busy") : made.open(uid: uid, wantsPersonMask: wantsPersonMask)
    }
}

/// The engine\u{2019}s side as `CoordinatorController+RoomSecondCamera` has it: the same `RoomSecondState` rules and the real
/// `SecondCamera` over a made-up capture, with cameras and a phone that come and go.
@MainActor private final class Mac: FakeRoom, RoomSetupEngine, RoomBarEngine, RoomSayingEngine, RoomListEngine {
    func chooseRoomSpeaker(_ uid: String) {}
    func useSettingsSpeaker() {}
    static let phone = Camera2Rules.wifiDeviceUID("p")
    /// The built-in one is never unplugged.
    var plugged: Set<String> = ["mac", "desk", "hall"]
    var phonePaired = false
    var phoneConnected = false
    var sheetOpen = false
    var camera = "mac"
    var cameraIsOff = false
    var mics = ["mic1"]
    var mic = "mic1"
    var extraMicUIDs: [String] = []
    var ownBackgroundPicture: String?

    var second = RoomSecondState()
    let opener = BusyOpener()
    lazy var capture = SecondCamera(opener: opener, log: { _ in })
    /// Opens, but sends nothing: black, or a phone that is connected and still.
    var still: Set<String> = []
    var now: TimeInterval = 1000
    private let program = SecondCameraTests.Target()
    private let meeting = SecondCameraTests.Target()
    var onCall = false
    /// What Zoom\u{2019}s camera picture was last told to draw.
    var sent: CameraArrangement?
    /// The second camera opened as the room did, before anything of that room was told.
    var openedUntold = false

    var present: [String] { plugged.sorted() + (phoneConnected ? [Self.phone] : []) }
    override var mainCameraUID: String? { present.contains(camera) ? camera : "mac" }
    var effective: String? {
        second.uid(owns: roomFacts.isOpen, cameraOff: cameraIsOff, available: present,
                   liveWifi: phoneConnected ? [Self.phone] : [], main: mainCameraUID)
    }

    func cameraSetupChanged() {
        let uid = effective
        sent = second.arrangement(there: uid != nil && second.hasPicture(uid))
        capture.update(plan: uid != nil ? .two(.sideBySide) : .one, source: SecondCameraRules.source(uid: uid))
    }

    private func refresh(force: Bool = false) {
        guard roomFacts.isOpen, second.act(on: effective, force: force) else { return }
        cameraSetupChanged()
    }

    override func followRoomSecondCamera(_ uid: String?, call: RoomCallCameras) {
        guard roomFacts.isOpen else { return }
        refresh(force: second.take(uid, call: call))
        watch()
    }

    /// The camera\u{2019}s picture, as the program would have it.
    var picturing: Bool {
        guard capture.isOpen, let uid = effective else { return false }
        return !still.contains(uid)
    }

    private func watch() {
        let shown = second.watch.shows
        let uid = effective
        if second.watch.step(uid: uid, open: capture.isOpen, hasPicture: picturing, now: now) {
            capture.update(plan: .two(.sideBySide), source: SecondCameraRules.source(uid: uid))
        }
        if shown != second.watch.shows { sent = second.arrangement(there: second.hasPicture(effective)) }
    }
    func chooseRoomSecondCamera(_ uid: String?, call: RoomCallCameras) { followRoomSecondCamera(uid, call: call) }

    override var roomPhonesNow: RoomPhonesNow {
        RoomPhonesNow(paired: phonePaired ? [Self.phone] : [], connected: phoneConnected ? [Self.phone] : [],
                      sheetOpen: sheetOpen)
    }
    override func roomCameraName(_ uid: String) -> String? { "name of \(uid)" }

    override func openRoom(_ opening: RoomOpening) -> Bool {
        guard super.openRoom(opening) else { return false }
        second = RoomSecondState()
        cameraIsOff = opening.withoutCamera
        camera = opening.cameraUID ?? "mac"
        capture.want(.program, target: program)
        cameraSetupChanged()
        if capture.isOpen { openedUntold = true }
        return true
    }
    override func closeRoom() {
        super.closeRoom()
        onCall = false
        capture.letGo(.meeting)
        capture.letGo(.program)
        let wasShown = second.shown != nil
        second = RoomSecondState()
        if wasShown { cameraSetupChanged() }
    }

    func startCall() { onCall = true; roomFacts.isCall = true; capture.want(.meeting, target: meeting) }
    func endCall() { onCall = false; roomFacts.isCall = false; callEndedUnderTheRoom = true; capture.letGo(.meeting) }

    func chooseRoomCamera(_ uid: String) {
        guard roomFacts.isOpen, present.contains(uid) else { return }
        camera = uid; cameraIsOff = false; cameraSetupChanged()
    }
    func useSettingsCamera() { camera = "mac"; cameraIsOff = false; cameraSetupChanged() }
    func setRoomCamera(on: Bool) { cameraIsOff = !on; refresh() }
    func chooseRoomMic(_ uid: String) { mic = uid }
    func useSettingsMic() { mic = "mic1" }
    func chooseRoomExtraMics(_ uids: [String]) { extraMicUIDs = uids }
    func applyRoomExtraMics() {}
    func setRoomMic(on: Bool) {}
    func chooseRoomBackground(_ next: RoomBackground) {}
    func startRoomShare() -> Bool { true }
    func retryRoomOff() {}
    func retryRoomSound() {}
    func nameRoomSession(_ name: String) {}
    func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool { false }
}

/// What a room was told of its second camera.
private struct Told: Equatable {
    var second: String?
    var call = RoomCallCameras.usual
}

/// Two rooms, and everything a person and the Mac can do about a second camera.
@MainActor private final class Hall {
    let home: URL
    let mac = Mac()
    let line = FakeLaptopLine()
    let visit: RoomVisit
    let beat: RoomBeat
    var actions = RoomActions()
    var page = RoomsPage.room
    let ids: [UUID]
    var told: [UUID: Told] = [:]
    var question = false
    var story: [String] = []
    /// Freed since the room last had time to try again.
    var freed: Set<String> = []
    private var keep: [AnyObject] = []

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("second-walk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var library = RoomLibrary(folder: home, firstName: "A")
        ids = [library.rooms[0].id, library.add(name: "B").id]
        for id in ids { library.update(id) { $0.setup = RoomSetup() }; told[id] = Told() }
        visit = RoomVisit(engine: mac, library: library)
        let laptops = RoomLaptops(engine: mac, line: line, visit: visit)
        let entrance = RoomEntrance(engine: mac, visit: visit)
        beat = RoomBeat(engine: mac, visit: visit, laptops: laptops, entrance: entrance)
        let list = RoomListPresses(engine: mac, visit: visit)
        let setup = RoomSetupPresses(engine: mac, visit: visit, list: list)
        setup.page = { [unowned self] in page }
        let bar = RoomBarPresses(engine: mac, visit: visit)
        entrance.wire(&actions)
        bar.wire(&actions)
        setup.wire(&actions)
        beat.gone = { [unowned self] in visit.leave() }
        keep = [laptops, entrance, list, setup, bar]
    }

    func remove() { try? FileManager.default.removeItem(at: home) }

    var openID: UUID? { visit.openID }
    func room(_ id: UUID) -> SavedRoom { visit.library.room(id)! }

    func open(_ id: UUID) {
        XCTAssertTrue(visit.open(id))
        XCTAssertTrue(visit.start(room(id)))
        mac.up()
        page = .room
        beat.run()
    }
    func close() {
        visit.leave()
        page = .rooms
    }

    /// Room settings of `id`: the open room\u{2019}s page, or over the list.
    func settings(of id: UUID) {
        if id == openID { page = .roomSettings } else { page = .rooms; actions.setup.openFor(id) }
    }

    /// Time passes and the room beats, with nothing else happening.
    func settle() {
        let tries = mac.opener.tries
        for _ in 0..<20 { mac.now += 0.5; beat.run() }
        freed = []
        if mac.opener.tries - tries > Int(10 / RoomSecondWatch.retryEvery) + 1 {
            story.append("\(mac.opener.tries - tries) TRIES IN TEN SECONDS")
        }
    }

    /// Nil, or the rule that does not hold. `settled`: time has passed since anything happened.
    func rules(settled: Bool) -> String? {
        if story.last?.hasSuffix("TEN SECONDS") == true { return "tried too often" }
        for id in ids {
            let setup = room(id).setup
            let kept = Told(second: setup?.secondCamera, call: RoomCallCameras(kept: setup?.callCameras))
            if kept != told[id] { return "\(room(id).name) keeps \(kept), was told \(told[id]!)" }
        }
        if mac.openedUntold { return "a camera opened as the room did, before the room\u{2019}s own choice" }
        let devices = mac.opener.opened.filter { !$0.capture.stopped }.map(\.uid)
        let want: String? = openID.flatMap { id in
            guard !mac.cameraIsOff, let uid = told[id]?.second, mac.present.contains(uid), uid != mac.mainCameraUID else { return nil }
            return uid
        }
        let busy = want.map(mac.opener.busy.contains) ?? false
        let still = want.map(mac.still.contains) ?? false
        if mac.capture.isOpen && (want == nil) { return "open with nothing that counts" }
        // Tried again by itself: a camera let go of is open once time has passed.
        if let want, !busy, settled || !freed.contains(want), !mac.capture.isOpen { return "\(want) is free and closed" }
        let expected = want.flatMap { Camera2Rules.isWifiPhone($0) || !mac.capture.isOpen ? [] : [$0] } ?? []
        if devices != expected { return "captures \(devices), should be \(expected)" }
        if let main = mac.mainCameraUID, devices.contains(main) { return "the first camera \(main) is opened twice" }
        if let want, want == mac.mainCameraUID { return "the second is the first" }

        if let id = openID {
            var facts = RoomScreenFacts()
            facts.cameras = mac.present.map { RoomDeviceChoice(id: $0, name: $0) }
            facts.mainCameraID = mac.mainCameraUID
            facts.cameraIsOff = mac.cameraIsOff
            facts.devicesAsked = mac.phonePaired
            if mac.phonePaired { facts.phones = [.init(uid: Mac.phone, name: "Phone", connected: mac.phoneConnected)] }
            facts.secondPicture = mac.second.watch.picture
            var colours = RoomPersonColours()
            var model = RoomModel(room: room(id))
            model.people = RoomModel.people(facts, shownHold: RoomShownHold(), colours: &colours)
            model.addSecondCamera(facts)
            model.writeBar(facts, visit: RoomVisitState())
            let tiles = model.people.filter(\.isSecondCamera).count
            if tiles == 1 && !mac.capture.isOpen { return "a tile for a camera that is not open" }
            if settled {
                if tiles != (mac.picturing ? 1 : 0) { return "\(tiles) tiles, picture \(mac.picturing)" }
                let said = model.secondCamera.waiting?.hasSuffix("can\u{2019}t be used right now") == true
                if said != (busy || still) { return "says \(model.secondCamera.waiting ?? "nothing"), busy \(busy), still \(still)" }
            }
        }

        if mac.onCall {
            // As `syncRoomCards` asks: with a question up and nothing shared, the room\u{2019}s picture (both tiles) goes.
            let scene = RoomSessionRules.sendsSceneToGuests(roomIsOpen: true, roomIsCall: true, cardUp: question,
                                                            sharesNothing: true,
                                                            keepsSecondOut: mac.second.keepsFromCall(there: mac.effective != nil))
            let goes = scene ? mac.picturing : mac.sent != nil
            let should = want != nil && !busy && !still && openID.flatMap { told[$0]?.call } != .firstOnly
            if goes && (want == nil || openID.flatMap { told[$0]?.call } == .firstOnly) { return "the call gets the second camera (question \(question))" }
            if settled && goes != should { return "the call \(goes ? "gets" : "does not get") the second camera (question \(question))" }
        }
        return nil
    }
}

/// SplitMix64: the same walk for the same seed.
private struct WalkDice {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func roll(_ sides: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(sides))
    }
    mutating func pick<T>(_ list: [T]) -> T { list[roll(list.count)] }
}

@MainActor final class RoomSecondCameraWalkTests: XCTestCase {

    /// The second camera chosen, turned off, unplugged, taken as the first, on a call and across rooms.
    /// `SECOND_WALKS=2000 ROOM_SEED=7 bash scripts/rooms-test.sh RoomSecondCameraWalkTests` for more.
    func testTheSecondCameraHoldsItsRules() throws {
        let environment = ProcessInfo.processInfo.environment
        let walks = environment["SECOND_WALKS"].flatMap(Int.init) ?? 150
        let first = environment["ROOM_SEED"].flatMap(UInt64.init) ?? 1
        var tiles = 0, keptOut = 0, carried = 0, held = 0
        for seed in first..<(first + UInt64(walks)) {
            let hall = try Hall()
            defer { hall.remove() }
            var dice = WalkDice(seed)
            for _ in 0..<60 {
                step(hall, &dice)
                var why = hall.rules(settled: false)
                if why == nil && dice.roll(3) == 0 {
                    hall.story.append("time passes")
                    hall.settle()
                    why = hall.rules(settled: true)
                    if let uid = hall.mac.second.watch.uid, hall.mac.opener.busy.contains(uid) { held += 1 }
                }
                if let why { return XCTFail("seed \(seed): \(why)\nsteps: \(hall.story.joined(separator: " | "))") }
                if hall.mac.capture.isOpen {
                    tiles += 1
                    if hall.mac.onCall && hall.question && hall.mac.second.pick.call == .firstOnly { keptOut += 1 }
                } else if hall.openID != nil, hall.ids.contains(where: { $0 != hall.openID && hall.told[$0]?.second != nil }) {
                    carried += 1
                }
            }
        }
        // The walk has to get to the places the rules are about.
        XCTAssertGreaterThan(tiles, walks)
        XCTAssertGreaterThan(keptOut, 0)
        XCTAssertGreaterThan(carried, walks)
        XCTAssertGreaterThan(held, walks / 3)
    }

    private func step(_ hall: Hall, _ dice: inout WalkDice) {
        let mac = hall.mac
        func say(_ words: String) { hall.story.append(words) }
        mac.now += 0.5
        guard let open = hall.openID else {
            // Nothing open: open one, or choose in a room over the list, or a device comes or goes.
            switch dice.roll(4) {
            case 0: chooseInSettings(hall, &dice)
            case 1: devices(hall, &dice)
            default:
                let id = dice.pick(hall.ids)
                say("open \(hall.room(id).name)")
                hall.open(id)
            }
            return
        }
        switch dice.roll(17) {
        case 0:
            // The menu offers every camera here but the first, and Off.
            let uid = dice.pick([nil] + mac.present.filter { $0 != mac.mainCameraUID }.map(Optional.some))
            say("second \(uid ?? "off") from the bar")
            hall.actions.chooseSecondCamera(uid)
            hall.told[open]?.second = uid
        case 1: chooseInSettings(hall, &dice)
        case 2:
            let call = dice.pick(RoomCallCameras.allCases)
            say("call \(call)")
            hall.actions.chooseCallCameras(call)
            hall.told[open]?.call = call
        case 3:
            let on = dice.roll(3) != 0
            say("camera button \(on)")
            hall.actions.setCamera(on)
        case 4:
            let uid = dice.roll(2) == 0 ? mac.present.first { $0 == hall.told[open]?.second } ?? "mac" : dice.pick(mac.present)
            say("first \(uid) from the bar")
            hall.actions.chooseCamera(uid)
            if hall.told[open]?.second == uid { hall.told[open]?.second = nil }
        case 5, 6: devices(hall, &dice)
        case 7: addPhone(hall, &dice)
        case 8:
            if mac.phoneConnected, dice.roll(2) == 0 {
                if mac.mainCameraUID != Mac.phone { say("use the phone\u{2019}s camera"); hall.told[open]?.second = Mac.phone }
                hall.actions.personMenu(Mac.phone, .useCamera)
            } else if mac.capture.isOpen {
                let onPhone = hall.told[open]?.second == Mac.phone
                say("stop camera on the second")
                hall.actions.personMenu(onPhone ? Mac.phone : RoomSecondCameraRules.person, .stopCamera)
                hall.told[open]?.second = nil
            }
        case 9:
            if mac.onCall { say("the call ends"); mac.endCall() }
            else { say("a call starts"); mac.startCall() }
        case 10: hall.question.toggle(); say("question \(hall.question ? "up" : "down")")
        case 11:
            say("close")
            hall.close()
            return
        case 12:
            say("close, and open the other")
            hall.close()
            hall.open(hall.ids.first { $0 != open }!)
        case 13, 14:
            let uid = dice.pick(["desk", "hall", "mac"])
            if mac.opener.busy.remove(uid) == nil {
                // Another app takes it: one that is open goes on, so it is pulled out and put back.
                guard uid != "mac", uid != mac.mainCameraUID else { break }
                say("another app holds \(uid)")
                mac.plugged.remove(uid); mac.cameraSetupChanged()
                mac.opener.busy.insert(uid)
                mac.plugged.insert(uid); mac.cameraSetupChanged()
            } else {
                say("\(uid) is let go")
                hall.freed.insert(uid)
            }
        case 15:
            let uid = dice.pick(["desk", "hall", Mac.phone])
            if mac.still.remove(uid) == nil { mac.still.insert(uid); say("\(uid) goes still") } else { say("\(uid) sends again") }
        default: break
        }
        hall.beat.run()
    }

    private func chooseInSettings(_ hall: Hall, _ dice: inout WalkDice) {
        let id = dice.pick(hall.ids), mac = hall.mac
        hall.settings(of: id)
        let name = "\(hall.room(id).name)\u{2019}s settings"
        switch dice.roll(3) {
        case 0:
            let uid = dice.pick([nil] + mac.present.filter { $0 != (hall.room(id).cameraUID ?? "mac") }.map(Optional.some))
            hall.story.append("second \(uid ?? "off") in \(name)")
            hall.actions.setup.secondCamera(uid)
            hall.told[id]?.second = uid
        case 1:
            let call = dice.pick(RoomCallCameras.allCases)
            hall.story.append("call \(call) in \(name)")
            hall.actions.setup.callCameras(call)
            hall.told[id]?.call = call
        default:
            let uid = dice.pick([nil] + mac.present.map(Optional.some))
            hall.story.append("first \(uid ?? "as Settings") in \(name)")
            hall.actions.setup.camera(uid)
            if let uid, hall.told[id]?.second == uid { hall.told[id]?.second = nil }
        }
    }

    /// Unplugged or plugged in, or the phone leaves or comes back.
    private func devices(_ hall: Hall, _ dice: inout WalkDice) {
        let mac = hall.mac
        if mac.phonePaired && dice.roll(3) == 0 {
            mac.phoneConnected.toggle()
            hall.story.append("phone \(mac.phoneConnected ? "back" : "away")")
        } else {
            let uid = dice.pick(["desk", "hall"])
            if mac.plugged.remove(uid) == nil { mac.plugged.insert(uid); hall.story.append("plug \(uid)") }
            else { hall.story.append("unplug \(uid)") }
        }
        mac.cameraSetupChanged()   // the Mac\u{2019}s own notification, ahead of the room\u{2019}s beat
    }

    /// "Use a phone as a camera": the sheet comes up, and a phone connects or it is closed with nothing added.
    private func addPhone(_ hall: Hall, _ dice: inout WalkDice) {
        let mac = hall.mac
        guard let open = hall.openID, !mac.phoneConnected else { return }
        hall.page = .room
        hall.actions.addPhone()
        mac.sheetOpen = true
        hall.beat.run()
        if dice.roll(3) != 0 {
            mac.phonePaired = true
            mac.phoneConnected = true
            mac.cameraSetupChanged()
            // Asked for, so it takes the place from any other second camera.
            if mac.mainCameraUID != Mac.phone { hall.told[open]?.second = Mac.phone }
            hall.story.append("a phone is added")
        } else {
            hall.story.append("the phone sheet is closed")
        }
        hall.beat.run()
        mac.sheetOpen = false
    }
}
