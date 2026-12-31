//
//  GuestFiles.swift
//  Greenroom Rooms
//
//  Pictures and videos with the guests on the room's own link: the `files` data channel of each, both ways, one file
//  at a time each way (site/room/files-wire.js is the page's half). A text frame says what is coming, then its bytes
//  in small pieces, then "file-end"; the other side answers "file-ok" or "file-no", and "file-stop" cancels. What a
//  guest sends is held in memory until the chat has it; nothing here writes to a disk or a log. Foundation only.
//

import Foundation

@MainActor final class GuestFileDesk: RoomChatCarrier {
    /// The one the open room's chat and the line share.
    static let shared = GuestFileDesk()

    /// What a guest's connection gives the desk.
    struct Line {
        /// Their name as the room knows it; nil while they are not in.
        var name: () -> String?
        /// Whether their page shows a private line.
        var takesPrivate: () -> Bool
        /// False for your phone: it is written to alone, and writes to the host alone.
        var everyone: () -> Bool = { true }
        /// False when it did not go. `binary` false: a text frame.
        var send: (Data, _ binary: Bool) -> Bool
        /// Bytes handed to the channel and not yet sent.
        var buffered: () -> Int
    }

    var arrived: ((RoomChatArrival) -> Void)?
    var takesOtherFiles: Bool { true }

    /// More than this waiting in a channel and the desk waits, so sound and picture go on.
    static let high = 1_048_576
    /// No "file-ok" this long after the last piece: it did not go.
    static let answerSeconds: TimeInterval = 60

    private struct Sending {
        var line: String
        var header: [String: Any]
        var data: Data
        var offset = 0
        var started = false
        var ended: TimeInterval?
    }
    private struct Receiving {
        var id: String
        var line: String
        var bytes: Int
        var data = Data()
        var said = 0
    }
    private struct Peer {
        var line: Line
        var queue: [Sending] = []
        var receiving: Receiving?
        var times: [TimeInterval] = []
    }
    private struct Out {
        var bytes: Int
        var left: Set<String>
        var sent: [String: Int] = [:]
        var targets: Int
        var why: String?
        var percent = -1
        var progress: (Int) -> Void
        var done: (String?) -> Void
    }

    private var peers: [String: Peer] = [:]
    private var outs: [String: Out] = [:]
    /// Who has had each line, so "Try again" never gives anyone a second copy.
    private var had: [String: Set<String>] = [:]
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    // MARK: Who is there

    /// Their `files` channel is open.
    func open(_ key: String, _ line: Line) {
        if peers[key] != nil { leave(key) }
        peers[key] = Peer(line: line)
    }

    /// Gone: what they were sending did not arrive; what was going to them is not counted against anyone.
    func leave(_ key: String) {
        guard let peer = peers.removeValue(forKey: key) else { return }
        if let receiving = peer.receiving { arrived?(.lost(line: receiving.line, why: "They left.")) }
        for job in peer.queue { finished(job.line, key, why: nil, got: false) }
    }

    // MARK: A way (`RoomChatCarrier`)

    /// The guests a conversation reaches: everyone in, or that one.
    private func reaches(_ person: String?) -> [String] {
        guard let person else { return peers.keys.filter { peers[$0]?.line.name() != nil && peers[$0]?.line.everyone() == true }.sorted() }
        guard person.hasPrefix("direct:") else { return [] }
        let key = String(person.dropFirst("direct:".count))
        guard let line = peers[key]?.line, line.name() != nil, line.takesPrivate() else { return [] }
        return [key]
    }

    func canSend(to person: String?) -> Bool { !reaches(person).isEmpty }

    func send(_ out: RoomChatOutgoing, progress: @escaping (Int) -> Void, done: @escaping (String?) -> Void) {
        let sender = out.from.flatMap { $0.hasPrefix("direct:") ? String($0.dropFirst("direct:".count)) : nil }
        let keys = reaches(out.to).filter { $0 != sender && had[out.line]?.contains($0) != true }
        guard !keys.isEmpty else { return done(nil) }
        guard let data = out.content.bytes, !data.isEmpty else { return done(RoomChatMediaRules.goneWords) }
        var chat: [String: Any] = ["id": out.line, "text": String(out.text.prefix(500)),
                                   "from": out.from == nil ? "Host" : String(out.fromName.prefix(40)),
                                   "at": Int(out.at.timeIntervalSince1970 * 1000)]
        if out.from == nil { chat["host"] = true }
        if out.to != nil { chat["to"] = "you" }
        if let quote = out.quote { chat["reply"] = ["name": quote.name, "text": quote.text] }
        var header: [String: Any] = ["type": "file", "id": out.line, "name": out.media.name, "mime": out.media.type,
                                     "bytes": data.count, "chat": chat]
        if let width = out.media.width, let height = out.media.height { (header["w"], header["h"]) = (width, height) }
        if let seconds = out.media.seconds { header["s"] = seconds }
        outs[out.line] = Out(bytes: data.count, left: Set(keys), targets: keys.count, progress: progress, done: done)
        for key in keys {
            peers[key]?.queue.append(Sending(line: out.line, header: header, data: data))
            pump(key)
        }
    }

