//
//  LiveRoomChat.swift
//  Greenroom Rooms
//
//  The open room's chat: the call's messages and the direct guests', the one draft and read mark, who a message
//  goes to, and the chat's own window. The rules are `RoomChatRules`; where messages come from is a
//  `RoomChatSource`, so direct guests or another kind of call can stand behind the same views.
//

import AppKit
import SwiftUI

/// Where a room's messages and files come from, and go.
@MainActor protocol RoomChatSource: AnyObject {
    /// There is somewhere to send.
    var isThere: Bool { get }
    var lines: [RoomChatLine] { get }
    var sendsFiles: Bool { get }
    /// Your name as the others know you.
    var myName: String { get }
    /// False when it did not go. `userID` 0 is everyone; anything else is that person only. `trying` hears each text
    /// before it goes into the call.
    func send(_ text: String, answering: ChatReplyRules.Answered?, to userID: UInt32, trying: (String) -> Void) -> Bool
    /// The words to show when it did not go.
    func sendFile(_ url: URL) -> String?
    func save(_ id: String)
    func skip(_ id: String)
}

/// What you and the moderators and operators wrote to each other privately (`RoomHelperChat`).
@MainActor protocol RoomHelperChatSource: AnyObject {
    /// Only host and helper: `partner` "crew:<id>", `toEveryone` false.
    var lines: [RoomChatLine] { get }
    /// Shows at once as sending; `failed` tells the words if it did not go, and the text goes back in that draft.
    func send(_ text: String, to person: String, failed: @escaping (String) -> Void)
    /// The same line, already sent in the call, put on their hidden page too. Never shown here.
    func copy(_ text: String, to person: String)
}

@MainActor final class LiveRoomChat {
    /// Set by the store, which draws the room again when its lines change.
    var helpers: RoomHelperChatSource?
    /// The presenters' conversations. Set by the store.
    var presenters: RoomPresenterChat?
    /// "Sent privately to 3 people who joined later" (`RoomRunsOn`). Set by the store.
    var runsOnNote: RoomChatLine?
    /// The store draws the room again.
    var changed: () -> Void = {}
    /// The room is folded to the bar, or minimised.
    var roomFolded: () -> Bool = { false }
    /// Asked to be marked read while it couldn't be seen: done once it can, if the chat is still up.
    private var seenLater = false

    /// Pictures and videos, along every way there is (`LiveRoomChat+Files.swift`).
    let ways = RoomChatWays()
    private(set) lazy var callFiles = RoomChatCallFiles(coordinator: coordinator, files: ways.files)
    let viewer = RoomChatViewer()
    /// Chosen, not yet sent: each conversation keeps its own.
    var pending: [String: [RoomChatPending]] = [:]

    let coordinator: CoordinatorController
    let source: RoomChatSource
    let window = RoomFloatingWindow(RoomFloatingWindow.chat)
    let draft = RoomChatDraft()

    private(set) var lines: [RoomChatLine] = []
    private(set) var people: [RoomChatPerson] = []
    private(set) var known = RoomChatKnown()
    var book = RoomChatBook()
    private var announced: Set<String> = []
    private var preview: (words: String, with: String?, until: Date)?
    private var isOut = false
    /// What its own window was last drawn from.
    private var shown: (lines: [RoomChatLine], panel: RoomChatPanel, onAudience: RoomChatScreen?)?
    /// When each direct guest's line was first seen, for one that carries no time of its own.
    private var firstSeen: [String: Date] = [:]
    /// What you wrote with no call to echo it back (direct guests only).
    var ownLines: [RoomChatLine] = []
    /// What went into the call for a line shown as something else.
    var echoes = RoomChatEchoes()
    private(set) var picks = RoomPickChat()
    private var zoomMarks = RoomZoomMarks()

    init(coordinator: CoordinatorController, source: RoomChatSource? = nil) {
        self.coordinator = coordinator
        self.source = source ?? CallRoomChat(coordinator: coordinator)
        window.closedByPerson = { [weak self] in
            self?.isOut = false
            self?.changed()
        }
        window.outChanged = { [weak self] in if $0 { self?.forgetPrivate() } }
        setUpFiles()
        coordinator.answerOneLinkGuests { [weak self] message, words, trying in
            self?.passOn(message, words: words, trying: trying) ?? false
        }
    }

