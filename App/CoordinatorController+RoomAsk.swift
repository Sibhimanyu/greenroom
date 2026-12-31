//
//  CoordinatorController+RoomAsk.swift
//  Greenroom Rooms
//
//  A room with guests, while it is open: its questions open and close with its takes, and the call's chat is told
//  where to ask (plans/rooms/briefs/step9-design.md, 5). A call's takes do not pass the Record view's host, so the
//  take is watched here. Nothing runs without `roomIsOpen`.
//
import Combine
import Foundation

@MainActor
private final class RoomAskWatch {
    static var current: RoomAskWatch?
    var posts = RoomAskPosts()
    var asked: Set<String> = []
    var bag: Set<AnyCancellable> = []
    var callEnded = false
}

extension CoordinatorController {

    /// The room has opened.
    func startRoomAsk() {
        let watch = RoomAskWatch()
        RoomAskWatch.current = watch
        $isRecording.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)   // after the flag has its new value
            .sink { [weak self] rolling in MainActor.assumeIsolated { self?.roomTakeChanged(rolling: rolling) } }
            .store(in: &watch.bag)
        // The room draws its cards on every finished picture itself: the everyday card is on none of them.
        PresentationFeed.shared.setRoomOwnsCards(true)
        // A card put up or taken down changes what the guests are sent.
        QuestionsService.shared.$questions.map { _ in () }
            .merge(with: QuestionsService.shared.$sessionStarted.map { _ in () },
                   QuestionsService.shared.$showJoinCard.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.shareDeliveryMayHaveChanged() } }
            .store(in: &watch.bag)
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.postRoomAsk() } }
            .store(in: &watch.bag)
    }

    func stopRoomAsk() {
        RoomAskWatch.current = nil
        // Off before the everyday cards have their code back, and not remembered for the next room.
        QuestionsService.shared.showJoinCard = false
        QuestionsService.shared.roomJoinCardCanShow = false
        PresentationFeed.shared.setRoomOwnsCards(false)
    }

    func noteRoomCallEnded() {
        RoomAskWatch.current?.callEnded = true
        RoomAskWatch.current?.posts.callEnded()
        objectWillChange.send()
    }

    /// True once after the call ended under the room, for the room to say so.
    func takeRoomCallEnded() -> Bool {
        guard RoomAskWatch.current?.callEnded == true else { return false }
        RoomAskWatch.current?.callEnded = false
        return true
    }

    /// A room's own takes open and close its questions themselves; a call's do it here, and so does a call's take
    /// that was counting down when the call dropped. Asking twice does nothing.
    private func roomTakeChanged(rolling: Bool) {
        guard roomIsOpen, !isStopping else { return }
        if rolling { openRoomQuestionsIfWanted(rolling: true) } else { closeRoomQuestions() }
    }

    private func postRoomAsk() {
        syncRoomCards()   // the share's picture may have been made since the last change
        // A reconnect that ends in failure says nothing more: the status is all there is.
        if roomIsOpen, roomIsCall, reconnectingMeeting, zoomChatClient.lastEnd != nil { roomCallDropped() }
        guard let watch = RoomAskWatch.current, roomIsOpen, roomIsCall, roomIsLive, zoomChatClient.isJoined,
              zoomChatClient.chatController() != nil else { return }
        let service = QuestionsService.shared
        let others = zoomChatClient.meetingRoster().filter { !$0.isMyself }.map(\.id)
        let posts = watch.posts.step(link: service.sessionStarted ? service.joinLink : nil, others: others)
        for post in posts {
            switch post {
            case .everyone(let words):
                if !zoomChatClient.sendRoomChat(words) { log("The call\u{2019}s chat didn\u{2019}t take a line about questions.") }
            case .one(let id, let words):
                if !zoomChatClient.sendRoomChat(words, to: id) { _ = zoomChatClient.sendRoomChat(words) }
            }
        }
    }

    /// Whether a guest's chat line can still be made a question: whenever people can ask, before Record too.
    func canAskFromRoomChat(_ messageID: String) -> Bool {
        // A question shows its words and name to everyone: only from what was written to everyone.
        guard zoomChatBridge.messages.first(where: { $0.id == messageID })?.isPrivateForRecording == false else { return false }
        let service = QuestionsService.shared
        return QuestionsRules.takesChatQuestion(sessionStarted: service.sessionStarted, takesAnytime: service.takesAnytime,
                                                asking: service.isAsking, recording: isRecording)
            && RoomAskWatch.current?.asked.contains(messageID) == false
    }

    /// Its line says "In questions".
    func isAskedFromRoomChat(_ messageID: String) -> Bool { RoomAskWatch.current?.asked.contains(messageID) == true }

    /// "Make it a question": once per message, by the host's press only.
    func askFromRoomChat(_ messageID: String) {
        guard canAskFromRoomChat(messageID), let message = zoomChatBridge.messages.first(where: { $0.id == messageID }) else { return }
        RoomAskWatch.current?.asked.insert(messageID)
        objectWillChange.send()
        Task { @MainActor in
            let words = message.words
            if await QuestionsService.shared.addQuestion(words, name: message.senderName) != nil {
                RoomAskWatch.current?.asked.remove(messageID)   // refused: it can be tried again
            }
        }
    }
}
