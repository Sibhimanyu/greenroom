//
//  RoomCallChat.swift
//  Greenroom Rooms
//
//  The call's chat (`ZoomChatBridge`) as the room's chat reads and writes it.
//

import Foundation

/// The call's chat (`ZoomChatBridge`).
@MainActor final class CallRoomChat: RoomChatSource {
    private let coordinator: CoordinatorController
    private var bridge: ZoomChatBridge { coordinator.zoomChatBridge }

    init(coordinator: CoordinatorController) { self.coordinator = coordinator }

    var isThere: Bool { bridge.isAttached }
    var sendsFiles: Bool { bridge.isAttached && bridge.fileTransferEnabled }
    var lines: [RoomChatLine] { bridge.messages.suffix(200).map(line) }

    private func line(_ message: ChatMessage) -> RoomChatLine {
        let text = message.words
        var line = RoomChatLine(id: message.id, name: message.isOutgoing ? "You" : message.senderName, text: text,
                                canAsk: !message.isOutgoing && !message.isFile && coordinator.canAskFromRoomChat(message.id))
        line.at = message.timestamp
        line.inQuestions = coordinator.isAskedFromRoomChat(message.id)
        line.mine = message.isOutgoing
        if !message.isOutgoing && message.senderUserID != 0 { line.senderID = "zoom:\(message.senderUserID)" }
        line.privateWith = message.privateTo == nil ? nil : (message.isOutgoing ? message.privateTo : message.senderName)
        // A line not to everyone that came in without being to you alone is read with its sender, never in Everyone.
        let other = message.privateTo != nil ? message.privatePartnerID
            : (message.toEveryone || message.isOutgoing ? 0 : message.senderUserID)
        line.partner = other == 0 ? nil : "zoom:\(other)"
        line.toEveryone = message.toEveryone && message.privateTo == nil
        line.quote = message.quote?.words
        line.answersCall = message.quote?.answeredID
        line.callID = message.id
        line.threadID = message.threadID
        if message.isOutgoing { line.callBody = message.content }
        line.quiet = message.isOutgoing && RoomAskPosts.isOurOwnLine(message.content)
        if line.quiet { line.name = AppIdentity.appName }
        // A panelist-only or waiting-room line: there is no way to answer to them alone, so none is offered.
        line.canReply = line.toEveryone || line.partner != nil
        if let attachment = message.attachment {
            line.file = RoomChatFile(name: attachment.name, size: attachment.sizeLabel, state: Self.state(attachment.state))
        }
        return line
    }

    private static func state(_ state: ChatAttachmentState) -> RoomChatFile.State {
        switch state {
        case .offered: return .offered
        case .receiving(let percent), .sending(let percent): return .busy(percent: percent)
        case .saved(let url): return .saved(url)
        case .sent: return .sent
        case .failed(let why): return .failed(why == "Declined." ? "Not saved." : why)
        }
    }

    var myName: String { coordinator.zoomChatClient.myName ?? "Host" }

    func send(_ text: String, answering: ChatReplyRules.Answered?, to userID: UInt32, trying: (String) -> Void) -> Bool {
        bridge.send(text, answering: answering, privatelyTo: userID, trying: trying)
    }

    func sendFile(_ url: URL) -> String? {
        bridge.sendFile(url)
        return bridge.lastError
    }

    func save(_ id: String) {
        if let message = bridge.messages.first(where: { $0.id == id }) { bridge.accept(message) }
    }

    func skip(_ id: String) {
        if let message = bridge.messages.first(where: { $0.id == id }) { bridge.declineFile(message) }
    }
}