    /// Fills the model's chat. `model.chat` arrives holding the direct guests' lines.
    func write(into model: inout RoomModel) {
        // In a room a file is saved only when you say so.
        if coordinator.roomIsOpen { coordinator.zoomChatBridge.autoSavesImages = false }
        let direct = model.chat.filter { $0.id.hasPrefix("direct:") }.map { line -> RoomChatLine in
            var line = line
            let at = line.at ?? firstSeen[line.id] ?? Date()
            firstSeen[line.id] = at
            line.at = at
            // "direct:<key>:<n>" is from "direct:<key>".
            if line.privateWith != nil, let end = line.id.lastIndex(of: ":") { line.partner = String(line.id[..<end]) }
            return line
        }
        // A direct guest's line also goes into the call's chat as yours: it is shown once, as theirs.
        let inCall = source.lines
        echoes.follow(inCall)
        var call = inCall.filter {
            let body = $0.callBody ?? $0.text
            return !coordinator.oneLinkEchoes(body, mine: $0.mine) && !($0.mine && callFiles.echoes.contains(body))
        }
        zoomMarks.mark(&call)
        // A moderator\u{2019}s or operator\u{2019}s line is private whatever else it says.
        let helped = (helpers?.lines ?? []).filter { $0.partner?.hasPrefix("crew:") == true }.map { line -> RoomChatLine in
            var line = line
            line.toEveryone = false
            line.canReply = false
            line.canAsk = false
            line.privateWith = line.privateWith ?? line.partner.flatMap { known.people[$0]?.name } ?? line.name
            return line
        }
        let said = (call + direct + ownLines + helped + (presenters?.lines ?? [])).filter { !ways.isOurs($0.id) }
        lines = RoomChatRules.inOrder(said + ways.lines)
        follow(model.people)
        lines = RoomRunsOn.shown(picks.gathered(lines), note: runsOnNote)
        echoes.resolve(&lines)
        // Who can be written to. A helper has "Send a message" in their menu; you, on the web, do not.
        people = model.people.compactMap { person in
            let id = picks.one(person.id), team = person.tier == .team
            if person.id.hasPrefix("crew:") {
                guard person.menu?.contains(.message) == true else { return nil }
                let role = person.place.components(separatedBy: " \u{00B7} ")[0]
                return RoomChatPerson(id: id, name: person.name, role: role, team: team)
            }
            // Your own phone isn\u{2019}t remote: it is written to where its row offers it.
            guard person.isRemote || (team && person.menu?.contains(.message) == true),
                  person.id.hasPrefix("zoom:") || person.id.hasPrefix("direct:") else { return nil }
            // Your phone is no participant: its row says what it is.
            return RoomChatPerson(id: id, name: person.name,
                                  role: team ? "Camera" : (person.helperRole ?? .participant).word, team: team)
        }
        people += presenters?.people ?? []
        known.follow(present: people)
        // Met by their own name, never by the name on a helper's line in their conversation.
        presenters?.met.forEach { known.meet($0) }
        for line in lines {
            guard let id = line.partner, let name = line.mine ? line.privateWith : line.name else { continue }
            known.meet(RoomChatPerson(id: id, name: name))
        }

        if seenLater && !roomFolded() {
            seenLater = false
            markRead()
        }
        let partners = RoomChatRules.partners(lines, open: book.open)
        var unread: [String?: [RoomChatLine]] = [:]
        for partner in [nil] + partners.map(Optional.some) {
            unread[partner] = RoomChatRules.unread(RoomChatRules.lines(lines, with: partner), readID: book.readID(partner))
        }
        let waiting = Set(unread.values.joined().map(\.id))
        if let last = lines.last(where: { waiting.contains($0.id) && !announced.contains($0.id) }) {
            announced.formUnion(waiting)
            preview = (RoomChatRules.preview(last), last.partner,
                       Date().addingTimeInterval(RoomChatRules.previewSeconds))
        }
        if waiting.isEmpty || (preview.map { $0.until < Date() } ?? false) { preview = nil }
        model.chat = lines
        followFiles(model.people)
        model.chatPanel = RoomChatPanel(
            unread: waiting.count, preview: preview?.words, to: book.open.flatMap { known.people[$0] }, people: people,
            conversations: partners.compactMap { id in
                known.people[id].map { RoomChatConversation(person: $0, unread: unread[id]?.count ?? 0) }
            },
            unreadEveryone: unread[nil]?.count ?? 0, previewWith: preview?.with,
            replyingTo: book.replyingTo, isOut: isOut, sendsFiles: ways.canSend(to: fileTarget), problem: book.problem, draft: draft)
    }

