//
//  ZoomChatBridge.swift
//  Greenroom
//
//  Wraps ZoomSDKMeetingChatController as something SwiftUI can bind to.
//  Confirmed against the real header
//  (Vendor/ZoomSDK/ZoomSDK.framework/Versions/A/Headers/ZoomSDKMeetingChatController.h) -
//  an earlier draft of this file guessed chat lived on a different class
//  entirely (`ZoomSDKMeetingActionController`) with a simpler
//  `sendChat:toUser:` call; the real API is a builder
//  (`ZoomSDKChatMsgInfoBuilder`) producing a `ZoomSDKChatInfo` that's then
//  passed to `sendChatMsgTo:`.
//
//  What the SDK offers and this now uses: text, message edits, file transfer
//  both ways, threads, and quote ranges. What it does NOT offer, so Greenroom
//  cannot match Zoom's own client no matter how the UI is drawn: emoji
//  reactions ON a chat message, message recall, GIF search, read receipts, and
//  profile pictures. Emoji themselves need nothing - they are ordinary text.
//
import Foundation
import SwiftUI
import ZoomSDK

@MainActor
final class ZoomChatBridge: NSObject, ObservableObject {

    /// The composer's text and the message being answered; shared by every view of this chat.
    let composer = ChatComposerState()

    @Published private(set) var messages: [ChatMessage] = []
    /// Set while a file is on its way out, so the composer can show it.
    @Published private(set) var lastError: String?

    /// Every message of this meeting by id, files too: what can be answered, and what an answer names.
    private var known: [ChatReplyRules.Known] = []

    /// A Greenroom Rooms room takes the call's files itself: each answers true for what it took, and that never
    /// becomes a message here. Nil everywhere else.
    struct FileHooks {
        var sending: (ZoomSDKFileSender) -> Bool
        var offered: (ZoomSDKFileReceiver) -> Bool
        var progress: (ZoomSDKFileTransferInfo) -> Bool
    }
    var fileHooks: FileHooks?

    /// One person's copy of a file, or everyone's (0). False when the call would not take it.
    func transferFile(_ path: String, to userID: UInt32) -> Bool {
        guard let controller, controller.isFileTransferEnabled() else { return false }
        let result = userID == 0 ? controller.transferFile(toAll: path) : controller.transferFile(path, toUser: userID)
        return result == ZoomSDKError_Success
    }

    /// Where accepted files are written. The coordinator points this at the
    /// session folder, so a lesson's attachments end up beside its recording
    /// and clips rather than loose in Downloads.
    var saveDirectory: URL?
    /// Small pictures save by themselves, for the meeting window's previews. A room turns it off: there a file is
    /// saved only when the host says so.
    var autoSavesImages = true

    private weak var controller: ZoomSDKMeetingChatController?
    /// Where the lines about chats arriving go (the coordinator's log). Never carries message text.
    var log: ((String) -> Void)?
    /// Receivers held until the teacher accepts. The SDK gives one object per
    /// offered file and it is the only handle to that transfer.
    private var pendingReceivers: [String: ZoomSDKFileReceiver] = [:]
    /// The files being sent, by name, until Zoom reports the send and it has a message.
    private var pendingSends: [String: [URL]] = [:]

