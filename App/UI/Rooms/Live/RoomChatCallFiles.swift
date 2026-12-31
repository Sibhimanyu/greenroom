//
//  RoomChatCallFiles.swift
//  Greenroom Rooms
//
//  Pictures and videos over the call's own file sending. The call takes and gives paths only: what is sent is written
//  to the room's folder and removed when it has gone; what is private and comes in is read into memory and its file
//  removed at once. Pictures up to the limit are fetched by themselves; videos and files when pressed, or when there
//  are others (guests, presenters) to pass Everyone's on to.
//

import Foundation
import ZoomSDK

@MainActor final class RoomChatCallFiles: RoomChatCarrier {
    var arrived: ((RoomChatArrival) -> Void)?
    /// Who is in the call, by `RoomPerson.id`.
    var present: () -> Set<String> = { [] }
    /// Somebody outside the call is here for Everyone's files.
    var othersWant: () -> Bool = { false }

    private let coordinator: CoordinatorController
    private var bridge: ZoomChatBridge { coordinator.zoomChatBridge }
    private let files: RoomChatFiles

    private struct Sending {
        var line: String
        var path: URL
        var bytes: Int
        var id: String? = nil
        var sender: ZoomSDKFileSender? = nil
        var progress: (Int) -> Void
        var done: (String?) -> Void
    }
    private struct Coming {
        var line: String
        var media: RoomChatMedia
        var isPrivate: Bool
        var receiver: ZoomSDKFileReceiver
        var path: URL? = nil
    }
    private var sending: [Sending] = []
    private var coming: [String: Coming] = [:]
    /// Words sent along with a file come back as your own line: they are not shown twice.
    private(set) var echoes: Set<String> = []
    /// Those words, and the file\u{2019}s line they stand for: an answer to them is an answer to it.
    var said: (_ body: String, _ line: String) -> Void = { _, _ in }
    /// What a guest\u{2019}s file answers, as the call takes it. nil when nothing anyone may be shown says that.
    var answered: (RoomChatQuote) -> ChatReplyRules.Answered? = { _ in nil }

    init(coordinator: CoordinatorController, files: RoomChatFiles) {
        self.coordinator = coordinator
        self.files = files
    }

    var takesOtherFiles: Bool { true }

    func limit(for kind: RoomChatMediaKind) -> Int {
        let most = Int(min(bridge.maxFileBytes, UInt64(Int32.max)))
        return most > 0 ? most : RoomChatMediaRules.limit(for: kind)
    }

    func canSend(to person: String?) -> Bool {
        guard bridge.isAttached, bridge.fileTransferEnabled else { return false }
        guard let person else { return present().contains { $0.hasPrefix("zoom:") } }
        return person.hasPrefix("zoom:") && present().contains(person)
    }

    func send(_ out: RoomChatOutgoing, progress: @escaping (Int) -> Void, done: @escaping (String?) -> Void) {
        // It came by the call: the call has it.
        if out.from?.hasPrefix("zoom:") == true { return done(nil) }
        let userID = out.to.map { UInt32($0.dropFirst("zoom:".count)) ?? 0 }
        if userID == 0 { return done(RoomChatMediaRules.notSentWords) }
        let allowed = bridge.allowedFileTypes.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
        let ext = (out.media.name as NSString).pathExtension.lowercased()
        if !allowed.isEmpty, !allowed.contains(ext) { return done(".\(ext) files can\u{2019}t be sent in this call.") }
        guard let data = out.content.bytes, let path = files.path(for: out.media.name), (try? data.write(to: path)) != nil
        else { return done(RoomChatMediaRules.notSentWords) }
        say(before: out, to: userID ?? 0)
        sending.append(Sending(line: out.line, path: path, bytes: data.count, progress: progress, done: done))
        if !bridge.transferFile(path.path, to: userID ?? 0) {
            finish(sending.count - 1, why: RoomChatMediaRules.notSentWords)
        }
    }

    /// The call's files carry no words and take no thread: what a file answers, and a guest's words, go just before
    /// as your own line, an answer to that message.
    private func say(before out: RoomChatOutgoing, to userID: UInt32) {
        var words = out.from != nil && !out.text.isEmpty && out.to == nil ? "\(out.fromName): \(out.text)" : ""
        var answering: ChatReplyRules.Answered? = nil
        if let quote = out.quote {
            let kind = out.media.kind == .picture ? "Sent a picture" : out.media.kind == .video ? "Sent a video" : "Sent a file"
            if words.isEmpty { words = out.from == nil ? kind : "\(out.fromName): \(kind.prefix(1).lowercased() + kind.dropFirst())" }
            answering = quote.call ?? answered(quote)
            if answering == nil { words = ChatReplyRules.earlier + "\n" + words }
        }
        guard !words.isEmpty else { return }
        _ = bridge.send(words, answering: answering, privatelyTo: userID) { [weak self] body in
            self?.echoes.insert(body)
            self?.said(body, out.line)
        }
    }

    private func finish(_ index: Int, why: String?) {
        guard sending.indices.contains(index) else { return }
        let gone = sending.remove(at: index)
        try? FileManager.default.removeItem(at: gone.path.deletingLastPathComponent())
        gone.done(why)
    }

