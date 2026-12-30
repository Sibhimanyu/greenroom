import XCTest

/// The rehearsal\u{2019}s second walk (day-27-make-a-helper): somebody in the call made a Moderator or an Operator, private
/// messages, the ending each gets, and feedback from their page to the Mac.
extension RoomRehearsalTests {
    static let suresh = "Suresh"

    // MARK: Hands

    private func row(_ name: String) -> RoomPerson? { mac.world.current?.people.first { $0.name == name } }
    private func rows(_ name: String) -> Int { mac.world.current?.people.filter { $0.name == name }.count ?? 0 }

    private func choose(_ name: String, _ entry: RoomPersonMenu) {
        guard let row = row(name) else { return check(false, "no row for \(name)") }
        check(row.menu?.contains(entry) == true, "\(name)\u{2019}s menu has no \u{201C}\(entry.title)\u{201D}: \(row.menu?.map(\.title) ?? [])")
        mac.world.actions.personMenu(row.id, entry)
    }

    /// Picks them and answers the path of the link the private line carried.
    private func makeAndRead(_ name: String, _ entry: RoomPersonMenu = .makeModerator, to user: UInt32) async throws -> String {
        let before = mac.privately.count
        choose(name, entry)
        try await until("a private line goes to \(name)", within: 15) { [self] in mac.privately.count > before }
        let line = try XCTUnwrap(mac.privately.last)
        check(mac.privately.count == before + 1 && line.row == "zoom:\(user)", "the line went to \(line.row), \(mac.privately.count - before) times")
        let start = mac.origin + "/rooms/helper/#in="
        let link = line.text.range(of: start).map { String(line.text[$0.lowerBound...].prefix(start.count + 32)) } ?? ""
        check(link.count == start.count + 32, "no link that opens in the browser in: \(line.text)")
        return String(link.dropFirst(mac.origin.count))
    }

    private func open(_ page: String, _ path: String) async throws {
        try await ask("open", ["page": page, "path": path])
    }

    private func truth(_ page: String, _ js: String, _ what: String, within: Double = 12) async throws {
        let end = Date().addingTimeInterval(within)
        var held = false
        while !held, Date() < end {
            held = try await ask("eval", ["page": page, "js": "String(!!(\(js)))"])["value"] as? String == "true"
            if !held { try await Task.sleep(nanoseconds: 100_000_000) }
        }
        check(held, what)
    }

    private static func button(_ words: String) -> String {
        "[...document.querySelectorAll('button')].some((b) => b.textContent === '\(words)' && b.getBoundingClientRect().width)"
    }

    private func type(_ page: String, _ key: String, _ text: String) async throws {
        try await truth(page, "document.querySelector('[data-key=\"\(key)\"]:not(:disabled)')", "no box \(key) on the \(page) page")
        _ = try await ask("eval", ["page": page, "js": """
            (() => { const i = document.querySelector('[data-key="\(key)"]'); i.value = '\(text)'; i.dispatchEvent(new Event('input')); \
            i.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' })); return true; })()
            """])
    }

    private func kept() async throws -> [String: Int] {
        (try await ask("store")["kinds"] as? [String: Int]) ?? [:]
    }

    private func begin() async throws {
        let setup = try await ask("setup")
        mac = try RehearsalMac(origin: try XCTUnwrap(setup["origin"] as? String), token: try XCTUnwrap(setup["token"] as? String))
        try mac.openRoom()
        mac.world.engine.guests = [.init(id: 8, name: Self.suresh, persistentID: "P-suresh"),
                                   .init(id: 9, name: "Noor", persistentID: "P-noor")]
        try await until("the room is on the web and Suresh can be picked", within: 20) { [self] in
            mac.link.heardRoom != nil && row(Self.suresh)?.menu?.contains(.makeModerator) == true
        }
    }

