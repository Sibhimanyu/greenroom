//
//  RoomPeopleRules.swift
//  Greenroom Rooms
//
//  What starts when in a room with other people in it, and the words said when something cannot start.
//  Foundation only; compiled by the tests.
//
import Foundation

enum RoomPeopleRules {

    /// The page that comes back after Settings: the one it was opened from, so a recording being watched is still there.
    static func afterSettings(from: RoomsPage, roomOpen: Bool) -> RoomsPage {
        if roomOpen { return [.room, .watch, .roomSettings].contains(from) ? from : .room }
        return [.recordings, .watch].contains(from) ? from : .rooms
    }

    // MARK: What starts when. Opening a room starts none of it.

    /// The device server listens once "In this room" has been pressed, or while a phone is being paired.
    static func deviceServerRuns(askedInRoom: Bool, pairing: Bool) -> Bool { askedInRoom || pairing }

    /// Questions open with a take, in a room that has them on (the 20 December rule).
    static func opensQuestionsAtRecord(questionsOn: Bool, signedIn: Bool) -> Bool { questionsOn && signedIn }

    /// Closing the questions session ends its codes, which would drop a laptop or the crew: with either in the
    /// room, it closes with the room instead.
    static func closesQuestionsAtStop(laptopAsked: Bool, crewAsked: Bool) -> Bool { !laptopAsked && !crewAsked }

    enum QuestionsAtStop: Equatable {
        /// A laptop or help is in: closing would put them out, so asking stays open until the room closes.
        case keepOpen
        /// A call with neither: asking stops and the guests' link is kept for the next take.
        case pause
        /// Nobody holds a code: the session ends.
        case end
    }

    static func questionsAtStop(laptopAsked: Bool, crewAsked: Bool, isCall: Bool) -> QuestionsAtStop {
        guard closesQuestionsAtStop(laptopAsked: laptopAsked, crewAsked: crewAsked) else { return .keepOpen }
        return isCall ? .pause : .end
    }

    /// The service has no way to stop asking without also putting the laptop and crew out. So when the
    /// session is kept for them, an audience that has had the code can still ask, and the room says so.
    static func audienceCanStillAsk(hadTheCode: Bool, sessionOpen: Bool, recording: Bool, questionsOn: Bool) -> Bool {
        hadTheCode && sessionOpen && !(recording && questionsOn)
    }

    /// The helpers' service runs for a Stage session, as ever, and for a room with guests once its call is live.
    static func hostsPeople(stageSessionUp: Bool, roomIsOpen: Bool, roomIsCall: Bool, callIsLive: Bool) -> Bool {
        stageSessionUp || (roomIsOpen && roomIsCall && callIsLive)
    }

    // MARK: Who the call's picture shows

    /// With no call, a direct guest is added to the picture: you and your guests, or the screen with everyone
    /// beside it. Nil: the room's chosen layout is the picture.
    static func directScene(guests: Int, screen: Bool) -> ShotDesign? {
        if guests == 0 { return nil }
        return screen ? screenAndPeople : ShotBuiltIns.all.first { $0.id == ShotBuiltIns.everyoneID }
    }

    static let screenAndPeopleID = "rooms-screen-and-people"

    /// The screen large on the left, everyone (you too) in a column on the right. A room's own scene: it is
    /// in no library, so today's app never offers it.
    static let screenAndPeople = ShotDesign(id: screenAndPeopleID, name: "Screen and people", boxes: [
        ShotBox(id: "rooms-screen", role: .share, rect: UnitRect(x: 0.01, y: 0.05, w: 0.74, h: 0.9)),
        ShotBox(id: "rooms-people", role: .everyoneGrid, rect: UnitRect(x: 0.76, y: 0.05, w: 0.23, h: 0.9)),
    ], locked: true)

    // MARK: A guest's video that does not come

    static let lateVideoSeconds: TimeInterval = 5

    /// Who has been waited for, and since when. `waiting`: drawn in the picture now, camera on, no video yet.
    struct LateVideo: Equatable {
        private(set) var since: [UInt32: TimeInterval] = [:]

        /// Someone has waited long enough for the call's own video to stand in.
        mutating func isLate(waiting: Set<UInt32>, now: TimeInterval) -> Bool {
            since = since.filter { waiting.contains($0.key) }
            for id in waiting where since[id] == nil { since[id] = now }
            return since.values.contains { now - $0 >= RoomPeopleRules.lateVideoSeconds }
        }
    }

    // MARK: A laptop that drops

    static let laptopReturnSeconds: TimeInterval = 60

