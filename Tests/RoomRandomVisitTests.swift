import XCTest

/// Random visits: a seeded walk over everything a person can press and everything that happens to a room by itself,
/// with rules that hold after every step. A failing walk is shortened to the fewest steps that still fail.
/// By hand, more of them: `ROOM_WALKS=5000 bash scripts/rooms-test.sh RoomRandomVisitTests`.
@MainActor final class RoomRandomVisitTests: XCTestCase {
    func testRandomVisitsKeepTheRules() async throws {
        let environment = ProcessInfo.processInfo.environment
        let walks = environment["ROOM_WALKS"].flatMap(Int.init) ?? 200
        let first = environment["ROOM_SEED"].flatMap(UInt64.init) ?? 1
        defer { print("SEEN", Self.seen.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")) }
        for seed in first..<(first + UInt64(walks)) {
            var dice = Dice(seed)
            let steps = (0..<60).map { _ in WalkStep(kind: dice.roll(1000), arg: dice.roll(1_000_000)) }
            guard let found = await walk(steps) else { continue }
            let (short, why) = await shortened(Array(steps.prefix(found.at + 1)), why: found.why)
            let world = try RoomWorld()
            for step in short { _ = await world.take(step) }
            world.remove()
            return XCTFail("seed \(seed): \(why)\nsteps: \(world.story.joined(separator: " | "))")
        }
    }

    static var seen: [String: Int] = [:]

    /// The first rule broken, and at which step.
    private func walk(_ steps: [WalkStep]) async -> (at: Int, why: String)? {
        guard let world = try? RoomWorld() else { return (0, "no folder") }
        defer { world.remove(); for line in world.story { Self.seen[String(line.map { $0.isNumber ? "#" : $0 }), default: 0] += 1 } }
        for (index, step) in steps.enumerated() {
            if let why = await world.take(step) { return (index, why) }
        }
        if let why = await world.end() { return (steps.count - 1, "at the end: \(why)") }
        return nil
    }

    private func shortened(_ steps: [WalkStep], why: String) async -> ([WalkStep], String) {
        var best = steps, said = why, chunk = max(1, steps.count / 2)
        while true {
            var i = 0, cut = false
            while i < best.count {
                var shorter = best
                shorter.removeSubrange(i..<min(i + chunk, best.count))
                if let found = await walk(shorter) {
                    (best, said, cut) = (shorter, found.why, true)
                } else {
                    i += chunk
                }
            }
            if chunk == 1 && !cut { return (best, said) }
            chunk = max(1, chunk / 2)
        }
    }
}

struct WalkStep { var kind: Int; var arg: Int }

/// SplitMix64: the same walk for the same seed, on any machine.
private struct Dice {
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

/// The stand-in engine as a walk needs it: a countdown, a stop that asks, a slow close and a call with people.
@MainActor final class WalkRoom: FakeRoom {
    var countdown: Int? { get { recordingCountdown } set { recordingCountdown = newValue } }
    /// Who closing would put out: the call\u{2019}s people and the laptops.
    override var roomPeopleHere: RoomPeopleHere {
        get { RoomPeopleHere(guests: guests.map(\.name), laptops: line?.presenters.map(\.name) ?? []) }
        set {}
    }
    var paused = false
    var stopping = false { didSet { isSavingRecording = stopping } }
    var asksToStop = false
    override func disarmExit() { asksToStop = false }
    var guests: [RoomScreenFacts.Guest] = []
    var waiting: [RoomScreenFacts.Waiting] = []
    var laptopKnocks: [Knock] = [] { didSet { roomLaptopKnocking = !laptopKnocks.isEmpty } }
    var crew: [CoHostRules.Person] = []
    var takes = 0
    /// Folders of takes whose file has not arrived.
    var pending: [URL] = []
    var home = URL(fileURLWithPath: "/")
    var began: (URL) -> Void = { _ in }
    var broke: [String] = []

    override func recordTake() {
        asked.append("record")
        guard roomFacts.isOpen, !roomFacts.isRecording, countdown == nil else { return }
        if recordingCountdownSeconds > 0 { countdown = recordingCountdownSeconds } else { roll() }
    }

    /// The count has run out.
    func roll() {
        countdown = nil
        takes += 1
        roomFacts.isRecording = true
        let folder = home.appendingPathComponent("take-\(takes)")
        pending.append(folder)
        began(folder)
    }

    func stopped() {
        roomFacts.isRecording = false
        paused = false
        asksToStop = false
    }

    override func forgetTakeFailure() { takeFailure = nil }
    override func cancelRecordingCountdown() { asked.append("cancel countdown"); countdown = nil }
    override func togglePauseRecording() { asked.append("pause"); if roomFacts.isRecording { paused.toggle() } }
    override func requestStopRecording() { asked.append("ask to stop"); asksToStop = roomFacts.isRecording }
    override func confirmExitAsk() { asked.append("stop"); if asksToStop { stopped() } }

    /// A rolling take is saved first: the room goes on a later beat.
    override func closeRoom() {
        asked.append("close")
        countdown = nil
        if roomFacts.isRecording { stopped(); stopping = true; roomFacts.isStopping = true } else if !stopping { gone() }
    }

    func gone() {
        asked.append("gone")
        stopping = false
        roomFacts = RoomEngineFacts()
        shareTarget = FakeRoom.shared(.nothing)
        stopped()
        roomLaptopAsked = false
        callEndedUnderTheRoom = false
        guests = []; waiting = []; crew = []; laptopKnocks = []
        for slot in line?.presenters.map(\.slot) ?? [] { line?.leave(slot) }
        line?.bigReports = [:]
        roomStoppedWords = nil; roomStoppedForSpace = false
        roomQuestionsWaiting = 0
    }

    override func shareRoomLaptop(_ slot: Int) {
        // As the coordinator: nothing goes up in a room that is not up yet.
        guard roomFacts.isUp else { return asked.append("laptop \(slot) not up") }
        if line?.presenters.contains(where: { $0.slot == slot }) != true { broke.append("shared laptop \(slot), which is not there") }
        super.shareRoomLaptop(slot)
    }

    override func addCallToRoom(done: @escaping (String?) -> Void) {
        super.addCallToRoom(done: done)
        roomIsAddingCall = true
    }

    /// Links wait for a step when `holding`.
    var holding = false
    var held: [CheckedContinuation<Void, Never>] = []
    override func guestLink(for id: UUID) async throws -> String {
        if holding { await withCheckedContinuation { held.append($0) } }
        return try await super.guestLink(for: id)
    }
    func release() { held.forEach { $0.resume() }; held = [] }
}

/// A room as the store puts it together, on the same beat (`RoomBeat`), over the stand-ins.
@MainActor final class RoomWorld {
    let engine = WalkRoom()
    let line = FakeLaptopLine()
    let home: URL
    let visit: RoomVisit
    let laptops: RoomLaptops
    let entrance: RoomEntrance
    let taking: RoomTaking
    let links: RoomLinkPresses
    let beat: RoomBeat
    let panels: RoomPanels
    let closer: RoomClosing
    /// The window\u{2019}s question: what is answered, and how often it was put.
    var choice = RoomSessionRules.CloseChoice.stay
    var windowAsked = 0
    var turns: [@MainActor () -> Void] = []
    /// The three with owners of their own, as the store has them.
    var listUp = false
    var audienceCard = false
    var layout = RoomLayoutPanel()
    var actions = RoomActions()
    var current: RoomModel?
    var clock: TimeInterval = 1000
    /// What another test adds to the facts and the screen (`RoomRehearsalTests`): what it holds that a walk doesn\u{2019}t.
    var dress: (inout RoomScreenFacts) -> Void = { _ in }
    var finish: (inout RoomModel) -> Void = { _ in }
    var story: [String] = []
    private var colours = RoomPersonColours()
    private var shownHold = RoomShownHold()
    private var people = 0
    /// What the last step says of the screen, checked after its beat.
    private var mustShow: Int?
    private var mustNotShow: Set<Int> = []
    private var laptopNames = ["Maya", "Ravi", "Sam", "Sam", ""]
    /// Which room each take belongs in.
    private var owners: [String: UUID] = [:]

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("walk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine.line = line
        engine.home = home
        engine.recordingCountdownSeconds = 0
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        // Its own steps are the beat\u{2019}s here: nothing on a real clock.
        visit.life.later = { _, _ in }
        // One room that takes people from away, and records as it opens.
        let studio = visit.library.add(name: "Studio").id
        visit.library.update(studio) { $0.remotePeople = .askToComeIn; $0.recordOnOpen = true }
        laptops = RoomLaptops(engine: engine, line: line, visit: visit)
        entrance = RoomEntrance(engine: engine, visit: visit)
        taking = RoomTaking(engine: engine, visit: visit)
        links = RoomLinkPresses(engine: engine, visit: visit)
        beat = RoomBeat(engine: engine, visit: visit, laptops: laptops, entrance: entrance)
        panels = RoomPanels(engine: engine, visit: visit, entrance: entrance)
        closer = RoomClosing(engine: engine, visit: visit, panels: panels)
        panels.shown = { [unowned self] in current }
        panels.redraw = { [unowned self] in beat.run() }
        panels.hideList = { [unowned self] in listUp = false }
        panels.closeAudienceCard = { [unowned self] in audienceCard = false }
        panels.openAudienceFromMore = { [unowned self] in audienceCard = true }
        panels.putAwayLayout = { [unowned self] in layout.putAway() }
        beat.draw = { [unowned self] in draw($0).model }
        beat.publish = { [unowned self] in current = $0 }
        beat.gone = { [unowned self] in closer.leave() }
        beat.start = { [unowned self] in
            if let room = visit.openID.flatMap({ visit.library.room($0) }) { _ = visit.start(room) }
        }
        beat.inCall = { [unowned self] in engine.guests.count + engine.waiting.count }
        closer.redraw = { [unowned self] in beat.run() }
        closer.shown = { [unowned self] in current }
        closer.showRoom = { [unowned self] in beat.run() }
        closer.closeAudienceCard = { [unowned self] in audienceCard = false }
        closer.left = { [unowned self] in left() }
        closer.later = { [unowned self] in turns.append($0) }
        closer.ask = { [unowned self] _, _, choices in
            windowAsked += 1
            return choices.contains(choice) ? choice : .stay
        }
        laptops.now = { [unowned self] in Date(timeIntervalSince1970: clock) }
        entrance.accountReady = { true }
        entrance.shown = { [unowned self] in current }
        entrance.ask = { [unowned self] in panels.ask($0, then: $1) }
        entrance.showAddPage = { [unowned self] in panels.clearTheRoom() }
        entrance.openChat = { [unowned self] in actions.chooseTab(.chat) }
        entrance.laptop = { [unowned self] in laptops.act($0, $1) }
        taking.shown = { [unowned self] in current }
        links.later = { $0() }
        links.confirmNew = { true }
        links.onList = { [unowned self] in visit.openID == nil }
        engine.began = { [unowned self] folder in
            owners[folder.lastPathComponent] = visit.openID
            visit.keep(folder)
        }
        laptops.redraw = { [unowned self] in beat.run() }
        entrance.redraw = { [unowned self] in beat.run() }
        taking.redraw = { [unowned self] in beat.run() }
        laptops.wire(&actions)
        entrance.wire(&actions)
        taking.wire(&actions)
        actions.audience.openCard = { [unowned self] in audienceCard = true }
        actions.audience.closeCard = { [unowned self] in audienceCard = false }
        actions.openRecordingLayout = { [unowned self] in layout.ask() }
        actions.closeRecordingPanel = { [unowned self] in layout.close() }
        actions.showPastSessions = { [unowned self] in listUp = true }
        actions.closeRecordings = { [unowned self] in listUp = false }
        panels.wire(&actions)
        closer.wire(&actions)
    }

    func remove() {
        engine.release()
        try? FileManager.default.removeItem(at: home)
    }

    // MARK: The beat

    private func facts() -> RoomScreenFacts {
        var f = RoomScreenFacts()
        let room = engine.roomFacts
        (f.isOpen, f.isUp, f.isCall, f.isRecording) = (room.isOpen, room.isUp, room.isCall, room.isRecording)
        f.paused = engine.paused
        f.countdown = engine.countdown
        f.countdownSeconds = engine.recordingCountdownSeconds
        f.saving = engine.stopping
        f.takeBusy = room.takeBusy
        f.now = clock
        f.signedIn = true
        f.accountReady = true
        f.shareKind = engine.shareTarget.kind
        f.sharing = engine.shareTarget.kind.capturesScreen
        f.laptopAsked = engine.roomLaptopAsked
        f.laptops = line.presenters
        f.picturedSlots = line.picturedSlots
        f.onAirSlot = line.onAirSlot
        f.laptopKnocks = engine.laptopKnocks
        f.callGuests = engine.guests
        f.callWaiting = engine.waiting
        f.crewAsked = !engine.crew.isEmpty
        f.crew = engine.crew
        f.peopleHere = RoomPeopleHere(guests: engine.guests.map(\.name), laptops: line.presenters.map(\.name))
        f.stoppedWords = engine.roomStoppedWords
        f.stoppedForSpace = engine.roomStoppedForSpace
        f.takeFailure = engine.takeFailure
        f.savedFileExists = true
        f.recordingsOpen = listUp
        if engine.asksToStop { f.exitAsk = .stopRecording }
        f.meetingOpen = engine.roomMeetingIsOpen
        f.directInUse = engine.oneLinkIsInUse
        return f
    }

    private func draw(_ room: SavedRoom) -> (model: RoomModel, facts: RoomScreenFacts) {
        var facts = facts()
        dress(&facts)
        var memory = RoomModelMemory(colours: colours, shownHold: shownHold, cameraName: visit.state.cameraName,
                                     trouble: visit.state.trouble, battery: visit.state.battery)
        var model = RoomModel.make(room, facts: facts, visit: visit.state, page: .room, hides: [], memory: &memory)
        colours = memory.colours
        (shownHold, visit.state.cameraName) = (memory.shownHold, memory.cameraName)
        (visit.state.trouble, visit.state.battery) = (memory.trouble, memory.battery)
        var door = visit.state.door
        model.seatDirectGuests([:], facts: facts, door: &door)
        visit.state.door = door
        entrance.lettingIn(&model)
        finish(&model)
        entrance.waits(&model)
        return (model, facts)
    }

    /// What the store empties of its own.
    private func left() {
        shownHold = RoomShownHold()
        (listUp, audienceCard, layout) = (false, false, RoomLayoutPanel())
        current = nil
    }

    // MARK: A step

    /// Nil, or the rule it broke.
    func take(_ step: WalkStep) async -> String? {
        let arg = step.arg
        let calls = engine.asked.count
        let closed = visit.openID == nil
        var why: String?
        let before = up(), waiting = asked()
        opens = false
        answers = false
        if closed {
            await list(step)
        } else if step.kind >= 990 {
            why = nextTurn()
        } else if step.kind < 320 {
            why = press(step.kind % 24, arg)
        } else if step.kind < 450 {
            why = panel(step.kind - 320, arg)
        } else {
            // The call\u{2019}s own events come up more often, or no call lasts long enough to have people in it.
            let which = (step.kind - 450) % 36
            happen(which < 30 ? which : [20, 2, 2, 3, 3, 15][which - 30], arg)
        }
        beat.run()
        for _ in 0..<3 { await Task.yield() }
        if let why { return why }
        // After closing nothing calls the engine, but what was pressed on the list.
        if closed && visit.openID == nil {
            let called = engine.asked.dropFirst(calls).filter {
                !["make link", "shut", "new link", "gone", "close"].contains($0) && !$0.hasPrefix("open ")
            }
            if !called.isEmpty { return "with no room open, the engine was asked \(Array(called))" }
        }
        return rules() ?? laptopRules() ?? panelRules(before: before, waiting: waiting)
    }

    // MARK: Laptops

    private func laptopRules() -> String? {
        defer { mustShow = nil; mustNotShow = [] }
        guard visit.openID != nil, engine.roomFacts.isUp else { return nil }
        let onAir = engine.shareTarget.kind == .presentation ? line.presenters.first { $0.slot == line.onAirSlot } : nil
        if let name = visit.state.sharedLaptop, onAir?.name != name {
            return "\u{201C}\(name)\u{201D} is kept as shared and is not on screen"
        }
        if let slot = mustShow, onAir?.slot != slot { return "laptop \(slot) reloaded and lost the screen" }
        if let slot = onAir?.slot, mustNotShow.contains(slot) { return "another laptop of that name was put up" }
        return nil
    }

    // MARK: Closing

    /// What closing would cut off or put out.
    private var atStake: Bool {
        engine.roomFacts.isRecording || engine.countdown != nil || engine.roomFacts.takeBusy
            || !engine.roomPeopleHere.isEmpty || engine.roomQuestionsWaiting > 0 || meetingOpen
    }

    private var meetingOpen: Bool { engine.roomMeetingIsOpen || visit.state.guests.inFlight }

    private func closeSomehow(_ arg: Int) -> String? {
        let gone = { [unowned self] in visit.openID == nil }
        let someone = !engine.roomPeopleHere.isEmpty || engine.roomQuestionsWaiting > 0 || meetingOpen
        let was = (closing: visit.openID == nil, asked: windowAsked, stake: atStake)
        answers = true
        opens = true
        choice = [.end, .leave, .stay][arg / 4 % 3]
        let yes = choice == .end
        switch arg % 4 {
        case 0, 1:
            let back = arg % 4 == 0
            story.append(back ? "back to the list" : "close the room")
            if back { actions.showRooms() } else { actions.askToClose() }
            if was.closing { return visit.state.closeAsked ? "\(story.last ?? "") asked about a room that is closing" : nil }
            // End always asks; back only with something to lose.
            if was.stake || !back { return gone() || !visit.state.closeAsked ? "\(story.last ?? "") did not ask first" : nil }
            return gone() ? nil : "\(story.last ?? "") did nothing"
        case 2:
            story.append("the window, answering \(choice)")
            let goes = closer.mayCloseWindow()
            let asked = windowAsked > was.asked
            if goes { closer.windowClosed() }
            if windowAsked > was.asked + 1 { return "the window asked twice" }
            if was.closing { return asked ? "asked about closing a room that is closing" : nil }
            if asked && !someone { return "the window asked with nobody to lose" }
            if asked && !yes && gone() { return "the room closed though the answer was \(choice)" }
            if asked && yes && !gone() { return "Close was answered and the room stays" }
            return asked || !someone ? nil : "the window went without asking"
        default:
            story.append("the window goes unasked, answering \(choice) later")
            closer.windowClosed()
            return windowAsked == was.asked ? nil : "asked before the next turn"
        }
    }

    private func nextTurn() -> String? {
        guard !turns.isEmpty else { return nil }
        story.append("the next turn")
        let room = visit.openID, asked = windowAsked
        answers = true
        opens = true
        turns.removeFirst()()
        if room == nil && windowAsked != asked { return "asked about closing a room that has gone or is closing" }
        return nil
    }

    // MARK: Panels and questions

    /// This step\u{2019}s press may put a panel up, or may answer a question.
    private var opens = false
    private var answers = false

    /// The panels that are up: what each press opens, and each X closes.
    private func up() -> Set<String> {
        var up: Set<String> = []
        guard visit.openID != nil else { return up }
        let state = visit.state
        if state.add != nil { up.insert("add") }
        if current?.openPerson != nil && state.add == nil { up.insert("person") }
        else if state.cardOpen && state.person == nil { up.insert("card") }
        if state.recordingCardOpen && engine.roomFacts.isRecording { up.insert("sounds") }
        if listUp { up.insert("recordings") }
        if audienceCard { up.insert("audience") }
        if layout.isUp && !layout.isOut { up.insert("layout") }
        return up
    }

    /// The questions waiting for an answer.
    private func asked() -> [String] {
        guard visit.openID != nil else { return [] }
        return [panels.question.map { _ in "a question" }, visit.state.closeAsked ? "close?" : nil].compactMap { $0 }
    }

    private func close(panel name: String) {
        switch name {
        case "add": actions.closeAdd()
        case "person": actions.closePerson(); actions.closeCard()
        case "card": actions.closeCard()
        case "sounds": actions.closeRecordingCard()
        case "recordings": actions.closeRecordings(); beat.run()
        case "audience": actions.audience.closeCard(); beat.run()
        default: actions.closeRecordingPanel(); beat.run()
        }
    }

    private func panel(_ which: Int, _ arg: Int) -> String? {
        guard let model = current else { return nil }
        opens = true
        switch which % 15 {
        case 0:
            let pages: [RoomAddPanel] = [.choose, .participant, .presenter, .moderator, .operatorRole]
            story.append("add page \(pages[arg % 5])")
            actions.openAdd(pages[arg % 5])
        case 1:
            guard !model.people.isEmpty else { return nil }
            let person = model.people[arg % model.people.count].id
            story.append("open the card of \(person)")
            actions.openPerson(person)
        case 2:
            let tabs: [RoomTab] = [.people, .chat, .questions, .feedback]
            story.append("tab \(tabs[arg % 4])")
            actions.chooseTab(tabs[arg % 4])
        case 3: story.append("show the door"); actions.showDoor()
        case 4: story.append("the recording pill"); actions.toggleRecordingCard()
        case 5: story.append("audience card"); actions.audience.openCard()
        case 6: story.append("recording layout"); actions.openRecordingLayout()
        case 7: story.append("recordings"); actions.showPastSessions(); beat.run()
        case 8: story.append("questions on or off"); actions.toggleQuestions()
        case 14:
            opens = false
            story.append("the questions switch in More")
            let was = (on: model.room.questionsOn, menu: visit.state.menuOpen, rows: model.moreRows())
            actions.switchQuestions()
            beat.run()
            guard let now = current else { return nil }
            if now.room.questionsOn == was.on { return "the switch did not flip" }
            if visit.state.menuOpen != was.menu { return "the switch closed the menu" }
            if !was.rows.contains(.questions) || !now.moreRows().contains(.questions) { return "More lost the switch" }
            return !now.room.questionsOn && now.card == .questions ? "turned off, its panel stays" : nil
        case 9:
            opens = false
            story.append("menu")
            let was = visit.state.menuOpen
            actions.toggleMenu()
            return visit.state.menuOpen == was ? "the menu did not turn" : nil
        case 10, 11:
            opens = false
            let shown = up().sorted()
            guard !shown.isEmpty else {
                story.append("no card to close")
                return nil
            }
            let name = shown[arg % shown.count]
            story.append("close \(name)")
            close(panel: name)
            return up().contains(name) ? "\(name) stays after its X" : nil
        case 12:
            opens = false
            guard panels.question != nil || visit.state.closeAsked else { return nil }
            answers = true
            if visit.state.closeAsked && arg % 3 == 0 {
                story.append("yes, close")
                actions.confirmClose()
                return visit.openID == nil ? nil : "Close was confirmed and the room stays"
            }
            story.append("cancel the question")
            actions.cancelSheet()
            return asked().isEmpty ? nil : "cancelled, and still asked: \(asked())"
        default:
            opens = false
            story.append("close the menu")
            actions.closeMenu()
            return visit.state.menuOpen ? "the menu stays" : nil
        }
        return nil
    }

    private func panelRules(before: Set<String>, waiting: [String]) -> String? {
        let now = up()
        if now.count > 1 { return "more than one panel is up: \(now.sorted())" }
        var new = now.subtracting(before)
        // A person who goes leaves the list their card was opened from.
        if before.contains("person") { new.remove("card") }
        if !opens && !new.isEmpty { return "came up by itself: \(new.sorted())" }
        // Asked and not answered: still asked, while its room is open.
        if !answers && visit.openID != nil {
            for question in waiting where !asked().contains(question) { return "\(question) is gone unanswered" }
        }
        return nil
    }

    private func list(_ step: WalkStep) async {
        let ids = visit.library.rooms.map(\.id)
        let id = ids[step.arg % ids.count]
        switch step.kind % 8 {
        case 0, 1, 2, 3:
            story.append("open \(step.arg % ids.count)")
            if visit.open(id) { _ = visit.start(visit.library.room(id)!) }
        case 4:
            story.append("copy link")
            engine.holding = step.arg % 2 == 0
            links.copyLink(id)
        case 5:
            story.append("new link")
            engine.shuts = step.arg % 3 != 0
            links.askForNew(id)
        case 6:
            story.append("link arrives")
            engine.linkFails = step.arg % 3 == 0
            engine.release()
        default:
            story.append("late file")
            file(step.arg)
        }
    }

    /// A take's file arrives.
    @discardableResult
    private func file(_ arg: Int) -> String? {
        guard !engine.pending.isEmpty else { return nil }
        // The one still rolling has no file yet.
        let ready = engine.pending.count - (engine.roomFacts.isRecording ? 1 : 0)
        guard ready > 0 else { return nil }
        let folder = engine.pending.remove(at: arg % ready)
        let file = folder.appendingPathComponent("room.mp4")
        let seconds = arg % 7 == 0 ? 0.0 : 9
        taking.took(file, seconds: seconds)
        let name = folder.lastPathComponent
        let owner = owners[name]
        let kept = visit.library.rooms.filter { $0.sessionIDs.contains(name) }.map(\.id)
        if let owner, visit.library.room(owner) != nil, kept != [owner] { return "\(name) is not kept in its own room only" }
        guard seconds > 0, let owner, visit.library.room(owner) != nil else { return nil }
        let said = visit.state.saved?.file == file || visit.listSaved?.file == file
            || (visit.openID != nil && visit.openID != owner && visit.state.toast != nil)
        return said ? nil : "\(name) arrived and nothing says so"
    }

    /// The engine was asked for exactly this, and about nobody else.
    private func asked(_ expected: [String], since: Int, _ what: String) -> String? {
        let aimed = ["admit ", "turn away ", "mute ", "remove ", "allow ", "decline ", "crew ", "role "]
        let got = engine.asked.dropFirst(since).filter { call in aimed.contains { call.hasPrefix($0) } }
        return Array(got) == expected ? nil : "\(what): expected \(expected), the engine was asked \(Array(got))"
    }

    private func press(_ which: Int, _ arg: Int) -> String? {
        guard let model = current else {
            return which == 0 && arg % 6 == 0 ? closeSomehow(arg / 6) : nil
        }
        let calls = engine.asked.count
        let removed = line.removed.count
        func pick<T>(_ list: [T]) -> T? { list.isEmpty ? nil : list[arg % list.count] }
        func only(_ expected: [String]) -> String? { asked(expected, since: calls, story.last ?? "") }
        /// A press for something that is not on screen.
        func nothing() -> String? {
            engine.asked.count == calls && line.removed.count == removed ? nil
                : "\(story.last ?? "") is not on screen and reached the engine: \(engine.asked.dropFirst(calls))"
        }
        let knocks = model.knocks + model.waiting
        switch which {
        case 0:
            // Seldom, or no visit lasts long enough for anything to happen in it.
            guard arg % 6 == 0 else { return nil }
            return closeSomehow(arg / 6)
        case 1, 2:
            let allow = which == 1
            guard let knock = pick(knocks) else { return nil }
            story.append("\(allow ? "let in" : "turn away") \(knock.id)")
            if allow { actions.letIn(knock.id) } else { actions.turnAway(knock.id) }
            // Already on their way in: a second press asks nothing.
            if allow && knock.lettingIn || knock.turningAway != nil { return only([]) }
            switch RoomDoor.way(knock.id) {
            case (.call, let key)?: return only(["\(allow ? "admit" : "turn away") \(key)"])
            case (.laptop, let key)?: return only(["\(allow ? "allow" : "decline") \(key)"])
            case (.helper, let key)?: return only(["crew \(key) \(allow)"])
            default: return only([])
            }
        case 3:
            guard let all = RoomLetAll.list(model.knocks) else { return nil }
            story.append("let all in")
            actions.letAllIn(all.map(\.id))
            return only(all.filter { !$0.lettingIn }.compactMap { knock in
                switch RoomDoor.way(knock.id) {
                case (.call, let key)?: return "admit \(key)"
                case (.laptop, let key)?: return "allow \(key)"
                default: return nil
                }
            })
        case 4:
            guard let knock = pick(model.knocks) else { return nil }
            story.append("not now \(knock.id)")
            actions.notNow(knock.id)
            return only([])
        case 5, 6:
            let rows = model.people.flatMap { person in (person.menu ?? []).map { (person, $0) } }
            guard let (person, entry) = pick(rows) else { return nil }
            story.append("\(entry) \(person.id)")
            opens = true
            actions.personMenu(person.id, entry)
            let kind = person.id.split(separator: ":").first.map(String.init) ?? ""
            let key = String(person.id.dropFirst(kind.count + 1))
            // Still waiting for the same press: nothing is asked again.
            if person.wait(for: entry) != nil { return only([]) }
            switch (kind, entry) {
            case ("zoom", .mute): return only(["mute \(key)"])
            case ("crew", .makeOperator): return only(["role \(key) true"])
            case ("crew", .makeModerator): return only(["role \(key) false"])
            case ("laptop", .showScreen):
                return (line.onAirSlot == Int(key) || !engine.roomFacts.isUp) && only([]) == nil ? nil : "show \(person.id) did not show it"
            default: return only([])
            }
        case 7:
            // The "Remove Maya?" box stays up while things go on behind it.
            guard let asked = panels.question else { return nil }
            answers = true
            // The box covers the room, so no card can have changed under it: the walk presses behind it.
            opens = true
            let name = String(asked.title.dropFirst("Remove ".count).dropLast())
            let slots = line.presenters
            let guests = engine.guests, crew = engine.crew
            story.append("yes, remove \(name)")
            actions.confirmDelete()
            if panels.question != nil { return "answered, and still asked" }
            for call in engine.asked.dropFirst(calls) where call.hasPrefix("remove ") {
                let words = call.split(separator: " ")
                let who = words[1] == "crew" ? crew.first { $0.id == String(words[2]) }?.name
                    : guests.first { String($0.id) == String(words[1]) }?.name
                if let who, who != name { return "asked to remove \(name), removed \(who)" }
            }
            for slot in line.removed.dropFirst(removed) {
                let who = slots.first { $0.slot == slot }?.name
                let shown = who?.isEmpty == true ? "Presenter" : who
                if let shown, shown != name { return "asked to remove \(name), removed the laptop of \(shown)" }
            }
            return nil
        case 8:
            guard model.phase == .open, model.recording == nil, model.countdown == nil else { return nil }
            story.append("record")
            actions.record()
            return engine.countdown != nil || engine.roomFacts.isRecording ? nil : "Record did nothing"
        case 9:
            story.append("stop")
            actions.stop()
            if model.recording == nil { return nothing() }
            return engine.asksToStop || !engine.roomFacts.isRecording ? nil : "Stop did nothing"
        case 10:
            answers = true
            guard case .stopRecording? = model.sheet else { return nil }
            story.append("yes, stop")
            actions.confirmStop()
            return engine.roomFacts.isRecording ? "still recording after Stop was confirmed" : nil
        case 11:
            guard model.recording != nil else { return nil }
            story.append("pause")
            let was = engine.paused
            actions.pause()
            return engine.roomFacts.isRecording && engine.paused == was ? "Pause did nothing" : nil
        case 12:
            story.append("cancel countdown")
            actions.cancelCountdown()
            return engine.countdown == nil ? nil : "the countdown goes on"
        case 13:
            story.append("toggle countdown")
            actions.toggleCountdown()
            return nil
        case 14:
            opens = true
            story.append("put the line away")
            guard let line = model.problem else { actions.dismissProblem(); return nothing() }
            actions.dismissProblem()
            beat.run()
            return ["OK", "Later"].contains(line.button) && current?.problem == line ? "\u{201C}\(line.text)\u{201D} can\u{2019}t be put away" : nil
        case 15, 16:
            story.append(which == 15 ? "watch" : "done with the saved card")
            let had = model.justSaved != nil
            if which == 15 { actions.watchSaved() } else { actions.dismissSaved() }
            if had && visit.state.saved != nil { return "the saved card stays" }
            return had ? nil : nothing()
        case 17:
            story.append("show the laptop asked about")
            // One held behind the cable\u{2019}s question is not drawn and is still being asked.
            let asking = visit.state.laptopShows.asking != nil
            actions.showLaptop()
            return asking ? nil : nothing()
        case 18:
            story.append("laptop: not now")
            actions.laptopNotNow()
            return only([])
        case 19:
            story.append("yes, the cable")
            let chosen = visit.state.cable.chosen
            let asking = visit.state.cable.askingSlot
            actions.audience.cableYes()
            if asking == nil && visit.state.cable.chosen != chosen { return "no cable question, and the screen moved" }
            return nil
        case 20:
            guard let rows = visit.state.cable.panel?.rows, let row = pick(rows) else { return nil }
            story.append("screen plugged into \(row.slot.map(String.init) ?? "this Mac")")
            actions.audience.useLaptop(row.slot)
            return nil
        case 21:
            story.append("cable: not now")
            actions.audience.cableNotNow()
            return visit.state.cable.asking == nil ? nil : "the cable question stays"
        case 22:
            story.append("try guests again")
            guard model.problem?.kind == .remoteLost, model.problem?.button.isEmpty == false else { return nil }
            actions.retryGuest()
            return nil
        default:
            opens = true
            story.append("add a \(arg % 2 == 0 ? "participant" : "presenter")")
            actions.openAdd(arg % 2 == 0 ? .participant : .presenter)
            return nil
        }
        return nil
    }

    private func happen(_ which: Int, _ arg: Int) {
        let slot = 1 + arg % 3
        let there = line.presenters.contains { $0.slot == slot }
        func told(_ words: String) { story.append(words) }
        switch which {
        case 0, 1:
            told("the room comes up")
            if engine.roomFacts.isOpen && !engine.stopping { engine.roomFacts.isLive = true; engine.roomFacts.isSettled = true }
        case 2:
            guard engine.roomFacts.isCall else { return }
            told("someone knocks on the call")
            people += 1
            engine.waiting.append(.init(id: UInt32(people), name: laptopNames[arg % 4]))
        case 3:
            guard !engine.waiting.isEmpty else { return }
            told("a guest comes in")
            let next = engine.waiting.remove(at: arg % engine.waiting.count)
            engine.guests.append(.init(id: next.id, name: next.name))
        case 4:
            guard !engine.guests.isEmpty else { return }
            told("a guest leaves")
            engine.guests.remove(at: arg % engine.guests.count)
        case 5:
            guard engine.roomFacts.isOpen else { return }
            told("a laptop knocks")
            people += 1
            engine.roomLaptopAsked = true
            engine.laptopKnocks.append(Knock(id: "k\(people)", label: "Chrome"))
        case 6, 7:
            guard engine.roomFacts.isOpen, !there else { return }
            told("laptop \(slot) joins")
            engine.roomLaptopAsked = true
            line.join(slot, laptopNames[arg % laptopNames.count])
        case 8, 9:
            guard there else { return }
            told("laptop \(slot) shares")
            line.picturedSlots.insert(slot)
        case 10:
            guard there else { return }
            told("laptop \(slot) stops sharing")
            line.picturedSlots.remove(slot)
        case 11:
            guard there else { return }
            told("laptop \(slot) drops")
            if engine.shareTarget.kind == .presentation && line.onAirSlot == slot,
               let name = line.presenters.first(where: { $0.slot == slot })?.name {
                mustNotShow = Set(line.presenters.filter { $0.name == name && $0.slot != slot }.map(\.slot))
            }
            line.leave(slot)
            line.bigReports[slot] = nil
        case 12:
            guard there else { return }
            told("laptop \(slot)'s second screen changes")
            line.bigReports[slot] = StageBigReport(can: arg % 5 != 0, second: arg % 2 == 0,
                                                   state: [.idle, .plug, .live, .reshare, .blocked][arg / 7 % 5])
        case 13:
            told("time passes")
            clock += [1, 20, 59, 61, 600][arg % 5]
        case 14:
            // A page reloaded, gone and back between two beats.
            let up = engine.roomFacts.isUp
            guard there, let name = line.presenters.first(where: { $0.slot == slot })?.name else { return }
            told("laptop \(slot) reloads")
            let onScreen = up && engine.shareTarget.kind == .presentation && line.onAirSlot == slot
                && visit.state.sharedLaptop == name && !name.isEmpty
                && line.presenters.filter { $0.name == name }.count == 1
            let pictured = line.picturedSlots.contains(slot)
            let report = line.bigReports[slot]
            line.reload(slot)
            line.rejoin(slot)
            if pictured { line.picturedSlots.insert(slot) }
            line.bigReports[slot] = report
            if onScreen { mustShow = slot }
        case 15:
            guard engine.countdown != nil else { return }
            told("the count runs out")
            engine.roll()
        case 16:
            told("the take fails")
            if engine.roomFacts.isRecording || engine.countdown != nil {
                engine.countdown = nil; engine.stopped(); engine.takeFailure = "The recording failed."
            }
        case 17:
            guard engine.roomFacts.isRecording else { return }
            told("stopped for space")
            engine.stopped()
            engine.roomStoppedForSpace = true
            engine.roomStoppedWords = "Recording stopped: this Mac is full"
        case 18, 19:
            told("a file arrives")
            if let why = file(arg) { engine.broke.append(why) }
        case 20, 21:
            guard engine.adding != nil else { return }
            let failed = arg % 3 == 0
            told(failed ? "the call is refused" : "the call is added")
            let done = engine.adding
            engine.adding = nil
            engine.roomIsAddingCall = false
            if !failed && engine.roomFacts.isOpen && visit.openID != nil { engine.roomFacts.isCall = true }
            done?(failed ? "No." : nil)
        case 22:
            guard engine.roomFacts.isCall else { return }
            told("the call drops")
            engine.roomFacts.isCall = false
            engine.guests = []; engine.waiting = []
            engine.callEndedUnderTheRoom = true
        case 23:
            guard engine.stopping else { return }
            told("the take is saved and the room goes")
            engine.roomFacts.isStopping = false
            engine.gone()
        case 24:
            guard engine.roomFacts.isOpen, arg % 6 == 0 else { return }
            told("the room is ended from elsewhere")
            engine.closeRoom()
        case 25:
            guard let id = visit.openID, arg % 3 == 0 else { return }
            told("deleted in another copy")
            var other = RoomLibrary(folder: home, firstName: "Hall")
            other.delete(id)
            visit.library.countdownLength = 3 + arg % 5
        case 26:
            guard engine.roomFacts.isOpen, engine.crew.count < 2 else { return }
            told("a helper joins")
            people += 1
            engine.crew.append(.init(id: "c\(people)", name: laptopNames[arg % 4], kind: "phone", label: "",
                                     connected: true, role: CoHostRules.roleModerator))
        case 27:
            guard engine.roomFacts.isUp else { return }
            told("you share")
            engine.shareTarget = FakeRoom.shared(arg % 2 == 0 ? .display : .nothing)
            line.onAirSlot = nil
        case 28:
            guard engine.roomFacts.isOpen, !engine.roomFacts.isRecording else { return }
            told("a take is starting, or has")
            engine.roomFacts.takeBusy.toggle()
        case 29:
            guard engine.roomFacts.isOpen else { return }
            told("a question waits, or is answered")
            engine.roomQuestionsWaiting = arg % 2
        default:
            told("time passes")
            clock += 2
        }
    }

    // MARK: The rules

    private func rules() -> String? {
        if let why = engine.broke.first { return why }
        if engine.shareTarget.kind == .presentation, !line.presenters.isEmpty, engine.roomFacts.isUp,
           visit.openID != nil, !line.presenters.contains(where: { $0.slot == line.onAirSlot }) {
            return "what is shared is a laptop that is not there"
        }
        if visit.state.guests.inFlight && engine.adding == nil && visit.openID != nil {
            return "guests are being added and nothing is adding them"
        }
        let up = engine.roomFacts.isUp && visit.openID != nil
        if up, let slot = visit.state.cable.chosen, !line.presenters.contains(where: { $0.slot == slot }) {
            return "the audience screen is on a laptop that is not there"
        }
        if let listed = visit.listSaved?.file, listed == visit.state.saved?.file, visit.openID != nil {
            return "one take is said twice"
        }
        guard let id = visit.openID, let room = visit.library.room(id), current != nil else {
            return visit.openID != nil && visit.library.room(visit.openID!) == nil ? "the open room is not in the library" : nil
        }
        let hold = shownHold, seen = colours
        var (one, facts) = draw(room)
        var (two, _) = draw(room)
        (shownHold, colours) = (hold, seen)
        two.chatPanel.draft = one.chatPanel.draft
        if one != two { return "the same facts make two different screens" }
        one.chatPanel.draft = two.chatPanel.draft
        if facts.isUp && (one.recording != nil) != engine.roomFacts.isRecording {
            return "recording on screen is \(one.recording != nil), the engine's is \(engine.roomFacts.isRecording)"
        }
        return nil
    }

    /// Everything outstanding is answered: a closing room finishes, and the next room is as a fresh one.
    func end() async -> String? {
        engine.release()
        for _ in 0..<50 where !links.making.isEmpty { await Task.yield() }
        if !links.making.isEmpty { return "a link is waited for, for ever" }
        if visit.openID != nil { closer.close() }
        if visit.openID != nil { return "Close was pressed and the room stays" }
        for _ in 0..<3 {
            if engine.stopping { engine.roomFacts.isStopping = false; engine.gone() }
            beat.run()
        }
        if visit.life.state != .closed { return "the room never finishes closing: \(visit.life.state)" }
        while !engine.pending.isEmpty { if let why = file(engine.pending.count) { return why } }
        engine.takeFailure = nil
        engine.adding = nil; engine.roomIsAddingCall = false
        let room = visit.library.add(name: "Next")
        guard visit.open(room.id) else { return "the next room does not open" }
        func first(_ world: RoomWorld) -> RoomModel? {
            _ = world.visit.start(world.visit.library.room(room.id)!)
            world.engine.roomFacts.isLive = true
            world.engine.roomFacts.isSettled = true
            world.beat.run()
            return world.current
        }
        guard var after = first(self), let clean = try? RoomWorld() else { return "no first screen" }
        defer { clean.remove() }
        clean.visit.library = RoomLibrary(folder: home, firstName: "Hall")
        clean.colours = colours
        clean.clock = clock
        clean.engine.recordingCountdownSeconds = engine.recordingCountdownSeconds
        clean.engine.shuts = engine.shuts
        guard clean.visit.open(room.id), let fresh = first(clean) else { return "no fresh screen" }
        after.chatPanel.draft = fresh.chatPanel.draft
        after.askDraft = fresh.askDraft
        after.room = fresh.room
        return after == fresh ? nil : "the next room differs from a fresh one: \(differences(after, fresh))"
    }

    private func differences(_ a: RoomModel, _ b: RoomModel) -> String {
        zip(Mirror(reflecting: a).children, Mirror(reflecting: b).children)
            .filter { String(describing: $0.value) != String(describing: $1.value) }
            .map { "\($0.label ?? ""): \($0.value) / \($1.value)" }.joined(separator: "; ")
    }
}