    var fileTransferEnabled: Bool { controller?.isFileTransferEnabled() ?? false }
    var maxFileBytes: UInt64 { controller?.getMaxTransferFileSizeBytes() ?? 0 }
    /// Comma-separated per the header. Nil means the SDK would not say, which
    /// is not the same as "everything allowed".
    var allowedFileTypes: [String] {
        (controller?.getTransferFileTypeAllowList() ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    /// Whether there is a meeting to send into. Cues's Send checks this
    /// so a card never claims to have posted when nothing was connected.
    var isAttached: Bool { controller != nil }

    /// Listens to this meeting's chat. Called after start/join and again on every InMeeting status (Zoom may hand out
    /// a new controller after a reconnect, and the delegate is held weakly). The same controller twice is a no-op.
    func attach(to controller: ZoomSDKMeetingChatController) {
        let same = self.controller === controller && controller.delegate === self
        self.controller = controller
        controller.delegate = self
        log?("Chat listener \(same ? "already on" : "attached to") controller \(UInt(bitPattern: ObjectIdentifier(controller).hashValue)).")
    }

    /// Called when a meeting ends - the next meeting starts with a clean
    /// slate instead of the previous meeting's messages.
    func reset() {
        messages.removeAll()
        Task { @MainActor in ParticipantAvatarStore.shared.reset() }
        pendingReceivers.removeAll()
        known = []
        pendingSends.removeAll()
        lastError = nil
        composer.clear()
    }

    // MARK: Sending

    /// Sends to everyone (`ZoomSDKChatMessageType_To_All`, receiver 0), or to
    /// one person (`To_Individual`) when `partnerID` is set - used to answer a
    /// private message privately instead of in front of the class.
    ///
    /// An answer is Zoom's own thread, so Zoom shows it as a reply by itself. With no thread to use, or a refused
    /// one, a quoted first line marked with `setQuotePosition` goes instead (`ChatReplyRules.attempts`): the words
    /// are never lost, and never sent as if they answered nothing. `trying` hears each text before it goes, since
    /// Zoom may echo it back before this returns.
    @discardableResult
    func send(_ content: String, answering: ChatReplyRules.Answered?, privatelyTo partnerID: UInt32 = 0,
              trying: (String) -> Void = { _ in }) -> Bool {
        guard let controller else { return false }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var attempts = ChatReplyRules.attempts(trimmed, answering: answering, to: partnerID)
        // A file is a message of the call only if the chat says so: a thread on anything else could go unshown.
        if let id = answering?.callID, known.contains(where: { $0.id == id && $0.isFile }),
           controller.getChatMessage(byId: id) == nil {
            attempts.removeAll { $0.threadID != nil }
        }
        // Deliberately NO optimistic append: the SDK echoes our own sent
        // messages back through onChatMessageNotification, so appending
        // here too showed every message twice (once as "You", once under
        // our real display name). The echo is the single source of truth.
        let went = ChatReplyRules.send(attempts) { attempt in
            let builder = ZoomSDKChatMsgInfoBuilder()
                .setContent(attempt.body)
                .setReceiver(partnerID)
                .setMessageType(partnerID == 0 ? ZoomSDKChatMessageType_To_All : ZoomSDKChatMessageType_To_Individual)
            if let thread = attempt.threadID { _ = builder.setThreadId(thread) }
            if let end = attempt.quoteEnd { _ = builder.setQuotePosition(0, positionEnd: UInt32(end)) }
            trying(attempt.body)
            return controller.sendChatMsg(to: builder.build()) == ZoomSDKError_Success
        }
        return went != nil
    }

    /// The meeting window's and Cues' way: the message answered is one of this list.
    @discardableResult
    func send(_ content: String, replyingTo parent: ChatMessage? = nil, privatelyTo partnerID: UInt32 = 0) -> Bool {
        let answered = parent.map { message in
            known.last { $0.id == message.id }?.answered
                ?? ChatReplyRules.Answered(callID: message.id, threadID: message.threadID, name: message.senderName,
                                           snippet: Self.says(of: message).first ?? "", open: !message.isPrivateForRecording,
                                           partner: message.privatePartnerID)
        }
        let went = send(content, answering: answered, privatelyTo: partnerID)
        lastError = went ? nil : "Not sent. Try again."
        return went
    }

    /// Sends a file to everyone. Checked against the SDK's own limits first,
    /// because a refusal from the far side arrives as a silent failure.
    func sendFile(_ url: URL) {
        guard let controller else { return }
        guard controller.isFileTransferEnabled() else {
            lastError = "File sharing is switched off for this meeting."
            return
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let limit = controller.getMaxTransferFileSizeBytes()
        if limit > 0, UInt64(size) > limit {
            lastError = "\(url.lastPathComponent) is \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) \u{2014} the limit is \(ByteCountFormatter.string(fromByteCount: Int64(limit), countStyle: .file))."
            return
        }
        let allowed = allowedFileTypes
        let ext = url.pathExtension.lowercased()
        if !allowed.isEmpty, !allowed.contains(ext) {
            lastError = ".\(ext) files can't be shared in this meeting."
            return
        }
        lastError = nil
        pendingSends[url.lastPathComponent, default: []].append(url)
        let result = controller.transferFile(toAll: url.path)
        if result != ZoomSDKError_Success {
            _ = pendingSends[url.lastPathComponent]?.popLast()
            lastError = "Couldn't send \(url.lastPathComponent)."
        }
    }

    /// Accepts an offered file and starts writing it.
    ///
    /// The teacher's decision, one file at a time. Nothing is written before
    /// this: the people sending are children, and the SDK's allow-list keeps
    /// out executables but very little else.
    func accept(_ message: ChatMessage) {
        guard let receiver = pendingReceivers[message.id],
              let attachment = message.attachment else { return }
        let folder = saveDirectory ?? FileManager.default
            .urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = Self.uniqueURL(in: folder, named: attachment.name)

        update(message.id) { $0.attachment?.state = .receiving(0) }
        if receiver.startReceive(destination.path) != ZoomSDKError_Success {
            update(message.id) { $0.attachment?.state = .failed("Couldn't start the download.") }
            return
        }
        // Remembered so onFileTransferProgress can resolve the final path.
        acceptedDestinations[message.id] = destination
    }

    func declineFile(_ message: ChatMessage) {
        pendingReceivers[message.id]?.cancelReceive()
        pendingReceivers[message.id] = nil
        update(message.id) { $0.attachment?.state = .failed("Declined.") }
    }

    private var acceptedDestinations: [String: URL] = [:]

    // MARK: Helpers

    private func update(_ id: String, _ change: (inout ChatMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    private static func says(of message: ChatMessage) -> [String] {
        message.attachment.map { says(file: $0.name) } ?? [message.words]
    }

    /// What a quote of a file may say, the best first.
    private static func says(file name: String) -> [String] {
        switch (name as NSString).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "heic", "webp": return ["Picture", name, "a picture"]
        case "mp4", "m4v", "mov", "webm": return ["Video", name, "a video"]
        default: return [name, "a file"]
        }
    }

    private func keep(_ one: ChatReplyRules.Known) {
        known.removeAll { $0.id == one.id }
        known.append(one)
        if known.count > 2000 { known.removeFirst(known.count - 2000) }
    }

    /// A file of the meeting, kept before anyone takes it, so an answer to it can name it.
    private func keep(file info: ZoomSDKFileTransferInfo, from userID: UInt32, mine: Bool) {
        let sender = displayName(userID: userID) ?? "Someone"
        keep(ChatReplyRules.Known(id: info.messageId, name: sender, says: Self.says(file: info.fileName),
                                  open: info.isSendToAll, partner: info.isSendToAll || mine ? 0 : userID,
                                  mine: mine, isFile: true))
    }

    /// Something answered that was said before this Mac was listening, if Zoom still has it.
    private func lookUp(_ id: String) {
        guard !known.contains(where: { $0.id == id }), let info = controller?.getChatMessage(byId: id) else { return }
        let type = info.getChatMessageType()
        let mine = isSelf(userID: info.getSenderUserID())
        let isPrivate = type == ZoomSDKChatMessageType_To_Individual || type == ZoomSDKChatMessageType_To_Individual_Panelist
        keep(ChatReplyRules.Known(id: id, name: info.getSenderDisplayName(), says: [info.getMsgContent()],
                                  open: type == ZoomSDKChatMessageType_To_All,
                                  partner: isPrivate ? (mine ? info.getReceiverUserID() : info.getSenderUserID()) : 0,
                                  mine: mine))
    }

    /// Never overwrite. Two pupils sending `photo.png` is the ordinary case,
    /// not an edge one.
    private static func uniqueURL(in folder: URL, named name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            candidate = folder.appendingPathComponent(next)
            counter += 1
        }
        return candidate
    }
}

// MARK: - ZoomSDKMeetingChatControllerDelegate
//
// All five methods are @required (no @optional marker in the real protocol).

extension ZoomChatBridge: ZoomSDKMeetingChatControllerDelegate {

    func onChatMessageNotification(_ chatInfo: ZoomSDKChatInfo) {
        let rawID = chatInfo.getMessageID()
        let fromMe = isSelf(userID: chatInfo.getSenderUserID())
        let type = chatInfo.getChatMessageType()
        let isPrivate = type == ZoomSDKChatMessageType_To_Individual
            || type == ZoomSDKChatMessageType_To_Individual_Panelist
        // The one de-dup in the app: a real id seen before is a repeat delivery; an empty id never is.
        let repeated = ChatIntakeRules.isRepeat(id: rawID, known: messages.lazy.map(\.id))
        log?(ChatIntakeRules.receiptLine(id: rawID, isPrivate: isPrivate, fromMe: fromMe, repeated: repeated,
                                         length: chatInfo.getMsgContent().count))
        guard !repeated else { return }
        let id = ChatIntakeRules.effectiveID(rawID)

        // Only an answer is in a thread here: the headers don't promise a thread's first message has no thread ID.
        let thread = chatInfo.getThreadID()
        let threadID = thread == rawID ? "" : thread
        if !threadID.isEmpty { lookUp(threadID) }
        let partner = isPrivate ? (fromMe ? chatInfo.getReceiverUserID() : chatInfo.getSenderUserID()) : 0
        var mine = ChatReplyRules.Known(id: id, name: chatInfo.getSenderDisplayName(), says: [],
                                        threadID: threadID.isEmpty ? nil : threadID,
                                        open: type == ZoomSDKChatMessageType_To_All, partner: partner, mine: fromMe)
        let read = ChatReplyRules.read(chatInfo.getMsgContent(), of: mine, known: known)
        mine.says = [read.words]
        keep(mine)
        let quote = read.answered.map {
            ChatQuote(sender: $0.mine ? "You" : $0.name, snippet: ChatReplyRules.snippet($0.says.first ?? ""),
                      answeredID: $0.id, open: $0.open)
        } ?? (read.earlier ? ChatQuote(sender: "", snippet: ChatReplyRules.earlier) : nil)

        messages.append(ChatMessage(
            id: id,
            senderName: fromMe ? "You" : chatInfo.getSenderDisplayName(),
            content: chatInfo.getMsgContent(),
            isOutgoing: fromMe,
            timestamp: Date(timeIntervalSince1970: TimeInterval(chatInfo.getTimeStamp())),
            quote: quote,
            privateTo: isPrivate ? chatInfo.getReceiverDisplayName() : nil,
            threadID: threadID.isEmpty ? nil : threadID,
            senderUserID: chatInfo.getSenderUserID(),
            privatePartnerID: partner,
            toEveryone: type == ZoomSDKChatMessageType_To_All,
            shown: read.words
        ))
    }

    /// Whether a sender ID is this SDK connection - true for messages we
    /// sent ourselves. Works in both modes: the all-in-one client is the
    /// user, and the hybrid mode's hidden participant is likewise "us".
    private func isSelf(userID: UInt32) -> Bool {
        guard let action = ZoomSDK.shared().getMeetingService()?.getMeetingActionController(),
              let info = action.getUserByUserID(userID) else { return false }
        return info.isMySelf()
    }

    private func mySelfUserID() -> UInt32 {
        ZoomSDK.shared().getMeetingService()?.getMeetingActionController()
            .getMyself()?.getUserID() ?? 0
    }

    /// A participant's name, for a file transfer - the receiver reports only a
    /// user ID. Same lookup shape as `isSelf` above, which is the one the
    /// compiler agreed with.
    private func displayName(userID: UInt32) -> String? {
        guard let action = ZoomSDK.shared().getMeetingService()?.getMeetingActionController(),
              let info = action.getUserByUserID(userID) else { return nil }
        return info.getUserName()
    }

    func onChatMessageEditNotification(_ chatInfo: ZoomSDKChatInfo) {
        let id = chatInfo.getMessageID(), content = chatInfo.getMsgContent()
        var words = content
        if let index = known.firstIndex(where: { $0.id == id }) {
            words = ChatReplyRules.read(content, of: known[index], known: Array(known[..<index])).words
            known[index].says = [words]
        }
        update(id) { $0.content = content; $0.shown = words }
    }

    // MARK: File transfer

    func onFileSendStart(_ sender: ZoomSDKFileSender) {
        keep(file: sender.transferInfo, from: mySelfUserID(), mine: true)
        if fileHooks?.sending(sender) == true { return }
        let info = sender.transferInfo
        guard !ChatIntakeRules.isRepeat(id: info.messageId, known: messages.lazy.map(\.id)) else { return }
        let sent = pendingSends[info.fileName]?.isEmpty == false ? pendingSends[info.fileName]?.removeFirst() : nil
        messages.append(ChatMessage(
            id: info.messageId,
            senderName: "You",
            content: "",
            isOutgoing: true,
            timestamp: Date(timeIntervalSince1970: TimeInterval(info.timeStamp)),
            attachment: ChatAttachment(name: info.fileName,
                                       sizeBytes: Int(info.fileSizeBytes),
                                       state: .sending(0), localCopy: sent),
            privateTo: info.isSendToAll ? nil : "one person",
            senderUserID: mySelfUserID()
        ))
    }

    /// Images small enough to be a photo download themselves, so the chat
    /// shows a real preview instead of an Accept button - a picture a student
    /// sends is the thing the class is about to talk about, and a permission
    /// prompt in that moment reads as the app being broken. Everything else
    /// (documents, archives, oversized files) keeps the teacher's explicit
    /// Accept: the senders are children and the SDK's allow-list stops
    /// executables but very little else.
    private static let autoDownloadImageLimit = 25 * 1024 * 1024

    func onFileReceived(_ receiver: ZoomSDKFileReceiver) {
        keep(file: receiver.transferInfo, from: receiver.senderUserId, mine: false)
        if fileHooks?.offered(receiver) == true { return }
        let info = receiver.transferInfo
        pendingReceivers[info.messageId] = receiver
        guard !ChatIntakeRules.isRepeat(id: info.messageId, known: messages.lazy.map(\.id)) else { return }
        let attachment = ChatAttachment(name: info.fileName,
                                        sizeBytes: Int(info.fileSizeBytes),
                                        state: .offered)
        let message = ChatMessage(
            id: info.messageId,
            senderName: displayName(userID: receiver.senderUserId) ?? "Someone",
            content: "",
            isOutgoing: false,
            timestamp: Date(timeIntervalSince1970: TimeInterval(info.timeStamp)),
            attachment: attachment,
            privateTo: info.isSendToAll ? nil : "you",
            senderUserID: receiver.senderUserId,
            privatePartnerID: info.isSendToAll ? 0 : receiver.senderUserId
        )
        messages.append(message)
        if autoSavesImages, attachment.isImage, attachment.sizeBytes <= Self.autoDownloadImageLimit {
            accept(message)
        }
    }

    func onFileTransferProgress(_ info: ZoomSDKFileTransferInfo) {
        if fileHooks?.progress(info) == true { return }
        update(info.messageId) { message in
            guard var attachment = message.attachment else { return }
            let outgoing = message.isOutgoing
            switch info.transferStatus {
            case ZoomSDKFileTransferStatus_Transfering:
                let percent = Int(info.completePercentage)
                attachment.state = outgoing ? .sending(percent) : .receiving(percent)
            case ZoomSDKFileTransferStatus_TransferDone:
                if outgoing {
                    attachment.state = .sent
                } else if let destination = acceptedDestinations[info.messageId] {
                    attachment.state = .saved(destination)
                } else {
                    attachment.state = .sent
                }
                pendingReceivers[info.messageId] = nil
            case ZoomSDKFileTransferStatus_TransferFailed:
                attachment.state = .failed("Transfer failed.")
                pendingReceivers[info.messageId] = nil
            default:
                break
            }
            message.attachment = attachment
        }
    }
}
