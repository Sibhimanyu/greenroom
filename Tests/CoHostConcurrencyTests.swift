import XCTest

/// docs/specs/stage-cohost.md "Two people at once": the Mac's half. State targets, order, who showed what, the host's clash note.
final class CoHostConcurrencyTests: XCTestCase {
    private typealias C = CoHostConcurrency
    private typealias R = CoHostRules

    func testSetActionsDecodeWithTheirTargetAndRefuseWithoutOne() {
        XCTAssertEqual(R.decode(type: "setPaused", args: ["on": true]), .command(.setPaused(true)))
        XCTAssertEqual(R.decode(type: "setProjector", args: ["on": false]), .command(.setProjector(false)))
        XCTAssertEqual(R.decode(type: "setCamera", args: ["cameraId": "c1", "on": true]), .command(.setCamera("c1", true)))
        XCTAssertEqual(R.decode(type: "setPaused", args: [:]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "setCamera", args: ["cameraId": "c1"]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "togglePause", args: [:]), .command(.togglePause), "an older page still works")
    }

    func testStopWhenAlreadyStoppedIsAQuietSuccessThatNamesWhoDidIt() {
        let stopped = C.Facts(recording: false)
        let last = C.LastChange(change: .stopped, by: "Ravi")
        XCTAssertEqual(C.verdict(.stopRecording, facts: stopped, last: last), .alreadyDone("Already stopped by Ravi"))
        XCTAssertEqual(C.verdict(.stopRecording, facts: stopped, last: nil), .alreadyDone("Already stopped."))
        XCTAssertEqual(C.verdict(.stopRecording, facts: stopped, last: .init(change: .paused, by: "Ravi")), .alreadyDone("Already stopped."))
        XCTAssertEqual(C.verdict(.stopRecording, facts: C.Facts(recording: true), last: last), .perform, "Stop keeps its confirm: the Mac asks first")
    }

    func testPauseAndResumeAreTargets() {
        let running = C.Facts(recording: true, paused: false), paused = C.Facts(recording: true, paused: true)
        XCTAssertEqual(C.verdict(.setPaused(true), facts: running, last: nil), .perform)
        XCTAssertEqual(C.verdict(.setPaused(true), facts: paused, last: .init(change: .paused, by: "Meera")), .alreadyDone("Already paused by Meera"))
        XCTAssertEqual(C.verdict(.setPaused(false), facts: paused, last: nil), .perform)
        XCTAssertEqual(C.verdict(.setPaused(false), facts: running, last: nil), .alreadyDone("Already recording."))
        XCTAssertEqual(C.verdict(.setPaused(true), facts: C.Facts(), last: nil), .refuse(C.notRecording))
        XCTAssertEqual(C.verdict(.record, facts: running, last: nil), .alreadyDone("Already recording."))
        XCTAssertEqual(C.verdict(.record, facts: C.Facts(), last: nil), .perform)
        XCTAssertEqual(C.verdict(.pickLayout("x"), facts: running, last: nil), .perform)
    }

    func testWhatChangedIsRememberedOnlyWhenSomethingChanged() {
        XCTAssertEqual(C.change(of: .record, facts: C.Facts()), .started)
        XCTAssertEqual(C.change(of: .setPaused(true), facts: C.Facts(recording: true)), .paused)
        XCTAssertEqual(C.change(of: .togglePause, facts: C.Facts(recording: true, paused: true)), .resumed)
        XCTAssertEqual(C.change(of: .stopRecording, facts: C.Facts(recording: true)), .stopped, "the crew page already confirmed by holding")
        XCTAssertEqual(C.change(of: .stopRecording, facts: C.Facts(recording: true, endAskOpen: true)), .stopped)
    }

    func testAnActionThatArrivesAfterANewerOneOnTheSameControlIsOvertaken() {
        var applied: [String: Int] = [:]
        applied = C.marking(C.target(of: .setPaused(false)), seq: 12, in: applied)
        XCTAssertTrue(C.overtaken(target: C.target(of: .stopRecording), seq: 11, applied: applied), "same control: record")
        XCTAssertFalse(C.overtaken(target: C.target(of: .stopRecording), seq: 13, applied: applied))
        XCTAssertFalse(C.overtaken(target: C.target(of: .setProjector(true)), seq: 3, applied: applied), "another control is not in the way")
        XCTAssertFalse(C.overtaken(target: nil, seq: 1, applied: applied))
        XCTAssertEqual(C.marking("record", seq: 5, in: applied)["record"], 12, "the number only goes up")
        XCTAssertEqual(C.target(of: .setCamera("a", true)), "camera:a")
        XCTAssertNotEqual(C.target(of: .setCamera("a", true)), C.target(of: .setCamera("b", true)))
    }

