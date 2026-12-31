//
//  RoomJoiningRules.swift
//  Greenroom Rooms
//
//  Setting up and joining: what a press for a guest leads to, the access card, who is here, what is wrong and the
//  words for each. Foundation only; compiled by the tests.
//
import Foundation

// MARK: A press for a guest

extension RoomPeopleRules {
    enum Join: Equatable {
        case nothing
        case say(String)
        /// Show the guest page, which says what is missing. Never the press that led here: that was a ring.
        case showGuestPage
        case linked
        case add
    }

    static func join(_ guests: RoomGuests, _ guest: Guest) -> Join {
        switch guest {
        case .blocked(let why): return guests.canTry ? .say(why) : .nothing
        case .needsAccount: return guests.canTry ? .showGuestPage : .nothing
        case .link: return .linked
        case .add: return .add
        }
    }

    // MARK: Why guests can't join, in plain words and never a code

    static let noInternetForGuests = "No internet. Participants can\u{2019}t join until you\u{2019}re back online."
    static let busyForGuests = "The service is busy. Try again in a moment."

    /// `why` is the engine's own text: read for its kind, never shown unless it is already plain words.
    static func whyNoGuests(_ why: String, online: Bool, accountReady: Bool, plain: [String] = []) -> String {
        if !online { return noInternetForGuests }
        if plain.contains(why) { return why }
        let text = why.lowercased()
        if ["offline", "internet", "network connection"].contains(where: text.contains) { return noInternetForGuests }
        let account = ["sign in", "signed in", "token", "authoriz", "authentic", "permission", "credential", "account"]
        if !accountReady || account.contains(where: text.contains) { return RoomGuestLink.accountRanOut }
        return busyForGuests
    }
}

// MARK: Connecting, waiting and pressing

extension RoomPeopleRules {
    enum ConnectStep: Equatable { case signIn, connections }

    /// The page in the browser can only finish for a signed-in Mac.
    static func connect(signedIn: Bool) -> ConnectStep { signedIn ? .connections : .signIn }

    static let connectForGuests = "Connect your Zoom account"

    /// A room that has a guest link opened, and nobody can get in by it: the account ran out, or was signed out,
    /// since the last time. Said once, with the way back.
    static func guestsShutOut(waiting: Bool, hasLink: Bool, accountReady: Bool, signedIn: Bool) -> RoomProblem? {
        guard waiting, hasLink, !accountReady else { return nil }
        return RoomProblem(kind: .remoteLost,
                           text: signedIn ? RoomGuestLink.accountRanOut : "You\u{2019}re signed out, so participants can\u{2019}t join.",
                           button: signedIn ? connectForGuests : "Sign in", second: "Later")
    }

    /// The room's own link leads nowhere: the direct line can't be had, and no call has been started for the link
    /// to fall back to. Try again starts one. It goes by itself when the line comes back.
    static func directLineDown(gaveUp: Bool, isCall: Bool, hasLink: Bool, accountReady: Bool) -> RoomProblem? {
        guard gaveUp, !isCall, hasLink, accountReady else { return nil }
        return RoomProblem(kind: .remoteLost, text: guestsCannotJoin, button: "Try again")
    }

    /// The line above: its button connects, and Later lets the guests go from this visit.
    static func isShutOut(_ line: RoomProblem) -> Bool {
        line.kind == .remoteLost && (line.button == connectForGuests || line.button == "Sign in")
    }

    static func guestPage(isCall: Bool, accountReady: Bool, failed: Bool, why: String?, link: String?,
                          copied: Bool) -> RoomGuestPage {
        if !isCall && !accountReady { return .needsAccount }
        if failed { return .failed(why ?? guestFailed) }
        guard let link, !link.isEmpty else { return .gettingLink }
        return .ready(link: link, copied: copied)
    }

    /// Whether the clock opens a room that is not asked for yet: one opened while the last was still being saved.
    static func opensNow(asked: Bool, failed: Bool, access: RoomAccessAsk, undetermined: Bool,
                         roomIsOpen: Bool, lastRoomBusy: Bool) -> Bool {
        !asked && !failed && access.mayTry(undetermined: undetermined) && !roomIsOpen && !lastRoomBusy
    }