    /// The laptop on screen left and came back: it gets the screen again if it was quick and nothing else was
    /// shared since (the caller forgets the loss when something is).
    static func restoresShare(lost: String, returned: String, secondsAgo: TimeInterval) -> Bool {
        !lost.isEmpty && lost == returned && secondsAgo <= laptopReturnSeconds
    }

    // MARK: A guest

    enum Guest: Equatable {
        /// No account for people who aren't nearby: connect it, once.
        case needsAccount
        /// The room has its link.
        case link
        /// A call cannot take the room over now; why, and what to do.
        case blocked(String)
        /// The guests come into the open room.
        case add
    }

    static func guest(isCall: Bool, accountReady: Bool, recording: Bool, addsWhileRecording: Bool) -> Guest {
        if isCall { return .link }
        if recording && !addsWhileRecording { return .blocked("Stop recording to add a participant.") }
        return accountReady ? .add : .needsAccount
    }

    /// The switch for adding a guest while recording (`rooms.guestWhileRecording`): on in Debug until a real call
    /// has proved it.
    static func addsGuestWhileRecording(_ defaults: UserDefaults) -> Bool {
        #if DEBUG
        let unset = true
        #else
        let unset = false
        #endif
        return defaults.object(forKey: "rooms.guestWhileRecording") as? Bool ?? unset
    }

    static let guestsCannotJoin = "Participants can\u{2019}t join right now."
    static let tryingAgain = "Trying again\u{2026}"
    static let notOpen = "The room isn\u{2019}t open"
    static let sharedSoundUnheard = "Participants can\u{2019}t hear what you\u{2019}re sharing."

    // MARK: What a press on a notice does

    enum Fix: Equatable { case record, guests, micSettings, otherMic, freeSpace, stopSharing, unmutePresenter }

    /// Each line along the top does its own thing and nothing else.
    static func fix(for kind: RoomProblem.Kind) -> Fix? {
        switch kind {
        case .recordFailed: return .record
        case .remoteLost: return .guests
        case .micBlocked: return .micSettings
        case .micSilent: return .otherMic
        case .diskNearlyFull: return .freeSpace
        case .shareRefused: return .stopSharing
        case .presenterEcho: return .unmutePresenter
        default: return nil
        }
    }

    /// Try again never starts the presenters\u{2019} line again under somebody who is in.
    static func restartsPresenters(presentersIn: Int) -> Bool { presentersIn == 0 }

    /// The words on the bar while a room is not ready for a press.
    static func busy(up: Bool, waitingForTheLastRoom: Bool, saving: Bool, takeBusy: Bool,
                     notice: RoomPictureNotice.Kind?) -> String? {
        if !up {
            if notice == .failed || notice == .cameraBlocked { return notOpen }
            return waitingForTheLastRoom ? "Just a moment" : "Opening the room"
        }
        if saving { return "Saving the recording" }
        return takeBusy ? "Just a moment" : nil
    }

    /// Questions are opened for a take already rolling when what was missing (the sign-in) arrives. Once.
    static func opensQuestionsLate(recording: Bool, questionsOn: Bool, signedIn: Bool, openedAlready: Bool,
                                   serviceTakesAnytime: Bool? = false) -> Bool {
        opensQuestionsNow(questionsOn: questionsOn, signedIn: signedIn, recording: recording,
                          serviceTakesAnytime: serviceTakesAnytime) && !openedAlready
    }

    /// Before a take too, unless the service has said it takes questions only during one.
    static func opensQuestionsNow(questionsOn: Bool, signedIn: Bool, recording: Bool, serviceTakesAnytime: Bool?) -> Bool {
        opensQuestionsAtRecord(questionsOn: questionsOn, signedIn: signedIn) && (recording || serviceTakesAnytime != false)
    }

    // MARK: Words

    static let laptopSignedOut = "Sign in to Greenroom to show a presenter\u{2019}s screen."
    static let crewSignedOut = "Sign in to Greenroom to invite them."
    static let questionsSignedOut = "Sign in to Greenroom to take questions."
    static let guestFailed = "The link couldn\u{2019}t be made."
    static let questionsNotSaved = "Not saved until you record."
    static let questionsStayOpen = "The audience can still ask until you end the room."

    static func askLine(address: String, code: String) -> String { "Scan to ask. Or open \(address) and enter \(code)." }
}

/// A laptop that was let in and shares its screen is shown by itself when nothing else is shared; when something is,
/// the host is asked once (day 12). One per visit.
struct RoomLaptopShows: Equatable {

    struct Laptop: Equatable {
        var slot: Int
        var name: String
    }

