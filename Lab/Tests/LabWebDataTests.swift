//
//  LabWebDataTests.swift
//
//  A website test's data from the wire to the files (docs/specs/lab.md R52): the messages, the link, the time of the
//  take with pauses, what is carried into a take, the files through a crash at each stage and a full disk, many events,
//  and the check of clicks against the pointer log.
//
import XCTest

final class LabWebDataTests: XCTestCase {
    private var dir: URL!
    private var take: URL!
    private let log = LabWebLog()
    private let clock = LabTakeClock()
    /// Host time the take began.
    private var start = 0.0

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("LabWebDataTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        take = LabTakeFiles.takeURL(name: "Take 1", in: dir)
        start = LabTakeClock.hostNow() - 100
        log.testStarted(device: "d1", testID: "w1", url: "https://example.com/")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func begin() {
        clock.begin(at: start)
        log.begin(take: take, clock: clock, folders: ["d1": "Lab-01"])
    }

    private func send(_ kind: String, at seconds: Double, t: Int? = nil, visit: String = "v1", test: String = "w1",
                      answered: Double? = nil, _ change: (inout LabWebEvent) -> Void = { _ in }) {
        var e = LabWebEvent(t: t ?? Int(seconds * 1_000_000) + 7, visit: visit, kind: kind)
        change(&e)
        log.event(testID: test, e, host: start + seconds, answeredHost: answered.map { start + $0 }, device: "d1")
    }

    private func app(_ name: String, at seconds: Double, kind: String = "app") {
        log.activity(LabActivityEvent(t: Int(seconds * 1_000_000), kind: kind, app: name), host: start + seconds, device: "d1")
    }

    private func web() throws -> LabWebFile { try XCTUnwrap(LabWebStore.load(device: "Lab-01", for: take)) }
    private func activity() throws -> LabActivityFile { try XCTUnwrap(LabWebStore.loadActivity(device: "Lab-01", for: take)) }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private var final: URL { LabTakeFiles.webURL(device: "Lab-01", for: take) }
    private var live: URL { LabTakeFiles.webURL(device: "Lab-01", for: take, live: true) }

    // MARK: Wire

    func testWhatTheHostSays() throws {
        func object(_ text: String) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
        }
        XCTAssertEqual(try object(LabWire.webOpen(testID: "w1", url: "https://example.com/", salt: "5f0c")),
                       ["type": "web.open", "test_id": "w1", "url": "https://example.com/", "salt": "5f0c"] as NSDictionary)
        XCTAssertEqual(try object(LabWire.webClose(testID: "w1")), ["type": "web.close", "test_id": "w1"] as NSDictionary)
    }

