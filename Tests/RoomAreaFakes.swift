import XCTest

/// One stand-in for the engine, for a room's life and each area of it: a press does to its facts what the engine
/// would, and writes down that it was asked.
@MainActor class FakeRoom: RoomEngine, RoomLaptopEngine, RoomEntranceEngine, RoomLinkEngine, RoomTakingEngine, RoomBeatEngine, RoomPanelEngine, RoomClosingEngine {
    var recordingCountdown: Int?
    var isSavingRecording = false
    var roomPeopleHere = RoomPeopleHere()
    var appCountdown = 3
    var appBackground = RoomBackground()
    /// The room\u{2019}s own pictures: the app\u{2019}s own one picture, and what the chooser would give back.
    var ownBackgroundFile: URL?
    var roomAppData: URL?
    var chosenFile: URL?
    func chooseRoomPictureFile(_ done: @escaping @MainActor (URL) -> Void) {
        asked.append("choose a picture")
        if let chosenFile { done(chosenFile) }
    }
    func chooseRoomCountdown(_ seconds: Int) { recordingCountdownSeconds = seconds }
    var roomQuestionsWaiting = 0
    var roomQuestionsWords = ""
    func switchRoomQuestionsOff() { asked.append("questions off") }
    var disarmed = 0
    func disarmExit() { disarmed += 1 }
    /// How often a room that had gone was made to go quiet.
    var hushed = 0
    func hushRoom() { hushed += 1 }
    var roomQuestionsLostIfOff = 0
    /// The room\u{2019}s link lets people in with no call.
    var linkLetsIn = false
    var roomMeetingIsOpen: Bool { roomFacts.isCall || linkLetsIn }
    // The beat.
    var roomLinkSay: String?
    var roomLinkReplaced = false
    var roomLinkOpen = false
    var roomQuestionsOn = false
    var roomZoomReady = true
    var roomLaptopKnocking = false
    var roomCrewKnocks = 0
    var callEndedUnderTheRoom = false
    var audienceCanStillAsk = false
    func askForRoomDevices() { asked.append("devices") }
    // The second camera\u{2019}s, for `RoomSecondCameraWalkTests` to answer.
    var mainCameraUID: String? { nil }
    var roomPhonesNow: RoomPhonesNow { RoomPhonesNow() }
    func roomCameraName(_ uid: String) -> String? { nil }
    func followRoomSecondCamera(_ uid: String?, call: RoomCallCameras) {}
    var peopleSee = RoomPeopleSee()
    func followRoomPeopleSee(_ wanted: RoomPeopleSee) { peopleSee = wanted }
    var roomPictureBlurry = false
    func takeRoomCallEnded() -> Bool {
        defer { callEndedUnderTheRoom = false }
        return callEndedUnderTheRoom
    }
    func followOneLink(roomID: UUID, name: String, meetingURL: String?) {}
    func roomAudienceCanStillAsk(questionsOn: Bool) -> Bool { audienceCanStillAsk && questionsOn }

    var roomFacts = RoomEngineFacts()
    var shareTarget: ShareTarget = FakeRoom.shared(.nothing)
    var roomLaptopAsked = false
    var roomLaptopServed = true
    var roomGuestSharing: String?
    var asked: [String] = []
    var logged: [String] = []
    weak var line: FakeLaptopLine?

    // The door and the guests.
    var roomIsAddingCall = false
    var attachStillWanted = true
    var roomTakeUnderWay = false
    var oneLinkIsInUse = false
    var oneLinkGaveUp = false
    let roomPlainGuestWords: [String] = []
    var roomSignedIn = false
    var roomAudienceHadCode = false
    var roomQuestionsTakeAnytime: Bool?
    /// The call being added, answered by the test.
    var adding: ((String?) -> Void)?
    var directAnswer = RoomKnockAnswer.notOurs
    var directAsked: [String] = []
    /// Call ids that have gone before the press reaches them.
    var gone: Set<UInt32> = []