    func testSwitchesAlreadyWhereTheyShouldBeNeedNoPress() {
        var i = R.Input()
        i.showJoinCard = true; i.macSound = true
        i.cameras = [StageConsoleRules.CameraTile(id: "c1", name: "Cam", symbol: "camera", on: true)]
        let s = R.snapshot(i, clock: nil, nowMs: 1, thumbs: [:])
        XCTAssertTrue(C.alreadyThere(.setJoinCard(true), snapshot: s))
        XCTAssertFalse(C.alreadyThere(.setJoinCard(false), snapshot: s))
        XCTAssertTrue(C.alreadyThere(.setCamera("c1", true), snapshot: s))
        XCTAssertFalse(C.alreadyThere(.setCamera("c1", false), snapshot: s))
        XCTAssertFalse(C.alreadyThere(.setCamera("nope", true), snapshot: s))
        XCTAssertTrue(C.alreadyThere(.setMacSound(true), snapshot: s))
    }

    func testSlotNudgeDecodesAndSaysWhoShowedWhat() {
        let event = #"{"seq":0,"type":"slot","data":{"question":{"value":"1001","by":{"id":"a","name":"Meera S","role":"moderator"},"at":1766030400000},"joinCard":{"value":true,"by":{"id":"b","name":"Arjun","role":"operator"},"at":1766030460000},"activity":[{"kind":"question.show","by":{"id":"a","name":"Meera S","role":"moderator"},"at":1766030400000}]},"at":5}"#
        guard let e = R.decodeHostEvent(Data(event.utf8)), case .slot(let info) = e.payload else { return XCTFail("slot expected") }
        XCTAssertEqual(info.questionID, "1001")
        XCTAssertEqual(info.activity.count, 1)
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(C.shownByLine(info, shownID: "1001", timeZone: utc), "Shown by Meera S \u{00B7} 4:00")
        XCTAssertNil(C.shownByLine(info, shownID: "9", timeZone: utc), "not the question on screen")
        XCTAssertNil(C.shownByLine(info, shownID: nil, timeZone: utc))
        XCTAssertEqual(C.joinCardLine(info, isOn: true, timeZone: utc), "Shown by Arjun \u{00B7} 4:01")
        XCTAssertNil(C.joinCardLine(info, isOn: false, timeZone: utc))
        var host = info; host.questionBy = C.Who(id: "host", name: "Host", role: "host")
        XCTAssertNil(C.shownByLine(host, shownID: "1001", timeZone: utc), "the host knows their own presses")
    }

    func testTheHostsShowCarriesWhatItSawAndForcesOnTheSecondPress() {
        XCTAssertEqual(C.showBody(id: "7", onScreen: nil, force: false) as NSDictionary, ["action": "show", "questionId": "7", "expect": "none"] as NSDictionary)
        XCTAssertEqual(C.showBody(id: "7", onScreen: "5", force: false)["expect"] as? String, "5")
        let forced = C.showBody(id: "7", onScreen: "5", force: true)
        XCTAssertEqual(forced["force"] as? Bool, true)
        XCTAssertNil(forced["expect"])
        let body = Data(#"{"error":"x","conflict":true,"kind":"slot","current":{"id":"5","by":{"id":"a","name":"Meera S","role":"moderator"},"at":1}}"#.utf8)
        XCTAssertEqual(C.clash(status: 409, body: body)?.text, "Meera just showed another question. Press Show again to put yours up.")
        XCTAssertEqual(C.clash(status: 409, body: body)?.currentID, "5")
        XCTAssertNil(C.clash(status: 200, body: body))
        let cleared = Data(#"{"conflict":true,"kind":"slot","current":{"id":null,"by":{"id":"host","name":"Host","role":"host"},"at":0}}"#.utf8)
        XCTAssertEqual(C.clash(status: 409, body: cleared)?.text, "The host just cleared the screen. Press Show again to put yours up.")
        XCTAssertNil(C.clash(status: 409, body: Data(#"{"conflict":true,"kind":"edit"}"#.utf8)))
    }

    func testActionsCarryTheirServiceNumber() {
        let e = R.decodeHostEvent(Data(#"{"seq":42,"type":"action","data":{"id":"a1","rev":3,"type":"setPaused","on":true,"from":{"id":"x","name":"Ravi"}},"at":9}"#.utf8))
        guard case .action(let inc)? = e?.payload else { return XCTFail("action expected") }
        XCTAssertEqual(inc.seq, 42)
        XCTAssertEqual(inc.decoded, .command(.setPaused(true)))
    }
}
