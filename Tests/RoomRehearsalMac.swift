import XCTest

/// The Mac of the rooms rehearsal (scripts/rooms-rehearsal.sh, `RoomRehearsalTests`).
///
/// Real: the service clients, `RoomWebLink` and its machine, `RoomHelperCodeLink`, the snapshot and its encoder, the
/// reading of the host's stream, who may press what, `RoomWebControls`, `RoomWebPress`, `LibraryClient`, and the room's
/// own beat, door, take, panels, closing and share card (`RoomWorld`). Stand-ins: the engine (camera, recorder, call),
/// and what only the app compiles — `CoHostService`\u{2019}s loop and dispatch (`RehearsalCoHost` does them here),
/// `RoomWebBeside`, `QuestionsService`, and the store\u{2019}s own share and chat.
@MainActor final class RehearsalMac: RoomWebHost, RoomHelperCodeHost, RoomShareKeptHands, RoomHelperLine {
    let world: RoomWorld
    let origin: String
    let token: String
    let since = Int64(Date().timeIntervalSince1970 * 1000)
    var link: RoomWebLink!
    var helpers: RoomHelperCodeLink!
    var crew: RehearsalCoHost?
    let card: RoomShareKeptPresses!
    /// The room\u{2019}s chat, as the store would read it from the call.
    var chat: [RoomChatLine] = []
    var micOn = true
    var shared = false
    /// The shared screen\u{2019}s cable.
    var pluggedIn = true
    var marks = 0
    var said: [String] = []
    var logged: [String] = []
    /// Private lines sent into the call, each to one row; and what was put on the clipboard.
    var privately: [(row: String, text: String)] = []
    var copied: [String] = []
    /// The private conversations with the helpers\u{2019} pages, the app\u{2019}s own.
    lazy var talk = RoomHelperChat(line: self)
    var lastFacts = RoomScreenFacts()
    /// A presenter\u{2019}s `control` channel, and the chat with them, the app\u{2019}s own.
    let presenter = RehearsalPresenter()
    lazy var presenters: RoomPresenterChat = {
        let chat = RoomPresenterChat(line: presenter)
        chat.hostName = { "Ada" }
        chat.helper = { [weak self] id in RoomPresenterChat.writer(id, people: self?.crew?.people ?? [], host: "Ada") }
        return chat
    }()
    private var roleAsked = 0
    private var switchWasOn = true
    private var rolling: (at: Date, take: Int)?
    private var beat: Task<Void, Never>?
    /// The network is off, or the Mac is asleep: nothing is sent.
    private(set) var quiet = false

    init(origin: String, token: String) throws {
        self.origin = origin
        self.token = token
        world = try RoomWorld()
        let hands = ShareHandsBox()
        card = RoomShareKeptPresses(hands: hands)
        hands.mac = self
        box = hands
        link = RoomWebLink(host: self, service: RoomWebServiceClient(rehearsalOrigin: origin))
        helpers = RoomHelperCodeLink(host: self, service: RoomHelperCodeServiceClient(rehearsalOrigin: origin))
        world.engine.roomHelperCode = helpers
        world.dress = { [unowned self] in dress(&$0); lastFacts = $0 }
        wirePicks()
        world.finish = { [unowned self] in finish(&$0) }
        world.actions.setMic = { [unowned self] in micOn = $0 }
        world.actions.sayToEveryone = { [unowned self] in
            chat.append(RoomChatLine(id: "me.\(chat.count)", name: "You", text: $0, at: Date(), mine: true, toEveryone: true))
            return true
        }
        world.actions.sayToEveryoneAs = { [unowned self] text, author in
            chat.append(RoomChatLine(id: "helper.\(chat.count)", name: author, text: text, at: Date(), toEveryone: true))
            return true
        }
        world.actions.markMoment = { [unowned self] in marks += 1 }
        world.actions.shareFacts = { [unowned self] in shareFacts(windows: $0) }
        world.actions.shareStep = { [unowned self] in shareStep($0) }
        world.actions.stopShare = { [unowned self] in shareStep(.stopShare) }
        world.actions.shareAsk = { [unowned self] in card.press($0) }
        // As `LiveRoomShareKept`: the message place\u{2019}s two buttons answer "\u{2026} is back.".
        world.actions.toastButton = { [unowned self] in card.shareAgain() }
        world.actions.toastSecondButton = { [unowned self] in card.notAgain() }
    }

