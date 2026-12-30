import XCTest

/// The rooms rehearsal: the Mac\u{2019}s real calls (`RehearsalMac`), the real service and the real pages in headless Chrome
/// (`server/questions/test/walk/rooms-rehearsal.js`), over 127.0.0.1. Skipped unless scripts/rooms-rehearsal.sh runs it.
@MainActor final class RoomRehearsalTests: XCTestCase {
    var control = ""
    var mac: RehearsalMac!
    var failed: [String] = []
    private let web = URLSession(configuration: .ephemeral)

    /// The system\u{2019}s own answer to a call off this Mac, asked of a documentation address (RFC 5737, nobody\u{2019}s).
    func outside() -> Int32 {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        _ = fcntl(socket, F_SETFL, O_NONBLOCK)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(9).bigEndian
        address.sin_addr.s_addr = inet_addr("192.0.2.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0 ? 0 : errno
    }

    // MARK: Saying

    func say(_ line: String) {
        FileHandle.standardOutput.write(Data("REHEARSAL \(line)\n".utf8))
    }

    var stepName = ""
    private var stepFailures = 0
    private var stepStarted = Date()

    /// A step that failed ends the run: each later one would only wait its time out.
    struct Stopped: Error {}

    func step(_ name: String) throws {
        endStep()
        guard failed.isEmpty else { throw Stopped() }
        (stepName, stepFailures, stepStarted) = (name, failed.count, Date())
    }

    func endStep() {
        guard !stepName.isEmpty else { return }
        let seconds = String(format: "%.1f s", Date().timeIntervalSince(stepStarted))
        say("\(failed.count == stepFailures ? "ok  " : "FAIL") \(stepName) (\(seconds))")
        stepName = ""
    }

    func check(_ ok: Bool, _ what: String) {
        guard !ok else { return }
        failed.append("\(stepName): \(what)")
        say("     not so: \(what)")
    }

    // MARK: The browser

    @discardableResult
    func ask(_ command: String, _ body: [String: Any] = [:]) async throws -> [String: Any] {
        var request = URLRequest(url: try XCTUnwrap(URL(string: control + "/" + command)))
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await web.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "rehearsal", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(command): \(String(decoding: data, as: UTF8.self))"])
        }
        return answer
    }

    func see(_ page: String, _ pattern: String, _ what: String, within: Double = 12) async throws {
        let answer = try await ask("see", ["page": page, "re": pattern, "sec": within])
        check(answer["ok"] as? Bool == true, "\(what). The \(page) page says: \(answer["words"] ?? "")")
    }

    func gone(_ page: String, _ pattern: String, _ what: String, within: Double = 12) async throws {
        let answer = try await ask("see", ["page": page, "no": pattern, "sec": within])
        check(answer["ok"] as? Bool == true, "\(what). The \(page) page says: \(answer["words"] ?? "")")
    }

    /// `button` is its words or its `data-key`.
    func press(_ page: String, _ button: String) async throws {
        let answer = try await ask("press", ["page": page, "text": button])
        check(answer["ok"] as? Bool == true, "no button \u{201C}\(button)\u{201D} on the \(page) page: \(answer["words"] ?? "")")
    }

    func value(_ page: String, _ js: String) async throws -> String {
        try await ask("eval", ["page": page, "js": js])["value"] as? String ?? ""
    }

    func until(_ what: String, within: Double = 10, _ done: @escaping @MainActor () -> Bool) async throws {
        let end = Date().addingTimeInterval(within)
        var held = done()
        while !held, Date() < end {
            try await Task.sleep(nanoseconds: 100_000_000)
            held = done()
        }
        check(held, what)
    }

    /// Stop, once the page has the take\u{2019}s number: a question asked before it arrives is withdrawn when it does.
    /// The button was drawn before the number, so this also proves its press is not left with the old one.
    func askStop(_ page: String) async throws {
        try await see(page, "[0-9]+:[0-9][0-9]", "the page has the take")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        try await press(page, "Stop")
    }

