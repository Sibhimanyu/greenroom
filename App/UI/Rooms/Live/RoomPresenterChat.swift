//
//  RoomPresenterChat.swift
//  Greenroom Rooms
//
//  The chat with each presenter whose screen is shared: one conversation per presenter, shared by you, the
//  Moderators and the Operators. A helper's line comes in by their seat and goes on to the presenter from here, with
//  the name and role this Mac knows. In memory only, gone when the room closes: it imports nothing that writes a file
//  (`RoomPresenterChatTests`). Foundation only, so the tests drive it with a stand-in line.
//

import Foundation

/// The presenters' `control` channels (`PresenterRTC`).
@MainActor protocol RoomPresenterLine: AnyObject {
    var chatters: [StageChatter] { get }
    var chatHeard: ((StageChatWord, String) -> Void)? { get set }
    /// False when there is nobody in that seat to say it to.
    func sayOnChat(_ words: String, seat: String) -> Bool
}

@MainActor final class RoomPresenterChat {
    static let prefix = "present:"
    static let role = "Presenter"
    static let leftWords = "Not sent. They have left."
    static let tooLongWords = "Not sent. That is too long."
    /// Kept per presenter, the oldest dropped.
    static let kept = 500
    /// What the helpers' snapshot takes of each conversation, and of all of them together: the service holds one
    /// snapshot of at most 64 KB.
    static let toldLines = 20, toldBytes = 16_000

    private struct Entry {
        var id: String
        /// "presenter", "host" or a crew seat id.
        var by: String
        var writer: StageChatWriter?
        var text: String
        var at: Date
        /// A picture or video that crossed (`RoomPresenterFiles`): the page is told of it after a reload, without it.
        var gone: String? = nil
    }
    private struct Pending {
        var seat: String
        var entry: Entry
        var done: [(String?) -> Void]
    }

    private let line: RoomPresenterLine
    var changed: () -> Void = {}
    /// A helper who is in, by their seat: nil is nobody who may write.
    var helper: (String) -> StageChatWriter? = { _ in nil }
    var hostName: () -> String = { "Host" }
    private let after: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private let now: () -> Date

    private var entries: [String: [Entry]] = [:]
    private var pending: [String: Pending] = [:]
    private var names: [String: String] = [:]
    /// A send that failed keeps its id: written again, it is the same message and never two.
    private var unsent: [String: String] = [:]
    /// A helper's own message id to the one it went by.
    private var helperIDs: [String: String] = [:]

    init(line: RoomPresenterLine, now: @escaping () -> Date = Date.init,
         after: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { wait, then in
             Task { @MainActor in
                 try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                 then()
             }
         }) {
        self.line = line
        self.now = now
        self.after = after
        line.chatHeard = { [weak self] word, seat in self?.heard(word, seat: seat) }
    }

    func forget() {
        (entries, pending, names, unsent, helperIDs) = ([:], [:], [:], [:], [:])
    }

    // MARK: With the helpers\u{2019} side

    /// Who a helper\u{2019}s seat is, from this Mac\u{2019}s own list: you on the web are the host.
    static func writer(_ id: String, people: [CoHostRules.Person], host: String) -> StageChatWriter? {
        guard let person = people.first(where: { $0.id == id }) else { return nil }
        if person.isOwner { return StageChatWriter(name: host, role: .host) }
        return StageChatWriter(name: person.name,
                               role: person.role == CoHostRules.roleOperator ? .operatorRole : .moderator)
    }

    /// Adds the conversations to what the helpers\u{2019} pages are told.
    func tell(_ web: inout CoHostRules.WebRoom) {
        let talks = talks
        guard !talks.isEmpty else { return }
        web.can.append("presenterChat")
        web.presenters = talks
    }

    // MARK: What the chat shows

    private func name(_ chatter: StageChatter) -> String { chatter.name.isEmpty ? Self.role : chatter.name }

