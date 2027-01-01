//
//  CoordinatorController+RoomEngine.swift
//  Greenroom Rooms
//
//  The engine's side of a room's life (`RoomEngine`, RoomVisit.swift): each member is one call that exists.
//
import Combine
import Foundation

extension CoordinatorController: RoomEngine {
    var roomFacts: RoomEngineFacts {
        RoomEngineFacts(isOpen: roomIsOpen, isLive: roomIsLive, isCall: roomIsCall,
                        isSettled: phase.isRecordSessionSettled, isRecording: isRecording, isStopping: isStopping,
                        takeBusy: takeBusy, seconds: Int(recordingElapsed() ?? 0),
                        lastRoomBusy: roomServicesClosing || roomIsAddingCall)
    }

    func openRoom(_ opening: RoomOpening) -> Bool { openSoloRoom(opening) }
    func closeRoom() { closeSoloRoom() }
    func hushRoom() { hushSoloRoom() }

    func recordTake() {
        if roomIsCall {
            toggleRecording(from: .stageConsole)
        } else {
            startStageTake()
        }
    }

    func forgetTakeFailure() { roomTakeFailure = nil }

    func takeStartFailure() -> String? {
        defer { roomStartFailure = nil }
        return roomStartFailure
    }

    func retireLink(_ room: UUID) { retireOneLink(room) }
}

extension CoordinatorController: RoomLaptopEngine {}

extension PresenterRTC: RoomPresenterLine {}
extension PresenterRTC: RoomPresenterFileLine {}
extension PresenterRTC: RoomLaptopLine {
    func showOnLaptop(chosen: Int?, ask: Int, chat: [StageSideLine], cards: RoomOverlayRules.Show) {
        setLaptopScreen(.init(chosen: chosen, ask: ask, chat: chat, cards: cards))
    }
}

extension CoordinatorController: RoomBeatEngine {
    var roomZoomReady: Bool {
        loadSecretsIfNeeded()
        return zoomSDKReady && zoomHostingReady && !zoomNeedsMorePermission
    }
    var roomCallEndsAt: Date? { roomIsCall ? zoomChatClient.freeTimeEnds : nil }
    var roomLaptopKnocking: Bool { !PresenterRTC.shared.knocks.isEmpty }
    var roomCrewKnocks: Int { roomCrewAsked ? CoHostService.shared.panel.requests.count : 0 }

    /// Only an older service leaves a way to ask behind: one that takes questions any time is told when they are off.
    func roomAudienceCanStillAsk(questionsOn: Bool) -> Bool {
        !QuestionsService.shared.takesAnytime && RoomPeopleRules.audienceCanStillAsk(
            hadTheCode: roomAudienceHadCode, sessionOpen: QuestionsService.shared.sessionStarted,
            recording: isRecording, questionsOn: questionsOn)
    }
}

extension CoordinatorController: RoomPanelEngine {}

extension CoordinatorController: RoomClosingEngine {
    var roomMeetingIsOpen: Bool {
        roomIsOpen && RoomSessionRules.meetingIsOpen(isCall: roomIsCall, beingAdded: roomIsAddingCall,
                                                     directLink: oneLinkIsInUse && !oneLinkGaveUp && roomIsLive)
    }
}

extension CoordinatorController: RoomEntranceEngine {
    var roomTakeUnderWay: Bool { isRecording || recordingCountdown != nil || isSavingRecording }
    var roomPlainGuestWords: [String] { [RoomMeetingError.anotherMeetingWords, RoomMeetingError.personalInUseWords,
                                          RoomMeetingError.personalUnknownWords] }
    var roomQuestionsTakeAnytime: Bool? { QuestionsService.shared.serviceTakesAnytime }

    func answerDirectKnock(_ knock: String, allow: Bool) -> RoomKnockAnswer {
        switch answerOneLink(knock, allow: allow) {
        case .notOurs: return .notOurs
        case .done: return .done
        case .needsCall: return .needsCall
        }
    }

    func admitToCall(_ id: UInt32) -> Bool { zoomChatClient.admitFromWaitingRoom(userID: id) }
    func turnAwayFromCall(_ id: UInt32) -> Bool { zoomChatClient.denyWaiting(userID: id) }
    func muteInCall(_ id: UInt32) -> Bool { zoomChatClient.setMuted(true, userID: id) }
    func lowerHandInCall(_ id: UInt32) -> Bool { zoomChatClient.lowerHand(userID: id) }
    /// Unmuting and turning a camera on are requests they answer; turning one off is done at once.
    func askInCall(_ id: UInt32, _ entry: RoomPersonMenu) -> Bool {
        switch entry {
        case .askUnmute: return zoomChatClient.setMuted(false, userID: id)
        case .stopVideo: return zoomChatClient.setVideoMuted(true, userID: id)
        case .askVideo: return zoomChatClient.setVideoMuted(false, userID: id)
        default: return false
        }
    }
    func muteEveryoneInCall() -> Bool { zoomChatClient.muteEveryone() }
    func lockCall(_ locked: Bool) -> Bool { zoomChatClient.setMeetingLocked(locked) }
    func removeFromCall(_ id: UInt32) -> Bool { zoomChatClient.expel(userID: id) }
    func answerRoomLaptop(_ key: String, allow: Bool, refused: @escaping (_ full: Bool) -> Void) {
        if allow { PresenterRTC.shared.allow(key, refused: refused) } else { PresenterRTC.shared.decline(key) }
    }
    func admitRoomCrew(_ key: String, allow: Bool) { CoHostService.shared.admit(key, allow: allow) }
    func setRoomCrew(_ id: String, operator isOperator: Bool) {
        CoHostService.shared.setRole(id, role: isOperator ? CoHostRules.roleOperator : CoHostRules.roleModerator)
    }
    func removeRoomCrew(_ id: String) { CoHostService.shared.remove(id) }
}

