//
//  RoomHelperChat.swift
//  Greenroom Rooms
//
//  What you and the moderators and operators wrote to each other privately: read from the room\u{2019}s records while
//  the room has them, and sent over the same line. Only this visit\u{2019}s. Messages between two helpers are never
//  taken. Foundation only, so the tests drive it with a stand-in line.
//

import Foundation

@MainActor final class RoomHelperChat {
    private let line: RoomHelperLine
    var changed: () -> Void = {}
    /// Lines with a picture or video go here instead (`RoomServiceFiles`).
    var file: (CrewRules.Message, String) -> Void = { _, _ in }
    /// The name a helper has in the room, by crew id.
    var name: (String) -> String? = { _ in nil }

    /// The service\u{2019}s clock and this Mac\u{2019}s may differ by this much.
    private static let skew: TimeInterval = 30

    private var visit: UUID?
    private var since = Date.distantPast
    private var after = 0
    private var busy = false
    private var lastRead: TimeInterval?
    private var kept: [RoomChatLine] = []
    private var sending: [RoomChatLine] = []
    /// Names heard, for someone who has left.
    private var names: [String: String] = [:]
    /// A send that failed keeps its id: written again, it is the same message and never two.
    private var unsent: [String: String] = [:]

    init(line: RoomHelperLine) { self.line = line }

    var lines: [RoomChatLine] {
        (kept + sending).sorted { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }
    }

    /// A new visit starts empty, and takes nothing written before it.
    func open(_ visit: UUID, at now: Date = Date()) {
        guard self.visit != visit else { return }
        forget()
        self.visit = visit
        since = now.addingTimeInterval(-Self.skew)
    }

    func forget() {
        visit = nil
        after = 0
        lastRead = nil
        busy = false
        (kept, sending, names, unsent) = ([], [], [:], [:])
    }

    /// Something new is there: the next beat reads it.
    func nudge() { lastRead = nil }

    /// Reads when it is time; the task, for the tests.
    @discardableResult
    func follow(now: TimeInterval) -> Task<Void, Never>? {
        guard !busy, let visit else { return nil }
        if let lastRead, now - lastRead < CrewRules.safetyPullInterval { return nil }
        lastRead = now
        busy = true
        return Task { [weak self] in await self?.pull(visit) }
    }

    private func pull(_ asked: UUID) async {
        for round in 1...CrewRules.maxRoundsPerPull {
            guard visit == asked, let answer = await line.roomHelperRecords(after: after), visit == asked else { break }
            let had = kept.count
            for record in answer.records {
                if case .message(let message) = record { take(message) }
            }
            let more = answer.last > after && CrewRules.pullContinues(lastCount: answer.records.count, rounds: round)
            after = max(after, answer.last)
            if kept.count != had { changed() }
            if !more { break }
        }
        if visit == asked { busy = false }
    }

    private func take(_ message: CrewRules.Message) {
        let mine = message.from.id == CrewRules.hostId
        // A copy of what went in the call: that line is the one here.
        if mine && message.inZoom == true { return }
        // A picture or video is one line in the chat\u{2019}s own ways, never a second one here. This visit\u{2019}s only.
        if message.file != nil {
            guard !mine, Double(message.at) / 1000 >= since.timeIntervalSince1970 else { return }
            file(message, name(message.from.id) ?? message.from.name)
            return
        }
        // Between two helpers is theirs.
        guard mine != (message.to == CrewRules.hostId) else { return }
        let other = mine ? message.to : message.from.id
        if !mine { names[other] = message.from.name }
        let at = Date(timeIntervalSince1970: Double(message.at) / 1000)
        let id = "helper:\(message.id)"
        guard at >= since, !message.text.isEmpty, !kept.contains(where: { $0.id == id }) else { return }
        // Still on its way from here: the answer to the send brings it.
        if mine, sending.contains(where: { $0.partner == "crew:\(other)" && $0.text == message.text }) { return }
        kept.append(made(id: id, text: message.text, at: at, with: other, mine: mine))
    }

    private func made(id: String, text: String, at: Date, with other: String, mine: Bool) -> RoomChatLine {
        let theirs = name(other) ?? names[other] ?? RoomRole.moderator.word
        names[other] = theirs
        var line = RoomChatLine(id: id, name: mine ? "You" : theirs, text: text)
        line.at = at
        line.mine = mine
        line.partner = "crew:\(other)"
        line.privateWith = theirs
        line.toEveryone = false
        return line
    }

    func copy(_ text: String, to person: String) {
        guard visit != nil, person.hasPrefix("crew:") else { return }
        let other = String(person.dropFirst("crew:".count))
        Task { [line] in
            // It reached them by the call: a copy that does not arrive is nothing to say.
            _ = await line.roomHelperSend(cid: UUID().uuidString, to: other, text: text, inZoom: true)
        }
    }

    func send(_ text: String, to person: String, failed: @escaping (String) -> Void) {
        guard let visit, person.hasPrefix("crew:") else { return failed(RoomChatRules.notSentWords) }
        let other = String(person.dropFirst("crew:".count)), key = person + "\n" + text
        let cid = unsent.removeValue(forKey: key) ?? UUID().uuidString
        let shown = made(id: "helper:\(cid)", text: text, at: Date(), with: other, mine: true)
        sending.append(shown)
        changed()
        Task { [weak self] in
            guard let self else { return }
            let answer = await self.line.roomHelperSend(cid: cid, to: other, text: text, inZoom: false)
            guard self.visit == visit else { return }
            self.sending.removeAll { $0.id == shown.id }
            if let message = answer.message {
                // The service\u{2019}s own time may be a little behind this Mac\u{2019}s: it was sent just now.
                if !self.kept.contains(where: { $0.id == "helper:\(message.id)" }) {
                    var line = shown
                    line.id = "helper:\(message.id)"
                    self.kept.append(line)
                }
                self.changed()
            } else {
                self.unsent[key] = cid
                failed(answer.why ?? RoomChatRules.notSentWords)
                self.changed()
            }
        }
    }
}
