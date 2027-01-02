import XCTest

@MainActor
final class LabAdminModelTests: XCTestCase {
    private func at(_ m: Int, _ d: Int, _ h: Int = 0) -> Double { LabAdminSample.at(m, d, h) }

    private func yes(_ model: LabAdminModel, file: StaticString = #filePath, line: UInt = #line) async -> String? {
        guard case .question(let q) = model.sheet else { XCTFail("nothing is asked", file: file, line: line); return nil }
        return await q.run()
    }

    func testCallsAndBodies() async {
        let stub = LabAdminStub()
        let client = stub.client
        _ = await client.approve("p1", request: "q1", laptops: ["l1"], days: [LabSlot(starts: 1000, ends: 2000)])
        _ = await client.decline("p1", request: "q1")
        _ = await client.cancelBooking("p1", request: "r", booking: "b")
        _ = await client.care("p1", "l1", verb: "lock")
        _ = await client.cancelCare("p1", "l1", id: "c")
        _ = await client.freeUp("p1", "l1")
        _ = await client.removeLaptop("p1", "l1")
        _ = await client.changePerson("p1", email: "lin+a@example.com", role: "host")
        _ = await client.removePerson("p1", email: "lin@example.com")
        _ = await client.history("p1", before: 5)
        _ = await client.calendar("p1", from: 7)
        _ = await client.schedule("p1", email: "sam@example.com", laptops: ["l1"], days: [LabSlot(starts: 1000, ends: 2000)], about: "")
        _ = await client.give("p1", request: "r", to: "sam@example.com")
        _ = await client.updateAll("p1")
        let calls = stub.calls
        XCTAssertEqual(calls.map { "\($0.method) \($0.path)" }, [
            "POST /p1/requests/q1/approve", "POST /p1/requests/q1/decline", "DELETE /p1/requests/r", "POST /p1/laptops/l1/care",
            "DELETE /p1/laptops/l1/care/c", "POST /p1/laptops/l1/free", "DELETE /p1/laptops/l1", "PATCH /p1/people/lin%2Ba%40example.com",
            "DELETE /p1/people/lin%40example.com", "GET /p1/history?before=5", "GET /p1/calendar?from=7", "POST /p1/schedule",
            "POST /p1/requests/r/give", "POST /p1/care/update-all",
        ])
        XCTAssertTrue(calls[0].body.contains("\"starts\":1000") && calls[0].body.contains("\"tz\""))
        // Every DELETE says the zone: the cancellation mails write their times in it.
        XCTAssertTrue(calls[2].body.contains(#""booking":"b""#))
        XCTAssertTrue(calls.filter { $0.method == "DELETE" }.allSatisfy { $0.body.contains("\"tz\"") })
        XCTAssertEqual(calls[3].body, #"{"verb":"lock"}"#)
        XCTAssertEqual(calls[7].body, #"{"role":"host"}"#)
        XCTAssertFalse(calls[11].body.contains("about"))
    }

    func testEveryTabReads() async {
        var count = -1
        let model = LabAdminSample.model(LabAdminSample.stub(), events: LabAdminEvents(requestCount: { count = $0 }))
        for tab in LabAdminTab.allCases {
            await model.load(tab)
            XCTAssertEqual(model.read(tab), .ready, tab.rawValue)
        }
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.request?.request, "q1")
        XCTAssertEqual(model.requestWeek.count, 3)
        XCTAssertEqual(model.bookings.count, 14)
        XCTAssertEqual(model.updateCount, 2)
        XCTAssertEqual(model.people.count, 6)
        XCTAssertNotNil(model.historyNext)
        await model.open(laptop: "l5")
        XCTAssertEqual(model.laptopPage?.laptop.name, "Lab-05")
        XCTAssertEqual(model.pace, 0)
    }

    func testNotAnAdminAnyMore() async {
        var gone = false
        let stub = LabAdminStub()
        let model = LabAdminSample.model(stub, events: LabAdminEvents(gone: { gone = true }))
        await model.load(.requests)
        XCTAssertTrue(gone)
        XCTAssertEqual(model.read(.requests), .failed("This lab was deleted, or you are no longer one of its admins."))
    }

    func testAFailedReadKeepsWhatIsShown() async {
        let stub = LabAdminSample.stub()
        let model = LabAdminSample.model(stub)
        await model.load(.people)
        stub.answer("GET /p1/people", 503, "{}")
        await model.load(.people)
        XCTAssertEqual(model.read(.people), .ready)
        XCTAssertEqual(model.people.count, 6)
        XCTAssertEqual(model.toast?.words, "Greenroom Lab is not ready. Try again in a moment.")
    }

    func testDeclineAsksFirstAndAlreadyAnswered() async {
        let stub = LabAdminSample.stub()
        let model = LabAdminSample.model(stub)
        await model.load(.requests)
        model.askDecline(model.requests[0])
        XCTAssertFalse(stub.calls.contains { $0.path.hasSuffix("/decline") }, "nothing is sent before the yes")
        let said = await yes(model)
        XCTAssertNil(said)
        XCTAssertEqual(model.notice, "Someone else already answered this request, or it was cancelled.")
    }

    func testRemovingAsksFirstInTheWebsWords() async {
        let stub = LabAdminSample.stub()
        let model = LabAdminSample.model(stub)
        await model.load(.people)
        model.askRemove(model.people[3])
        guard case .question(let q) = model.sheet else { return XCTFail() }
        XCTAssertEqual(q.ask.words, "Meera loses access at once, also in a running session. Their bookings are cancelled.")
        XCTAssertFalse(stub.calls.contains { $0.method == "DELETE" })
        model.askRemoveLaptop("l1", name: "Lab-01")
        guard case .question(let l) = model.sheet else { return XCTFail() }
        XCTAssertEqual(l.ask.words, "It leaves Northside Lab and its bookings are cancelled. To use it again you add it with a new code.")
        XCTAssertFalse(stub.calls.contains { $0.method == "DELETE" })
    }

    func testResetAsksAndLockDoesNot() async {
        let stub = LabAdminSample.stub()
        stub.answer("POST /p1/laptops/l5/care", 200, #"{"id":"c","state":"waiting"}"#)
        let model = LabAdminSample.model(stub)
        await model.open(laptop: "l5")
        await model.care("reset", laptop: "l5", name: "Lab-05")
        XCTAssertFalse(stub.calls.contains { $0.path.hasSuffix("/care") })
        XCTAssertNotNil(model.sheet)
        model.sheet = nil
        await model.care("lock", laptop: "l5", name: "Lab-05")
        XCTAssertTrue(stub.calls.contains { $0.path.hasSuffix("/care") })
        XCTAssertEqual(model.toast?.words, "Asked Lab-05 for a lock.")
    }

    func testTakenScheduleSaysWhich() async {
        let stub = LabAdminSample.stub()
        stub.answer("POST /p1/schedule", 409, LabAdminSample.json(["error": "Some of those times are taken.", "code": "taken",
            "taken": [["laptop": "l2", "starts": at(1, 4, 14), "ends": at(1, 4, 17),
                       "held": ["name": "Ravi", "email": "ravi@example.com", "starts": at(1, 4, 15), "ends": at(1, 4, 16)]]]]))
        let model = LabAdminSample.model(stub)
        await model.load(.calendar)
        let said = await model.schedule(email: "divya@example.com", laptops: ["l2"], days: [LabSlot(starts: at(1, 4, 14), ends: at(1, 4, 17))], about: "")
        XCTAssertEqual(said, "Nothing was scheduled. Ravi has Lab-02 on Mon 4 Jan, 3:00\u{00A0}PM to 4:00\u{00A0}PM. Change the laptops, days or hours.")
        let bad = await model.schedule(email: "nobody", laptops: ["l2"], days: [], about: "")
        XCTAssertEqual(bad, "Type one email address.")
    }

    func testGivingABookingThatIsGone() async {
        let stub = LabAdminSample.stub()
        stub.answer("POST /p1/requests/r10/give", 404, #"{"error":"not found"}"#)
        let model = LabAdminSample.model(stub)
        await model.load(.calendar)
        guard let booking = model.bookings.first(where: { $0.booking == "b10" }) else { return XCTFail("no booking") }
        XCTAssertEqual(booking.whole?.laptops, ["l2"])
        let said = await model.give(booking, to: "lin@example.com")
        XCTAssertNil(said)
        XCTAssertEqual(model.toast?.words, "That booking had already ended, or was cancelled or given on.")
    }

    func testChangingABooking() async {
        let stub = LabAdminSample.stub()
        stub.answer("POST /p1/requests/r10/change", 200, #"{"request":"r10","email":"ravi@example.com","name":"Ravi","rows":[],"mail":"sent"}"#)
        let model = LabAdminSample.model(stub)
        await model.load(.calendar)
        guard let booking = model.bookings.first(where: { $0.booking == "b10" }), let days = booking.whole?.days else { return XCTFail("no booking") }
        let said = await model.change(booking, laptops: ["l2", "l3"], days: days, about: "")
        XCTAssertNil(said)
        XCTAssertEqual(model.toast?.words, "Changed. Ravi gets an email.")
        let sent = stub.calls.first { $0.path == "/p1/requests/r10/change" }?.body ?? ""
        XCTAssertTrue(sent.contains(#""about":"""#), "an emptied What for is sent, so it clears")
        XCTAssertTrue(sent.contains(#""laptops":["l2","l3"]"#))

        stub.answer("POST /p1/requests/r10/change", 409, LabAdminSample.json(["code": "taken", "error": "Taken.",
            "taken": [["laptop": "l3", "starts": at(1, 1, 10), "ends": at(1, 1, 12)]]]))
        let refused = await model.change(booking, laptops: ["l3"], days: days, about: "")
        XCTAssertEqual(refused, "Nothing was changed. Lab-03 is taken on Fri 1 Jan, 10:00\u{00A0}AM to 12:00\u{00A0}PM. Change the laptops, days or hours.")
        XCTAssertEqual(model.taken.map(\.laptop), ["l3"])
    }

    func testDeletingNeedsTheName() async {
        var gone = false
        let stub = LabAdminSample.stub()
        stub.answer("DELETE /p1", 200, #"{"ok":true}"#)
        let model = LabAdminSample.model(stub, events: LabAdminEvents(gone: { gone = true }))
        let said = await model.deleteLab(typed: "Northside")
        XCTAssertEqual(said, "That is not the lab’s name.")
        XCTAssertFalse(gone)
        let done = await model.deleteLab(typed: "Northside Lab")
        XCTAssertNil(done)
        XCTAssertTrue(gone)
    }

    func testTheOwnerIsNotOfferedLeaving() {
        let model = LabAdminSample.model(LabAdminStub())
        model.askLeave()
        XCTAssertNil(model.sheet)
        let admin = LabAdminSample.model(LabAdminStub(), role: .admin)
        admin.askLeave()
        XCTAssertNotNil(admin.sheet)
    }

    func testAddingALaptop() async {
        let stub = LabAdminSample.stub()
        stub.answer("POST /p1/laptops/claim", 200, #"{"state":"claimed","join":"j","name":"Lins-PC","kind":"ThinkPad","os":"Windows 11","expires":1}"#)
        let model = LabAdminSample.model(stub)
        let flow = LabAdminAddFlow(model: model)
        flow.digits = "4829"
        await flow.claim()
        XCTAssertEqual(flow.said, "Type all six digits.")
        flow.digits = "482913"
        await flow.claim()
        XCTAssertEqual(flow.stage, .waiting(name: "Lins-PC", join: "j"))
        stub.answer("GET /p1/laptops", 200, #"{"laptops":[{"laptop":"l9","join":"j","name":"Lins-PC","online":true,"state":"free"}],"joining":[]}"#)
        await flow.check()
        XCTAssertEqual(flow.stage, .added(laptop: "l9", name: "Lins-PC"))
    }
}