    // MARK: The rehearsal

    /// The control page, up: it says nothing while all is well, so this is its bar.
    static let connected = "Mic Record"

    func testTheThreeHalvesTogether() async throws {
        try await rehearse { try await self.run() }
    }

    /// What every walk starts and ends with: nothing leaves this Mac, checked before and after.
    func rehearse(_ walk: () async throws -> Void) async throws {
        guard let address = ProcessInfo.processInfo.environment["GREENROOM_REHEARSAL"] else {
            throw XCTSkip("Run scripts/rooms-rehearsal.sh.")
        }
        // Before anything is sent: nothing can leave this Mac.
        XCTAssertTrue(address.hasPrefix("http://127.0.0.1:"))
        XCTAssertEqual(outside(), EPERM, "the Mac half is not sandboxed: stopping before anything runs")
        guard address.hasPrefix("http://127.0.0.1:"), outside() == EPERM else { return }
        control = address
        say("     nothing but 127.0.0.1 can be reached")
        try await ask("reset")

        do { try await walk() } catch is Stopped { say("     stopped at the first step that failed") }
        endStep()
        // The next walk starts with nothing open on the service.
        if mac?.isOpen == true {
            mac.world.actions.confirmClose()
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        defer { mac?.stop() }

        let audit = try await ask("audit")
        check((audit["away"] as? [String]) == [], "a page asked for something off this Mac: \(audit["away"] ?? "")")
        check(audit["probe"] as? String == "refused", "the browser reached an outside address")
        check((audit["errors"] as? [String]) == [], "a page threw: \(audit["errors"] ?? "")")
        check((audit["refused"] as? [String]) == [], "the service refused the shape of a call: \(audit["refused"] ?? "")")
        say("     the browser asked for \(audit["requests"] ?? "?") addresses, all 127.0.0.1; the service answered \(audit["calls"] ?? "?") calls")
        if mac?.logged.isEmpty == false { say("     the Mac noted: \(mac.logged)") }
        XCTAssertEqual(failed, [])
    }

    private func run() async throws {
        let setup = try await ask("setup")
        let origin = try XCTUnwrap(setup["origin"] as? String)
        mac = try RehearsalMac(origin: origin, token: try XCTUnwrap(setup["token"] as? String))
        say("     the service is at \(origin)")
        let engine = mac.world.engine

        try step("the room shows by itself in Open now")
        try await ask("open", ["page": "laptop", "path": "/rooms/", "who": "ada@example.com"])
        try await see("laptop", "Open a room on your Mac", "the list loads with nothing open")
        try mac.openRoom()
        try await see("laptop", "Design weekly.*Control this room", "the open room appears without a reload")

        try step("Control this room connects")
        try await press("laptop", "Control this room")
        try await see("laptop", Self.connected, "the control page is up", within: 25)
        try await until("the Mac says the room is controlled from the web") { [self] in mac.said.contains(RoomWebLink.controlledWords) }
        let roomPage = try await value("laptop", "location.pathname + location.hash")

        try step("record, stop and Saved")
        // Pressed by their words: "Stop sharing" is on the page too, and the button reads "Stop" only once the page has heard.
        try await press("laptop", "Record")
        try await until("the Mac records") { [self] in engine.roomFacts.isRecording }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        try await askStop("laptop")
        try await see("laptop", "Stop recording\\?", "Stop asks first")
        check(engine.roomFacts.isRecording, "nothing stops before the answer")
        try await press("laptop", "yes")
        try await until("the Mac stops") { [self] in !engine.roomFacts.isRecording }
        try await see("laptop", "Saved(?: on your Mac)?, 0:0[1-9]", "the page says what was saved")

        try step("the share question, answered on the phone")
        try await ask("open", ["page": "phone", "path": roomPage, "who": "ada@example.com", "phone": true])
        try await see("phone", Self.connected, "the phone is in too")
        _ = mac.card.open(mac.world.current?.room.setup?.share, record: false)
        try await see("phone", "Share your screen\\?", "the Mac\u{2019}s question is on the phone")
        try await see("laptop", "Share your screen\\?", "and on the laptop")
        try await press("phone", "Share")
        try await until("the Mac shares") { [self] in mac.shared }
        try await gone("phone", "Share your screen\\?", "the card leaves the phone")
        try await gone("laptop", "Share your screen\\?", "and the laptop")

        try step("your screen is back, shared again from the phone")
        mac.unplug()
        try await gone("laptop", "Stop sharing", "the page sees sharing stopped")
        mac.pluggedIn = true
        try await see("laptop", "LG TV is back\\.", "the Mac\u{2019}s line is on the laptop")
        try await see("phone", "LG TV is back\\.", "and on the phone")
        check(!mac.shared, "nothing is shared before the press")
        try await press("phone", "Share again")
        try await until("the Mac shares it again") { [self] in mac.shared }
        try await gone("laptop", "is back\\.", "and the line goes")
        try await see("laptop", "Stop sharing", "the page sees it shared")

        try step("let someone in")
        engine.waiting = [.init(id: 8, name: "Noor")]
        try await press("laptop", "tab:people")
        try await see("laptop", "Noor wants to come in", "the door is on the page")
        try await press("laptop", "Let in")
        try await until("the call is asked to let them in") { [self] in engine.asked.contains("admit 8") }
        engine.waiting = []
        engine.guests = [.init(id: 8, name: "Noor")]
        try await see("laptop", "Noor Participant", "they are in the room")
        try await gone("laptop", "Noor wants to come in", "and not at the door")

        try step("chat to everyone, a private line stays home")
        mac.chat = [RoomChatLine(id: "a", name: "Noor", text: "Can you hear us?", at: Date(), toEveryone: true),
                    RoomChatLine(id: "b", name: "Noor", text: "Only for the host", at: Date(), privateWith: "Ada"),
                    RoomChatLine(id: "c", name: "Noor", text: "For the panel only", at: Date())]
        try await press("laptop", "tab:chat")
        try await see("laptop", "Can you hear us\\?", "the line to everyone arrives")
        try await gone("laptop", "Only for the host|For the panel only", "no private line on the page", within: 1)
        let sent = mac.crew?.sent ?? ""
        check(sent.contains("Can you hear us?") && !sent.contains("Only for the host") && !sent.contains("For the panel only"),
              "a private line left the Mac")
        check(try await ask("say", ["page": "laptop", "text": "Yes, loud and clear"])["ok"] as? Bool == true, "no box to write in")
        try await until("the Mac\u{2019}s chat has the line") { [self] in mac.chat.contains { $0.text == "Yes, loud and clear" } }
        try await see("laptop", "You Yes, loud and clear|Ada Yes, loud and clear", "and the page shows it back")

        try step("web control switched off mid-way")
        try await ask("open", ["page": "list", "path": "/rooms/", "who": "ada@example.com"])
        try await see("list", "Design weekly", "the list has the room")
        mac.setWebControl(false)
        try await gone("list", "Control this room", "the room leaves Open now")
        try await see("laptop", "turned off help from the web|Control from the web|turned off control|removed this page", "the control page is told", within: 15)
        try await gone("phone", Self.connected, "the phone\u{2019}s page too", within: 15)
        try await ask("close", ["page": "phone"])
        try await ask("close", ["page": "laptop"])
        mac.setWebControl(true)
        try await see("list", "Design weekly.*Control this room", "switched on again, the room is back")
        try await press("list", "Control this room")
        try await see("list", Self.connected, "and connects again", within: 25)

        try step("a helper asks by code, gets a yes, controls, is removed")
        mac.helpers.want()
        try await until("the Mac has a helper code", within: 12) { [self] in mac.helpers.page?.code.isEmpty == false }
        let code = mac.helpers.page?.code ?? ""
        try await ask("open", ["page": "helper", "path": "/rooms/control/#helper=" + code, "who": "asha@example.com", "phone": true])
        try await see("helper", "Design weekly", "the code shows the room\u{2019}s name")
        try await press("helper", "Ask to join")
        try await until("the Mac hears the ask", within: 15) { [self] in mac.helpers.page?.asks.isEmpty == false }
        if let knock = mac.helpers.page?.asks.first {
            check(knock.name == "Asha Rao", "the ask is by name: \(knock.name)")
            mac.helpers.answer(person: knock.person, ask: knock.ask, role: .operatorRole)
        }
        try await see("helper", "Mic Record", "the helper is in, as an operator", within: 25)
        try await press("helper", "Record")
        try await until("the helper\u{2019}s Record records") { [self] in engine.roomFacts.isRecording }
        try await askStop("helper")
        try await press("helper", "yes")
        try await until("the helper\u{2019}s Stop stops") { [self] in !engine.roomFacts.isRecording }
        try await until("the Mac lists the helper") { [self] in mac.crew?.people.contains { !$0.isOwner } == true }
        if let helper = mac.crew?.people.first(where: { !$0.isOwner }) {
            check(await mac.crew?.remove(helper.id) == true, "the service did not take the removal")
        }
        try await see("helper", "removed you|You were removed|ended", "the helper is told", within: 15)

        try step("New code")
        mac.helpers.newCode()
        try await until("the code changes", within: 12) { [self] in
            mac.helpers.page.map { !$0.changing && $0.code != code } == true
        }
        let next = mac.helpers.page?.code ?? ""
        try await ask("open", ["page": "old", "path": "/rooms/control/#helper=" + code, "who": "asha@example.com", "phone": true])
        try await see("old", "That code isn.t valid", "the old code opens nothing")
        try await ask("open", ["page": "new", "path": "/rooms/control/#helper=" + next, "who": "asha@example.com", "phone": true])
        try await see("new", "Design weekly.*Ask to join", "the new one does")
        for page in ["helper", "old", "new"] { try await ask("close", ["page": page]) }

        try step("the service restarted in the middle")
        // Its cache outlives it (Catalyst Cache does), so the helpers' room comes back without the Mac opening it again.
        try await ask("restart")
        try await see("list", Self.connected, "the page comes back by itself", within: 30)
        try await press("list", "Record")
        try await until("a press reaches the Mac after the restart", within: 15) { [self] in engine.roomFacts.isRecording }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await askStop("list")
        try await press("list", "yes")
        try await until("and Stop too") { [self] in !engine.roomFacts.isRecording }

        try step("the Mac quiet, and back")
        mac.setQuiet(true)
        try await see("list", "Your Mac is offline", "the page says so", within: 35)
        mac.setQuiet(false)
        try await gone("list", "Your Mac is offline|Reconnecting", "and stops saying it when it is back", within: 20)

        try step("close from the phone")
        let again = try await value("list", "location.pathname + location.hash")
        try await ask("open", ["page": "phone", "path": again, "who": "ada@example.com", "phone": true])
        try await see("phone", Self.connected, "the phone is in")
        try await press("phone", "End")
        check(mac.isOpen, "Close asks first")
        try await press("phone", "yes")
        try await until("the Mac closes the room", within: 15) { [self] in !mac.isOpen && !engine.roomFacts.isOpen }
        try await see("phone", "room closed|Nothing more to do|isn.t open|ended", "the phone says it closed", within: 15)
        try await ask("open", ["page": "after", "path": "/rooms/", "who": "ada@example.com"])
        // Its empty words, not the lack of a button: a page still loading has no button either.
        try await see("after", "Open a room on your Mac", "and the list no longer has it", within: 15)
    }
}
