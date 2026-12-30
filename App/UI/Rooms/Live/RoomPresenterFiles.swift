//
//  RoomPresenterFiles.swift
//  Greenroom Rooms
//
//  Pictures and videos in a presenter's team chat (plans/rooms/briefs/day-28-chat-media.md): the `files` data channel
//  of each presenter's page, both ways, one file at a time each way (site/present/hostchat-files.js is the page's
//  half). The pieces are the ones guests' pages use. Private: held in memory only, nothing here writes to a disk or a
//  log. Foundation only, so the tests drive it with a stand-in line.
//

import Foundation

/// The presenters' `files` channels (`PresenterRTC`).
@MainActor protocol RoomPresenterFileLine: AnyObject {
    var chatters: [StageChatter] { get }
    var filesHeard: ((Int, StageFileEvent) -> Void)? { get set }
    /// Their page has the channel open: one that knows nothing of files never opens it.
    func takesFiles(slot: Int) -> Bool
    /// False when it did not go. `binary` false: a text frame.
    func sendFile(_ data: Data, binary: Bool, slot: Int) -> Bool
    /// Bytes handed to the channel and not yet sent.
    func filesBuffered(slot: Int) -> Int
}

@MainActor final class RoomPresenterFiles: RoomChatCarrier {
    /// More than this waiting in a channel and the desk waits, so the picture and the chat go on.
    static let high = 1_048_576
    /// No "file-ok" this long after the last piece: it did not go.
    static let answerSeconds: TimeInterval = 60
    /// How soon a full channel is looked at again.
    static let again: TimeInterval = 0.02

    var arrived: ((RoomChatArrival) -> Void)?
    var hostName: () -> String = { "Host" }
    /// Who a helper's conversation id ("crew:…") is, from this Mac's own list.
    var writer: (String) -> StageChatWriter? = { _ in nil }
    /// One has crossed, either way: the page's log says so later without the file.
    var crossed: (_ seat: String, _ line: String, _ mine: Bool, _ from: StageChatWriter?, _ text: String,
                  _ kind: RoomChatMediaKind, _ at: Date) -> Void = { _, _, _, _, _, _, _ in }

    private final class Sending {
        let line: String, header: [String: Any], data: Data, seat: String
        let tell: () -> Void
        var progress: (Int) -> Void
        var done: (String?) -> Void
        var offset = 0, percent = -1
        var started = false, ended = false
        init(line: String, header: [String: Any], data: Data, seat: String, tell: @escaping () -> Void,
             progress: @escaping (Int) -> Void, done: @escaping (String?) -> Void) {
            (self.line, self.header, self.data, self.seat, self.tell) = (line, header, data, seat, tell)
            (self.progress, self.done) = (progress, done)
        }
    }
    private final class Receiving {
        let id: String, coming: RoomChatIncoming, seat: String
        /// Their page\u{2019}s own id for the line: the log uses it, so a page never draws the line twice.
        var theirs = ""
        var data = Data()
        var said = 0
        init(id: String, coming: RoomChatIncoming, seat: String) { (self.id, self.coming, self.seat) = (id, coming, seat) }
    }

    private let line: RoomPresenterFileLine
    private let now: () -> Date
    private let after: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private var queues: [Int: [Sending]] = [:]
    private var receiving: [Int: Receiving] = [:]
    private var times: [Int: [Date]] = [:]
    private var waiting: Set<Int> = []

    init(line: RoomPresenterFileLine, now: @escaping () -> Date = Date.init,
         after: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { wait, then in
             Task { @MainActor in
                 try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                 then()
             }
         }) {
        (self.line, self.now, self.after) = (line, now, after)
        line.filesHeard = { [weak self] slot, event in self?.heard(slot, event) }
    }

    // MARK: A way (`RoomChatCarrier`)

    /// The presenter in that conversation, when their page can take a file now. Never everyone: a presenter's chat is
    /// with the team alone.
    private func reaches(_ person: String?) -> StageChatter? {
        guard let person, person.hasPrefix(RoomPresenterChat.prefix) else { return nil }
        let seat = String(person.dropFirst(RoomPresenterChat.prefix.count))
        return line.chatters.first { $0.seat == seat && line.takesFiles(slot: $0.slot) }
    }

    func canSend(to person: String?) -> Bool { reaches(person) != nil }