    func stop(line: String) {
        for index in sending.indices.reversed() where sending[index].line == line {
            _ = sending[index].sender?.cancelSend()
            finish(index, why: nil)
        }
        for (id, one) in coming where one.line == line {
            _ = one.receiver.cancelReceive()
            discard(one)
            coming[id] = nil
        }
    }

    private func discard(_ one: Coming) {
        if let path = one.path { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
    }

    func fetch(line: String) {
        guard let (id, one) = coming.first(where: { $0.value.line == line }), one.path == nil else { return }
        guard let path = files.path(for: one.media.name) else { return lose(id, "Did not arrive.") }
        coming[id]?.path = path
        if one.receiver.startReceive(path.path) != ZoomSDKError_Success { lose(id, "Did not arrive.") }
    }

    private func lose(_ id: String, _ why: String) {
        guard let one = coming.removeValue(forKey: id) else { return }
        discard(one)
        arrived?(.lost(line: one.line, why: why))
    }

    /// The room takes the call's files while it is open.
    func hook() {
        guard bridge.fileHooks == nil else { return }
        bridge.fileHooks = ZoomChatBridge.FileHooks(
            sending: { [weak self] sender in MainActor.assumeIsolated { self?.began(sender) ?? false } },
            offered: { [weak self] receiver in MainActor.assumeIsolated { self?.offered(receiver) ?? false } },
            progress: { [weak self] info in MainActor.assumeIsolated { self?.moved(info) ?? false } })
    }

    func unhook() {
        bridge.fileHooks = nil
        for one in coming.values { discard(one) }
        coming = [:]
        sending = []
        echoes = []
    }

    private func began(_ sender: ZoomSDKFileSender) -> Bool {
        let info = sender.transferInfo
        if sending.contains(where: { $0.id == info.messageId }) { return true }
        guard let index = sending.firstIndex(where: {
            $0.id == nil && $0.path.lastPathComponent == info.fileName && $0.bytes == Int(info.fileSizeBytes)
        }) else { return false }
        sending[index].id = info.messageId
        sending[index].sender = sender
        arrived?(.inCall(line: sending[index].line, id: info.messageId))
        return true
    }

    private func offered(_ receiver: ZoomSDKFileReceiver) -> Bool {
        let info = receiver.transferInfo
        if coming[info.messageId] != nil { return true }
        let userID = receiver.senderUserId
        let person = ZoomSDK.shared().getMeetingService()?.getMeetingActionController().getUserByUserID(userID)
        let from = "zoom:\(userID)"
        let ext = (info.fileName as NSString).pathExtension.lowercased()
        let kind: RoomChatMediaKind = ["jpg", "jpeg", "png", "gif", "webp", "heic"].contains(ext) ? .picture
            : ["mp4", "m4v", "mov", "webm"].contains(ext) ? .video : .file
        let media = RoomChatMedia(id: UUID().uuidString, name: RoomChatMediaRules.cleanName(info.fileName), kind: kind,
                                  type: "", bytes: Int(info.fileSizeBytes))
        let line = "call-\(info.messageId)"
        let isPrivate = !info.isSendToAll
        coming[info.messageId] = Coming(line: line, media: media, isPrivate: isPrivate, receiver: receiver)
        let incoming = RoomChatIncoming(line: line, media: media, from: from,
                                        fromName: person?.getUserName() ?? "Someone", to: isPrivate ? from : nil,
                                        text: "", at: Date(timeIntervalSince1970: TimeInterval(info.timeStamp)))
        arrived?(.offered(incoming))
        arrived?(.inCall(line: line, id: info.messageId))
        let small = media.bytes <= RoomChatMediaRules.limit(for: kind)
        if small && (kind == .picture || (kind == .video && !isPrivate && othersWant())) {
            // The chat's own press: it marks the line as coming.
            fetchNow(line)
        }
        return true
    }

    /// Set by the chat: asks `RoomChatWays` to fetch, so the line says so.
    var fetchNow: (String) -> Void = { _ in }

    private func moved(_ info: ZoomSDKFileTransferInfo) -> Bool {
        let done = info.transferStatus == ZoomSDKFileTransferStatus_TransferDone
        let failed = info.transferStatus == ZoomSDKFileTransferStatus_TransferFailed
        if let index = sending.firstIndex(where: { $0.id == info.messageId }) {
            if done || failed {
                finish(index, why: failed ? RoomChatMediaRules.notSentWords : nil)
            } else if info.transferStatus == ZoomSDKFileTransferStatus_Transfering {
                sending[index].progress(Int(info.completePercentage))
            }
            return true
        }
        guard let one = coming[info.messageId] else { return false }
        if failed {
            lose(info.messageId, "Did not arrive.")
        } else if done, let path = one.path {
            coming[info.messageId] = nil
            guard let (media, content) = files.received(path, id: one.media.id, name: one.media.name,
                                                        isPrivate: one.isPrivate) else {
                arrived?(.lost(line: one.line, why: "Did not arrive."))
                return true
            }
            arrived?(.became(line: one.line, media: media))
            arrived?(.came(line: one.line, content: content))
        } else if info.transferStatus == ZoomSDKFileTransferStatus_Transfering {
            arrived?(.progress(line: one.line, percent: Int(info.completePercentage)))
        }
        return true
    }
}
