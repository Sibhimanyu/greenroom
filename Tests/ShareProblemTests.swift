import XCTest

final class ShareProblemTests: XCTestCase {
    func testStatusMapping() {
        XCTAssertEqual(ShareProblemRules.map(status: 401, zohoID: nil), .reconnect)
        XCTAssertEqual(ShareProblemRules.map(status: 400, zohoID: "F7003"), .reconnect)
        XCTAssertEqual(ShareProblemRules.map(status: 403, zohoID: "R008"), .accessRemoved)
        XCTAssertEqual(ShareProblemRules.map(status: 404, zohoID: "R004"), .accessRemoved)
        XCTAssertEqual(ShareProblemRules.map(status: 404, zohoID: nil), .accessRemoved)
        XCTAssertEqual(ShareProblemRules.map(status: 409, zohoID: nil), .nameExists)
        XCTAssertEqual(ShareProblemRules.map(status: 413, zohoID: nil), .tooBig)
        XCTAssertEqual(ShareProblemRules.map(status: 402, zohoID: nil), .licenseSuspended)
        XCTAssertEqual(ShareProblemRules.map(status: 507, zohoID: nil), .storageFull(organization: true))
        XCTAssertEqual(ShareProblemRules.map(status: 509, zohoID: nil), .storageFull(organization: false))
        XCTAssertEqual(ShareProblemRules.map(status: 422, zohoID: "V001"), .virus)
        XCTAssertEqual(ShareProblemRules.map(status: 429, zohoID: nil), .rateLimited)
        XCTAssertEqual(ShareProblemRules.map(status: 503, zohoID: nil), .serverTrouble(503))
    }

    func testAdminWordsWinOverTheStatus() {
        XCTAssertEqual(ShareProblemRules.map(status: 403, zohoID: nil, text: "Access restricted by your administrator"), .adminBlock)
    }

    func testNetworkErrors() {
        XCTAssertEqual(ShareProblemRules.map(error: URLError(.notConnectedToInternet)), .noNetwork)
        XCTAssertEqual(ShareProblemRules.map(error: URLError(.timedOut)), .noNetwork)
        XCTAssertEqual(ShareProblemRules.map(error: ShareProblem.tooBig), .tooBig)
    }

    func testReadingZohoErrorBodies() {
        let body = Data(#"{"errors":[{"id":"F7003","title":"Invalid OAuth token"}]}"#.utf8)
        let e = ShareProblemRules.zohoError(in: body)
        XCTAssertEqual(e.id, "F7003")
        XCTAssertEqual(e.text, "Invalid OAuth token")
        XCTAssertNil(ShareProblemRules.zohoError(in: Data("x".utf8)).id)
    }

    func testRetryAndStopRules() {
        XCTAssertTrue(ShareProblem.noNetwork.isRetryable)
        XCTAssertTrue(ShareProblem.serverTrouble(500).isRetryable)
        XCTAssertFalse(ShareProblem.storageFull(organization: false).isRetryable)
        XCTAssertTrue(ShareProblem.storageFull(organization: true).stopsEverything)
        XCTAssertFalse(ShareProblem.tooBig.stopsEverything)
        XCTAssertTrue(ShareProblem.adminBlock.needsSignIn)
        XCTAssertTrue(ShareProblem.notConnected.needsSignIn && ShareProblem.reconnect.stopsEverything && ShareProblem.notSetUp.stopsEverything)
        XCTAssertEqual(ShareProblem.notSetUp.message, "WorkDrive isn't set up on the server yet.")
    }

    func testBackoffGrowsAndStops() {
        XCTAssertEqual(ShareProblemRules.backoff(attempt: 1), 2)
        XCTAssertEqual(ShareProblemRules.backoff(attempt: 3), 8)
        XCTAssertEqual(ShareProblemRules.backoff(attempt: 10), 60)
    }

    func testPlainWords() {
        XCTAssertEqual(ShareProblem.adminBlock.message, "Your Zoho admin hasn't allowed Greenroom yet. Ask them to allow it, then try again.")
        for p in [ShareProblem.signedOut, .noNetwork, .storageFull(organization: true), .storageFull(organization: false), .tooBig,
                  .accessRemoved, .nameExists, .licenseSuspended, .rateLimited, .virus, .serverTrouble(500), .other("")] {
            XCTAssertFalse(p.message.contains("\u{2014}"), p.message)
            XCTAssertFalse(p.message.isEmpty)
        }
    }
}