    func stop(line: String) {
        for key in Array(peers.keys) {
            if let receiving = peers[key]?.receiving, receiving.line == line {
                peers[key]?.receiving = nil
                say(key, ["type": "file-no", "id": receiving.id, "why": "stopped"])
            }
            guard let index = peers[key]?.queue.firstIndex(where: { $0.line == line }),
                  let job = peers[key]?.queue.remove(at: index) else { continue }
            if job.started { say(key, ["type": "file-stop", "id": line]) }
            pump(key)
        }
        outs[line] = nil
    }

    // MARK: Going

    /// Once a second, and whenever a channel has room again.
    func tick() {
        for key in Array(peers.keys) {
            if let job = peers[key]?.queue.first, let ended = job.ended, now() - ended > Self.answerSeconds {
                next(key, why: RoomChatMediaRules.notSentWords, got: false)
            }
            pump(key)
        }
    }

    func pump(_ key: String) {
        guard var peer = peers[key], var job = peer.queue.first, job.ended == nil else { return }
        var failed = false
        if !job.started {
            job.started = true
            failed = !frame(peer.line, job.header)
        }
        while !failed, job.offset < job.data.count, peer.line.buffered() < Self.high {
            let end = min(job.offset + RoomChatMediaRules.piece, job.data.count)
            failed = !peer.line.send(job.data.subdata(in: job.data.startIndex + job.offset ..< job.data.startIndex + end), true)
            if !failed { job.offset = end }
        }
        if !failed, job.offset == job.data.count {
            failed = !frame(peer.line, ["type": "file-end", "id": job.line])
            job.ended = now()
        }
        peer.queue[0] = job
        peers[key] = peer
        if failed { return next(key, why: RoomChatMediaRules.notSentWords, got: false) }
        told(job.line, key, job.offset)
    }

    private func next(_ key: String, why: String?, got: Bool) {
        guard let job = peers[key]?.queue.first else { return }
        peers[key]?.queue.removeFirst()
        finished(job.line, key, why: why, got: got)
        pump(key)
    }

    private func told(_ line: String, _ key: String, _ offset: Int) {
        guard var out = outs[line] else { return }
        out.sent[key] = offset
        let gone = out.targets - out.left.count
        let total = out.sent.filter { out.left.contains($0.key) }.values.reduce(gone * out.bytes, +)
        // Never 100 before they have said they have it.
        let percent = min(99, total * 100 / max(out.targets * out.bytes, 1))
        let changed = percent != out.percent
        out.percent = percent
        outs[line] = out
        if changed { out.progress(percent) }
    }

    private func finished(_ line: String, _ key: String, why: String?, got: Bool) {
        if got { had[line, default: []].insert(key) }
        guard var out = outs[line], out.left.remove(key) != nil else { return }
        if let why { out.why = why }
        outs[line] = out.left.isEmpty ? nil : out
        if out.left.isEmpty { out.done(out.why) }
    }