    private func follow(_ present: [RoomPerson]) {
        for (old, one) in picks.follow(present) {
            if let read = book.readID(old), book.readID(one) == nil { book.read(one, upTo: read) }
            if book.open == old { book.go(to: one, box: &draft.text) }
        }
    }

    /// A private line to one row of the call, as yours, whatever the box is doing.
    func tellPrivately(_ text: String, to row: String) -> Bool {
        let went: Bool
        if row.hasPrefix("direct:") {
            let name = people.first { $0.id == picks.one(row) }?.name ?? RoomRole.participant.word
            went = sayToDirect(text, to: row, name: name, answering: nil)
        } else {
            went = UInt32(row.dropFirst("zoom:".count)).map { source.send(text, answering: nil, to: $0) { _ in } } ?? false
        }
        if went { changed() }
        return went
    }

    /// The window on screen matches the model the room now shows.
    func present(_ model: RoomModel, actions: RoomActions) {
        guard isOut else { return }
        // The page draws only the chat: nothing new, nothing replaced.
        let onAudience = model.audience?.chatScreen
        if window.isUp, let shown, shown.lines == model.chat, shown.panel == model.chatPanel,
           shown.onAudience == onAudience { return }
        shown = (model.chat, model.chatPanel, onAudience)
        window.show(AnyView(ChatWindowPage(model: model, actions: actions)))
    }

    /// The room closed: the chat closes with it.
    func end() {
        window.close()
        isOut = false
        picks = RoomPickChat()
        zoomMarks = RoomZoomMarks()
        lines = []; people = []; known = RoomChatKnown(); book = RoomChatBook(); announced = []; preview = nil
        firstSeen = [:]; ownLines = []; echoes = RoomChatEchoes(); shown = nil; seenLater = false
        runsOnNote = nil
        presenters?.forget()
        draft.text = ""
        pending = [:]
        coordinator.zoomChatBridge.autoSavesImages = true
        endFiles()
    }

    func wire(_ actions: inout RoomActions) {
        actions.sendChat = { [weak self] in self?.send($0) }
        actions.sayToEveryone = { [weak self] text in
            guard let self, self.sayEveryone(text, replyingTo: nil) else { return false }
            self.changed()
            return true
        }
        actions.sayToEveryoneAs = { [weak self] text, author in
            guard let self, self.sayEveryone(text, replyingTo: nil, by: author) else { return false }
            self.changed()
            return true
        }
        actions.chatSeen = { [weak self] in
            // A turn later: it is asked for while the view is being drawn.
            DispatchQueue.main.async { self?.seen() }
        }
        actions.chatReply = { [weak self] in self?.reply($0) }
        actions.chatWriteTo = { [weak self] in self?.writeTo($0) }
        // The pill was pressed: the conversation it spoke of.
        actions.chatOpenNews = { [weak self] in
            guard let self, let preview = self.preview else { return }
            self.writeTo(preview.with)
        }
        actions.chatPopOut = { [weak self] in self?.popOut() }
        actions.chatBringBack = { [weak self] in
            guard let self else { return }
            self.window.close()
            self.isOut = false
            self.changed()
        }
        wireFiles(&actions)
    }

    /// The chat is going onto your share: it shows Everyone, and nothing half written to one person is in its box.
    private func forgetPrivate() {
        go(to: nil)
        book.problem = nil
        changed()
    }

    func go(to partner: String?) {
        keepPending(for: partner)
        book.go(to: partner, box: &draft.text)
    }

