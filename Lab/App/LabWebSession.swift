//
//  LabWebSession.swift
//
//  The website tests the control room runs (docs/specs/lab.md R52, Agent/PROTOCOL.md 6.23): one link on one or several
//  machines, one salt per recording session, what each machine's test is doing, closing, and opening again after a
//  dropped link. Its events go to `LabWebLog`. The link and word rules are in `LabWebRules.swift`, the views in
//  `LabWebSheet.swift`.
//
import Foundation

@MainActor
final class LabWebSession: ObservableObject {
    struct Test: Equatable {
        var url: String
        var testID: String
        var state: LabWebState
        /// The machine has said "open" for this test id.
        var confirmed = false
    }

    @Published private(set) var tests: [String: Test] = [:]
    let log: LabWebLog
    private unowned let fleet: LabControlRoomModel
    /// Tests stand in for what the hub heard.
    var capabilities: (String) -> LabCapabilities
    /// Longer than the agent's own 30 s for Chrome to start, so that its reason is the one shown.
    var openTimeout = 45.0
    /// How long a machine that kept its session has to say its test is still there.
    var resumeWait = 5.0
    /// The salt of the query values' hashes, the same on every machine so testers can be compared.
    private(set) var salt: String?
    private var counter = 0
    /// Closes that could not be sent: the machine's Chrome may still be up when its link returns.
    private var unclosed: [String: String] = [:]

    init(fleet: LabControlRoomModel, log: LabWebLog, capabilities: @escaping (String) -> LabCapabilities) {
        self.fleet = fleet
        self.log = log
        self.capabilities = capabilities
    }

    // MARK: What can be done

    func openBlockReason(_ id: String) -> String? {
        guard let tile = fleet.tile(id) else { return "That machine is not paired." }
        if !tile.isConnected { return "\(tile.label) is not connected." }
        if tile.silentSeconds != nil { return "\(tile.label) isn\u{2019}t responding." }
        if !capabilities(id).names.contains(LabWebCapability.web) { return LabWebWords.tooOld(tile.label) }
        return tile.stream == .full ? nil : LabWebWords.noSession(tile.label)
    }

    /// nil when at least one of them can.
    func openBlockReason(_ ids: [String]) -> String? {
        let reasons = ids.map(openBlockReason)
        return reasons.contains(where: { $0 == nil }) ? nil : reasons.compactMap { $0 }.first ?? "No machine is selected."
    }

    func closeBlockReason(_ ids: [String]) -> String? {
        ids.contains { tests[$0] != nil } ? nil : "No website is open there."
    }

    /// The machine keeps its full session while its test is wanted.
    func holds(_ id: String) -> Bool { tests[id]?.state.isWanted == true }

    func line(_ id: String) -> String? {
        tests[id].map { LabWebWords.state($0.state, host: LabWebLink.host($0.url)) }
    }

    // MARK: Open and close

    /// Opens `typed` on every machine of `ids` that can. Returns why not, for the link or for each machine left out.
    @discardableResult
    func open(_ typed: String, on ids: [String]) -> [String] {
        let url: String
        switch LabWebLink.check(typed) {
        case .ok(let good): url = good
        case .refused(let why): return [why]
        }
        var refused: [String] = []
        for id in ids {
            if let why = openBlockReason(id) { refused.append(why); continue }
            if tests[id]?.state.isWanted == true { sendClose(tests[id]!.testID, on: id) }
            send(url, on: id)
        }
        return refused
    }

    func close(_ ids: [String]) {
        for id in ids {
            guard let test = tests.removeValue(forKey: id) else { continue }
            if test.state.isWanted { sendClose(test.testID, on: id) }
            log.testEnded(device: id)
            LabLog.log("web close: \(id)")
        }
        dropSaltIfDone()
        fleet.websiteChanged()
    }