    func send(_ out: RoomChatOutgoing, progress: @escaping (Int) -> Void, done: @escaping (String?) -> Void) {
        guard let to = reaches(out.to) else { return done(RoomPresenterChat.leftWords) }
        guard let data = out.content.bytes, !data.isEmpty else { return done(RoomChatMediaRules.goneWords) }
        let from = out.from.map { writer($0) } ?? StageChatWriter(name: hostName(), role: .host)
        var chat: [String: Any] = ["id": out.line, "text": String(out.text.prefix(StageChatRules.maxText)),
                                   "at": Int(out.at.timeIntervalSince1970 * 1000)]
        chat["from"] = from.map { ["name": $0.name, "role": $0.role.rawValue] } ?? ["name": out.fromName]
        if let quote = out.quote { chat["reply"] = ["name": quote.name, "text": quote.text] }
        var header: [String: Any] = ["type": "file", "id": out.line, "name": out.media.name, "mime": out.media.type,
                                     "bytes": data.count, "chat": chat]
        if let width = out.media.width, let height = out.media.height { (header["w"], header["h"]) = (width, height) }
        if let seconds = out.media.seconds { header["s"] = seconds }
        let tell = { [weak self] in
            self?.crossed(to.seat, out.line, false, from, out.text, out.media.kind, out.at)
            return ()
        }
        queues[to.slot, default: []].append(Sending(line: out.line, header: header, data: data, seat: to.seat,
                                                   tell: tell, progress: progress, done: done))
        pump(to.slot)
    }

    func stop(line id: String) {
        for (slot, one) in receiving where one.coming.line == id {
            receiving[slot] = nil
            say(slot, ["type": "file-no", "id": one.id, "why": "stopped"])
        }
        for (slot, queue) in queues {
            guard let index = queue.firstIndex(where: { $0.line == id }) else { continue }
            let job = queues[slot]!.remove(at: index)
            if job.started { say(slot, ["type": "file-stop", "id": id]) }
            pump(slot)
        }
    }

    // MARK: Going

    private func pump(_ slot: Int) {
        guard let job = queues[slot]?.first, !job.ended else { return }
        var failed = false
        if !job.started {
            job.started = true
            failed = !frame(slot, job.header)
        }
        while !failed, job.offset < job.data.count, line.filesBuffered(slot: slot) < Self.high {
            let end = min(job.offset + RoomChatMediaRules.piece, job.data.count)
            failed = !line.sendFile(job.data.subdata(in: job.data.startIndex + job.offset ..< job.data.startIndex + end),
                                    binary: true, slot: slot)
            if !failed { job.offset = end }
        }
        if !failed, job.offset == job.data.count {
            failed = !frame(slot, ["type": "file-end", "id": job.line])
            if !failed {
                job.ended = true
                after(Self.answerSeconds) { [weak self, weak job] in
                    guard let job, self?.queues[slot]?.first === job else { return }
                    self?.next(slot, why: RoomChatMediaRules.notSentWords)
                }
            }
        }
        if failed { return next(slot, why: RoomChatMediaRules.notSentWords) }
        // Never 100 before they have said they have it.
        let percent = min(99, job.offset * 100 / job.data.count)
        if percent != job.percent {
            job.percent = percent
            job.progress(percent)
        }
        if !job.ended && waiting.insert(slot).inserted {
            after(Self.again) { [weak self] in
                self?.waiting.remove(slot)
                self?.pump(slot)
            }
        }
    }

    private func next(_ slot: Int, why: String?) {
        guard queues[slot]?.isEmpty == false else { return }
        let job = queues[slot]!.removeFirst()
        if why == nil { job.tell() }
        job.done(why)
        pump(slot)
    }