    @discardableResult private func frame(_ line: Line, _ message: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return false }
        return line.send(data, false)
    }
    private func say(_ key: String, _ message: [String: Any]) {
        if let line = peers[key]?.line { frame(line, message) }
    }

    // MARK: Coming

    /// One frame from their page.
    func hear(_ key: String, _ data: Data, binary: Bool) {
        guard peers[key] != nil else { return }
        if binary { return piece(key, data) }
        guard data.count <= 32_768, let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = message["id"] as? String, !id.isEmpty, id.count <= 120 else { return }
        switch message["type"] as? String {
        case "file": header(key, id, message)
        case "file-end":
            guard let receiving = peers[key]?.receiving, receiving.id == id else { return }
            peers[key]?.receiving = nil
            let sniffed = RoomChatMediaRules.sniff(receiving.data.prefix(64))
            guard receiving.data.count == receiving.bytes, sniffed != nil else {
                say(key, ["type": "file-no", "id": id, "why": "refused"])
                arrived?(.lost(line: receiving.line, why: "Did not arrive."))
                return
            }
            say(key, ["type": "file-ok", "id": id])
            arrived?(.came(line: receiving.line, content: .data(receiving.data)))
        case "file-stop":
            guard let receiving = peers[key]?.receiving, receiving.id == id else { return }
            peers[key]?.receiving = nil
            arrived?(.lost(line: receiving.line, why: "They stopped it."))
        case "file-ok":
            if peers[key]?.queue.first?.line == id, peers[key]?.queue.first?.ended != nil { next(key, why: nil, got: true) }
        case "file-no":
            if peers[key]?.queue.first?.line == id { next(key, why: RoomChatMediaRules.notSentWords, got: false) }
        default: break
        }
    }

    private func header(_ key: String, _ id: String, _ message: [String: Any]) {
        guard let peer = peers[key] else { return }
        if let old = peer.receiving {
            peers[key]?.receiving = nil
            arrived?(.lost(line: old.line, why: "Did not arrive."))
        }
        func no(_ why: String) { say(key, ["type": "file-no", "id": id, "why": why]) }
        // Who may write is decided by the seat, never by the message.
        guard let name = peer.line.name() else { return no("refused") }
        let type = message["mime"] as? String ?? ""
        let kinds: [String: RoomChatMediaKind] = ["image/jpeg": .picture, "image/png": .picture, "image/gif": .picture,
                                                  "image/webp": .picture, "video/mp4": .video,
                                                  "video/quicktime": .video, "video/webm": .video]
        guard let kind = kinds[type], let bytes = message["bytes"] as? Int, bytes > 0 else { return no("refused") }
        guard bytes <= RoomChatMediaRules.limit(for: kind) else { return no("too large") }
        let recent = peer.times.filter { now() - $0 < 60 }
        guard recent.count < RoomChatMediaRules.perMinute else { return no("Wait a minute, then try again.") }
        peers[key]?.times = recent + [now()]
        let chat = message["chat"] as? [String: Any] ?? [:]
        let isPrivate = !(chat["to"] as? String ?? "").isEmpty
        guard isPrivate || peer.line.everyone() else { return no("refused") }
        // Our own id: theirs is only theirs.
        let line = UUID().uuidString
        var media = RoomChatMedia(id: line, name: RoomChatMediaRules.cleanName(message["name"] as? String ?? "", type: type),
                                  kind: kind, type: type, bytes: bytes)
        if let w = message["w"] as? Int, let h = message["h"] as? Int, w > 0, h > 0, w < 100_000, h < 100_000 {
            (media.width, media.height) = (w, h)
        }
        if let s = message["s"] as? Double, s > 0, s.isFinite { media.seconds = s }
        peers[key]?.receiving = Receiving(id: id, line: line, bytes: bytes)
        let text = String((chat["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        arrived?(.coming(RoomChatIncoming(line: line, media: media, from: "direct:\(key)", fromName: name,
                                          to: isPrivate ? "direct:\(key)" : nil, text: text, quote: Self.quote(chat["reply"]))))
    }

    private static func quote(_ reply: Any?) -> RoomChatQuote? {
        guard let reply = reply as? [String: Any], let name = reply["name"] as? String,
              let text = reply["text"] as? String, !text.isEmpty else { return nil }
        return RoomChatQuote(name: String(name.prefix(40)), text: String(text.prefix(120)))
    }

    private func piece(_ key: String, _ data: Data) {
        guard var receiving = peers[key]?.receiving else { return }
        guard receiving.data.count + data.count <= receiving.bytes else {
            peers[key]?.receiving = nil
            say(key, ["type": "file-no", "id": receiving.id, "why": "refused"])
            arrived?(.lost(line: receiving.line, why: "Did not arrive."))
            return
        }
        // Held once, not doubled as it grows.
        if receiving.data.isEmpty { receiving.data.reserveCapacity(receiving.bytes) }
        peers[key]?.receiving = nil
        receiving.data.append(data)
        let percent = min(99, receiving.data.count * 100 / receiving.bytes)
        let tell = percent != receiving.said
        receiving.said = percent
        peers[key]?.receiving = receiving
        if tell { arrived?(.progress(line: receiving.line, percent: percent)) }
    }
}
