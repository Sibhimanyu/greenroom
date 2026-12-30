//
//  RoomChatWays.swift
//  Greenroom Rooms
//
//  The one place pictures and videos go out and come in. Each way (`RoomChatCarrier`: the call, guests' pages,
//  presenters' pages, the service) is added here; what arrives for Everyone is passed on to the others, and every
//  message is one line. The open room's chat owns it (`LiveRoomChat.ways`).
//

import CoreGraphics
import Foundation

@MainActor final class RoomChatWays {
    let files: RoomChatFiles
    /// The chat is drawn again.
    var changed: () -> Void = {}
    /// The name you go by to the others.
    var hostName: () -> String = { "Host" }
    var saveFolder: () -> URL = { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }
    /// Everyone\u{2019}s is here or has gone: the recording\u{2019}s chat is told who sent what, never what it shows.
    var toldEveryone: (_ line: String, _ name: String, _ words: String, _ at: Date) -> Void = { _, _, _, _ in }
    /// Once for every new file, Everyone's or private: pages too old to show it are told in words. `from` nil is you.
    var toldOlder: (_ to: String?, _ from: String?, _ name: String, _ kind: RoomChatMediaKind) -> Void = { _, _, _, _ in }
    /// The name of a conversation's other person.
    var name: (String) -> String? = { _ in nil }

    private var carriers: [RoomChatCarrier] = []
    private struct Item {
        var line: String
        var media: RoomChatMedia
        var from: String?
        var fromName: String
        var to: String?
        var text: String
        var at: Date
        var quote: RoomChatQuote? = nil
        /// Its message in the call, when it went or came that way.
        var call: String? = nil
        var state: RoomChatFile.State
        var poster: CGImage? = nil
        var incoming = false
        /// Waiting to be fetched, along this way; Save asked for before it was here.
        var offered: RoomChatCarrier? = nil
        var saveAsked = false
        /// Ways it is still going along, and why one did not take it.
        var going: [ObjectIdentifier: Int] = [:]
        var failed: [ObjectIdentifier] = []
        var why: String? = nil
        /// Their hidden page, told as well; and that it went by the call.
        var quiet: String? = nil
        var inZoom = false
    }
    private var items: [Item] = []

    init(files: RoomChatFiles? = nil) {
        self.files = files ?? RoomChatFiles()
        self.files.dropped = { [weak self] _ in self?.changed() }
    }

    func add(_ carrier: RoomChatCarrier) {
        guard !carriers.contains(where: { $0 === carrier }) else { return }
        carriers.append(carrier)
        carrier.arrived = { [weak self, weak carrier] in
            guard let self, let carrier else { return }
            self.arrived($0, along: carrier)
        }
    }

    func canSend(to person: String?) -> Bool { carriers.contains { $0.canSend(to: person) } }

    /// The most any way there takes of that kind; 0 when none takes it.
    func limit(_ kind: RoomChatMediaKind, to person: String?) -> Int {
        let ways = carriers.filter { $0.canSend(to: person) && (kind != .file || $0.takesOtherFiles) }
        return ways.map { $0.limit(for: kind) }.max() ?? 0
    }

    static let onlyMediaWords = "Only pictures and videos can be sent here."

    /// Why a chosen one can\u{2019}t go there, said before it is sent. `head` its first bytes, `bytes` its size.
    func refusal(name: String, head: Data, bytes: Int, to person: String?) -> String? {
        let sniffed = RoomChatMediaRules.sniff(head)
        let media = RoomChatMedia(id: "", name: name, kind: sniffed?.kind ?? .file, type: sniffed?.type ?? "", bytes: bytes)
        let most = limit(media.kind, to: person)
        if most == 0 { return canSend(to: person) ? Self.onlyMediaWords : RoomChatMediaRules.notSentWords }
        return RoomChatMediaRules.refusal(media, limit: most)
    }

    /// nil once it is on its way; else why not.
    func send(_ url: URL, to person: String?, text: String = "", quote: RoomChatQuote? = nil,
              quiet: String? = nil, inZoom: Bool = false) -> String? {
        send(to: person, text: text, quote: quote, quiet: quiet, inZoom: inZoom) { files, limit in files.take(url, isPrivate: person != nil, limit: limit) }
    }

    func send(_ data: Data, name: String, to person: String?, text: String = "", quote: RoomChatQuote? = nil,
              quiet: String? = nil, inZoom: Bool = false) -> String? {
        send(to: person, text: text, quote: quote, quiet: quiet, inZoom: inZoom) { files, limit in
            files.take(data, name: name, isPrivate: person != nil, limit: limit)
        }
    }