    /// Who can be written to now.
    var people: [RoomChatPerson] {
        line.chatters.map {
            RoomChatPerson(id: Self.prefix + $0.seat, name: name($0), role: Self.role, shared: true, team: true)
        }
    }

    /// Everybody a line is with, for one who has left.
    var met: [RoomChatPerson] {
        entries.keys.map {
            RoomChatPerson(id: Self.prefix + $0, name: names[$0] ?? Self.role, role: Self.role, shared: true, team: true)
        }
    }

    /// The conversation of the presenter in that place.
    func person(slot: Int) -> String? { line.chatters.first { $0.slot == slot }.map { Self.prefix + $0.seat } }

    /// The words of a line with a file, for the page's log only: the chat draws the file's own line.
    func noteFile(seat: String, line id: String, mine: Bool, from: StageChatWriter?, text: String, kind: String, at: Date) {
        if let chatter = line.chatters.first(where: { $0.seat == seat }) { names[seat] = name(chatter) }
        keep(Entry(id: id, by: mine ? "presenter" : "host", writer: mine ? nil : from, text: text, at: at, gone: kind),
             seat: seat)
    }

    private func all(_ seat: String) -> [Entry] {
        ((entries[seat] ?? []).filter { $0.gone == nil } + pending.values.filter { $0.seat == seat }.map(\.entry)).sorted { $0.at < $1.at }
    }

    /// Never to everyone, so no screen others see and no recording takes one.
    var lines: [RoomChatLine] {
        let seats = Set(entries.keys).union(pending.values.map(\.seat))
        return seats.sorted().flatMap { seat in
            all(seat).map { entry in
                let mine = entry.by == "host"
                let written = entry.writer.map { writer -> String in
                    writer.role == .host ? writer.name : "\(writer.name) (\(Self.word(writer.role)))"
                }
                var line = RoomChatLine(id: "\(Self.prefix)\(seat):\(entry.id)",
                                        name: mine ? "You" : written ?? names[seat] ?? Self.role, text: entry.text)
                line.at = entry.at
                line.mine = mine
                line.partner = Self.prefix + seat
                line.team = true
                return line
            }
        }
    }

    private static func word(_ role: StageChatWriter.Role) -> String {
        switch role {
        case .host: return "Host"
        case .moderator: return RoomRole.moderator.word
        case .operatorRole: return RoomRole.operatorRole.word
        }
    }

    /// What the helpers' pages show: only the presenters who can be written to now, and only lines that have
    /// arrived. The newest ones, the longest conversation giving up its oldest first.
    var talks: [RoomPresenterTalk] {
        var talks = line.chatters.map { chatter in
            RoomPresenterTalk(id: Self.prefix + chatter.seat, name: name(chatter),
                              lines: (entries[chatter.seat] ?? []).filter { $0.gone == nil }.suffix(Self.toldLines).map {
                RoomPresenterTalk.Line(id: $0.id, by: $0.by, name: $0.writer?.name ?? name(chatter), role: $0.writer?.role,
                                       text: $0.text, at: Int($0.at.timeIntervalSince1970 * 1000))
            })
        }
        func size(_ talk: RoomPresenterTalk) -> Int { talk.lines.reduce(0) { $0 + $1.text.utf8.count + 150 } }
        while talks.reduce(0, { $0 + size($1) }) > Self.toldBytes,
              let most = talks.indices.max(by: { size(talks[$0]) < size(talks[$1]) }), !talks[most].lines.isEmpty {
            talks[most].lines.removeFirst()
        }
        return talks
    }

    // MARK: Writing

    /// Your line. It shows at once; `failed` tells the words if the presenter's page does not take it.
    func send(_ text: String, to person: String, failed: @escaping (String) -> Void) {
        write(text, to: person, by: "host", writer: StageChatWriter(name: hostName(), role: .host), id: nil) {
            if let why = $0 { failed(why) }
        }
    }