    @discardableResult private func frame(_ slot: Int, _ message: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return false }
        return line.sendFile(data, binary: false, slot: slot)
    }
    private func say(_ slot: Int, _ message: [String: Any]) { frame(slot, message) }

    // MARK: Coming

    private func heard(_ slot: Int, _ event: StageFileEvent) {
        switch event {
        case .gone: gone(slot)
        case .frame(let data, let binary):
            if binary { return piece(slot, data) }
            guard data.count <= 32_768, let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = message["id"] as? String, !id.isEmpty, id.utf16.count <= StageChatRules.maxID else { return }
            said(slot, id, message)
        }
    }

    private func gone(_ slot: Int) {
        if let one = receiving.removeValue(forKey: slot) { arrived?(.lost(line: one.coming.line, why: "They left.")) }
        for job in queues.removeValue(forKey: slot) ?? [] { job.done(RoomPresenterChat.leftWords) }
    }

    private func said(_ slot: Int, _ id: String, _ message: [String: Any]) {
        switch message["type"] as? String {
        case "file": header(slot, id, message)
        case "file-end":
            guard let one = receiving[slot], one.id == id else { return }
            receiving[slot] = nil
            guard one.data.count == one.coming.media.bytes,
                  RoomChatMediaRules.sniff(one.data.prefix(64))?.kind == one.coming.media.kind else {
                say(slot, ["type": "file-no", "id": id, "why": "refused"])
                arrived?(.lost(line: one.coming.line, why: "Did not arrive."))
                return
            }
            say(slot, ["type": "file-ok", "id": id])
            arrived?(.came(line: one.coming.line, content: .data(one.data)))
            crossed(one.seat, one.theirs, true, nil, one.coming.text, one.coming.media.kind, one.coming.at)
        case "file-stop":
            guard let one = receiving[slot], one.id == id else { return }
            receiving[slot] = nil
            arrived?(.lost(line: one.coming.line, why: "They stopped it."))
        case "file-ok":
            if let job = queues[slot]?.first, job.line == id, job.ended { next(slot, why: nil) }
        case "file-no":
            if queues[slot]?.first?.line == id { next(slot, why: RoomChatMediaRules.notSentWords) }
        default: break
        }
    }

    private func header(_ slot: Int, _ id: String, _ message: [String: Any]) {
        if let old = receiving.removeValue(forKey: slot) {
            arrived?(.lost(line: old.coming.line, why: "Did not arrive."))
        }
        func no(_ why: String) { say(slot, ["type": "file-no", "id": id, "why": why]) }
        // Who may write is decided by the seat, never by the message.
        guard let chatter = line.chatters.first(where: { $0.slot == slot }) else { return no("refused") }
        let type = message["mime"] as? String ?? ""
        let kinds: [String: RoomChatMediaKind] = ["image/jpeg": .picture, "image/png": .picture, "image/gif": .picture,
                                                  "image/webp": .picture, "video/mp4": .video,
                                                  "video/quicktime": .video, "video/webm": .video]
        guard let kind = kinds[type], let bytes = message["bytes"] as? Int, bytes > 0 else { return no("refused") }
        guard bytes <= RoomChatMediaRules.limit(for: kind) else { return no("too large") }
        let recent = (times[slot] ?? []).filter { now().timeIntervalSince($0) < 60 }
        guard recent.count < RoomChatMediaRules.perMinute else { return no("Wait a minute, then try again.") }
        times[slot] = recent + [now()]
        let chat = message["chat"] as? [String: Any] ?? [:]
        // Our own id: theirs is only theirs.
        let lineID = UUID().uuidString
        var media = RoomChatMedia(id: lineID, name: RoomChatMediaRules.cleanName(message["name"] as? String ?? "", type: type),
                                  kind: kind, type: type, bytes: bytes)
        if let w = message["w"] as? Int, let h = message["h"] as? Int, w > 0, h > 0, w < 100_000, h < 100_000 {
            (media.width, media.height) = (w, h)
        }
        if let s = message["s"] as? Double, s > 0, s.isFinite { media.seconds = s }
        let person = RoomPresenterChat.prefix + chatter.seat
        let text = String((chat["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(StageChatRules.maxText))
        let coming = RoomChatIncoming(line: lineID, media: media, from: person,
                                      fromName: chatter.name.isEmpty ? RoomPresenterChat.role : chatter.name,
                                      to: person, text: text, at: now())
        let one = Receiving(id: id, coming: coming, seat: chatter.seat)
        let theirs = chat["id"] as? String ?? ""
        one.theirs = theirs.isEmpty || theirs.utf16.count > StageChatRules.maxID ? lineID : theirs
        receiving[slot] = one
        arrived?(.coming(coming))
    }

    private func piece(_ slot: Int, _ data: Data) {
        guard let one = receiving[slot] else { return }
        guard one.data.count + data.count <= one.coming.media.bytes else {
            receiving[slot] = nil
            say(slot, ["type": "file-no", "id": one.id, "why": "refused"])
            arrived?(.lost(line: one.coming.line, why: "Did not arrive."))
            return
        }
        if one.data.isEmpty { one.data.reserveCapacity(one.coming.media.bytes) }
        one.data.append(data)
        let percent = min(99, one.data.count * 100 / one.coming.media.bytes)
        if percent != one.said {
            one.said = percent
            arrived?(.progress(line: one.coming.line, percent: percent))
        }
    }
}
