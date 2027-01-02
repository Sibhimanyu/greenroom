//
//  LabWaitingUploadsTests.swift
//
//  Removing a laptop and deleting a lab say how many recordings are still waiting to be uploaded
//  (docs/specs/lab-merge.md M3). A server that sends no count is a server with none.
//
import XCTest

@MainActor
final class LabWaitingUploadsTests: XCTestCase {
    private let key = LabServerKeys.waitingRecordings

    private func removalWords(_ count: Int?) async -> String {
        let stub = LabAdminSample.stub()
        var list = LabAdminSample.laptops
        var rows = list["laptops"] as! [[String: Any]]
        if let count { rows[0][key] = count }
        list["laptops"] = rows
        stub.answer("GET /p1/laptops", 200, LabAdminSample.json(list))
        let model = LabAdminSample.model(stub)
        await model.load(.laptops)
        model.askRemoveLaptop("l1", name: "Lab-01")
        guard case .question(let q) = model.sheet else { XCTFail(); return "" }
        return q.ask.words
    }

    func testRemovingALaptopSaysWhatStaysOnIt() async {
        let plain = "It leaves Northside Lab and its bookings are cancelled. To use it again you add it with a new code."
        var words = await removalWords(nil)
        XCTAssertEqual(words, plain)
        words = await removalWords(0)
        XCTAssertEqual(words, plain)
        words = await removalWords(1)
        XCTAssertEqual(words, "1 recording on it is still waiting to be uploaded. It stays on that laptop. " + plain)
        words = await removalWords(3)
        XCTAssertEqual(words, "3 recordings on it are still waiting to be uploaded. They stay on that laptop. " + plain)
    }

    func testDeletingALabSaysWhatStaysOnItsLaptops() async throws {
        let stub = LabAdminSample.stub()
        stub.answer("GET ", 200, LabAdminSample.json(["me": ["email": "priya@example.com", "name": "Priya"], "labs": [["place": "p1", "name": "Northside Lab", "role": "owner", "offered": "none",
                                                               "until": 0, "laptops": [Any](), key: 2]],
                                                     "offers": [Any]()]))
        let model = LabAdminSample.model(stub)
        await model.askDeleteLab()
        guard case .deleteLab = model.sheet else { return XCTFail("no sheet") }
        XCTAssertEqual(model.deleteLabWords, "2 recordings on its laptops are still waiting to be uploaded. They stay on those laptops. "
            + "Its laptops are unlinked and its bookings cancelled. Recordings stay with their hosts. Type Northside Lab to delete it.")
    }

    func testADeletedLabWithNoCountSaysWhatItAlwaysSaid() async {
        let model = LabAdminSample.model(LabAdminSample.stub())
        await model.askDeleteLab()
        XCTAssertEqual(model.deleteLabWords, "Its laptops are unlinked and its bookings cancelled. Recordings stay with their hosts. Type Northside Lab to delete it.")
    }
}