extension CoordinatorController: RoomLinkEngine {
    var roomOldLinkStaysWords: String { RoomMeetings.oldLinkStaysWords }
    func shutOneLink(_ id: UUID) async -> Bool { await retireOneLink(id).value }
}

extension CoordinatorController: RoomTakingEngine {
    func requestStopRecording() { requestEnd(.stopRecording, from: .stageConsole) }
}

extension CoordinatorController: RoomListEngine, RoomSetupEngine, RoomBarEngine, RoomSayingEngine {}

extension CoordinatorController: RoomQuestionEngine {
    func addRoomQuestion(_ text: String, name: String) async -> String? {
        await QuestionsService.shared.addQuestion(text, name: name, quiet: true)
    }
    func roomTakeElapsed() -> TimeInterval? { recordingElapsed() }
    func putRoomQuestion(_ id: String) { QuestionsService.shared.perform(.show, on: id) }
    func takeRoomQuestionDown() { QuestionsService.shared.clear() }
    func removeRoomQuestion(_ id: String) { QuestionsService.shared.perform(.remove, on: id) }
    func answerRoomQuestion(_ id: String) { QuestionsService.shared.perform(.answered, on: id) }
    func roomQuestionIsOnScreen(_ id: String) -> Bool {
        QuestionsService.shared.questions.contains { $0.id == id && $0.status == .shown }
    }
    func reopenRoomQuestion(_ id: String, onScreen: Bool) {
        if onScreen { QuestionsService.shared.perform(.show, on: id) } else { QuestionsService.shared.reopen(id) }
    }
    func postRoomNote(_ text: String, take: Double?) async -> Bool {
        await CoHostService.shared.postHostNote(text, take: take)
    }
    func saveRoomNote(_ text: String) -> Bool { SessionNotes.shared.addNote(text, by: "You") }
    func changeRoomNote(_ id: String, text: String?) async -> Bool {
        await CoHostService.shared.changeHostNote(id, text: text)
    }
}

/// What the helpers wrote, read as the console reads it (`GET records`, the host key), and a message to one of them.
/// `CoHostService` pulls the same rows but hands on only the notes.
extension CoordinatorController: RoomHelperLine {
    /// One for every message read: kept, so a connection is used again.
    private static let helperSession = URLSession(configuration: .ephemeral)

    var roomHelperRefusals: AnyPublisher<String, Never> { CoHostService.shared.refused.eraseToAnyPublisher() }
    func roomHelperRecords(after: Int) async -> (records: [CrewRules.Record], last: Int)? {
        guard roomCrewAsked, !roomServicesClosing, CoHostService.shared.panel.ready,
              let keys = QuestionsService.shared.credentials,
              let url = CoHostRules.url(origin: QuestionsRules.serviceOrigin, code: keys.teamCode, path: ["records"],
                                        query: CrewRules.recordsQuery(after: after)) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        GreenroomServerVersion.add(to: &request)
        request.setValue(keys.hostKey, forHTTPHeaderField: "X-Host-Key")
        guard let (data, response) = try? await Self.helperSession.greenroomData(for: request),
              (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0) else { return nil }
        return CrewRules.decodeRecords(data)
    }

    func roomHelperSend(cid: String, to: String, text: String, inZoom: Bool) async -> (message: CrewRules.Message?, why: String?) {
        guard roomCrewAsked, !roomServicesClosing, CoHostService.shared.canPostNotes,
              let keys = QuestionsService.shared.credentials,
              let url = CoHostRules.url(origin: QuestionsRules.serviceOrigin, code: keys.teamCode, path: ["message"]),
              let body = CrewRules.messageBody(cid: cid, to: to, text: text, inZoom: inZoom) else { return (nil, nil) }
        var request = URLRequest(url: url, timeoutInterval: 15)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = "POST"
        request.setValue(keys.hostKey, forHTTPHeaderField: "X-Host-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        guard let (data, response) = try? await Self.helperSession.greenroomData(for: request) else { return (nil, nil) }
        guard (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0),
              case .message(let message)? = CrewRules.decodeRecordAnswer(data) else {
            let why = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
            return (nil, why.map { "Not sent. \($0)" })
        }
        return (message, nil)
    }
}