    /// A Moderator's or Operator's line from their page. `crew` is the seat the service says it came from; who that
    /// is comes from this Mac. The same `cid` twice is one line. `done(nil)` once the presenter has it.
    func helperSays(_ text: String, crew: String, to person: String, cid: String, done: @escaping (String?) -> Void) {
        guard let writer = helper(crew) else { return done(RoomChatRules.notSentWords) }
        let key = crew + "\n" + cid
        // Pressed again after "Not sent" is a new press with the same words: still the same message.
        let id = helperIDs[key] ?? unsent.removeValue(forKey: [String(person.dropFirst(Self.prefix.count)), crew,
                                                             StageChatRules.text(text) ?? text].joined(separator: "\n"))
            ?? UUID().uuidString
        helperIDs[key] = id
        write(text, to: person, by: crew, writer: writer, id: id, done: done)
    }

    private func write(_ raw: String, to person: String, by: String, writer: StageChatWriter, id: String?,
                       done: @escaping (String?) -> Void) {
        guard person.hasPrefix(Self.prefix) else { return done(RoomChatRules.notSentWords) }
        let seat = String(person.dropFirst(Self.prefix.count))
        if let id {
            if entries[seat]?.contains(where: { $0.id == id }) == true { return done(nil) }
            if pending[id] != nil {
                pending[id]?.done.append(done)
                return
            }
        }
        guard let text = StageChatRules.text(raw) else {
            return done(raw.utf16.count > StageChatRules.maxText ? Self.tooLongWords : RoomChatRules.notSentWords)
        }
        guard let chatter = line.chatters.first(where: { $0.seat == seat }) else { return done(Self.leftWords) }
        names[seat] = name(chatter)
        let again = [seat, by, text].joined(separator: "\n")
        let id = id ?? unsent.removeValue(forKey: again) ?? UUID().uuidString
        let entry = Entry(id: id, by: by, writer: writer, text: text, at: now())
        pending[id] = Pending(seat: seat, entry: entry, done: [done])
        guard line.sayOnChat(StageChatRules.line(id: id, text: text, at: entry.at, from: writer), seat: seat) else {
            return fail(id, again)
        }
        changed()
        after(StageChatRules.ackWait) { [weak self] in
            // A later try under the same id has a time of its own.
            if self?.pending[id]?.entry.at == entry.at { self?.fail(id, again) }
        }
    }

    private func fail(_ id: String, _ again: String) {
        guard let lost = pending.removeValue(forKey: id) else { return }
        unsent[again] = id
        lost.done.forEach { $0(RoomChatRules.notSentWords) }
        changed()
    }

    private func keep(_ entry: Entry, seat: String) {
        entries[seat] = Array(((entries[seat] ?? []) + [entry]).suffix(Self.kept))
    }

    // MARK: From the presenter

    private func heard(_ word: StageChatWord, seat: String) {
        guard let chatter = line.chatters.first(where: { $0.seat == seat }) else {
            // They went, or their page can no longer chat: the box says so.
            return changed()
        }
        names[seat] = name(chatter)
        switch word {
        case .can(let on, _):
            // A page that has just opened, or reloaded, is told what was said. Only this seat's.
            if on, let had = entries[seat], !had.isEmpty {
                _ = line.sayOnChat(StageChatRules.log(had.map {
                    StageChatEntry(id: $0.id, mine: $0.by == "presenter", text: $0.text, at: $0.at, from: $0.writer,
                                   gone: $0.gone)
                }), seat: seat)
            }
        case .said(let id, let text):
            _ = line.sayOnChat(StageChatRules.ack(id: id), seat: seat)
            guard entries[seat]?.contains(where: { $0.id == id }) != true, pending[id] == nil else { return }
            keep(Entry(id: id, by: "presenter", writer: nil, text: text, at: now()), seat: seat)
        case .ack(let id):
            // Late, or somebody else's: nothing.
            guard let sent = pending[id], sent.seat == seat else { return }
            pending[id] = nil
            keep(sent.entry, seat: seat)
            sent.done.forEach { $0(nil) }
        }
        changed()
    }
}