    /// What is on the screen now.
    enum Shared: Equatable {
        case nothing
        case yourScreen
        case guest(String)
        case laptop(slot: Int)
    }

    enum Action: Equatable {
        case show(Laptop)
        /// The laptop on screen stopped or left. Nobody takes its place.
        case takeDown
    }

    /// Those whose picture is up and has been dealt with: not dealt with again until it stops.
    private var seen: Set<Int> = []
    private var waiting: [Laptop] = []
    /// The laptop on screen with its picture.
    private(set) var shown: Int?
    /// Why the last new picture was not put up, for the log; read once per step.
    private(set) var held: String?

    /// Who the question is about.
    var asking: Laptop? { waiting.first }

    /// `pictured`: every laptop whose screen is arriving, in the order of the slots.
    mutating func step(pictured: [Laptop], shared: Shared) -> [Action] {
        held = nil
        var actions: [Action] = []
        let slots = Set(pictured.map(\.slot))
        seen.formIntersection(slots)
        waiting.removeAll { !slots.contains($0.slot) }

        var now = shared
        if let was = shown, !slots.contains(was) {
            shown = nil
            if case .laptop(let slot) = shared, slot == was || !slots.contains(slot) {
                actions.append(.takeDown)
                now = .nothing
            }
        }
        if case .laptop(let slot) = now, slots.contains(slot) {
            shown = slot
            seen.insert(slot)
            waiting.removeAll { $0.slot == slot }
        }
        for laptop in pictured where !seen.contains(laptop.slot) {
            seen.insert(laptop.slot)
            // A laptop that stopped a moment ago is not replaced by one that was already waiting, but a new picture counts.
            if now == .nothing {
                actions.append(.show(laptop))
                shown = laptop.slot
                now = .laptop(slot: laptop.slot)
            } else {
                waiting.append(laptop)
                held = "\(laptop.name)\u{2019}s screen waits: \(Self.words(now, pictured)) is shared. Asked."
            }
        }
        return actions
    }

    /// Never two questions at once: the cable's goes first, this one after it.
    func question(behind cable: String?) -> Laptop? { cable == nil ? asking : nil }

    /// Choosing a laptop for the audience screen also shows it only when nothing is shared: else "Show it?" decides.
    static func choosingShows(_ shared: Shared) -> Bool { shared == .nothing }

    /// A presenter's laptop that was in the picture and is gone. `was` is nil when the host took it down; `now` is
    /// the laptop still in the picture, `arriving` those whose screens still come in.
    static func gone(was: String?, now: String?, arriving: [String], recording: Bool) -> String? {
        guard let was, was != now, !arriving.contains(was) else { return nil }
        let name = was.isEmpty ? "Presenter" : was
        return "\(name)\u{2019}s screen is no longer shown\(recording ? " or recorded" : "")."
    }

    /// "Not now", and Show: the question goes. It comes back only if they stop and share again.
    mutating func answered() { if !waiting.isEmpty { waiting.removeFirst() } }

    static func question(_ name: String) -> String { RoomLaptopWords.sharing(name) }

    private static func words(_ shared: Shared, _ pictured: [Laptop]) -> String {
        switch shared {
        case .nothing: return "nothing"
        case .yourScreen: return "your screen"
        case .guest(let name): return "\(name)\u{2019}s screen"
        case .laptop(let slot): return "\(pictured.first { $0.slot == slot }?.name ?? "another laptop")\u{2019}s screen"
        }
    }
}

extension RoomPeopleRules {
    /// Back from the browser: whether something on screen is waiting for the account.
    static func looksForAccount(addingParticipant: Bool, guests: RoomGuests, ready: Bool) -> Bool {
        if case .wanted = guests { return !ready }
        return addingParticipant && !ready
    }
}

/// Where the open room's guests are. Every room opens on its own; guests are added in place, the first time or after
/// a call that ended under it. `thenRecord`: Record on open is waiting for them.
enum RoomGuests: Equatable {
    /// Nothing asked, or they are in.
    case none
    /// Wanted, and something is missing: the room is not up yet, or there is no account. It goes on by itself.
    case wanted(thenRecord: Bool)
    case joining(thenRecord: Bool)
    /// They could not be let in, and the next press is under way.
    case failed
    case retrying
    /// The call ended under the room, being brought back, or not brought back.
    case dropped
    case comingBack
    case notBack

