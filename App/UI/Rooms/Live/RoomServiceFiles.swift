//
//  RoomServiceFiles.swift
//  Greenroom Rooms
//
//  Pictures and videos between this Mac and the Moderators and Operators, through the room's service
//  (`appsail/chat-files.js`): the way for them among `RoomChatWays`. A private one only passes through there and is
//  held here in memory, never written; Everyone's stays on the service while the room is open, for their pages.
//  Foundation only, so the tests drive it with a stand-in line.
//

import Foundation

/// One answer of the service.
struct RoomServiceAnswer {
    var status: Int
    var body: Data
    /// Lower-case names.
    var headers: [String: String] = [:]
    var json: [String: Any] { ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]) ?? [:] }
}

/// The room on the service (`CoordinatorController+RoomFiles.swift`).
@MainActor protocol RoomServiceFileLine: AnyObject {
    var roomFilesReady: Bool { get }
    /// The seats (crew ids) whose page can take a file.
    var roomFileSeats: [String] { get }
    /// A call under `/file` with the host key; nil when it did not reach the service.
    func roomFile(_ method: String, path: [String], query: [String: String], json: [String: Any]?, raw: Data?) async -> RoomServiceAnswer?
}

@MainActor final class RoomServiceFiles: RoomChatCarrier {
    static let notDelivered = "Not delivered"
    private static let teamPrefix = "present:"
    private static let seatPrefix = "crew:"

    private let line: RoomServiceFileLine
    /// The presenter\u{2019}s own page can take a file, so their team chat may have one.
    var presenterTakes: (String) -> Bool = { _ in false }
    var arrived: ((RoomChatArrival) -> Void)?
    /// How long between two looks at whether a private one was fetched.
    var pause: UInt64 = 2_000_000_000

    /// A file the service still holds for the helpers\u{2019} pages: Everyone\u{2019}s and a presenter\u{2019}s team chat.
    private struct Held {
        var id: String
        var media: RoomChatMedia
        /// "host", "presenter" or a seat.
        var by: String
    }
    private var held: [String: Held] = [:]
    private var seen: Set<String> = []
    private var going: [String: Task<Void, Never>] = [:]

    init(line: RoomServiceFileLine) { self.line = line }

    func canSend(to person: String?) -> Bool {
        guard line.roomFilesReady else { return false }
        guard let person else { return true }
        if person.hasPrefix(Self.seatPrefix) { return line.roomFileSeats.contains(String(person.dropFirst(Self.seatPrefix.count))) }
        return person.hasPrefix(Self.teamPrefix) && !line.roomFileSeats.isEmpty && presenterTakes(person)
    }

    // MARK: Going

    func send(_ out: RoomChatOutgoing, progress: @escaping (Int) -> Void, done: @escaping (String?) -> Void) {
        // One that came from here is here already.
        if held[out.line] != nil { return done(nil) }
        going[out.line] = Task { [weak self] in
            guard let self else { return }
            let why = await self.upload(out, progress: progress)
            guard !Task.isCancelled else { return }
            self.going[out.line] = nil
            done(why)
        }
    }

    private func upload(_ out: RoomChatOutgoing, progress: (Int) -> Void) async -> String? {
        let failed = RoomChatMediaRules.notSentWords
        let team = out.to?.hasPrefix(Self.teamPrefix) == true
        guard let data = out.content.bytes, !data.isEmpty else { return failed }
        // Nobody helping to show it to: the presenter has it by their own way.
        if team && line.roomFileSeats.isEmpty { return nil }
        var start: [String: Any] = ["cid": UUID().uuidString, "name": out.media.name, "type": out.media.type, "size": data.count]
        if let w = out.media.width { start["w"] = w }
        if let h = out.media.height { start["h"] = h }
        if let s = out.media.seconds { start["s"] = s }
        if let quote = out.quote { start["quote"] = ["name": quote.name, "text": quote.text] }
        if team {
            start["to"] = line.roomFileSeats
            start["presenter"] = out.to
        } else {
            start["to"] = out.to.map { String($0.dropFirst(Self.seatPrefix.count)) } ?? "all"
        }
        guard let made = await line.roomFile("POST", path: [], query: [:], json: start, raw: nil) else { return failed }
        let answer = made.json
        guard made.status == 200, let id = answer["fileId"] as? String, let size = answer["chunkBytes"] as? Int,
              let count = answer["chunks"] as? Int, size > 0 else { return answer["error"] as? String ?? failed }
        for n in 0 ..< count {
            if Task.isCancelled { return await remove(id) }
            let from = data.startIndex + n * size
            let piece = data.subdata(in: from ..< min(from + size, data.endIndex))
            var put = await line.roomFile("POST", path: [id, "chunk"], query: ["n": "\(n)"], json: nil, raw: piece)
            if put == nil || put?.status == 503 {
                put = await line.roomFile("POST", path: [id, "chunk"], query: ["n": "\(n)"], json: nil, raw: piece)
            }
            guard put?.status == 200 else { return put?.json["error"] as? String ?? failed }
            progress((n + 1) * 95 / max(count, 1))
        }
        if Task.isCancelled { return await remove(id) }
        let text = String(out.text.prefix(1000))
        guard let end = await line.roomFile("POST", path: [id, "finish"], query: [:], json: out.inZoom ? ["text": text, "inZoom": true] : ["text": text], raw: nil),
              end.status == 200 else { return failed }
        if out.to == nil || team {
            let by = out.from.map { $0.hasPrefix(Self.teamPrefix) ? "presenter" : String($0.dropFirst(Self.seatPrefix.count)) }
            held[out.line] = Held(id: id, media: out.media, by: by ?? "host")
            return nil
        }
        // To one helper: sent only once their page has it. The service gives it two minutes.
        for _ in 0 ..< 75 {
            try? await Task.sleep(nanoseconds: pause)
            if Task.isCancelled { return await remove(id) }
            let state = await line.roomFile("GET", path: [id, "state"], query: [:], json: nil, raw: nil)?.json["state"] as? String
            if state == "delivered" { return nil }
            if state == "lost" || state == "gone" || state == "removed" { break }
        }
        return Self.notDelivered
    }

