import XCTest

/// "Control from the web" against a made-up Mac and service (plans/rooms/reports/d26-webapp.md).
final class RoomWebMachineTests: XCTestCase {
    private var made = 0
    private func machine() -> RoomWebMachine {
        RoomWebMachine(newID: { [unowned self] in made += 1; return String(format: "room-id-%012d", made) })
    }

    private func facts(_ change: (inout RoomWebFacts) -> Void = { _ in }) -> RoomWebFacts {
        var f = RoomWebFacts(account: "token", opening: 1, name: "Design weekly", since: 1_798_300_000_000, people: 3)
        change(&f)
        return f
    }

    private func sent(_ effects: [RoomWebMachine.Effect]) -> (call: Int, body: [String: Any])? {
        for case .send(let call, let data, _) in effects {
            return (call, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
        }
        return nil
    }

    private func closed(_ effects: [RoomWebMachine.Effect]) -> String? {
        for case .close(let data, _) in effects {
            let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            return o?["closed"] as? Bool == true ? o?["room"] as? String : nil
        }
        return nil
    }

    private let fine = RoomWebAnswer.ok(control: false, closed: false, superseded: false, badSession: false)
    private let control = RoomWebAnswer.ok(control: true, closed: false, superseded: false, badSession: false)

    func testSignedOutSwitchedOffOrNoRoomSendsNothing() {
        var m = machine()
        for f in [facts { $0.account = nil }, facts { $0.allowed = false }, facts { $0.opening = nil }] {
            XCTAssertEqual(m.step(f, now: 0), [])
            XCTAssertEqual(m.close(), [])
        }
    }

    func testTheFirstCallCarriesTheContractsFields() throws {
        var m = machine()
        let body = try XCTUnwrap(sent(m.step(facts(), now: 0))?.body)
        XCTAssertEqual(Set(body.keys), ["room", "seq", "name", "since", "recording", "recordingMs", "people", "session", "connecting", "failed"])
        XCTAssertEqual(body["recording"] as? String, "off")
        XCTAssertEqual(body["seq"] as? Int, 1)
    }

    func testTheSavedRoomIsNamedOnlyWhileItsCardIsOnTheWeb() throws {
        var m = machine()
        let first = try XCTUnwrap(sent(m.step(facts(), now: 0)))
        XCTAssertNil(first.body["saved"])
        let id = UUID().uuidString
        // The card got there: news enough for a call of its own.
        let next = try XCTUnwrap(sent(m.step(facts { $0.saved = id }, now: 2)))
        XCTAssertEqual(next.body["saved"] as? String, id)
        let long = try XCTUnwrap(sent(m.step(facts { $0.saved = id; $0.name = String(repeating: "\u{1}", count: 400) }, now: 4)))
        XCTAssertEqual(long.body["saved"] as? String, id)
        XCTAssertLessThanOrEqual(try JSONSerialization.data(withJSONObject: long.body).count, 2000)
    }

    func testOneCallAtATimeAndAChangeReplacesTheHeldOne() {
        var m = machine()
        let first = sent(m.step(facts(), now: 0))!.call
        XCTAssertEqual(m.step(facts(), now: 10), [], "held")
        XCTAssertEqual(m.step(facts { $0.recording = .on; $0.recordingMs = 10 }, now: 0.5), [], "not within a second")
        let effects = m.step(facts { $0.recording = .on; $0.recordingMs = 900 }, now: 11)
        XCTAssertEqual(effects.first, .cancel)
        XCTAssertEqual(sent(effects)?.body["recording"] as? String, "on")
        XCTAssertEqual(m.answered(first, control, now: 12), [], "the old call's answer no longer counts")
        XCTAssertEqual(m.step(facts { $0.recording = .on; $0.recordingMs = 60_000 }, now: 20), [], "running time alone is no news")
    }

    func testPeopleAreGatheredForFiveSeconds() {
        var m = machine()
        _ = m.step(facts(), now: 0)
        XCTAssertEqual(m.step(facts { $0.people = 4 }, now: 2), [])
        XCTAssertEqual(sent(m.step(facts { $0.people = 5 }, now: 5))?.body["people"] as? Int, 5)
    }

    func testAfterAnAnswerTheNextGoesButNotWithinASecond() {
        var m = machine()
        let call = sent(m.step(facts(), now: 0))!.call
        _ = m.answered(call, fine, now: 0.2)
        XCTAssertEqual(m.step(facts(), now: 0.5), [])
        XCTAssertNotNil(sent(m.step(facts(), now: 1)))
    }

    func testEachFailureWaitsLonger() {
        var m = machine()
        var now = 0.0
        for wait in [2.0, 4, 8, 16, 30, 30] {
            let call = sent(m.step(facts(), now: now))!.call
            _ = m.answered(call, .failed, now: now)
            XCTAssertNil(sent(m.step(facts(), now: now + wait - 0.1)))
            now += wait
        }
    }

    func testRetryMsIsKept() {
        var m = machine()
        let call = sent(m.step(facts(), now: 0))!.call
        _ = m.answered(call, .wait(seconds: 60), now: 0)
        XCTAssertNil(sent(m.step(facts { $0.recording = .on }, now: 59)))
        XCTAssertNotNil(sent(m.step(facts(), now: 60)))
    }

    func testRefusalsStopThisOpeningOnly() {
        for answer in [RoomWebAnswer.signedOut, .forbidden, .updateRequired] {
            var m = machine()
            let call = sent(m.step(facts(), now: 0))!.call
            _ = m.answered(call, answer, now: 0)
            XCTAssertNil(sent(m.step(facts { $0.recording = .on }, now: 100)))
            XCTAssertNotNil(sent(m.step(facts { $0.opening = 2 }, now: 101)))
        }
    }

    func testABodyThatWasRefusedIsNotSentAgain() {
        var m = machine()
        let call = sent(m.step(facts(), now: 0))!.call
        _ = m.answered(call, .bad, now: 0)
        XCTAssertNil(sent(m.step(facts(), now: 100)))
        XCTAssertNotNil(sent(m.step(facts { $0.name = "Other" }, now: 101)))
    }

    func testControlConnectsOnceAndTheSessionEndsIt() {
        var m = machine()
        var call = sent(m.step(facts(), now: 0))!.call
        XCTAssertEqual(m.answered(call, control, now: 1), [.connect(opening: 1)])
        let next = sent(m.step(facts(), now: 1.5))!
        XCTAssertEqual(next.body["connecting"] as? Bool, true)
        XCTAssertEqual(m.answered(next.call, control, now: 3), [], "asked twice makes one")
        call = sent(m.step(facts(), now: 3.1))!.call
        let with = sent(m.step(facts { $0.session = "41" }, now: 6))!.body
        XCTAssertEqual(with["session"] as? String, "41")
        XCTAssertEqual(with["connecting"] as? Bool, false)
    }

    func testASessionAlreadyThereIsOnlySent() {
        var m = machine()
        let first = sent(m.step(facts { $0.session = "41" }, now: 0))!
        XCTAssertEqual(first.body["session"] as? String, "41")
        XCTAssertEqual(m.answered(first.call, control, now: 1), [])
    }

    func testAFailureIsSaidOnceAndAnotherPressTriesAgain() {
        var m = machine()
        var call = sent(m.step(facts(), now: 0))!.call
        _ = m.answered(call, control, now: 0)
        m.connectFailed(opening: 1, "Greenroom could not reach the service.")
        let said = sent(m.step(facts(), now: 2))!
        XCTAssertEqual(said.body["failed"] as? String, "Greenroom could not reach the service.")
        _ = m.answered(said.call, .failed, now: 2)
        let again = sent(m.step(facts(), now: 10))!
        XCTAssertEqual(again.body["failed"] as? String, "Greenroom could not reach the service.", "it never arrived")
        _ = m.answered(again.call, fine, now: 10)
        let after = sent(m.step(facts(), now: 12))!
        XCTAssertEqual(after.body["failed"] as? String, "")
        call = after.call
        XCTAssertEqual(m.answered(call, control, now: 20), [.connect(opening: 1)])
    }

    func testTheRoomClosingMidwayEndsConnectingAndSaysGoodbye() {
        var m = machine()
        let call = sent(m.step(facts(), now: 0))!.call
        _ = m.answered(call, control, now: 0)
        _ = m.step(facts(), now: 2)
        let id = m.roomID
        let effects = m.step(facts { $0.opening = nil }, now: 3)
        XCTAssertTrue(effects.contains(.cancel))
        XCTAssertTrue(effects.contains(.stopConnect))
        XCTAssertEqual(closed(effects), id)
        m.connectFailed(opening: 1, "late")
        XCTAssertNil(m.roomID)
    }

    func testTwoRoomsSwitchOffAndAnotherAccountEachStartANewID() {
        var m = machine()
        var ids: [String] = []
        for (at, f) in [facts(), facts { $0.opening = 2 }, facts { $0.opening = 2; $0.account = "other" }].enumerated() {
            let effects = m.step(f, now: Double(at) * 10)
            if at > 0 { XCTAssertEqual(closed(effects), ids.last) }
            ids.append(sent(effects)!.body["room"] as! String)
        }
        XCTAssertNotNil(closed(m.step(facts { $0.opening = 2; $0.allowed = false; $0.account = "other" }, now: 40)))
        ids.append(sent(m.step(facts { $0.opening = 2; $0.account = "other" }, now: 50))!.body["room"] as! String)
        XCTAssertEqual(Set(ids).count, 4)
    }

    func testClosedByTheServiceStartsAgainUnderANewID() {
        var m = machine()
        let first = sent(m.step(facts(), now: 0))!
        _ = m.answered(first.call, .ok(control: false, closed: true, superseded: false, badSession: false), now: 1)
        XCTAssertNil(sent(m.step(facts(), now: 1.5)))
        let next = sent(m.step(facts(), now: 4))!.body
        XCTAssertNotEqual(next["room"] as? String, first.body["room"] as? String)
        XCTAssertEqual(next["seq"] as? Int, 1)
    }

    func testASessionTheServiceWouldNotTakeIsNotNamedAgain() {
        var m = machine()
        let call = sent(m.step(facts { $0.session = "41" }, now: 0))!.call
        _ = m.answered(call, .ok(control: false, closed: false, superseded: false, badSession: true), now: 0)
        XCTAssertEqual(sent(m.step(facts { $0.session = "41" }, now: 2))?.body["session"] as? String, "")
    }

    func testAnEndedRowIsForgottenAndAPressInTheSameAnswerMakesANewOne() {
        var m = machine()
        let call = sent(m.step(facts { $0.session = "41" }, now: 0))!.call
        let effects = m.answered(call, .ok(control: true, closed: false, superseded: false, badSession: true), now: 1)
        XCTAssertEqual(effects, [.forget(session: "41"), .connect(opening: 1)])
        XCTAssertEqual(sent(m.step(facts { $0.session = "41" }, now: 2))?.body["session"] as? String, "", "never named again")
        XCTAssertEqual(sent(m.step(facts { $0.session = "57" }, now: 4))?.body["session"] as? String, "57")
    }

    func testAnEndedRowWithNoPressIsForgottenAndTheNextCallNamesNone() {
        var m = machine()
        let call = sent(m.step(facts { $0.session = "41" }, now: 0))!.call
        XCTAssertEqual(m.answered(call, .ok(control: false, closed: false, superseded: false, badSession: true), now: 1),
                       [.forget(session: "41")])
        let next = sent(m.step(facts(), now: 2))!
        XCTAssertEqual(next.body["session"] as? String, "")
        XCTAssertEqual(m.answered(next.call, control, now: 3), [.connect(opening: 1)])
    }

    func testWakingCallsAtOnceUnderTheSameID() {
        var m = machine()
        _ = m.step(facts(), now: 0)
        let id = m.roomID
        XCTAssertEqual(m.wake(), [.cancel])
        XCTAssertEqual(sent(m.step(facts(), now: 3600))?.body["room"] as? String, id)
    }

    func testAnswersByStatus() {
        func of(_ status: Int, _ body: String) -> RoomWebAnswer { .of(status: status, data: Data(body.utf8)) }
        XCTAssertEqual(of(200, #"{"ok":true,"control":true}"#), control)
        XCTAssertEqual(of(200, "<html>"), .failed)
        XCTAssertEqual(of(429, #"{"retryMs":60000}"#), .wait(seconds: 60))
        XCTAssertEqual(of(503, "{}"), .wait(seconds: 10))
        XCTAssertEqual(of(426, "{}"), .updateRequired)
        XCTAssertEqual(of(500, "{}"), .failed)
    }

    /// Anything at any time: a room never told is never closed, a closed id is never used again, one call at a time,
    /// never two calls within a second, and nothing is sent that the switch or the sign-in forbids.
    /// `ROOM_WEB_BODIES=<file>` writes every body for the service's own check.
    func testARandomWalk() {
        var bodies: [String] = []
        for seed in 1...300 {
            var m = machine()
            var dice = UInt64(seed)
            func roll(_ n: Int) -> Int {
                dice = dice &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Int((dice >> 33) % UInt64(n))
            }
            var f = facts(), now = 0.0, lastSent = -10.0, held: Int?, old: [Int] = []
            var told: Set<String> = [], gone: Set<String> = [], seqs: [String: Int] = [:]
            var connecting = false
            func take(_ effects: [RoomWebMachine.Effect]) {
                for effect in effects {
                    switch effect {
                    case .send(let call, let data, let account):
                        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                        let id = body["room"] as? String ?? ""
                        XCTAssertNil(held, "seed \(seed): two calls held")
                        XCTAssertGreaterThanOrEqual(now - lastSent, 1, "seed \(seed): within a second")
                        XCTAssertTrue(f.allowed && f.opening != nil && f.account == account, "seed \(seed): forbidden")
                        XCTAssertFalse(gone.contains(id), "seed \(seed): a closed id")
                        XCTAssertGreaterThan(body["seq"] as? Int ?? 0, seqs[id] ?? 0, "seed \(seed): seq")
                        XCTAssertLessThanOrEqual(data.count, 2000)
                        seqs[id] = body["seq"] as? Int
                        told.insert(id); held = call; lastSent = now
                        bodies.append(String(decoding: data, as: UTF8.self))
                    case .cancel: if let h = held { old.append(h) }; held = nil
                    case .close(let data, _):
                        let id = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["room"] as? String ?? ""
                        XCTAssertTrue(told.contains(id), "seed \(seed): closed a room never told")
                        XCTAssertTrue(gone.insert(id).inserted, "seed \(seed): closed twice")
                        bodies.append(String(decoding: data, as: UTF8.self))
                    case .connect:
                        XCTAssertFalse(connecting, "seed \(seed): connecting twice")
                        connecting = true
                    case .stopConnect: connecting = false
                    case .forget(let session): XCTAssertFalse(session.isEmpty, "seed \(seed)"); if f.session == session { f.session = "" }
                    }
                }
            }
            for _ in 0..<200 {
                now += [0.1, 0.5, 1, 3, 30][roll(5)]
                switch roll(12) {
                case 0: f.allowed.toggle()
                case 1: f.opening = f.opening == nil ? roll(1000) + 2 : nil
                case 2: f.account = [nil, "token", "other"][roll(3)]
                case 3: f.recording = [.off, .on, .paused][roll(3)]; f.recordingMs = roll(100_000)
                case 4: f.people = roll(50); f.name = ["A", "B", String(repeating: "\u{1F600}", count: 200)][roll(3)]
                case 5: f.session = ["", "41", "42"][roll(3)]; if !f.session.isEmpty { connecting = false }
                case 6: take(m.wake())
                case 7: if connecting { m.connectFailed(opening: f.opening ?? 0, "No."); connecting = false }
                case 8:
                    if let call = old.popLast() {
                        XCTAssertEqual(m.answered(call, control, now: now), [], "seed \(seed): a late answer")
                    }
                default:
                    if let call = held {
                        held = nil
                        let answers: [RoomWebAnswer] = [fine, control, .failed, .wait(seconds: 5), .bad,
                            .ok(control: false, closed: true, superseded: false, badSession: false),
                            .ok(control: false, closed: false, superseded: false, badSession: true), .signedOut, .forbidden]
                        take(m.answered(call, answers[roll(answers.count)], now: now))
                    }
                }
                take(m.step(f, now: now))
            }
        }
        if let file = ProcessInfo.processInfo.environment["ROOM_WEB_BODIES"] {
            try? bodies.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }
}

@MainActor private final class MadeUpMac: RoomWebHost, RoomWebService {
    var webFacts = RoomWebFacts(account: "token", opening: 1, name: "A")
    var webOwnerHere = false
    var allows: [Bool?] = []
    var said = 0
    var connects = 0
    var connectFails: String?
    var bodies: [[String: Any]] = []
    var answers: [RoomWebAnswer] = []

    func webAllowsOwner(_ allowed: Bool?) { allows.append(allowed) }
    func webSayControlled() { said += 1 }
    var forgotten: [String] = []
    func webForget(session: String) { forgotten.append(session); webFacts.session = "" }
    func webLog(_ words: String) {}
    func webConnect() async -> String? {
        connects += 1
        if connectFails == nil { webFacts.session = "41" }
        return connectFails
    }
    /// Answers in turn; then the call stays held.
    func send(_ body: Data, account: String) async -> RoomWebAnswer {
        bodies.append((try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:])
        if bodies.last?["closed"] != nil || answers.isEmpty {
            if bodies.last?["closed"] == nil { try? await Task.sleep(nanoseconds: 60_000_000_000) }
            return .ok(control: false, closed: false, superseded: false, badSession: false)
        }
        return answers.removeFirst()
    }
}

@MainActor final class RoomWebLinkTests: XCTestCase {
    private var clock = 0.0
    private let mac = MadeUpMac()
    private lazy var link = RoomWebLink(host: mac, service: mac, now: { [unowned self] in clock })

    private func pass() async {
        for _ in 0..<20 { await Task.yield() }
        clock += 2
    }

    func testAPressOnTheWebConnectsAndSendsTheSessionThenTheRoomLeaves() async {
        mac.answers = [.ok(control: true, closed: false, superseded: false, badSession: false)]
        link.beat()
        await pass()
        await pass()
        link.beat()
        await pass()
        XCTAssertEqual(mac.connects, 1)
        XCTAssertEqual(mac.bodies.last?["session"] as? String, "41")
        mac.webOwnerHere = true
        link.beat()
        link.beat()
        XCTAssertEqual(mac.said, 1, "said once")
        await link.goodbye()?.value
        XCTAssertEqual(mac.bodies.last?["closed"] as? Bool, true)
    }

    func testARowEndedFromTheWebIsForgottenBeforeConnectingAgain() async {
        mac.webFacts.session = "40"
        mac.answers = [.ok(control: true, closed: false, superseded: false, badSession: true)]
        link.beat()
        await pass()
        await pass()
        link.beat()
        await pass()
        XCTAssertEqual(mac.forgotten, ["40"])
        XCTAssertEqual(mac.connects, 1)
        XCTAssertEqual(mac.bodies.last?["session"] as? String, "41")
        await link.goodbye()?.value
    }

    func testAConnectThatFailsIsTold() async {
        mac.connectFails = "Greenroom could not reach the service."
        mac.answers = [.ok(control: true, closed: false, superseded: false, badSession: false)]
        link.beat()
        await pass()
        await pass()
        link.beat()
        await pass()
        XCTAssertTrue(mac.bodies.contains { $0["failed"] as? String == "Greenroom could not reach the service." })
    }

    func testTheSwitchDecidesWhetherTheOwnerGetsIn() async {
        link.beat()
        mac.webFacts.allowed = false
        link.beat()
        mac.webFacts.opening = nil
        link.beat()
        XCTAssertEqual(mac.allows, [true, false, nil])
    }
}

@MainActor private final class Presses: RoomWebPressEngine {
    var webCameraIsOff = false
    var webMainCamera = "a"
    var did: [String] = []
    func webSetCamera(on: Bool) { did.append("camera \(on)"); webCameraIsOff = !on }
    func webChooseCamera(_ uid: String) { did.append("use \(uid)"); webMainCamera = uid }
    func webChooseMic(_ uid: String) { did.append("mic \(uid)") }
}

@MainActor final class RoomWebPressTests: XCTestCase {
    func testMicrophoneAndCameraGoTheRoomsOwnWay() {
        let engine = Presses()
        XCTAssertEqual(RoomWebPress.perform(.pickMic("usb"), on: engine), .done)
        XCTAssertEqual(RoomWebPress.perform(.setCamera("a", false), on: engine), .done)
        XCTAssertEqual(RoomWebPress.perform(.setCamera("b", true), on: engine), .done)
        XCTAssertEqual(RoomWebPress.perform(.toggleCamera("b"), on: engine), .done)
        XCTAssertEqual(engine.did, ["mic usb", "camera false", "camera true", "use b", "camera false"])
    }

    func testWhatOnlyTheSavedSettingsHoldIsRefusedAndTheRestGoesOn() {
        let engine = Presses()
        for command in [CoHostRules.Command.setMacSound(true), .toggleProjector, .setProjector(true), .removeSlide("s")] {
            XCTAssertEqual(RoomWebPress.perform(command, on: engine), .refused(RoomWebPress.onTheMac))
        }
        XCTAssertEqual(RoomWebPress.perform(.record, on: engine), .notMine)
        XCTAssertEqual(engine.did, [])
    }

    /// Only a room's saved recording says so; every other save is as it was.
    func testOnlyARoomsRecordingIsMarked() throws {
        func body(_ room: Bool) throws -> [String: Any] {
            let data = try XCTUnwrap(SessionLibraryRules.endBody(key: "k", title: "T", started: Date(timeIntervalSince1970: 1),
                                                                 ended: Date(timeIntervalSince1970: 2), mode: .record, roomRecording: room))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        XCTAssertEqual(try body(true)["roomRecording"] as? Bool, true)
        XCTAssertNil(try body(false)["roomRecording"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(SessionMetadata()), as: UTF8.self).contains("roomRecording"))
    }
}

/// What goes up for a room's own link.
final class RoomWebOwnLinkTests: XCTestCase {
    private func body(_ effects: [RoomWebMachine.Effect]) -> [String: Any]? {
        for case .send(_, let data, _) in effects { return try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
        return nil
    }

    func testTheCallGoesOnlyWhileThereIsOneToJoin() {
        var machine = RoomWebMachine(newID: { "one" })
        var facts = RoomWebFacts(account: "t", opening: 1)
        XCTAssertNil(body(machine.step(facts, now: 1))?["join"])
        facts.join = "https://zoom.us/j/1?pwd=x"
        XCTAssertEqual(body(machine.step(facts, now: 3))?["join"] as? String, facts.join)
        facts.join = nil
        XCTAssertNil(body(machine.step(facts, now: 5))?["join"])
    }

    func testWebControlOffStillServesTheLinkAndNothingElse() {
        var machine = RoomWebMachine(newID: { UUID().uuidString })
        var facts = RoomWebFacts(account: "t", opening: 1, allowed: false)
        XCTAssertTrue(machine.step(facts, now: 1).isEmpty)
        facts.linkOnly = true
        facts.session = "row"
        let sent = body(machine.step(facts, now: 3))
        XCTAssertEqual(sent?["linkOnly"] as? Bool, true)
        XCTAssertEqual(sent?["session"] as? String, "")
        let answered = machine.answered(1, .ok(control: true, closed: false, superseded: false, badSession: false), now: 4)
        XCTAssertTrue(answered.isEmpty, "never connects")
        // Switched back on: a new id, told in full.
        facts.allowed = true
        let back = machine.step(facts, now: 6)
        XCTAssertNil(body(back)?["linkOnly"])
    }
}