    private func join(_ page: String, _ path: String, as role: String = "Moderator") async throws {
        try await open(page, path)
        try await see(page, "Help in Design weekly Ada made you an? \(role)\\..*This link is for Suresh\\.", "the page says who it is for", within: 20)
        try await press(page, "Join as \(role)")
        try await see(page, "You.re an? (Moderator|Operator)", "they are in", within: 25)
    }

    // MARK: The walk

    func testSomebodyInTheCallMadeAHelper() async throws {
        try await rehearse { try await self.picks() }
    }

    private func picks() async throws {
        try step("Make moderator: a private line with the link, to that row only")
        try await begin()
        var path = try await makeAndRead(Self.suresh, to: 8)
        let words = mac.privately.last?.text ?? ""
        check(words.hasPrefix("You\u{2019}re now a Moderator in Design weekly. Open this link to help: "), "the words are: \(words)")
        check(mac.copied.isEmpty, "nothing is put on the clipboard")
        try await until("their row says the link is sent") { [self] in row(Self.suresh)?.place == "Moderator link sent" }
        check(row(Self.suresh)?.menu?.contains(.sendLinkAgain) == true && row(Self.suresh)?.menu?.contains(.takeBack) == true,
              "the menu is \(row(Self.suresh)?.menu?.map(\.title) ?? [])")
        check(!mac.chat.contains { $0.text.contains("#in=") } && mac.crew?.sent.contains("#in=") == false,
              "the link\u{2019}s line reached the chat for everyone or the snapshot")

        try step("they open it and Join: one row, the toast")
        try await join("suresh", path)
        try await until("the toast says they joined") { [self] in mac.said.contains("Suresh joined as a Moderator") }
        try await until("their row is a Moderator") { [self] in row(Self.suresh)?.place == "Moderator" }
        check(rows(Self.suresh) == 1 && mac.world.current?.people.contains { $0.id.hasPrefix("crew:") } == false,
              "one person, one row: \(mac.world.current?.people.map { "\($0.id) \($0.name)" } ?? [])")
        try await truth("suresh", "!\(Self.button("Record"))", "a Moderator has no Record")
        try await see("suresh", "Suresh Moderator, you", "their own page lists them as a Moderator")
        try await gone("suresh", "Suresh Participant", "and not a second time as a participant")

        try step("Moderator to Operator and back")
        let lines = mac.privately.count
        choose(Self.suresh, .makeOperator)
        try await truth("suresh", Self.button("Record"), "the page changes to an Operator\u{2019}s")
        try await see("suresh", "You.re now an Operator", "the message arrives on the page")
        try await until("the row is an Operator") { [self] in row(Self.suresh)?.place == "Operator" }
        choose(Self.suresh, .makeModerator)
        try await truth("suresh", "!\(Self.button("Record"))", "and back to a Moderator\u{2019}s")
        try await until("the row is a Moderator") { [self] in row(Self.suresh)?.place == "Moderator" }
        try await until("the second role message is written", within: 15) { [self] in
            mac.talk.lines.contains { $0.text == RoomPickRules.roleNote(.moderator) }
        }
        check(mac.privately.count == lines, "role messages go to their page, not the call")

        try step("private messages both ways")
        let ref = row(Self.suresh)?.presence?.ref ?? ""
        let way = mac.hostWrites("Can you take the questions?", to: ref)
        check({ if case .page = way { return true } else { return false } }(), "your line goes \(way), not to their page")
        try await truth("suresh", "document.querySelector('[data-key=\"talk:host\"]')", "no conversation with the host on their page")
        try await press("suresh", "talk:host")
        try await see("suresh", "Can you take the questions\\?", "your line is on their page")
        try await type("suresh", "say", "Yes, on it")
        try await until("their line is in your chat", within: 15) { [self] in
            mac.talk.lines.contains { $0.text == "Yes, on it" && !$0.mine }
        }
        var picked = RoomPickChat()
        _ = picked.follow(mac.world.current?.people ?? [])
        let theirs = picked.gathered(mac.talk.lines).filter { $0.text == "Yes, on it" }.map(\.partner)
        check(theirs == [RoomPickRules.chatID(ref)], "in one conversation with them: \(theirs)")
        check(mac.privately.count == lines, "nothing private went to the call")

        try step("feedback written, edited and deleted on their page is what the Mac holds")
        mac.world.engine.recordTake()
        try await type("suresh", "note", "Slide two is too dense")
        try await until("the Mac has it", within: 20) { [self] in mac.world.current?.feedback.map(\.text) == ["Slide two is too dense"] }
        check(mac.world.current?.feedback.first?.byline.contains(Self.suresh) == true,
              "it says who wrote it: \(mac.world.current?.feedback.first?.byline ?? "")")
        let note = mac.crew?.records.notes.first?.id ?? ""
        try await press("suresh", "change" + note)
        try await type("suresh", "edit" + note, "Slide two has too much on it")
        try await until("the Mac has the edit", within: 20) { [self] in mac.world.current?.feedback.map(\.text) == ["Slide two has too much on it"] }
        try await press("suresh", "delete" + note)
        try await truth("suresh", "document.querySelector('.dialog')", "Delete asks first")
        _ = try await ask("eval", ["page": "suresh", "js": "([...document.querySelectorAll('.dialog button')].find((b) => b.textContent === 'Delete').click(), true)"])
        try await until("the Mac drops it", within: 20) { [self] in mac.world.current?.feedback.isEmpty == true }
        try await type("suresh", "note", "End with the dates")
        try await until("and has the next one", within: 20) { [self] in mac.world.current?.feedback.map(\.text) == ["End with the dates"] }
        mac.world.engine.requestStopRecording()
        mac.world.engine.confirmExitAsk()

        try step("Make participant again: the page ends, they stay in the call")
        choose(Self.suresh, .makeParticipant)
        try await see("suresh", "This link has stopped working", "their page ends", within: 20)
        try await until("they are a participant again") { [self] in row(Self.suresh)?.menu?.contains(.makeModerator) == true }
        check(!mac.world.engine.asked.contains("remove 8"), "they were put out of the call")

        try step("sent again, the old link is dead; a used link in a second browser")
        let old = try await makeAndRead(Self.suresh, to: 8)
        try await until("the row says sent") { [self] in row(Self.suresh)?.menu?.contains(.sendLinkAgain) == true }
        path = try await makeAndRead(Self.suresh, .sendLinkAgain, to: 8)
        check(old != path, "the link sent again is the same")
        try await open("stale", old)
        try await see("stale", "This link has stopped working Ask the host for a new one\\.", "the old one is dead", within: 20)
        try await join("first", path)
        try await open("second", path)
        try await see("second", "This link has been used Ask the host for a new one\\.", "a second browser is refused", within: 20)
        try await ask("again", ["page": "first", "path": path])
        try await see("first", "You.re an? Moderator", "the same browser goes straight back in", within: 25)
        try await until("the row has them in again", within: 20) { [self] in row(Self.suresh)?.menu?.contains(.makeParticipant) == true }
        choose(Self.suresh, .makeParticipant)
        try await see("first", "This link has stopped working", "and is ended", within: 20)

        try step("taken back before it is opened")
        try await until("a participant again") { [self] in row(Self.suresh)?.menu?.contains(.makeModerator) == true }
        let back = try await makeAndRead(Self.suresh, to: 8)
        try await until("the row says sent") { [self] in row(Self.suresh)?.menu?.contains(.takeBack) == true }
        choose(Self.suresh, .takeBack)
        try await until("the row is a participant\u{2019}s again") { [self] in
            row(Self.suresh)?.menu?.contains(.makeModerator) == true && row(Self.suresh)?.place != "Moderator link sent"
        }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        try await open("back", back)
        try await see("back", "This link has stopped working", "the taken-back link is dead", within: 20)

        try step("removed by the host")
        try await ask("reset")
        path = try await makeAndRead(Self.suresh, to: 8)
        try await join("removed", path)
        try await until("one row, in") { [self] in row(Self.suresh)?.place == "Moderator" }
        mac.world.actions.removeConfirmed(row(Self.suresh)?.id ?? "")
        try await see("removed", "This link has stopped working|removed you", "the removed one is told", within: 20)
        try await until("and put out of the call") { [self] in mac.world.engine.asked.contains("remove 8") }
        try await open("removed2", path)
        try await see("removed2", "This link has stopped working", "their link stays dead", within: 20)

        try step("closed by the host: nothing private is left in the store")
        try await ask("reset")
        try await until("Suresh can be picked again") { [self] in row(Self.suresh)?.menu?.contains(.makeModerator) == true }
        path = try await makeAndRead(Self.suresh, to: 8)
        try await join("closing", path)
        try await until("in") { [self] in row(Self.suresh)?.place == "Moderator" }
        let unused = try await makeAndRead("Noor", to: 9)
        _ = mac.hostWrites("Thank you, that is all.", to: row(Self.suresh)?.presence?.ref ?? "")
        try await see("closing", "Thank you, that is all", "the line arrives", within: 20)
        let before = try await kept()
        check((before["message"] ?? 0) >= 4 && (before["note"] ?? 0) >= 2, "the store holds the lines first: \(before)")
        mac.world.actions.confirmClose()
        try await until("the room closes", within: 15) { [self] in !mac.isOpen }
        try await see("closing", "The meeting has ended|room closed", "their page says it closed", within: 25)
        try await open("late", unused)
        try await see("late", "This link has stopped working|isn.t open|room closed", "an unused link is dead", within: 25)
        var after = try await kept()
        for _ in 0..<60 where (after["message"] ?? 0) != 0 {
            try await Task.sleep(nanoseconds: 250_000_000)
            after = try await kept()
        }
        check((after["message"] ?? 0) == 0, "private messages left in the store: \(after)")
        for (kind, count) in before where kind != "message" {
            check((after[kind] ?? 0) >= count, "\(kind) lines went too: \(count) to \(after[kind] ?? 0)")
        }
        say("     store before \(before.sorted { $0.key < $1.key }) after \(after.sorted { $0.key < $1.key })")
        try await ask("reset")
        try await ask("open", ["page": "list", "path": "/rooms/", "who": "ada@example.com"])
        try await see("list", "Open a room on your Mac", "the closed room has left Open now", within: 30)
        try await ask("reset")
        mac.stop()

        try step("New code: a link not yet opened stops; whoever is in stays")
        try await begin()
        path = try await makeAndRead(Self.suresh, to: 8)
        try await join("kept", path)
        let waiting = try await makeAndRead("Noor", to: 9)
        try await until("the code is there", within: 15) { [self] in mac.helpers.page?.code.isEmpty == false }
        let code = mac.helpers.page?.code ?? ""
        mac.helpers.newCode()
        try await until("the code changes", within: 15) { [self] in mac.helpers.page.map { !$0.changing && $0.code != code } == true }
        try await open("newcode", waiting)
        try await see("newcode", "This link has stopped working", "the unused link stopped", within: 20)
        try await see("kept", "You.re an? Moderator", "and the one in stays", within: 3)

        try step("help from the web turned off")
        mac.setWebControl(false)
        // With nobody invited by email the Mac ends what was made for the web (`RoomWebOff`) and says why: the room is
        // still open, so their page must not say the meeting ended.
        try await see("kept", "turned off help from the web", "they are told", within: 30)
        say("     their page says: \(try await value("kept", "document.body.innerText.replace(/\\s+/g, ' ').slice(0, 120)"))")
        try await ask("reset")
        try await ask("open", ["page": "list", "path": "/rooms/", "who": "ada@example.com"])
        try await see("list", "Open a room on your Mac", "the room has left Open now", within: 30)
    }
}