    enum MicPress: Equatable { case openSettings, set(Bool) }

    /// With macOS refusing, turning it on can only mean going to where it is allowed.
    static func micPress(on: Bool, blocked: Bool) -> MicPress { on && blocked ? .openSettings : .set(on) }

    /// "Try again" on a line about questions, a laptop or help.
    struct Retry: Equatable {
        /// Start the services afresh. Never under people who are in: their codes would end.
        var restart = false
        var openQuestions = false
    }

    static func retry(peopleHere: Bool, crewAsked: Bool, hadCode: Bool, questionsOn: Bool, recording: Bool) -> Retry {
        Retry(restart: !peopleHere, openQuestions: crewAsked || hadCode || (questionsOn && recording))
    }

    /// The recording time, pressed. From another page it goes to the room with its card up; on the room it opens
    /// and shuts.
    static func recordingCardOpens(page: RoomsPage, showing: Bool) -> Bool { page != .room || !showing }

    /// Where Back goes from a recording: the room only when it was opened from the room.
    static func watchBack(from page: RoomsPage) -> RoomsPage {
        [.room, .roomSettings].contains(page) ? .room : .recordings
    }

    /// The one link's address could not be made while someone waits on the guest page: the call link is used.
    static func fallsBackToTheCall(addingGuest: Bool, oneLink: Bool, gaveUp: Bool, isCall: Bool, guests: RoomGuests) -> Bool {
        addingGuest && oneLink && gaveUp && !isCall && guests == .none
    }

    static func savedWords(room: String, seconds: Int) -> String {
        "\(room) is saved, \(RoomsClock.mmss(seconds))"
    }
}

/// Something asked for before the room was up, done once it is.
struct RoomLater: Equatable {
    private var wanted = false

    mutating func want() { wanted = true }

    mutating func take(roomIsOpen: Bool) -> Bool {
        guard wanted && roomIsOpen else { return false }
        wanted = false
        return true
    }
}

// MARK: At the door

/// "Not now" keeps someone waiting without asking again. Knocks say how someone came by the start of their id.
struct RoomDoor: Equatable {
    enum Way: Equatable { case direct, call, laptop, helper }

    static func way(_ knock: String) -> (way: Way, key: String)? {
        for (start, way) in [("direct:", Way.direct), ("zoom:", .call), ("laptop:", .laptop), ("crew:", .helper)]
        where knock.hasPrefix(start) { return (way, String(knock.dropFirst(start.count))) }
        return nil
    }

    private(set) var later: Set<String> = []

    /// Names, not ids: the call gives someone a new number each time they come back.
    private(set) var turnedAway: Set<String> = []

    mutating func refused(_ name: String) { turnedAway.insert(Self.same(name)) }
    mutating func welcomed(_ name: String) { turnedAway.remove(Self.same(name)) }
    func wasTurnedAway(_ name: String) -> Bool { turnedAway.contains(Self.same(name)) }
    static func same(_ name: String) -> String { name.trimmingCharacters(in: .whitespaces).lowercased() }

    mutating func notNow(_ knock: String) { later.insert(knock) }
    mutating func answered(_ knock: String) { later.remove(knock) }

    /// Takes those told "Not now" out of the asking. Someone who left and knocks again is asked about again.
    mutating func sort(_ knocks: inout [RoomKnock]) -> [RoomKnock] {
        later.formIntersection(knocks.map(\.id))
        let waiting = knocks.filter { later.contains($0.id) }
        knocks.removeAll { later.contains($0.id) }
        for i in knocks.indices { knocks[i].wasTurnedAway = turnedAway.contains(Self.same(knocks[i].name)) }
        return waiting
    }
}

// MARK: Which line is said

/// Only one line is on the picture and above the sharing bar. When several are due it is the one to act on now.
struct RoomLines {
    /// The call has not confirmed a microphone or camera turned off: nothing is said before this.
    var stillLive: RoomProblem?
    var guests: RoomProblem?
    var takeFailed: RoomProblem?
    var trouble: [RoomProblem] = []
    var woke: RoomProblem?
    var micLost: RoomProblem?
    var guestSound: RoomProblem?
    /// Someone can't hear you, or what you share: it is being tried again, so there is nothing to press.
    var unheard: RoomProblem?
    var stopped: RoomProblem?
    /// This recording is in Documents because the chosen folder can't take it.
    var folder: RoomProblem?
    var nearlyFull: RoomProblem?
    var battery: RoomProblem?

