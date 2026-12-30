import XCTest

/// A presenter’s `control` channel without a page or a call: the app’s own seats and words, with what
/// `PresenterRTC.chatEvent` does between them.
@MainActor final class RehearsalPresenter: RoomPresenterLine {
    private var seats = StageSeats()
    private var here = false
    var chatHeard: ((StageChatWord, String) -> Void)?
    /// What this connection was sent.
    private(set) var got: [[String: Any]] = []

    var chatters: [StageChatter] {
        guard here, let seat = seats.key(1) else { return [] }
        return [StageChatter(slot: 1, seat: seat, name: seats.name(1))]
    }

    var id: String { chatters.first.map { RoomPresenterChat.prefix + $0.seat } ?? "" }

    func of(_ type: String) -> [[String: Any]] { got.filter { $0["type"] as? String == type } }

    func arrive(page: String, name: String) {
        got = []
        seats.joined(1, name: name)
        _ = seats.connected(1)
        here = true
        hear(["type": "chat-can", "on": true, "page": page])
    }

    func leave() {
        let seat = seats.key(1)
        here = false
        seats.left(1)
        if let seat { chatHeard?(.can(false), seat) }
    }

    func say(_ text: String) { hear(["type": "chat", "id": UUID().uuidString, "text": text]) }

    private func hear(_ words: [String: Any]) {
        guard let word = StageChatRules.parse(words) else { return XCTFail("not a word of the chat: \(words)") }
        if case .can(true, let page) = word { seats.chats(1, page: page) }
        if let seat = seats.key(1) { chatHeard?(word, seat) }
    }

    func sayOnChat(_ words: String, seat: String) -> Bool {
        guard here, seats.key(1) == seat,
              let read = try? JSONSerialization.jsonObject(with: Data(words.utf8)) as? [String: Any] else { return false }
        got.append(read)
        // Their page answers each line it is handed.
        if read["type"] as? String == "chat", let id = read["id"] as? String {
            Task { [weak self] in self?.hear(["type": "chat-ack", "id": id]) }
        }
        return true
    }
}

/// The rehearsal’s third walk (day-27-host-chat): a Moderator and an Operator in their pages, a presenter on a
/// stand-in channel, and the host’s own chat with them.
extension RoomRehearsalTests {
    private func comeIn(_ page: String, _ who: String, _ name: String, as role: RoomRole, code: String,
                        phone: Bool = false) async throws {
        try await ask("open", ["page": page, "path": "/rooms/control/#helper=" + code, "who": who, "phone": phone])
        try await press(page, "Ask to join")
        try await until("the Mac hears \(name) ask", within: 20) { [self] in mac.helpers.page?.asks.contains { $0.name == name } == true }
        guard let knock = mac.helpers.page?.asks.first(where: { $0.name == name }) else { return }
        mac.helpers.answer(person: knock.person, ask: knock.ask, role: role)
        try await see(page, "You.re a Moderator|Mic Record", "\(name) is in", within: 25)
    }

    private func talkTo(_ page: String, tab: Bool = false) async throws {
        // An Operator\u{2019}s page keeps Chat behind a tab.
        if tab { try await press(page, "tab:chat") }
        try await press(page, "talk:" + mac.presenter.id)
        try await see(page, "You, Moderators and Operators see this\\.", "the page says who sees it")
    }

    private func held(_ text: String) async throws -> [String] {
        try await ask("holds", ["text": text])["where"] as? [String] ?? ["not answered"]
    }

    /// REHEARSAL_SHOTS=<folder> keeps pictures of the two helpers\u{2019} pages.
    private func picture(_ page: String, _ name: String) async throws {
        guard let folder = ProcessInfo.processInfo.environment["REHEARSAL_SHOTS"] else { return }
        try await ask("shot", ["page": page, "file": folder + "/" + name + ".png"])
    }

    private var hostSees: [String] { mac.presenters.lines.map { "\($0.name): \($0.text)" } }

    func testTheChatWithAPresenter() async throws {
        try await rehearse { try await self.presenterWalk() }
        if !control.isEmpty { try await ask("restart", ["shared": false]) }
    }