    private func send(to person: String?, text: String, quote: RoomChatQuote?, quiet: String?, inZoom: Bool,
                      take: (RoomChatFiles, (RoomChatMediaKind) -> Int) -> RoomChatFiles.Taken) -> String? {
        guard canSend(to: person) else { return RoomChatMediaRules.notSentWords }
        var none = false
        let taken = take(files) { kind in
            let most = self.limit(kind, to: person)
            none = most == 0
            return none ? RoomChatMediaRules.limit(for: kind) : most
        }
        switch taken {
        case .refused(let why): return why
        case .ready(let media):
            if none { return Self.onlyMediaWords }
            let item = Item(line: media.id, media: media, from: nil, fromName: hostName(), to: person, text: text,
                            at: Date(), quote: quote, state: .busy(percent: 0), quiet: quiet, inZoom: inZoom)
            items.append(item)
            tell(item)
            pass(item.line, along: carriers.filter { $0.canSend(to: person) })
            poster(item.line)
            changed()
            return nil
        }
    }

    private func tell(_ item: Item) {
        toldOlder(item.to, item.from, item.from == nil ? hostName() : item.fromName, item.media.kind)
        guard item.to == nil else { return }
        let words = item.media.kind == .picture ? "Sent a picture" : item.media.kind == .video ? "Sent a video" : "Sent a file"
        toldEveryone("\(Self.prefix)\(item.line)", item.from == nil ? "You" : item.fromName, words, item.at)
    }

    private func pass(_ line: String, along ways: [RoomChatCarrier]) {
        guard let index = index(line), let content = files.content(items[index].media.id) else { return }
        let item = items[index]
        let ways = ways.filter { item.media.kind != .file || $0.takesOtherFiles }
            .filter { RoomChatMediaRules.refusal(item.media, limit: $0.limit(for: item.media.kind)) == nil }
        for way in ways { items[index].going[ObjectIdentifier(way)] = 0 }
        let out = RoomChatOutgoing(line: line, media: item.media, content: content, to: item.to, text: item.text,
                                   from: item.from, fromName: item.fromName, quote: item.quote, at: item.at)
        for way in ways {
            let key = ObjectIdentifier(way)
            way.send(out, progress: { [weak self] percent in
                self?.change(line) { $0.going[key] != nil ? $0.going[key] = percent : () }
            }, done: { [weak self] why in
                self?.change(line) { item in
                    guard item.going.removeValue(forKey: key) != nil, let why else { return }
                    item.failed.append(key)
                    item.why = why
                }
            })
        }
        guard let quiet = item.quiet else { return }
        var copy = out
        (copy.to, copy.inZoom) = (quiet, true)
        // It reached them by the call: how the copy goes is nothing to say.
        for way in carriers where way.canSend(to: quiet)
        && RoomChatMediaRules.refusal(item.media, limit: way.limit(for: item.media.kind)) == nil {
            way.send(copy, progress: { _ in }, done: { _ in })
        }
    }

    private func arrived(_ arrival: RoomChatArrival, along way: RoomChatCarrier) {
        switch arrival {
        case .offered(let coming):
            guard index(coming.line) == nil, !items.contains(where: { $0.media.id == coming.media.id }) else { return }
            items.append(Item(line: coming.line, media: coming.media, from: coming.from, fromName: coming.fromName,
                              to: coming.to, text: coming.text, at: coming.at, quote: coming.quote, state: .offered, incoming: true,
                              offered: way))
            changed()
        case .inCall(let line, let id):
            change(line) { $0.call = $0.call ?? id }
        case .became(let line, let media):
            change(line) { $0.incoming && $0.media.id == media.id ? $0.media = media : () }
        case .coming(let coming):
            // A line or a file id already here is not taken again: ids come from other people.
            guard index(coming.line) == nil, files.content(coming.media.id) == nil,
                  !items.contains(where: { $0.media.id == coming.media.id }) else { return }
            items.append(Item(line: coming.line, media: coming.media, from: coming.from, fromName: coming.fromName,
                              to: coming.to, text: coming.text, at: coming.at, quote: coming.quote,
                              state: .busy(percent: 0), incoming: true))
            changed()
        case .progress(let line, let percent):
            change(line) { $0.incoming ? $0.state = .busy(percent: percent) : () }
        case .came(let line, let content):
            guard let index = index(line), items[index].incoming else { return }
            let id = items[index].media.id
            // A way that kept it through `Incoming.finish` has it here already.
            if files.content(id) == nil {
                guard let into = files.begin(items[index].media, isPrivate: items[index].to != nil),
                      let data = content.bytes, into.add(data), into.finish() != nil else {
                    return change(line) { $0.state = .failed("Did not arrive.") }
                }
                items[index].media = into.media
            }
            items[index].incoming = false
            items[index].offered = nil
            items[index].state = .sent
            tell(items[index])
            // Everyone's goes on to everyone; a presenter's team chat to the team's other ways. One to you alone stops.
            if items[index].to == nil || items[index].to?.hasPrefix("present:") == true {
                let to = items[index].to
                pass(line, along: carriers.filter { $0 !== way && $0.canSend(to: to) })
                // The way it came by has others on it too: it leaves the sender out.
                if to == nil && way.canSend(to: nil) { pass(line, along: [way]) }
            }
            poster(line)
            if items[index].saveAsked { _ = save(line) }
            changed()
        case .lost(let line, let why):
            change(line) { $0.incoming ? $0.state = .failed(why) : () }
        }
    }