    @discardableResult
    private func remove(_ id: String) async -> String? {
        _ = await line.roomFile("POST", path: [id, "delete"], query: [:], json: [:], raw: nil)
        return RoomChatMediaRules.notSentWords
    }

    func stop(line id: String) {
        // The task sees it is cancelled and takes its file back.
        going.removeValue(forKey: id)?.cancel()
        if let kept = held.removeValue(forKey: id) { Task { [weak self] in _ = await self?.remove(kept.id) } }
    }

    // MARK: Coming

    /// A helper\u{2019}s line with a file, from the room\u{2019}s records. The task, for the tests.
    @discardableResult
    func received(_ message: CrewRules.Message, name: String) -> Task<Void, Never>? {
        guard let file = message.file, message.from.id != CrewRules.hostId,
              message.to == CrewRules.hostId || message.to == "all", !seen.contains(file.id),
              let kind = RoomChatMediaKind(rawValue: file.kind), kind != .file else { return nil }
        seen.insert(file.id)
        return Task { [weak self] in await self?.fetch(message, file: file, kind: kind, name: name) }
    }

    private func fetch(_ message: CrewRules.Message, file: CrewRules.FileRef, kind: RoomChatMediaKind, name: String) async {
        var got = await line.roomFile("GET", path: [file.id], query: [:], json: nil, raw: nil)
        if got == nil || got?.status == 503 { got = await line.roomFile("GET", path: [file.id], query: [:], json: nil, raw: nil) }
        let here = got?.status == 200 ? got : nil
        let shape = (here?.headers["x-file-shape"] ?? "").split(separator: ",", omittingEmptySubsequences: false).map { Double($0) }
        let media = RoomChatMedia(
            id: file.id, name: RoomChatMediaRules.cleanName(here?.headers["x-file-name"]?.removingPercentEncoding ?? ""),
            kind: kind, type: here?.headers["content-type"] ?? "", bytes: here?.body.count ?? 1,
            width: shape.count > 0 ? shape[0].map { Int($0) } : nil, height: shape.count > 1 ? shape[1].map { Int($0) } : nil,
            seconds: shape.count > 2 ? shape[2] : nil)
        let everyone = message.to == "all", seat = Self.seatPrefix + message.from.id
        let id = "svc-\(file.id)"
        let coming = RoomChatIncoming(line: id, media: media, from: seat, fromName: name,
                                      to: everyone ? nil : file.presenter ?? seat, text: message.text,
                                      quote: Self.quote(here?.headers["x-file-quote"]),
                                      at: Date(timeIntervalSince1970: Double(message.at) / 1000))
        arrived?(.coming(coming))
        guard let here else { arrived?(.lost(line: id, why: RoomChatMediaRules.goneWords)); return }
        if everyone || file.presenter != nil { held[id] = Held(id: file.id, media: media, by: message.from.id) }
        arrived?(.came(line: id, content: .data(here.body)))
        // Here now: the service drops a private one.
        if !everyone { _ = await line.roomFile("POST", path: [file.id, "got"], query: [:], json: [:], raw: nil) }
    }

    private static func quote(_ header: String?) -> RoomChatQuote? {
        guard let data = header?.removingPercentEncoding?.data(using: .utf8),
              let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: String],
              let name = said["name"], let text = said["text"] else { return nil }
        return RoomChatQuote(name: name, text: text)
    }

    // MARK: What the helpers\u{2019} pages are told

    /// That this Mac takes files, and which of the lines they see carry one. `lines` the Mac\u{2019}s chat, `wire` a line\u{2019}s id as told.
    func tell(_ web: inout CoHostRules.WebRoom, lines: [RoomChatLine], wire: (String) -> String) {
        guard line.roomFilesReady else { return }
        web.files = true
        var talks = web.presenters ?? []
        for i in talks.indices { talks[i].files = presenterTakes(talks[i].id) }
        for said in lines {
            guard said.id.hasPrefix(RoomChatWays.prefix) else { continue }
            guard let kept = held[String(said.id.dropFirst(RoomChatWays.prefix.count))] else { continue }
            let file = CoHostRules.WebRoom.FileRef(
                id: kept.id, kind: kept.media.kind.rawValue, name: kept.media.name, bytes: kept.media.bytes,
                w: kept.media.width, h: kept.media.height, s: kept.media.seconds)
            if said.toEveryone {
                // The picture stands for itself: the words are what was written with it, not the file\u{2019}s name.
                if let at = web.chat?.firstIndex(where: { $0.id == wire(said.id) }) {
                    web.chat?[at].file = file
                    web.chat?[at].text = said.text
                }
            } else if let at = talks.firstIndex(where: { $0.id == said.partner }) {
                let when = Int(((said.at ?? Date()).timeIntervalSince1970 * 1000).rounded())
                talks[at].lines.append(RoomPresenterTalk.Line(
                    id: wire(said.id), by: kept.by, name: said.name, role: nil, text: said.text, at: when, file: file))
                talks[at].lines.sort { $0.at < $1.at }
            }
        }
        if web.presenters != nil { web.presenters = talks }
    }
}