    private var box: AnyObject?

    // MARK: The room

    /// The list\u{2019}s press: a room with a call in it, up.
    func openRoom() throws {
        let room = world.visit.library.rooms[0]
        world.visit.library.update(room.id) {
            $0.name = "Design weekly"
            var setup = RoomSetup()
            setup.share = RoomKeptShare(what: .screen, display: "d1", name: "LG TV")
            setup.share?.on = true
            $0.setup = setup
        }
        XCTAssertTrue(world.visit.open(room.id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(room.id))))
        world.engine.up()
        world.engine.roomFacts.isCall = true
        talk.open(UUID())
        beat = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    var isOpen: Bool { world.visit.openID != nil }

    private func tick() {
        takeFollows()
        if isOpen { world.beat.run() }
        followRoles()
        while !world.turns.isEmpty { world.turns.removeFirst()() }
        // As `closeRoomServices`: the session ends with its room.
        if !isOpen, let crew {
            self.crew = nil
            presenters.forget()
            Task { await crew.end() }
        }
        guard !quiet else { return }
        link.beat()
        helpers.beat()
        followSwitch()
        crew?.follow()
        if crew?.ready == true { talk.follow(now: ProcessInfo.processInfo.systemUptime) }
    }

    /// `CoordinatorController.setRoomCrew`, from what the stand-in engine was asked.
    private func followRoles() {
        let asked = world.engine.asked
        for line in asked.dropFirst(roleAsked) where line.hasPrefix("role ") {
            let parts = line.split(separator: " ")
            guard parts.count == 3, let crew else { continue }
            Task { await crew.setRole(String(parts[1]), operator: parts[2] == "true") }
        }
        roleAsked = asked.count
    }

    /// The stand-in recorder: its length runs, and a stopped take becomes a file of that length.
    private func takeFollows() {
        let engine = world.engine
        if engine.roomFacts.isRecording {
            if rolling == nil { rolling = (Date(), engine.takes) }
            engine.roomFacts.seconds = Int(Date().timeIntervalSince(rolling!.at))
        } else if let take = rolling {
            rolling = nil
            let file = world.home.appendingPathComponent("take-\(take.take)/room.mp4")
            world.taking.took(file, seconds: max(1, Date().timeIntervalSince(take.at).rounded()))
        }
    }

    private func dress(_ f: inout RoomScreenFacts) {
        f.micIsOn = micOn
        f.canMuteCall = world.engine.roomFacts.isCall
        f.crewAsked = crew != nil
        f.crew = crew?.people ?? []
        f.helperCode = helpers.page
        f.peopleHere = RoomPeopleHere(guests: world.engine.guests.map(\.name), laptops: [],
                                      helpers: RoomPeopleHere.helpers(crew?.people ?? []))
        f.crewNotes = crew?.records.notes ?? []
        f.questions.servicesUp = crew?.ready == true
    }

    private func finish(_ m: inout RoomModel) {
        followPicks(&m)
        m.chat = chat
        m.shareAsk = card.follow()
        if let words = card.again(sharedNow), RoomModel.saysAgain(asksShare: m.asksShare, countdown: m.countdown) {
            m.toast = RoomToast(text: words, button: RoomShareAgain.button, second: RoomShareAgain.notNow)
        }
    }

    /// The switch in Room settings.
    func setWebControl(_ on: Bool) {
        guard let id = world.visit.openID else { return }
        world.visit.library.update(id) { $0.webControl = on }
    }

    private var switchOn: Bool { world.current?.room.webControl != false }

    /// As `RoomWebBeside.followSwitch`.
    private func followSwitch() {
        guard isOpen, switchOn != switchWasOn else { return }
        switchWasOn = switchOn
        guard !switchOn, let crew else { return }
        let ending = RoomWebOff.ending(madeForWeb: true, helpersInvited: false, laptopAsked: false, questionsOn: false)
        guard ending == .end else { return }
        self.crew = nil
        Task { await crew.leaveForTheSwitch() }
    }