    /// The one offered is asked for.
    func fetch(_ line: String) {
        guard let index = index(line), let way = items[index].offered, items[index].state == .offered else { return }
        items[index].state = .busy(percent: 0)
        way.fetch(line: items[index].line)
        changed()
    }

    /// Save, the only thing that keeps a file: fetched first when it is not here. nil until it is written.
    @discardableResult
    func save(_ line: String) -> URL? {
        guard let index = index(line), items[index].from != nil else { return nil }
        if items[index].offered != nil {
            items[index].saveAsked = true
            fetch(line)
            return nil
        }
        guard let url = files.save(items[index].media.id, name: items[index].media.name, into: saveFolder()) else { return nil }
        items[index].saveAsked = false
        items[index].state = .saved(url)
        changed()
        return url
    }

    /// What plays or opens, from the line\u{2019}s id in the chat ("file:<line>").
    func held(_ line: String) -> (media: RoomChatMedia, content: RoomChatContent)? {
        guard let index = index(line), let content = files.content(items[index].media.id) else { return nil }
        return (items[index].media, content)
    }

    /// Stops what is going or coming.
    func cancel(_ line: String) {
        guard let index = index(line) else { return }
        let item = items[index]
        for way in carriers where item.incoming || item.quiet != nil || item.going[ObjectIdentifier(way)] != nil { way.stop(line: line) }
        items.remove(at: index)
        changed()
    }

    /// Try again, along the ways that did not take it.
    func retry(_ line: String) {
        guard let index = index(line), !items[index].failed.isEmpty else { return }
        let ways = carriers.filter { items[index].failed.contains(ObjectIdentifier($0)) && $0.canSend(to: items[index].to) }
        guard !ways.isEmpty else { return }
        items[index].failed = []
        items[index].why = nil
        pass(line, along: ways)
        changed()
    }

    private func poster(_ line: String) {
        guard let index = index(line), let content = files.content(items[index].media.id) else { return }
        let media = items[index].media
        guard media.kind != .file else { return }
        Task { [weak self] in
            guard let self else { return }
            let made = await self.files.poster(for: content, media: media)
            self.change(line) { item in
                item.poster = made.image
                item.media.seconds = made.seconds ?? item.media.seconds
                if item.media.width == nil, let image = made.image {
                    (item.media.width, item.media.height) = (image.width, image.height)
                }
            }
        }
    }

    private func index(_ line: String) -> Int? {
        let bare = line.hasPrefix(Self.prefix) ? String(line.dropFirst(Self.prefix.count)) : line
        return items.firstIndex { $0.line == bare }
    }
    static let prefix = "file:"

    private func change(_ line: String, _ how: (inout Item) -> Void) {
        guard let index = index(line) else { return }
        how(&items[index])
        changed()
    }

    /// Another source's line with this id (or ending ":<id>") is the same message: the file's line stands for it.
    func isOurs(_ id: String) -> Bool { items.contains { id == $0.line || id.hasSuffix(":\($0.line)") } }

    var lines: [RoomChatLine] {
        items.map { item in
            let mine = item.from == nil
            var line = RoomChatLine(id: "\(Self.prefix)\(item.line)", name: mine ? "You" : item.fromName, text: item.text)
            line.at = item.at
            line.quote = item.quote.map { "\($0.name): \($0.text)" }
            line.callID = item.call
            line.mine = mine
            line.senderID = item.from
            line.partner = item.to
            line.privateWith = item.to.map { name($0) ?? item.fromName }
            line.toEveryone = item.to == nil
            line.team = item.to?.hasPrefix("present:") == true
            if line.team { line.privateWith = nil }
            // A presenter\u{2019}s and a helper\u{2019}s conversation take no answers.
            line.canReply = item.to.map { $0.hasPrefix("zoom:") || $0.hasPrefix("direct:") } ?? true
            let content = files.content(item.media.id)
            var state = item.state
            if mine {
                if !item.going.isEmpty {
                    state = .busy(percent: item.going.values.reduce(0, +) / item.going.count)
                } else if !item.failed.isEmpty {
                    state = .failed(item.why ?? RoomChatMediaRules.notSentWords)
                } else {
                    state = .sent
                }
            }
            if content == nil && !item.incoming && item.offered == nil { state = .failed(RoomChatMediaRules.goneWords) }
            line.sentInZoom = item.inZoom && state == .sent
            var file = RoomChatFile(name: item.media.name,
                                    size: ByteCountFormatter.string(fromByteCount: Int64(item.media.bytes), countStyle: .file),
                                    state: state)
            file.media = item.media
            file.poster = content == nil ? nil : item.poster
            switch content {
            case .file(let url): file.local = url
            case .data(let data): file.data = data
            case nil: break
            }
            line.file = file
            return line
        }
    }

    /// The room closed: every file goes.
    func end() {
        for item in items where item.incoming || !item.going.isEmpty { carriers.forEach { $0.stop(line: item.line) } }
        items = []
        files.endRoom()
    }
}
