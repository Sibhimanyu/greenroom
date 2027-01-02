//
//  LabWaitingUploadsTests.swift
//
//  Removing a laptop and deleting a lab say how many recordings are still not uploaded (docs/specs/lab-merge.md M3;
//  server/lab/API-labs.md, `unsent`). Asked when the dialog opens, never with the lists.
//
import XCTest

@MainActor
final class LabWaitingUploadsTests: XCTestCase {
    private let remove = "It leaves Northside Lab and its bookings are cancelled. To use it again you add it with a new code."
    private let delete = "Its laptops are unlinked and its bookings cancelled. Recordings stay with their hosts. Type Northside Lab to delete it."

    private func settled(_ model: LabAdminModel) async throws {
        let end = Date().addingTimeInterval(10)
        while model.unsent == .checking, Date() < end { try await Task.sleep(nanoseconds: 10_000_000) }
    }

    private func removalWords(_ status: Int, _ body: String) async throws -> String {
        let stub = LabAdminSample.stub()
        stub.answer("GET /p1/laptops/l1/unsent", status, body)
        let model = LabAdminSample.model(stub)
        await model.load(.laptops)
        XCTAssertFalse(stub.calls.contains { $0.path.hasSuffix("unsent") }, "not asked with the list")
        model.askRemoveLaptop("l1", name: "Lab-01")
        guard case .question(let q) = model.sheet else { XCTFail("no sheet"); return "" }
        XCTAssertEqual(model.unsent, .checking, "the dialog is there before the answer")
        try await settled(model)
        XCTAssertEqual(stub.calls.filter { $0.path.hasSuffix("unsent") }.count, 1)
        return model.words(of: q)
    }

    func testRemovingALaptopSaysWhatStaysOnIt() async throws {
        var words = try await removalWords(200, #"{"unsent":0}"#)
        XCTAssertEqual(words, remove)
        words = try await removalWords(200, #"{"unsent":1}"#)
        XCTAssertEqual(words, "1 finished recording on Lab-01 is not uploaded yet. Removing it now leaves it on that laptop, and it will not reach its host. "
            + "Leave it on until it is uploaded.\n\n" + remove)
        words = try await removalWords(200, #"{"unsent":3}"#)
        XCTAssertEqual(words, "3 finished recordings on Lab-01 are not uploaded yet. Removing it now leaves them on that laptop, and they will not reach their hosts. "
            + "Leave it on until they are uploaded.\n\n" + remove)
    }

    func testACountThatCannotBeReadIsSaidAndStopsNothing() async throws {
        let words = try await removalWords(503, #"{"error":"x","code":"not_ready"}"#)
        XCTAssertEqual(words, "Lab could not check for recordings still on Lab-01.\n\n" + remove)
    }

    func testTheButtonStopsWaitingForASlowAnswer() async throws {
        let model = LabAdminSample.model(LabAdminSample.stub())
        model.unsentWait = 0
        model.askDeleteLab()
        XCTAssertEqual(model.unsent, .checking)
        try await settled(model)
        XCTAssertEqual(model.unsent, .unknown)
    }

    func testDeletingALabSaysWhatStaysOnItsLaptops() async throws {
        let stub = LabAdminSample.stub()
        stub.answer("GET /p1/unsent", 200, #"{"unsent":2}"#)
        let model = LabAdminSample.model(stub)
        model.askDeleteLab()
        guard case .deleteLab = model.sheet else { return XCTFail("no sheet") }
        try await settled(model)
        XCTAssertEqual(model.deleteLabWords, "2 finished recordings on this lab\u{2019}s laptops are not uploaded yet. Deleting now leaves them on those laptops, "
            + "and they will not reach their hosts. Leave the laptops on until they are uploaded.\n\n"
            + delete.replacingOccurrences(of: "Recordings stay", with: "Uploaded recordings stay"))
    }

    func testADeletedLabWithNothingToUploadSaysWhatItAlwaysSaid() async throws {
        let stub = LabAdminSample.stub()
        stub.answer("GET /p1/unsent", 200, #"{"unsent":0}"#)
        let model = LabAdminSample.model(stub)
        model.askDeleteLab()
        try await settled(model)
        XCTAssertEqual(model.deleteLabWords, delete)
    }
}