    /// What a room that has just come up does: who is wanted, and whether Record on open starts now. Where a
    /// guest may not be added into a recording, the recording waits for them.
    static func onOpen(keepsLink: Bool, chosen: Bool, recordOnOpen: Bool, accountReady: Bool,
                       addsWhileRecording: Bool) -> (guests: RoomGuests, recordNow: Bool) {
        guard keepsLink || chosen else { return (.none, recordOnOpen) }
        let waits = recordOnOpen && accountReady && !addsWhileRecording
        return (.wanted(thenRecord: waits), recordOnOpen && !waits)
    }

    var inFlight: Bool {
        switch self {
        case .joining, .retrying, .comingBack: return true
        default: return false
        }
    }
    /// There is a line with a button on it.
    var canTry: Bool { self == .failed || self == .dropped || self == .notBack }
    /// The room's own link may be shown already.
    var expectsACall: Bool {
        if case .wanted = self { return true }
        return inFlight
    }
    var thenRecord: Bool {
        switch self {
        case .wanted(let record), .joining(let record): return record
        default: return false
        }
    }

    /// The call is being made.
    var attempting: RoomGuests {
        switch self {
        case .failed: return .retrying
        case .dropped, .notBack: return .comingBack
        default: return .joining(thenRecord: thenRecord)
        }
    }

    func ended(joined: Bool) -> RoomGuests {
        if joined { return .none }
        return self == .comingBack ? .notBack : .failed
    }

    var problem: RoomProblem? { problem(after: .other) }

    /// `end`: why the call ended, said while it is down.
    func problem(after end: RoomCallEnd) -> RoomProblem? {
        let text: String, button: String
        var busy: String?, symbol: String?
        switch self {
        case .none, .wanted, .joining: return nil
        case .failed, .retrying:
            (text, button) = (RoomPeopleRules.guestsCannotJoin, "Try again")
            if self == .retrying { busy = RoomPeopleRules.tryingAgain }
        case .dropped, .comingBack, .notBack:
            button = RoomCallWords.restart
            text = self == .dropped ? end.words
                : (self == .comingBack ? RoomCallWords.restarting : RoomCallWords.notRestarted)
            symbol = self == .dropped ? end.symbol : RoomCallEnd.other.symbol
            if self == .comingBack { busy = RoomCallWords.restarting }
        }
        var problem = RoomProblem(kind: .remoteLost, text: text, button: button)
        problem.unavailable = busy
        problem.symbol = symbol
        // Restarting is the one thing to do there: drawn as the main press.
        problem.isMain = symbol != nil
        return problem
    }
}

/// What a room with guests posts in the call's chat while questions are open: the ask link, when that is on. A
/// question put up, taken down or answered posts nothing. It remembers for the whole room, so nothing is said twice
/// after a reconnect.
struct RoomAskPosts: Equatable {

    enum Post: Equatable {
        case everyone(String)
        /// Someone who came after the link was posted: sent to them alone.
        case one(UInt32, String)
    }

    /// The user, 25 Dec: "For now, disable the first option so that we don't publish the question links to Zoom
    /// participants. We can just extract from chat, that would be better."
    static let postsLink = false
    private let postsLink: Bool
    private var openLink: String?
    private var told: Set<UInt32> = []

    init(postsLink: Bool = Self.postsLink) { self.postsLink = postsLink }

    static func askWords(_ link: String) -> String { "Ask a question: \(link)" }
    /// The lines Greenroom writes into the chat by itself, shown quieter there.
    static func isOurOwnLine(_ text: String) -> Bool {
        text.hasPrefix(askWords("")) || text.hasPrefix(answeringWords(""))
    }
    /// Said by versions before day 30: still known, so an old line stays quiet.
    static func answeringWords(_ question: String) -> String { "Now answering: \(question)" }

    /// The call is gone. The next one may give its people the same numbers, so who was told starts again.
    mutating func callEnded() {
        openLink = nil
        told = []
    }

    /// `link`: the ask link while questions are open, else nil. `others`: everyone in the call but the host.
    /// Call it only while the chat can be written to.
    mutating func step(link: String?, others: [UInt32]) -> [Post] {
        guard let link else {
            openLink = nil
            return []
        }
        var posts: [Post] = []
        if link != openLink {
            // Nobody to tell yet: the first to arrive opens it for everyone.
            guard !others.isEmpty else { return [] }
            openLink = link
            told = Set(others)
            if postsLink { posts.append(.everyone(Self.askWords(link))) }
        } else {
            for id in others where !told.contains(id) {
                told.insert(id)
                if postsLink { posts.append(.one(id, Self.askWords(link))) }
            }
        }
        return posts
    }
}

extension RoomAskFirst {
    static func laptop(_ name: String) -> RoomPrompt { offer(RoomLaptopShows.question(name), "Show") }
}