    func addCallToRoom(done: @escaping (String?) -> Void) { asked.append("add call"); adding = done }
    var prepared: [String] = []
    func prepareRoomCall() { prepared.append("ready") }
    func forgetRoomCallPrep() { prepared.append("forget") }
    func oneLinkCallFailed() { asked.append("call failed") }
    func askForRoomLaptop() { asked.append("laptop"); roomLaptopAsked = true }
    func openRoomQuestionsIfWanted(rolling: Bool) { asked.append("questions") }
    func answerDirectKnock(_ knock: String, allow: Bool) -> RoomKnockAnswer {
        if knock.hasPrefix("direct:") { directAsked.append(knock) }
        return knock.hasPrefix("direct:") ? directAnswer : .notOurs
    }
    func admitToCall(_ id: UInt32) -> Bool { asked.append("admit \(id)"); return !gone.contains(id) }
    func turnAwayFromCall(_ id: UInt32) -> Bool { asked.append("turn away \(id)"); return !gone.contains(id) }
    func muteInCall(_ id: UInt32) -> Bool { asked.append("mute \(id)"); return !gone.contains(id) }
    var refusesAsks = false
    func lowerHandInCall(_ id: UInt32) -> Bool { asked.append("lower \(id)"); return !refusesAsks }
    func askInCall(_ id: UInt32, _ entry: RoomPersonMenu) -> Bool { asked.append("\(entry) \(id)"); return !refusesAsks }
    func removeFromCall(_ id: UInt32) -> Bool { asked.append("remove \(id)"); return !gone.contains(id) }
    /// Set: letting a laptop in is refused, true for no place left. `laptopLater` keeps the refusal to be said by the test.
    var laptopRefusal: Bool?
    var laptopLater: ((Bool) -> Void)?
    func answerRoomLaptop(_ key: String, allow: Bool, refused: @escaping (_ full: Bool) -> Void) {
        asked.append("\(allow ? "allow" : "decline") \(key)")
        laptopLater = refused
        if allow, let laptopRefusal { refused(laptopRefusal) }
    }
    func admitRoomCrew(_ key: String, allow: Bool) { asked.append("crew \(key) \(allow)") }
    func setRoomCrew(_ id: String, operator isOperator: Bool) { asked.append("role \(id) \(isOperator)") }
    func removeRoomCrew(_ id: String) { asked.append("remove crew \(id)") }
    var roomHelperCode: RoomHelperCodeLink?
    var refusesMuteAll = false
    var lockRefused = false
    var lockedCall: Bool?, onlyYouShares: Bool?
    func lockCall(_ locked: Bool) -> Bool { if !lockRefused { lockedCall = locked }; return !lockRefused }
    func chooseRoomOnlyYouShare(_ on: Bool) { onlyYouShares = on }
    func muteEveryoneInCall() -> Bool { asked.append("mute everyone"); return !refusesMuteAll }
    func actOnOneLink(_ person: String, _ entry: RoomPersonMenu) -> Bool {
        guard person.hasPrefix("direct:"), [.mute, .askUnmute, .askVideo].contains(entry) else { return false }
        asked.append("\(entry) \(person)")
        return true
    }
    func oneLinkID(_ key: String) -> UInt32? { nil }
    func toggleRoomCamera(_ uid: String) -> String? { nil }
    func setRoomPhoneMic(_ uid: String, on: Bool) { asked.append("phone mic \(on)") }
    func removeWifiDevice(uid: String) { asked.append("remove device") }

    // The list's links.
    let roomOldLinkStaysWords = "The old one stays."
    var linkFails = false
    var shuts = true
    struct Offline: Error {}

    func guestLink(for id: UUID) async throws -> String {
        asked.append("make link")
        if linkFails { throw Offline() }
        return "call-link"
    }
    func oneLinkPage(for id: UUID) async -> String? { "page-link" }
    func shutOneLink(_ id: UUID) async -> Bool { asked.append("shut"); return shuts }
    func makeNewRoomLink(_ id: UUID) async throws -> Bool { asked.append("new link"); return false }
    func roomLinkProblem(_ error: Error) -> String { "No link." }

    // A take.
    var recordingCountdownSeconds = 3
    var roomStoppedWords: String?
    var roomStoppedForSpace = false
    var roomFolderWords: String?
    var roomWakeWords: String?
    var roomSpaceMinutes: Int?
    var roomSpaceDismissed = false
    var roomMicLost: String?
    var roomMicLostPutAway = false
    var roomFolderPutAway = false
    var takeFailure: String?
    var roomNextInDocuments = false
    func cancelRecordingCountdown() { asked.append("cancel countdown") }
    func togglePauseRecording() { asked.append("pause") }
    func requestStopRecording() { asked.append("ask to stop") }
    func confirmExitAsk() { asked.append("stop"); roomFacts.isRecording = false }

    static func shared(_ kind: ShareTarget.Kind) -> ShareTarget {
        var target = ShareTarget()
        target.kind = kind
        return target
    }

    func up() { roomFacts.isOpen = true; roomFacts.isLive = true; roomFacts.isSettled = true }

