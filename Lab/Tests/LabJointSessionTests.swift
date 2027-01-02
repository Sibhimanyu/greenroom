//
//  LabJointSessionTests.swift
//
//  One whole session with everything real that can be on one computer: the app's own session code (`LabLaptopSessions`,
//  `LabDeviceHub`, `LabControlRoomModel`, `LabLabsClient`), `server/lab` in memory (server/lab/test/mac-session-server.js),
//  the real `grlab` and the real helper with synthetic devices, and one crew member in a headless Chrome. Nothing on the
//  screen, no camera or microphone, nothing leaves this computer. Run with `Lab/scripts/joint.sh`; skipped otherwise.
//
import XCTest

final class LabJointSessionTests: XCTestCase {
    /// Lines of a process's output, taken one at a time.
    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var rest = "", ready: [String] = [], everything = ""
        init(_ pipe: Pipe) {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                let d = h.availableData
                guard let self, !d.isEmpty else { h.readabilityHandler = nil; return }
                self.take(String(decoding: d, as: UTF8.self))
            }
        }
        private func take(_ text: String) {
            lock.lock(); defer { lock.unlock() }
            everything += text
            var parts = (rest + text).components(separatedBy: "\n")
            rest = parts.removeLast()
            ready += parts
        }
        var all: String { lock.lock(); defer { lock.unlock() }; return everything }
        func next() -> String? { lock.lock(); defer { lock.unlock() }; return ready.isEmpty ? nil : ready.removeFirst() }
    }

    private struct Running { var process: Process; var out: Lines; var input: FileHandle }
    private var processes: [Process] = []
    private var dir: URL!

    override func tearDown() {
        for p in processes where p.isRunning { p.terminate() }
        processes = []
        if let dir { try? FileManager.default.removeItem(at: dir) }
        super.tearDown()
    }

    private func env(_ name: String) throws -> String {
        guard let v = ProcessInfo.processInfo.environment[name], !v.isEmpty else { throw XCTSkip("the joint test runs with Lab/scripts/joint.sh") }
        return v
    }

    private func run(_ exe: String, _ args: [String], _ more: [String: String] = [:]) throws -> Running {
        let p = Process(), out = Pipe(), input = Pipe()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(more) { _, new in new }
        p.standardOutput = out; p.standardError = out; p.standardInput = input
        try p.run()
        processes.append(p)
        return Running(process: p, out: Lines(out), input: input.fileHandleForWriting)
    }

    private func line(_ r: Running, _ what: String, where match: (String) -> Bool = { _ in true }) async throws -> String {
        let end = Date().addingTimeInterval(60)
        while Date() < end {
            while let l = r.out.next() { if match(l) { return l } }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw Failed("no \(what). Said: \(r.out.all.suffix(600))")
    }

    private struct Failed: Error, CustomStringConvertible { var description: String; init(_ d: String) { description = d } }

    /// One command to the server script, and its answer.
    @discardableResult
    private func server(_ node: Running, _ cmd: String, _ args: [String: Any] = [:]) async throws -> Any {
        var body = args
        body["cmd"] = cmd
        node.input.write(try JSONSerialization.data(withJSONObject: body) + Data("\n".utf8))
        let reply = try await line(node, "answer to \(cmd)") { $0.hasPrefix("{\"ok\"") || $0.hasPrefix("{\"error\"") }
        let o = (try? JSONSerialization.jsonObject(with: Data(reply.utf8))) as? [String: Any] ?? [:]
        if let error = o["error"] { throw Failed("\(cmd): \(error) | page: \(o["page"] ?? "")") }
        return o["ok"] ?? true
    }

    @MainActor
    private func until(_ what: String, seconds: Double = 30, file: StaticString = #filePath, line: UInt = #line, _ cond: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if cond() { return }; try await Task.sleep(nanoseconds: 100_000_000) }
        XCTFail("timed out waiting for \(what)", file: file, line: line)
        throw Failed(what)
    }

    private func step(_ words: String) { print("joint: \(words)") }

    @MainActor
    func testTheMacAppRunsAWholeSessionAgainstTheRealServerAndAgent() async throws {
        _ = try env("LAB_JOINT")
        let node = try env("LAB_NODE"), agentBin = try env("GRLAB_BIN"), helperBin = try env("LABHELPER_BIN")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        dir = URL(fileURLWithPath: "/private/tmp/labjoint-\(UUID().uuidString.prefix(6))")
        let state = dir.appendingPathComponent("agent")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        // Chrome gives a 127.0.0.1 candidate only when told to, and this stays on loopback.
        let chrome = dir.appendingPathComponent("chrome")
        try Data("#!/bin/sh\nexec \"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome\" --allow-loopback-in-peer-connection \"$@\"\n".utf8).write(to: chrome)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: chrome.path)

        // The server.
        let web = try run(node, [root.appendingPathComponent("server/lab/test/mac-session-server.js").path],
                          ["CHROME_PATH": chrome.path, "LAB_NEWEST": ProcessInfo.processInfo.environment["LAB_NEWEST"] ?? "0.1.0"])
        let first = try await line(web, "server") { $0.hasPrefix("{") }
        let about = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(first.utf8)) as? [String: String], first)
        let base = try XCTUnwrap(about["base"], first), place = try XCTUnwrap(about["place"])
        let member = try XCTUnwrap(about["member"])

        // The laptop: the real agent and helper.
        let agent = try run(agentBin, ["--state-dir", state.path, "run", "--loopback", "--port", "0", "--name", "Lab-01"],
                            ["GRLAB_MEDIA_TOOL": helperBin, "GRLAB_TEST_ZOHO": about["zoho"] ?? ""])
        try await until("the agent to listen") { agent.out.all.contains("listening on") && agent.out.all.contains("helper socket") }
        let socket = try XCTUnwrap(agent.out.all.components(separatedBy: "helper socket ").last?.split(whereSeparator: \.isWhitespace).first)
        let listening = try XCTUnwrap(agent.out.all.components(separatedBy: "listening on ").dropFirst().first?.split(whereSeparator: { $0.isWhitespace || $0 == "," }).first)
        let port = try XCTUnwrap(listening.split(separator: ":").last.flatMap { UInt16($0) })
        let helper = try run(helperBin, ["--selftest", "--socket", String(socket)])

        // The Mac app, signed in.
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "labjoint-\(UUID().uuidString)"))
        let identity = try LabHostIdentity.load(directory: dir.appendingPathComponent("host"), secrets: .memory(), defaults: defaults)
        let account = LabAccountStore(origin: base, labOrigin: base, tokens: LabMemoryTokens(try XCTUnwrap(about["token"])), defaults: defaults,
                                      openURL: { _ in }, copy: { _ in }, deviceName: "Test", sleep: { _ in await Task.yield() })
        let trust = LabTrustStore(keychain: LabMemoryKeychain())
        let hub = LabDeviceHub(store: LabDeviceStore(directory: dir.appendingPathComponent("support")), trust: trust, network: false,
                               identity: { identity })
        let sessions = LabLaptopSessions(account: account, hub: hub, available: true, renewEvery: 5)
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")),
                                        freeBytes: { 100_000_000_000 })
        fleet.open()
        defer { fleet.close() }
        let client = LabLabsClient(service: account.client, available: true)

        // Link: `grlab join` at the laptop, the code typed by the app's admin call, the yes at the laptop.
        let join = try run(agentBin, ["--state-dir", state.path, "join", "--server", base])
        let codeLine = try await line(join, "code") { $0.contains("Code for the lab:") }
        let code = try XCTUnwrap(codeLine.components(separatedBy: ": ").last?.trimmingCharacters(in: .whitespaces))
        _ = try await client.claim(place, code: code)
        join.input.write(Data("y\n".utf8))
        try await until("the laptop to be in the lab") { join.out.all.contains("is now in") }
        step("linked")

        // Start.
        try await until("the laptop to report") { agent.out.all.isEmpty == false }
        let end = Date().addingTimeInterval(30)
        while sessions.rows.first(where: { $0.lab != nil })?.lab?.ready != true, Date() < end {
            try await Task.sleep(nanoseconds: 500_000_000)
            await sessions.refresh()
        }
        let lap = try XCTUnwrap(sessions.rows.first { $0.lab != nil }?.lab, "the lab's laptop is listed (\(sessions.list))")
        XCTAssertTrue(lap.ready, "ready: \(lap.why)")
        let row = try XCTUnwrap(sessions.rows.first { $0.lab != nil }).id
        hub.saw([LabFoundDevice(id: row, name: "Lab-01", endpoint: .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!))])
        let started = await sessions.start([row], name: "Checkout test", website: "https://shop.example.com")
        XCTAssertTrue(started, sessions.refused ?? "")
        let session = try XCTUnwrap(sessions.sessionID)
        step("started")

        // Connect, and a picture.
        try await until("the tile") { fleet.tiles.contains { $0.id == row } }
        let tile = try XCTUnwrap(fleet.tiles.first { $0.id == row })
        try await until("the link") { tile.isConnected }
        fleet.setGridVisible(true)
        fleet.windowOpened(row)
        try await until("the whole session on it") { tile.stream == .full }
        try await until("a picture") { tile.hasScreen }
        step("connected, with a picture")

        // A browser crew member.
        let invited = await sessions.say("crew", ["email": .text(member), "role": .text("moderator"), "tz": .text("UTC")])
        XCTAssertTrue(invited, sessions.refused ?? "")
        try await server(web, "join", ["session": session])
        step("a moderator watches in a browser")

        // Control: a press and a drag, as the stage sends them.
        fleet.setControl(true, on: tile)
        try await until("control") { tile.inControl }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let before = helper.out.all.components(separatedBy: "\"inject\"").count
        fleet.controlInput(.button(x: 0.5, y: 0.5, button: .left, action: .down), on: tile)
        fleet.controlInput(.button(x: 0.5, y: 0.5, button: .left, action: .up), on: tile)
        fleet.controlInput(.button(x: 0.2, y: 0.3, button: .left, action: .down), on: tile)
        for i in 1...5 {
            try await Task.sleep(nanoseconds: 60_000_000)
            fleet.controlInput(.move(x: 0.2 + Double(i) * 0.05, y: 0.3), on: tile)
        }
        fleet.controlInput(.button(x: 0.45, y: 0.3, button: .left, action: .up), on: tile)
        func injected() -> [String] {
            helper.out.all.components(separatedBy: "\n").filter { $0.contains("\"inject\"") }
        }
        try await until("the press and the drag at the laptop") {
            let lines = injected()
            return lines.filter { $0.contains("button(") && $0.contains("down: true") }.count >= 2
                && lines.filter { $0.contains("button(") && $0.contains("down: false") }.count >= 2
        }
        XCTAssertGreaterThan(injected().count + 1, before + 4, "the moves of the drag arrived: \(injected())")
        fleet.setControl(false, on: tile)
        try await until("control to go") { !tile.inControl }
        step("control: a press and a drag")

        // Record, by the server's order.
        let laptop = try XCTUnwrap(sessions.laptopID(row))
        func live() -> LabLiveLaptop? { sessions.snapshot?.laptops.first { $0.laptop == laptop } }
        XCTAssertTrue(sessions.records(row))
        let recording = await sessions.record([laptop], on: true)
        XCTAssertTrue(recording, sessions.refused ?? "")
        try await until("the laptop to say it records") { live()?.rec?.state == "on" }
        XCTAssertEqual(live()?.rec?.take, 1)
        XCTAssertTrue((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("sessions").path))?.isEmpty ?? true,
                      "nothing is written on this Mac")
        step("recording on the laptop")

        // A section, a note, chat and a private message, both ways.
        let made = await sessions.addSection(laptop)
        let section = try XCTUnwrap(made, sessions.refused ?? "no section")
        await sessions.changeSection(laptop, take: section.take, id: section.id, name: "Find a blue shirt")
        XCTAssertNil(sessions.refused)
        func write(_ kind: String, _ text: String, to: String? = nil) async {
            var body: [String: LabJSON] = ["laptop": .text(laptop), "kind": .text(kind), "text": .text(text)]
            if let to { body["to"] = .text(to) }
            let sent = await sessions.say("say", body)
            XCTAssertTrue(sent, "\(kind): \(sessions.refused ?? "")")
        }
        await write("note", "Note from the Mac")
        await write("chat", "Chat from the Mac")
        await write("chat", "Private from the Mac", to: member)
        try await server(web, "sees", ["text": ["tab": "note", "words": "Note from the Mac"]])
        try await server(web, "sees", ["text": ["tab": "chat", "words": "Chat from the Mac"]])
        try await server(web, "sees", ["text": ["tab": "chat", "words": "Private from the Mac"]])
        try await server(web, "write", ["kind": "note", "text": "Note from the browser"])
        try await server(web, "write", ["kind": "chat", "text": "Chat from the browser"])
        try await server(web, "write", ["kind": "chat", "text": "Private from the browser", "to": "me"])
        try await until("the browser's note and messages") {
            let said = Set(sessions.messages.map(\.text))
            return said.isSuperset(of: ["Note from the browser", "Chat from the browser", "Private from the browser"])
        }
        XCTAssertNotNil(sessions.messages.first { $0.text == "Private from the browser" }?.to, "it is marked as private")
        try await server(web, "playing")
        step("section, note, chat and a private message, both ways")

        // Stop.
        try await Task.sleep(nanoseconds: 4_000_000_000)
        let stopped = await sessions.record([laptop], on: false)
        XCTAssertTrue(stopped, sessions.refused ?? "")
        try await until("the recording to stop") { live()?.rec?.state == "off" }
        step("stopped")

        // Next tester.
        let round = live()?.round ?? 0
        let next = await sessions.say("next", ["laptop": .text(laptop), "round": .number(Double(round))])
        XCTAssertTrue(next, sessions.refused ?? "")
        try await until("the next tester") { (live()?.round ?? 0) > round }
        step("next tester: \(live()?.tester ?? "")")

        // End, and the upload.
        try await server(web, "errors")
        await sessions.endSession()
        try await until("the tile to go") { !fleet.tiles.contains { $0.id == row } }
        XCTAssertEqual(sessions.ended?.takes?.count, 1, "the ended session lists its take")
        step("ended; upload \(sessions.ended?.takes?.first?.upload?.state ?? "unknown")")
        let deadline = Date().addingTimeInterval(90)
        while sessions.ended?.takes?.first?.upload?.state != "done", Date() < deadline {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            await sessions.refreshEnded()
        }
        let upload = sessions.ended?.takes?.first?.upload
        XCTAssertEqual(upload?.state, "done", "upload: \(upload?.why ?? "") \(upload?.percent ?? -1)")
        let answer = try await server(web, "zoho")
        let files = try XCTUnwrap(answer as? [[String: String]])
        let text = { (name: String) in files.first { $0["name"] == name }?["text"] ?? "" }
        XCTAssertTrue(text("notes.jsonl").contains("Note from the Mac") && text("notes.jsonl").contains("Note from the browser"), text("notes.jsonl"))
        XCTAssertTrue(text("chat.jsonl").contains("Chat from the Mac"), text("chat.jsonl"))
        XCTAssertFalse(files.contains { $0["text"]?.contains("Private from") == true }, "a private message goes into no recording")
        XCTAssertTrue(text("lab-web.json").contains("Find a blue shirt"), text("lab-web.json"))
        step("uploaded: \(files.map { "\($0["name"] ?? "") (\($0["size"] ?? "") in \($0["parent"] ?? ""))" }.sorted().joined(separator: ", "))")
    }
}