    private func presenterWalk() async throws {
        // As the live service runs: the snapshot and the mail are in the shared cache, where they can be looked for.
        try await ask("restart", ["shared": true])
        let setup = try await ask("setup")
        mac = try RehearsalMac(origin: try XCTUnwrap(setup["origin"] as? String), token: try XCTUnwrap(setup["token"] as? String))
        try mac.openRoom()
        let asked = "Two minutes left", answered = "Wrapping up now"

        try step("a Moderator and an Operator come in")
        mac.helpers.want()
        try await until("the Mac has a helper code", within: 20) { [self] in mac.helpers.page?.code.isEmpty == false }
        let code = mac.helpers.page?.code ?? ""
        try await comeIn("moderator", "asha@example.com", "Asha Rao", as: .moderator, code: code)
        try await comeIn("operator", "ravi@example.com", "Ravi", as: .operatorRole, code: code, phone: true)

        try step("the Moderator writes to the presenter")
        mac.presenter.arrive(page: "tab-one", name: "Maya")
        let first = mac.presenter.id
        try await talkTo("moderator")
        check(try await ask("say", ["page": "moderator", "text": asked])["ok"] as? Bool == true, "no box to write in")
        try await until("the presenter is sent it", within: 15) { [self] in !mac.presenter.of("chat").isEmpty }
        let line = mac.presenter.of("chat").first
        check(line?["text"] as? String == asked, "the words: \(line ?? [:])")
        check(line?["from"] as? [String: String] == ["name": "Asha Rao", "role": "moderator"], "who wrote it: \(line ?? [:])")
        try await see("moderator", asked, "the Moderator sees it")
        try await until("the helper is answered once the presenter has it") { [self] in mac.crew?.ran.contains("presenterChat ok") == true }

        try step("the presenter answers, and everybody on the team sees both")
        mac.presenter.say(answered)
        try await until("the host sees both") { [self] in
            hostSees == ["Asha Rao (Moderator): \(asked)", "Maya: \(answered)"]
        }
        try await see("moderator", "\(asked).*\(answered)", "the Moderator sees both")
        try await talkTo("operator", tab: true)
        try await see("operator", "Asha Rao.*\(asked).*Maya.*\(answered)", "the Operator sees both")
        try await picture("moderator", "helper-page-laptop")
        try await picture("operator", "helper-page-phone")
        let before = try await held(answered)
        check(!before.isEmpty, "the service holds nothing to look for, so the last step would show nothing")
        say("     while open the service holds it in \(before)")

        try step("another page in the same place, at once, with the same name, gets nothing")
        mac.presenter.leave()
        mac.presenter.arrive(page: "tab-two", name: "Maya")
        check(mac.presenter.got.isEmpty, "it was sent: \(mac.presenter.got)")
        check(mac.presenter.id != first, "it was given the same conversation")
        try await press("moderator", "talk:" + mac.presenter.id)
        try await see("moderator", "Nothing written yet\\.", "a fresh conversation on the page")
        try await gone("moderator", "\(asked)|\(answered)", "with none of the lines", within: 3)

        try step("the first page back, by its own id, is sent the log")
        mac.presenter.leave()
        mac.presenter.arrive(page: "tab-one", name: "")
        check(mac.presenter.id == first, "its conversation is not the one it began with")
        let lines = mac.presenter.of("chat-log").first?["lines"] as? [[String: Any]] ?? []
        check(lines.compactMap { $0["text"] as? String } == [asked, answered], "the log: \(lines)")

        try step("after the close the service has none of it")
        mac.world.actions.confirmClose()
        try await until("the room closes", within: 15) { [self] in !mac.isOpen }
        for text in [asked, answered] {
            var left = try await held(text)
            for _ in 0..<50 where !left.isEmpty {
                try await Task.sleep(nanoseconds: 200_000_000)
                left = try await held(text)
            }
            check(left.isEmpty, "“\(text)” is still in \(left)")
        }
        check(mac.presenters.lines.isEmpty, "the Mac still has the lines")
    }
}