    func openRoom(_ opening: RoomOpening) -> Bool {
        guard !roomFacts.isOpen else { return false }
        asked.append("open \(opening.name)")
        roomFacts.isOpen = true
        return true
    }
    func closeRoom() { asked.append("close"); roomFacts = RoomEngineFacts(); shareTarget = Self.shared(.nothing) }
    func recordTake() { asked.append("record"); roomFacts.isRecording = true }
    func forgetTakeFailure() {}
    func takeStartFailure() -> String? { nil }
    func retireLink(_ room: UUID) { asked.append("retire") }

    func shareRoomLaptop(_ slot: Int) {
        asked.append("show laptop \(slot)")
        shareTarget = Self.shared(.presentation)
        line?.onAirSlot = slot
    }
    func stopRoomShare() {
        asked.append("stop share")
        shareTarget = Self.shared(.nothing)
        line?.onAirSlot = nil
    }
    func nameRoomLaptop(overGuest: Bool?) {}
    var roomGuestScreens: [RoomLaptopShows.Laptop] = []
    var guestPut: Int?
    /// A call guest\u{2019}s share, and the one that was up when the guest\u{2019}s screen was put up.
    var callShare: UInt32?
    private var overCall: UInt32?
    /// As the engine answers: only while they share, and never over a share of the host\u{2019}s.
    var roomGuestShown: Int? {
        GuestLinkRules.guestInPicture(hostShares: shareTarget.kind != .nothing, callShare: callShare, over: overCall)
            && roomGuestScreens.contains { $0.slot == guestPut } ? guestPut : nil
    }
    func showRoomGuest(_ slot: Int?) {
        asked.append(slot.map { "show guest \($0)" } ?? "take guest down")
        guestPut = slot
        overCall = slot == nil ? nil : callShare
    }
    func guestShares(_ slot: Int, _ name: String) { roomGuestScreens.append(.init(slot: slot, name: name)) }
    func guestStops(_ slot: Int) { roomGuestScreens.removeAll { $0.slot == slot } }
    func log(_ line: String) { logged.append(line) }
}

@MainActor final class FakeLaptopLine: RoomLaptopLine {
    var presenters: [HotSwitchRules.Presenter] = []
    var away: [HotSwitchRules.Presenter] = []
    /// As `PresenterRTC` holds them.
    private var passes = HotSwitchRules.Passes()
    var picturedSlots: Set<Int> = []
    var onAirSlot: Int?
    var bigReports: [Int: StageBigReport] = [:]
    var presenterCode: String? = "ABCD"
    var removed: [Int] = []
    var told: (chosen: Int?, ask: Int, chat: [String])?
    var next: Bool?
    func laptopNext(_ wanted: Bool) { next = wanted }

    /// Somebody new, let in by a knock.
    func join(_ slot: Int, _ name: String, sharing: Bool = false) {
        away.removeAll { $0.slot == slot }
        presenters.removeAll { $0.slot == slot }
        presenters.append(passes.joined(slot, allowed: name, pass: nil, was: nil))
        if sharing { picturedSlots.insert(slot) }
    }
    /// Their page reloads: a "bye" with no goodbye. `rejoin` is the "joined" on the kept pass.
    func reload(_ slot: Int) {
        if let gone = presenters.first(where: { $0.slot == slot }) { away = HotSwitchRules.away(away, left: gone) }
        leave(slot)
        bigReports[slot] = nil
    }
    func rejoin(_ slot: Int) {
        away.removeAll { $0.slot == slot }
        presenters.removeAll { $0.slot == slot }
        presenters.append(passes.joined(slot, allowed: nil, pass: nil, was: nil))
    }
    /// Their page\u{2019}s "hidden" word.
    func hide(_ slot: Int, _ on: Bool) {
        passes.hide(slot, on)
        if let i = presenters.firstIndex(where: { $0.slot == slot }) { presenters[i].hidden = on }
    }
    func leave(_ slot: Int) {
        presenters.removeAll { $0.slot == slot }
        picturedSlots.remove(slot)
        if onAirSlot == slot { onAirSlot = nil }
    }
    func removePresenter(slot: Int?) {
        removed.append(slot ?? -1)
        passes.forget(slot ?? -1)
        away.removeAll { $0.slot == slot }
        leave(slot ?? -1)
    }
    func showOnLaptop(chosen: Int?, ask: Int, chat: [StageSideLine], cards: RoomOverlayRules.Show) {
        told = (chosen, ask, chat.map(\.text))
        toldCards = cards
    }
    var toldCards = RoomOverlayRules.Show()
}