    private func send(_ url: String, on id: String) {
        guard let tile = fleet.tile(id) else { return }
        counter += 1
        let testID = "w\(Int(Date().timeIntervalSince1970))-\(counter)"
        let salt = currentSalt()
        tests[id] = Test(url: url, testID: testID, state: .opening)
        // Before the send: the first event must find its test.
        log.testStarted(device: id, testID: testID, url: url)
        LabLog.log("web open: \(tile.label) [\(id)] \(LabWebLink.host(url))")
        fleet.connection(of: tile)?.send(.webOpen(testID: testID, url: url, salt: salt))
        fleet.websiteChanged()
        DispatchQueue.main.asyncAfter(deadline: .now() + openTimeout) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.tests[id]?.testID == testID, self.tests[id]?.state == .opening else { return }
                self.sendClose(testID, on: id)
                self.end(id, as: .failed("the machine did not answer."))
            }
        }
    }

    private func sendClose(_ testID: String, on id: String) {
        guard let tile = fleet.tile(id), tile.isConnected, let connection = fleet.connection(of: tile) else {
            unclosed[id] = testID
            return
        }
        connection.send(.webClose(testID: testID))
    }

    private func end(_ id: String, as state: LabWebState, saying reason: String? = nil) {
        tests[id]?.state = state
        log.testEnded(device: id)
        if let line = line(id), let tile = fleet.tile(id) { fleet.say("\(tile.label): \(reason.map { "\(line). \($0)" } ?? line)", about: id) }
        fleet.websiteChanged()
    }

    // MARK: What the machine says

    func handle(_ message: LabWebMessage, device id: String) {
        switch message {
        case .ready(let fresh): ready(id, fresh: fresh)
        case .sessionLost: linkLost(id)
        case let .state(testID, state, reason):
            guard tests[id]?.testID == testID, tests[id]?.state.isWanted == true else { return }
            switch state {
            case "opening": tests[id]?.state = .opening
            case "open": tests[id]?.state = .open; tests[id]?.confirmed = true
            // With a reason it ended by itself. Without one the machine's session ended and took Chrome along: wanted still.
            case "closed": if let reason { end(id, as: .closed, saying: reason) } else { tests[id]?.state = .interrupted }
            case "failed": end(id, as: .failed(reason ?? "the machine gave no reason."))
            default: break
            }
        case .event, .activity: break       // the log's, off the main thread
        }
    }

    private func ready(_ id: String, fresh: Bool) {
        if let testID = unclosed.removeValue(forKey: id), !fresh, let tile = fleet.tile(id) {
            fleet.connection(of: tile)?.send(.webClose(testID: testID))
        }
        guard let test = tests[id], test.state.isWanted else { return }
        if !fresh, test.confirmed {
            // The agent kept the session, and says `web.state` again if Chrome is still there.
            tests[id]?.state = .interrupted
            DispatchQueue.main.asyncAfter(deadline: .now() + resumeWait) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.tests[id]?.testID == test.testID, self.tests[id]?.state == .interrupted,
                          self.fleet.tile(id)?.isConnected == true else { return }
                    self.send(test.url, on: id)
                }
            }
            return
        }
        if !fresh { sendClose(test.testID, on: id) }
        send(test.url, on: id)
    }

    /// The link to a machine is gone; the test is wanted still.
    func linkLost(_ id: String) {
        guard tests[id]?.state.isWanted == true else { return }
        tests[id]?.state = .interrupted
    }

    /// The machine was removed.
    func forget(_ id: String) {
        tests[id] = nil; unclosed[id] = nil
        log.testEnded(device: id)
        dropSaltIfDone()
    }

    // MARK: The salt

    /// The recording session's own when it has one, so its takes match; else one kept while a test is wanted.
    private func currentSalt() -> String {
        if let kept = fleet.sessionSalt { salt = kept; return kept }
        let value = salt ?? (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        salt = value
        fleet.sessionSalt = value
        return value
    }

    /// A recording session was made: it keeps the salt the open tests use.
    func sessionCreated() {
        guard let salt, tests.values.contains(where: { $0.state.isWanted }) else { self.salt = nil; return }
        fleet.sessionSalt = salt
    }

    private func dropSaltIfDone() {
        if fleet.session == nil, !tests.values.contains(where: { $0.state.isWanted }) { salt = nil }
    }
}