    func testWhatTheAgentSays() throws {
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"web.state","test_id":"w1","state":"failed","reason":"No Chrome."}"#),
                       .webState(testID: "w1", state: "failed", reason: "No Chrome."))
        let click = #"{"type":"web.event","test_id":"w1","e":{"t":48999000,"visit":"v3","tab":"t1","kind":"click","at":[0.5,0.25],"xy":[10,900],"button":"left","n":1,"active":true,"rect":[0,880,120,40],"el":{"key":"k1","tag":"a","name":"Buy","path":["a1"]},"new_field":{"x":1}}}"#
        guard case let .webEvent(id, e)? = LabAgentMessage.parse(click) else { return XCTFail("web.event") }
        XCTAssertEqual(id, "w1")
        XCTAssertEqual([e.t, e.n ?? 0], [48_999_000, 1])
        XCTAssertEqual(e.xy, [10, 900]); XCTAssertEqual(e.el?.name, "Buy"); XCTAssertEqual(e.active, true)
        let act = #"{"type":"activity.event","t":49000000,"kind":"element","app":"Notes","id":"com.apple.Notes","role":"button","name":"New Note","ctx":"","box":[0.1,0.2,0.05,0.03],"click":[0.12,0.21],"active":true}"#
        guard case let .activity(a)? = LabAgentMessage.parse(act) else { return XCTFail("activity.event") }
        XCTAssertEqual(a.click, [0.12, 0.21]); XCTAssertEqual(a.id, "com.apple.Notes")
    }

    func testAnUnknownKindOrAnOddFieldNeverBreaksAnything() {
        guard case let .webEvent(_, e)? = LabAgentMessage.parse(#"{"type":"web.event","test_id":"w","e":{"t":1.6,"kind":"newthing","to":[1,2],"els":[{"rect":[1,2,3,4],"el":{"key":"a","tag":"a"}},{"junk":1}]}}"#)
        else { return XCTFail() }
        XCTAssertEqual(e.kind, "newthing"); XCTAssertEqual(e.t, 2); XCTAssertNil(e.to); XCTAssertEqual(e.els?.count, 1); XCTAssertEqual(e.visit, "")
        XCTAssertNil(LabAgentMessage.parse(#"{"type":"web.event","test_id":"w","e":{"kind":"click"}}"#), "no time")
    }

    func testAPathMayBeOneStringAndAPageMayBeMissing() {
        let text = #"{"type":"web.event","test_id":"w1","e":{"t":1,"visit":"v1","kind":"layout","el":{"key":"a","tag":"a","path":"main>a2"},"box":{"key":"b","tag":"div","path":["main1"]},"els":[{"rect":[0,0,1,1],"el":{"key":"c","tag":"a","path":"nav>a1"}}]}}"#
        guard case let .webEvent(_, e)? = LabAgentMessage.parse(text) else { return XCTFail("web.event") }
        XCTAssertEqual(e.el?.path, ["main>a2"]); XCTAssertEqual(e.box?.path, ["main1"]); XCTAssertEqual(e.els?.first?.el.path, ["nav>a1"])
        guard case let .webEvent(_, visit)? = LabAgentMessage.parse(#"{"type":"web.event","test_id":"w1","e":{"t":1,"visit":"v2","kind":"visit.start","url":"https://example.com/a","title":""}}"#) else { return XCTFail("visit.start") }
        XCTAssertEqual(visit.title, ""); XCTAssertNil(visit.page)
    }

    func testAnAgentThatDoesNotListThemHasNeitherCapability() {
        let old = LabCapabilities(["preview", "pointer"])
        XCTAssertFalse(old.names.contains(LabWebCapability.web))
        XCTAssertTrue(LabCapabilities(["web", "activity"]).names.contains(LabWebCapability.web))
    }

    // MARK: The link

    func testTheLink() {
        XCTAssertEqual(LabWebLink.check("  example.com/a?b=1 "), .ok("https://example.com/a?b=1"))
        XCTAssertEqual(LabWebLink.check("HTTP://Example.com"), .ok("http://Example.com"))
        XCTAssertEqual(LabWebLink.check("localhost:3000/x"), .ok("https://localhost:3000/x"))
        XCTAssertEqual(LabWebLink.check("example.com:8080"), .ok("https://example.com:8080"))
        XCTAssertEqual(LabWebLink.check("example.com/?next=https://x.org"), .ok("https://example.com/?next=https://x.org"))
        for bad in ["", "  ", "two words", "ftp://example.com", "file:///etc/passwd", "javascript:alert(1)", "mailto:a@b.com",
                    "chrome://settings", "https://", "https://user:pw@example.com",
                    "https://example.com\\@x.org", "example.com/" + String(repeating: "a", count: 2000)] {
            XCTAssertNil(LabWebLink.check(bad).url, bad)
            XCTAssertNotNil(LabWebLink.check(bad).reason, bad)
        }
    }

    func testWhichAddressesASessionMayOpen() {
        XCTAssertTrue(LabLaptopsRules.websiteOK("  "))
        XCTAssertTrue(LabLaptopsRules.websiteOK("example.com/a"))
        XCTAssertFalse(LabLaptopsRules.websiteOK("ftp://example.com"))
        XCTAssertFalse(LabLaptopsRules.websiteOK("example.com/" + String(repeating: "a", count: 500)))
    }

    func testTheStartStepChoosesTheAskedLaptopElseAllThatCanBe() {
        let usable = (1...12).map { "d\($0)" }
        XCTAssertEqual(LabLaptopsRules.initialChosen(usable: usable, asked: "d3"), ["d3"])
        XCTAssertEqual(LabLaptopsRules.initialChosen(usable: usable, asked: "busy"), Array(usable.prefix(10)))
        XCTAssertEqual(LabLaptopsRules.initialChosen(usable: ["d1", "d2"], asked: nil), ["d1", "d2"])
        XCTAssertEqual(LabLaptopsRules.initialChosen(usable: [], asked: "d1"), [])
    }

    // MARK: Time

    func testTimesAreTheTakesWithPausesRemovedAndOfNamesTheClick() async throws {
        begin()
        send("visit.start", at: 1)
        send("click", at: 2, t: 2_000_000)
        clock.pause(at: start + 3)
        send("click", at: 4, t: 4_000_000)          // in the pause
        app("Mail", at: 4, kind: "element")
        log.flush()   // what came in the pause is read in the pause
        clock.resume(at: start + 13)
        send("answer", at: 14, answered: 2) { $0.of = 2_000_000 }
        send("answer", at: 14.5, answered: 4) { $0.of = 4_000_000 }      // answers a click the log does not have
        send("click", at: 15, t: 15_000_000)
        send("answer", at: 15.2, answered: 15.0004) { $0.of = 15_000_000; $0.ms = 200 }
        _ = await log.finish()
        let events = try web().events
        XCTAssertEqual(events.map(\.kind), ["visit.start", "click", "answer", "click", "answer"])
        XCTAssertEqual(events.map(\.t), [1000, 2000, 4000, 5000, 5200])
        XCTAssertEqual(events.compactMap(\.of), [2000, 5000])
        XCTAssertEqual(events.last?.ms, 200)
        XCTAssertNil(LabWebStore.loadActivity(device: "Lab-01", for: take), "an element made during the pause is not kept")
        XCTAssertEqual(try web().url, "https://example.com/")
    }

    func testATakeDoesNotBeginBlind() async throws {
        send("visit.start", at: -30) { $0.url = "https://example.com/"; $0.via = "open" }
        send("visit.end", at: -20) { $0.how = "link" }
        send("visit.start", at: -20, visit: "v2") { $0.url = "https://example.com/b" }
        send("view", at: -19, visit: "v2") { $0.rect = [0, 0, 100, 100] }
        send("view", at: -10, visit: "v2") { $0.rect = [0, 50, 100, 100] }
        send("layout", at: -9, visit: "v2") { $0.els = [LabWebBox(el: LabWebElement(key: "a", tag: "a"), rect: [0, 0, 1, 1])] }
        send("click", at: -5, visit: "v2")
        app("Safari", at: -40); app("Google Chrome", at: -31)
        begin()
        send("answer", at: 1, visit: "v2", answered: -5) { $0.of = 1 }
        _ = await log.finish()
        let events = try web().events
        XCTAssertEqual(events.map(\.kind), ["visit.start", "view", "layout"])
        XCTAssertEqual(events.map(\.t), [0, 0, 0])
        XCTAssertEqual(events.map(\.visit), ["v2", "v2", "v2"])
        XCTAssertEqual(events[1].rect, [0, 50, 100, 100], "the last view")
        XCTAssertEqual(try activity().events.map(\.app), ["Google Chrome"])
        XCTAssertEqual(try activity().events.map(\.t), [0])
    }

    func testAPageReachedDuringAPauseIsWrittenWhenTheTakeGoesOn() async throws {
        send("visit.start", at: -1)
        begin()
        clock.pause(at: start + 5)
        send("visit.end", at: 6) { $0.how = "link" }
        send("visit.start", at: 6, visit: "v2") { $0.url = "https://example.com/b" }
        send("view", at: 7, visit: "v2") { $0.rect = [0, 0, 1, 1] }
        app("Mail", at: 8)
        log.flush()   // what came in the pause is read in the pause
        clock.resume(at: start + 20)
        log.resumed()
        _ = await log.finish()
        let events = try web().events
        XCTAssertEqual(events.map { "\($0.kind) \($0.visit)" }, ["visit.start v1", "visit.end v1", "visit.start v2", "view v2"])
        XCTAssertEqual(try activity().events.map(\.app), ["Mail"])
    }

    func testEventsAfterStopAndFromAnEarlierTestAreLeftOut() async throws {
        begin()
        send("visit.start", at: 1)
        send("click", at: 2, test: "w0")
        log.stop(at: start + 3)
        send("click", at: 2.5)
        send("click", at: 4)
        _ = await log.finish()
        XCTAssertEqual(try web().events.map(\.t), [1000, 2500])
    }

    func testASecondTestsIdsAreToldApart() async throws {
        begin()
        send("visit.start", at: 1)
        log.testEnded(device: "d1")
        log.testStarted(device: "d1", testID: "w2", url: "https://other.example/")
        send("visit.start", at: 2, test: "w2")
        _ = await log.finish()
        XCTAssertEqual(try web().events.map(\.visit), ["v1", "o2-v1"])
        XCTAssertEqual(try web().url, "https://example.com/", "the first link given")
    }

    func testAClosedPageStillSaysItEndedAndIsNotCarriedIntoTheNextTake() async throws {
        send("visit.start", at: -2)
        begin()
        log.testEnded(device: "d1")
        send("visit.end", at: 1) { $0.how = "ended" }
        _ = await log.finish()
        XCTAssertEqual(try web().events.map(\.kind), ["visit.start", "visit.end"])

        take = LabTakeFiles.takeURL(name: "Take 2", in: dir)
        begin()
        _ = await log.finish()
        XCTAssertNil(LabWebStore.load(device: "Lab-01", for: take))
    }

    func testTheTestBeforeSaysItEndedAfterTheNextOneStarted() async throws {
        begin()
        send("visit.start", at: 1)
        log.testStarted(device: "d1", testID: "w2", url: "https://other.example/")
        send("visit.end", at: 2)
        send("visit.start", at: 3, test: "w2")
        _ = await log.finish()
        XCTAssertEqual(try web().events.map { "\($0.kind) \($0.visit)" }, ["visit.start v1", "visit.end v1", "visit.start o2-v1"])
    }

    // MARK: The files

    func testTheFinalFileReadsAsTheSharedTypeAndTheLiveOneGoes() async throws {
        begin()
        send("visit.start", at: 1) { $0.title = "A \"quoted\"\nnewline" }
        app("Safari", at: 2)
        _ = await log.finish()
        XCTAssertFalse(exists(live))
        XCTAssertFalse(exists(LabTakeFiles.activityURL(device: "Lab-01", for: take, live: true)))
        let plain = try JSONDecoder().decode(LabWebFile.self, from: Data(contentsOf: final))
        XCTAssertEqual(plain.version, 1); XCTAssertEqual(plain.url, "https://example.com/")
        XCTAssertEqual(plain.events.first?.title, "A \"quoted\"\nnewline")
        let acts = try JSONDecoder().decode(LabActivityFile.self, from: Data(contentsOf: LabTakeFiles.activityURL(device: "Lab-01", for: take)))
        XCTAssertEqual(acts.events.map(\.app), ["Safari"])
    }

    /// A crash while the take runs: a live file with a torn last line.
    func testRecoveryFinishesATornLiveFile() async throws {
        begin()
        send("visit.start", at: 1)
        app("Safari", at: 2)
        log.flush()
        let handle = try FileHandle(forWritingTo: live)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"kind":"cli"#.utf8))
        try handle.close()
        XCTAssertEqual(try web().events.map(\.kind), ["visit.start"], "read before recovery")
        try Data().write(to: dir.appendingPathComponent(LabSessionRules.sessionFileName))
        try Data().write(to: LabTakeFiles.url(.eventsLines, for: take))
        _ = await LabCrashRecovery.recover(folder: dir, log: { _ in })
        XCTAssertTrue(exists(final))
        XCTAssertFalse(exists(live))
        XCTAssertFalse(exists(LabTakeFiles.activityURL(device: "Lab-01", for: take, live: true)))
        XCTAssertEqual(try web().events.map(\.kind), ["visit.start"])
        XCTAssertEqual(try activity().events.map(\.app), ["Safari"])
    }

    /// A crash after the header only, and one between writing the final file and removing the live one.
    func testRecoveryAtTheFirstAndLastStage() async throws {
        begin()
        log.flush()
        XCTAssertTrue(LabWebStore.finish(device: "Lab-01", for: take, activity: false))
        XCTAssertEqual(try web(), LabWebFile(url: "https://example.com/", events: []))

        _ = LabWebStore.append(Data("left over\n".utf8), to: live)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(LabTakeRules.devicesToFinish("web", takeName: "Take 1", inFolderNames: names), [], "the final file is there")
        XCTAssertEqual(try web().url, "https://example.com/", "and it is the one read")
    }

    func testAFullDiskKeepsTheLiveFileAndWhatCouldNotBeWritten() async throws {
        // A folder where a file should go makes its write fail, as a full disk does.
        try FileManager.default.createDirectory(at: final.appendingPathComponent("x"), withIntermediateDirectories: true)
        begin()
        send("visit.start", at: 1)
        let problems = await log.finish()
        XCTAssertEqual(problems.count, 1)
        XCTAssertTrue(exists(live))
        XCTAssertEqual(try web().events.map(\.kind), ["visit.start"])
    }

    func testLinesThatCouldNotBeAppendedAreWrittenWhenTheDiskHasRoomAgain() async throws {
        // Nothing can be appended while a folder stands where the live file goes.
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        begin()
        send("visit.start", at: 1)
        log.flush()
        try FileManager.default.removeItem(at: live)
        send("click", at: 2)
        log.flush()
        _ = await log.finish()
        XCTAssertEqual(try web().events.map(\.kind), ["visit.start", "click"])
        XCTAssertEqual(try web().url, "https://example.com/")
    }

    func testManyEventsDoNotHoldTheCallerAndNoneIsLost() async throws {
        begin()
        let els = (0..<100).map { LabWebBox(el: LabWebElement(key: "k\($0)", tag: "a", name: "Link \($0)"), rect: [0, Double($0), 10, 10]) }
        let began = Date()
        for i in 0..<20_000 {
            if i % 100 == 0 { send("layout", at: Double(i) / 1000) { $0.els = els } }
            else { send("click", at: Double(i) / 1000) }
        }
        XCTAssertLessThan(Date().timeIntervalSince(began), 2, "handing an event over costs next to nothing")
        _ = await log.finish()
        let events = try web().events
        XCTAssertEqual(events.count, 20_000)
        XCTAssertEqual(events.last?.t, 19_999)
    }

    // MARK: The check

    private func click(_ t: Int, _ xy: [Double], visit: String = "v1") -> LabWebEvent {
        var e = LabWebEvent(t: t, visit: visit, kind: "click"); e.xy = xy; return e
    }

    func testClicksAreComparedByTimeAndPlace() {
        var view = LabWebEvent(t: 100, visit: "v1", kind: "view")
        view.rect = [0, 500, 1000, 800]; view.screen = [0.1, 0.2, 0.5, 0.4]
        let spot = LabWebCheck.place(xy: [500, 900], rect: view.rect!, screen: view.screen!)
        XCTAssertEqual(spot?.x ?? 0, 0.35, accuracy: 1e-9); XCTAssertEqual(spot?.y ?? 0, 0.4, accuracy: 1e-9)

        var start = LabWebEvent(t: 0, visit: "v1", kind: "visit.start"); start.url = "https://example.com/"
        let web = LabWebFile(url: "u", events: [start, view, click(1000, [500, 900]), click(3000, [500, 900]), click(5000, [500, 900]),
                                                click(7000, [1, 1], visit: "v9")])
        var pointer = LabPointerTrack()
        pointer.clicks = [LabPointerClick(t: 950, x: 0.351, y: 0.401, button: "left"), LabPointerClick(t: 3000, x: 0.8, y: 0.8, button: "left"),
                          LabPointerClick(t: 7000, x: 0.5, y: 0.5, button: "left"), LabPointerClick(t: 30_000, x: 0.5, y: 0.5, button: "left")]
        let r = LabWebCheck.run(web: web, activity: nil, pointer: pointer)
        XCTAssertEqual([r.webClicks, r.pointerClicks, r.agree, r.elsewhere, r.unmatched, r.unplaced], [4, 4, 1, 1, 1, 1])
        XCTAssertEqual(r.outOfOrder, 0); XCTAssertEqual(r.unstartedVisits, 1)
        XCTAssertEqual(r.gaps, [], "nothing clicked in the quiet stretch before the end")
        XCTAssertTrue(r.summary.contains("1 agree"))
    }

    func testGapsOrderAndStrayAnswersAreSeen() {
        var answer = LabWebEvent(t: 500, visit: "v1", kind: "answer"); answer.of = 42
        let web = LabWebFile(url: "u", events: [click(1000, [0, 0]), answer, click(40_000, [0, 0])])
        var pointer = LabPointerTrack()
        pointer.clicks = [LabPointerClick(t: 20_000, x: 0, y: 0, button: "left")]
        let r = LabWebCheck.run(web: web, activity: nil, pointer: pointer)
        XCTAssertEqual(r.outOfOrder, 1)
        XCTAssertEqual(r.strayAnswers, 1)
        XCTAssertEqual(r.gaps, [1000...40_000])
        XCTAssertEqual(LabWebCheck.run(web: nil, activity: nil, pointer: nil), LabWebCheck.Result())
    }
}