    /// The recording first, then what stops you being heard, then space and the battery, then the guests, then what is only worth
    /// knowing.
    var ordered: [RoomProblem] {
        func said(_ kind: RoomProblem.Kind) -> RoomProblem? { trouble.first { $0.kind == kind } }
        return [stillLive, stopped, said(.micBlocked), takeFailed, nearlyFull, battery, guests, unheard, micLost, said(.micSilent), folder, woke,
                said(.cameraGone), said(.offline), said(.presenterLost), said(.presenterService), said(.remoteLost), said(.guestLost), said(.presenterEcho), guestSound, said(.guestStopped)].compactMap { $0 }
    }

    /// A line with nothing to press never hides one with a button.
    var first: RoomProblem? {
        let all = ordered
        return all.first { !$0.button.isEmpty } ?? all.first
    }

    // MARK: Putting a line away

    enum Dismissal: Equatable { case trouble(RoomProblem.Kind), stopped, folder, wake, micLost, space, battery, takeFailed, nothing }

    /// What "OK" or "Later" puts away: the line that is shown, never one behind it.
    static func dismissal(of line: RoomProblem, stopped: String?, folder: String?, wake: String?,
                          micLost: String? = nil) -> Dismissal {
        if line.kind == .batteryLow { return .battery }
        if line.text == stopped { return .stopped }
        if line.text == folder { return .folder }
        if line.text == wake { return .wake }
        if let micLost, line.kind == .recordFailed, line.text.hasPrefix(micLost + " was disconnected.") { return .micLost }
        if line.kind == .recordFailed && line.button == "Try again" { return .takeFailed }
        if [.cameraGone, .offline, .remoteLost, .micSilent, .guestLost, .presenterEcho, .presenterLost, .presenterService].contains(line.kind) { return .trouble(line.kind) }
        return line.kind == .diskNearlyFull ? .space : .nothing
    }
}

// MARK: The access card

/// Where the question for the camera and microphone is.
enum RoomAccessAsk: Equatable {
    case none
    /// Our card is up.
    case card
    /// macOS is asking.
    case asking

    /// What a try at opening the room does. `undetermined`: macOS has not been answered for one of them.
    func opening(undetermined: Bool) -> (next: RoomAccessAsk, goOn: Bool) {
        guard undetermined else { return (.none, true) }
        return (self == .asking ? .asking : .card, false)
    }

    /// macOS has something left to ask before a room can open. With the camera refused there is nothing: the
    /// microphone is not asked for, for a room that can't open.
    static func undetermined(cameraAsked: Bool, cameraAllowed: Bool, micAsked: Bool) -> Bool {
        !cameraAsked || (cameraAllowed && !micAsked)
    }

    /// Whether the clock may try to open the room.
    func mayTry(undetermined: Bool) -> Bool { self == .none || (self == .card && !undetermined) }
}

// MARK: Who is here

// MARK: A camera that can't be used

/// Why the room has no camera. Never a wall: the card that says it also opens the room without one.
enum RoomCameraTrouble: Equatable {
    case refused
    case missing
    /// Another app has it and will not share it: its name.
    case inUse(String)

    static func now(hasCamera: Bool, refused: Bool, busy: String?) -> RoomCameraTrouble? {
        if !hasCamera { return .missing }
        if refused { return .refused }
        return busy.map { .inUse($0) }
    }

    static let carryOn = "Carry on without a camera"
    static let settings = "Open Camera settings"
    static let tryAgain = "Try again"

    var card: RoomPictureNotice {
        let title: String, text: String, button: String
        switch self {
        case .refused:
            (title, button) = ("Greenroom can\u{2019}t see your camera", Self.settings)
            text = "macOS is blocking it. Turn \(AppIdentity.appName) on under Camera, or carry on without it."
        case .missing:
            (title, button) = ("This Mac has no camera", Self.tryAgain)
            text = "Connect one, or carry on without it."
        case .inUse:
            (title, button) = ("Your camera is in use", Self.tryAgain)
            text = "Another app has it and won\u{2019}t share it. Close that app, or carry on without a camera."
        }
        return RoomPictureNotice(kind: .cameraBlocked, title: title, text: text, button: button, second: Self.carryOn)
    }
}