    func writeTo(_ id: String?) {
        // "Send a message" on a presenter's row names their place.
        let row = id.flatMap { $0.hasPrefix("laptop:") ? Int($0.dropFirst("laptop:".count)) : nil }
        let id = row.flatMap { presenters?.person(slot: $0) } ?? id.map { picks.one($0) }
        // Writing to one person is not for everyone to see: the chat leaves the share first.
        if id != nil { window.hideFromShare() }
        go(to: id)
        book.problem = nil
        changed()
    }

    private func markRead() {
        if let last = RoomChatRules.lines(lines, with: book.open).last?.id { book.read(book.open, upTo: last) }
    }

    private func seen() {
        guard RoomChatRules.canBeRead(popped: isOut, roomHidden: roomFolded()) else { seenLater = true; return }
        seenLater = false
        guard let last = RoomChatRules.lines(lines, with: book.open).last?.id, last != book.readID(book.open) else { return }
        markRead()
        preview = nil
        changed()
    }

    private func send(_ words: String) {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = draft.files
        guard !text.isEmpty || !chosen.isEmpty else { return }
        // While others see the window its box says nothing of who it writes to: nothing private is sent from it.
        if window.isOut && book.open != nil { return }
        let replyingTo = book.replyingTo
        if text.isEmpty { return sendPending() }
        // A helper\u{2019}s line may fail after the fact and put its words back, so the box is left to it.
        var toPage = false
        let name = book.open.flatMap { known.people[$0]?.name } ?? ""
        let plan = picks.plan(open: book.open, known: known.people, present: people)
        switch plan.way {
        case .everyone:
            guard sayEveryone(text, replyingTo: replyingTo) else { return failed(RoomChatRules.notSentWords) }
        case .presenter(let person):
            guard let presenters else { return failed(RoomChatRules.notSentWords) }
            toPage = true
            draft.text = ""
            presenters.send(text, to: person, failed: returned(text, to: person, name: name))
        case .page, .direct, .call:
            guard let to = book.open else { return failed(RoomChatRules.notSentWords) }
            let box = returned(text, to: to, name: name)
            var replying = replyingTo
            var lost = false
            plan.carry(
                say: { [weak self] way in
                    guard let self, self.sayPrivate(text, by: way, plan: plan, name: name, answering: replying) else {
                        return false
                    }
                    // Said after their page did not take it: the chat is drawn with it.
                    if toPage { self.changed() }
                    return true
                },
                page: { row, failed in
                    toPage = true
                    replying = nil
                    draft.text = ""
                    guard let helpers else { return failed(RoomChatRules.notSentWords) }
                    helpers.send(text, to: row, failed: failed)
                },
                quietly: { helpers?.copy(text, to: $0) },
                back: { why in
                    if toPage { box(why ?? RoomChatRules.notSentWords) } else { lost = true }
                })
            if lost { return failed(RoomChatRules.refusedWords(name)) }
        case .refused(let why):
            return failed(why)
        }
        if !toPage { (draft.text, book.problem) = ("", nil) }
        book.replyingTo = nil
        // Words first, then what goes with them.
        sendPending()
    }

    /// A private line by the call, or to somebody who came by our own link. False when it did not go.
    private func sayPrivate(_ text: String, by way: RoomChatWay, plan: RoomChatPlan, name: String,
                            answering reply: RoomChatReply?) -> Bool {
        switch way {
        case .direct(let row):
            return sayToDirect(text, to: row, name: name, answering: reply)
        case .call(let userID):
            return source.send(text, answering: reply.map { answered($0, to: userID) }, to: userID) { body in
                if plan.marks { zoomMarks.expect(body, to: "zoom:\(userID)") }
            }
        default: return false
        }
    }

    /// A line that shows at once and fails later puts its words back.
    private func returned(_ text: String, to person: String, name: String) -> (String) -> Void {
        { [weak self] why in
            guard let self else { return }
            self.book.returned(text, to: person, why: why, name: name, box: &self.draft.text)
            self.changed()
        }
    }

    func failed(_ words: String) {
        book.problem = words
        changed()
    }

    private func popOut() {
        isOut = true
        changed()
        window.front()
    }
}
