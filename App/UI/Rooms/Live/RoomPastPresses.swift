//
//  RoomPastPresses.swift
//  Greenroom Rooms
//
//  "Past questions": what keeps the open room\u{2019}s questions on this Mac, and the presses of its panel. Foundation
//  only, so the tests drive it with a temporary folder. `LiveRoomStore+Past.swift` hands it the service\u{2019}s list.
//

import Foundation

/// Holds each room\u{2019}s book and writes it: about two seconds after a change, at close and at quit, off the main thread.
@MainActor final class RoomPastKeeper {
    private let files: RoomPastFiles
    private let delay: TimeInterval
    private let now: () -> Date
    private let queue = DispatchQueue(label: "rooms.past-questions", qos: .utility)
    /// nil inside: the file is there and could not be read, so it is left alone.
    private var books: [UUID: RoomPastBook?] = [:]
    /// Whose room each questions code is: an answer that comes after another room opened still goes home.
    private var owners: [String: UUID] = [:]
    private var waiting: Set<UUID> = []

    init(appData: URL, delay: TimeInterval = 2, now: @escaping () -> Date = Date.init) {
        files = RoomPastFiles(appData: appData)
        self.delay = delay
        self.now = now
    }

    private func book(_ room: UUID) -> RoomPastBook? {
        if let held = books[room] { return held }
        let read = files.read(room, now: now())
        books[room] = .some(read)
        return read
    }

    func questions(_ room: UUID) -> [RoomPastQuestion] { book(room)?.questions ?? [] }

    func bind(code: String, room: UUID) {
        if owners[code] == nil { owners[code] = room }
    }

    /// The live list. `room`: the open one, for a code not seen before. True when something kept changed.
    @discardableResult
    func take(_ live: [RoomPastQuestion], code: String?, room open: UUID?) -> Bool {
        guard let code, !live.isEmpty else { return false }
        if let open { bind(code: code, room: open) }
        guard let room = owners[code], var book = book(room), book.keep(live, code: code, now: now()) else { return false }
        books[room] = .some(book)
        soon(room)
        return true
    }

    func delete(_ ids: Set<String>, of room: UUID) {
        guard var book = book(room) else { return }
        book.delete(ids)
        books[room] = .some(book)
        soon(room)
    }

    /// Joined: a write already on its way takes the later changes with it.
    private func soon(_ room: UUID) {
        let first = waiting.isEmpty
        waiting.insert(room)
        guard first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    /// `wait`: not before it is on the disk (quit).
    func flush(wait: Bool = false) {
        for room in waiting {
            guard let data = books[room]??.data else { continue }
            let files = files
            queue.async { files.write(data, room) }
        }
        waiting = []
        if wait { queue.sync {} }
    }
}

@MainActor final class RoomPastPresses {
    let keeper: RoomPastKeeper
    /// Whose panel is up.
    private(set) var shown: UUID?
    private var askedAgain: Set<String> = []
    /// The question being put back.
    private(set) var task: Task<Void, Never>?

    var openRoom: () -> UUID? = { nil }
    var roomName: (UUID) -> String = { _ in "" }
    /// What waits in today\u{2019}s list of the open room: not past yet.
    var waitingNow: () -> Set<String> = { [] }
    var canAsk: () -> Bool = { false }
    /// The room\u{2019}s add-a-question path. Nil when it went in, else why not.
    var add: (_ words: String, _ name: String) async -> String? = { _, _ in nil }
    var ask: (RoomDeleteQuestion, @escaping () -> Void) -> Void = { _, _ in }
    var copy: (String) -> Void = { _ in }
    var say: (String) -> Void = { _ in }
    var bringForward: () -> Void = {}
    var redraw: () -> Void = {}
    var now: () -> Date = Date.init
    var calendar = Calendar.current

    init(keeper: RoomPastKeeper) { self.keeper = keeper }

    func past(_ room: UUID) -> [RoomPastQuestion] {
        let kept = keeper.questions(room)
        guard openRoom() == room, !kept.isEmpty else { return kept }
        let waiting = waitingNow()
        return kept.filter { !waiting.contains($0.id) }
    }

    var page: RoomPastPage? {
        guard let shown else { return nil }
        let days = RoomPastRules.days(past(shown), now: now(), calendar: calendar)
        guard !days.isEmpty else { return nil }
        return RoomPastPage(room: roomName(shown), days: days, canAsk: openRoom() == shown && canAsk(), askedAgain: askedAgain)
    }

    func open(_ room: UUID) {
        guard !past(room).isEmpty else { return }
        if openRoom() == room { bringForward() }
        shown = room
        askedAgain = []
        redraw()
    }

    func close() {
        guard shown != nil else { return }
        shown = nil
        redraw()
    }

    private func askAgain(_ id: String) {
        guard let page, page.canAsk, !askedAgain.contains(id),
              let question = page.days.flatMap(\.questions).first(where: { $0.id == id }) else { return }
        askedAgain.insert(id)
        redraw()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            if let why = await self.add(question.words, question.name) {
                self.askedAgain.remove(id)
                self.say(why)
            }
            self.redraw()
        }
    }

    /// Asked first. What goes is what the question named.
    private func delete(_ question: (Int) -> RoomDeleteQuestion, _ pick: (RoomPastPage) -> [RoomPastQuestion]) {
        guard let room = shown, let page else { return }
        let ids = Set(pick(page).map(\.id))
        guard !ids.isEmpty else { return }
        ask(question(ids.count)) { [weak self] in
            self?.keeper.delete(ids, of: room)
            if self?.page == nil { self?.shown = nil }
            self?.redraw()
        }
        redraw()
    }

    func wire(_ a: inout RoomActions) {
        a.openPastQuestions = { [weak self] in self?.open($0) }
        a.closePastQuestions = { [weak self] in self?.close() }
        a.askAgain = { [weak self] in self?.askAgain($0) }
        a.deletePastQuestion = { [weak self] id in
            self?.delete({ _ in RoomAskFirst.deletePast }) { $0.days.flatMap(\.questions).filter { $0.id == id } }
        }
        a.deletePastDay = { [weak self] day in
            self?.delete(RoomAskFirst.deletePastDay) { $0.days.first { $0.id == day }?.questions ?? [] }
        }
        a.deleteAllPast = { [weak self] in
            guard let name = self?.page?.room else { return }
            self?.delete({ RoomAskFirst.deleteAllPast($0, room: name) }) { $0.days.flatMap(\.questions) }
        }
        a.copyPastQuestions = { [weak self] in
            guard let page = self?.page else { return }
            self?.copy(RoomPastRules.text(page.days))
        }
    }
}

extension AudienceQuestion {
    /// As it is kept: no device id and no helper\u{2019}s name, only the role.
    var kept: RoomPastQuestion {
        let by: String
        if team == "host" || author == QuestionsRules.hostAuthor { by = "host" }
        else if addedBy.hasSuffix("Operator") { by = "operator" }
        else if addedBy.hasSuffix("Moderator") { by = "moderator" }
        else if team == "crew" || !author.isEmpty || !addedBy.isEmpty { by = "helper" }
        else { by = "audience" }
        let state = [QuestionStatus.new: "waiting", .shown: "shown", .answered: "answered", .hidden: "hidden"][status] ?? "waiting"
        return RoomPastQuestion(id: id, words: text, name: name, by: by, asked: created, votes: votes, state: state, reply: reply)
    }
}