/// Everyone closing the room would put out, however they came. Back, the window, Quit and Delete all ask this.
struct RoomPeopleHere: Equatable {
    var guests: [String] = []
    var waiting: [String] = []
    var laptops: [String] = []
    var helpers: [String] = []

    var names: [String] { guests + laptops + helpers + waiting }
    var isEmpty: Bool { names.isEmpty }
}

// MARK: Quit

extension RoomSessionRules {
    static func quitQuestion(recording: Bool, disconnects: [String], uploading: Bool, waiting: String = "",
                             meeting: Bool = false, linkKept: Bool = true, linkSent: Bool = false,
                             unsaved: Bool = false, work: String? = nil)
        -> RoomPrompt {
        let ends = meeting || !disconnects.isEmpty
        var parts: [String] = []
        if recording { parts.append("The recording is saved first.") }
        if !disconnects.isEmpty { parts.append("\(RoomRecordingRules.names(disconnects)) will be disconnected.") }
        else if meeting { parts.append(nobodyElse(linkKept: linkKept, linkSent: linkSent)) }
        if !waiting.isEmpty { parts.append(waiting) }
        if uploading { parts.append("A YouTube upload in progress is cancelled too.") }
        if let work { parts.append(work) }
        if unsaved { parts.append(RoomAskFirst.unsavedLost) }
        let title = ends ? "End the meeting and quit?" : (recording ? "Quit while recording?" : "Quit Greenroom?")
        return RoomPrompt(title: title, text: parts.joined(separator: " "), presses: [
            RoomPress(ends ? "End meeting and quit" : "Quit", .destructive),
            RoomPress(recording ? RoomPrompt.keepRecording : RoomPrompt.cancel, .wayOut),
        ])
    }
}

// MARK: Closing the room

// MARK: Questions waiting

/// Which questions the service keeps: those asked, shown or answered while a take was running. The rest go with
/// the room. The host's list does not say which, so it is noted as they come.
struct RoomQuestionsKept {
    private var seen: Set<String> = []
    private var kept: Set<String> = []

    mutating func follow(_ questions: [(id: String, waits: Bool)], recording: Bool) {
        for question in questions {
            if recording && (!question.waits || !seen.contains(question.id)) { kept.insert(question.id) }
            seen.insert(question.id)
        }
    }

    /// True when closing loses at least one of these.
    func loses(_ waiting: [String]) -> Bool { waiting.contains { !kept.contains($0) } }
}

extension RoomSessionRules {
    /// `go`: the service deletes them with the room. Empty when nothing waits.
    static func waitingWords(_ count: Int, go: Bool) -> String {
        guard count > 0 else { return "" }
        let one = count == 1
        return "\(count) \(one ? "question is" : "questions are") waiting."
            + (go ? " \(one ? "It goes" : "They go") when you end the room." : "")
    }
}

// MARK: Closing the window on people

extension RoomSessionRules {
    /// Keeping it running is offered only when there is something to come back to: people inside, or a recording.
    /// Someone still waiting outside has nothing to lose by the room closing.
    static func closeQuestion(recording: Bool, here: RoomPeopleHere, waiting: String = "", meeting: Bool = false,
                              linkKept: Bool = true, linkSent: Bool = false)
        -> (text: String, choices: [CloseChoice]) {
        var parts: [String] = []
        if !here.isEmpty { parts.append("\(RoomRecordingRules.names(here.names)) will be disconnected.") }
        else if meeting { parts.append(nobodyElse(linkKept: linkKept, linkSent: linkSent)) }
        if !waiting.isEmpty { parts.append(waiting) }
        if recording { parts.append("Your recording is saved first.") }
        var text = parts.joined(separator: " ")
        let inside = !(here.guests + here.laptops + here.helpers).isEmpty
        // With the link open, leaving it running keeps it working.
        guard recording || inside || !waiting.isEmpty || meeting && here.isEmpty else { return (text, [.end, .stay]) }
        text += " Or keep it running in the small bar."
        return (text, [.end, .leave, .stay])
    }
}