    func setQuiet(_ on: Bool) {
        quiet = on
        if on { crew?.pause() } else { crew?.resume(); link.wake(); helpers.wake() }
    }

    func stop() {
        beat?.cancel()
        crew?.pause()
        world.remove()
    }

    // MARK: RoomWebHost (as `RoomWebBeside`)

    var webFacts: RoomWebFacts {
        var facts = RoomWebFacts()
        facts.account = token
        guard isOpen else { return facts }
        facts.opening = 1
        facts.since = since
        facts.allowed = world.current.map { $0.room.webControl != false } ?? false
        facts.name = world.current?.room.name ?? ""
        facts.recording = !world.engine.roomFacts.isRecording ? .off : world.engine.paused ? .paused : .on
        facts.recordingMs = rolling.map { Int(Date().timeIntervalSince($0.at) * 1000) } ?? 0
        facts.people = 1 + world.engine.guests.count + RoomPeopleHere.helpers(crew?.people ?? []).count
        facts.session = readySession
        return facts
    }

    private var readySession: String {
        guard let crew, crew.ready, crew.hasPublished else { return "" }
        return crew.row ?? ""
    }

    var webOwnerHere: Bool { crew?.people.contains(where: \.isOwner) == true }
    func webAllowsOwner(_ allowed: Bool?) { crew?.setOwnerAllowed(allowed) }
    func webSayControlled() { said.append(RoomWebLink.controlledWords) }
    func webLog(_ words: String) { logged.append(words) }

    func webForget(session: String) {
        guard crew?.row == session else { return }
        crew?.pause()
        crew = nil
    }

    func webConnect() async -> String? {
        let failed = "Greenroom could not reach the service."
        if crew == nil {
            let made = RehearsalCoHost(mac: self)
            crew = made
            guard await made.start(title: world.current?.room.name ?? "Room") else {
                if crew === made { crew = nil }
                return failed
            }
        }
        for _ in 0..<80 {
            if !readySession.isEmpty { return nil }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return failed
    }

    // MARK: RoomHelperCodeHost

    var helperFacts: RoomHelperCodeFacts {
        let web = webFacts
        return RoomHelperCodeFacts(account: web.account, opening: web.opening, room: web.allowed ? link.heardRoom : nil)
    }

    func helperConnect() async -> String? { await webConnect() }
    func helperSay(_ words: String) { said.append(words) }

    // MARK: The share (the store\u{2019}s, stood in)

    func shareFacts(windows: Bool) -> RoomShareFacts {
        let own = RoomShareDisplay(id: "d0", name: "Built-in Display", isMain: true)
        var f = RoomShareFacts(displays: pluggedIn ? [own, RoomShareDisplay(id: "d1", name: "LG TV", isMain: false)] : [own])
        f.sharing = shared
        f.live = shared
        f.recording = world.engine.roomFacts.isRecording
        return f
    }

    var sharedNow: RoomKeptShare? { shared ? RoomKeptShare(what: .screen, display: "d1", name: "LG TV") : nil }

    /// The shared screen is pulled out: sharing stops, as the app stops it.
    func unplug() {
        pluggedIn = false
        shareStep(.stopShare)
    }

    func shareStep(_ step: RoomShareStep) {
        switch step {
        case .screen, .window, .whiteboard: shared = true; world.engine.shareTarget = FakeRoom.shared(.display)
        case .stopShare: shared = false; world.engine.shareTarget = FakeRoom.shared(.nothing)
        case .record: world.engine.recordTake()
        case .chooseWindow: break
        }
    }
}

/// `RoomShareKeptPresses` holds its hands weakly, and takes them before the Mac is whole.
@MainActor private final class ShareHandsBox: RoomShareKeptHands {
    weak var mac: RehearsalMac?
    func shareFacts(windows: Bool) -> RoomShareFacts { mac?.shareFacts(windows: windows) ?? RoomShareFacts() }
    var sharedNow: RoomKeptShare? { mac?.sharedNow }
    func shareStep(_ step: RoomShareStep) { mac?.shareStep(step) }
}
