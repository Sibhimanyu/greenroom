import XCTest

/// Answers every request from a queue and records what was asked.
final class StubProtocol: URLProtocol {
    static var queue: [(Int, String)] = []
    static var seen: [URLRequest] = []
    static var bodies: [Data] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.seen.append(request)
        var body = request.httpBody ?? Data()
        if body.isEmpty, let s = request.httpBodyStream {
            s.open()
            var buf = [UInt8](repeating: 0, count: 65536)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; body.append(buf, count: n) }
            s.close()
        }
        Self.bodies.append(body)
        let (code, text) = Self.queue.isEmpty ? (200, "{}") : Self.queue.removeFirst()
        let r = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class FixedTokens: ZohoTokenProviding {
    let region: ZohoRegion
    init(_ r: ZohoRegion) { region = r }
    func accessToken() async throws -> (token: String, region: ZohoRegion) { ("TOK", region) }
}

final class LiveWorkDriveClientTests: XCTestCase {
    private func make(_ region: ZohoRegion = .in) -> LiveWorkDriveClient {
        StubProtocol.queue = []; StubProtocol.seen = []; StubProtocol.bodies = []
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        return LiveWorkDriveClient(tokens: FixedTokens(region), session: URLSession(configuration: c))
    }

    func testMyFoldersWalksUsersTeamsCurrentUserPrivatespace() async throws {
        let client = make()
        StubProtocol.queue = [(200, #"{"data":{"id":"Z1","attributes":{"display_name":"Sam","email_id":"s@x.com"}}}"#),
                              (200, #"{"data":[{"id":"T1","type":"teams"}]}"#),
                              (200, #"{"data":{"id":"TM1"}}"#),
                              (200, #"{"data":[{"id":"MF1","type":"privatespace"}]}"#)]
        let id = try await client.myFoldersID()
        XCTAssertEqual(id, "MF1")
        let urls = StubProtocol.seen.map { $0.url!.absoluteString }
        XCTAssertEqual(urls, ["https://www.zohoapis.in/workdrive/api/v1/users/me",
                              "https://www.zohoapis.in/workdrive/api/v1/users/Z1/teams",
                              "https://www.zohoapis.in/workdrive/api/v1/teams/T1/currentuser",
                              "https://www.zohoapis.in/workdrive/api/v1/users/TM1/privatespace"])
        XCTAssertEqual(StubProtocol.seen[0].value(forHTTPHeaderField: "Authorization"), "Zoho-oauthtoken TOK")
        XCTAssertEqual(StubProtocol.seen[0].value(forHTTPHeaderField: "Accept"), "application/vnd.api+json")
        // Remembered: no more calls.
        _ = try await client.myFoldersID()
        XCTAssertEqual(StubProtocol.seen.count, 4)
    }

    func testCreateFolderBody() async throws {
        let client = make()
        StubProtocol.queue = [(201, #"{"data":{"id":"F9","attributes":{"name":"Greenroom"}}}"#)]
        let f = try await client.createFolder(name: "Greenroom", parentID: "P1")
        XCTAssertEqual(f.id, "F9")
        XCTAssertEqual(StubProtocol.seen[0].httpMethod, "POST")
        XCTAssertEqual(StubProtocol.seen[0].url?.absoluteString, "https://www.zohoapis.in/workdrive/api/v1/files")
        let body = try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: Any]
        let data = body?["data"] as? [String: Any]
        XCTAssertEqual(data?["type"] as? String, "files")
        XCTAssertEqual((data?["attributes"] as? [String: Any])?["parent_id"] as? String, "P1")
        XCTAssertEqual((data?["attributes"] as? [String: Any])?["name"] as? String, "Greenroom")
    }

    func testSmallUploadIsMultipartToTheApiHost() async throws {
        let client = make()
        StubProtocol.queue = [(200, #"{"data":[{"id":"U1","attributes":{"name":"a.txt"}}]}"#)]
        let item = try await client.upload(data: Data("hello".utf8), name: "a.txt", parentID: "P1", overwrite: true)
        XCTAssertEqual(item.id, "U1")
        let r = StubProtocol.seen[0]
        XCTAssertEqual(r.url?.absoluteString, "https://www.zohoapis.in/workdrive/api/v1/upload")
        XCTAssertTrue(r.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        let body = String(decoding: StubProtocol.bodies[0], as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"parent_id\"\r\n\r\nP1"))
        XCTAssertTrue(body.contains("name=\"override-name-exist\"\r\n\r\ntrue"))
        XCTAssertTrue(body.contains("name=\"content\"; filename=\"a.txt\""))
        XCTAssertTrue(body.contains("hello"))
    }

    func testBigUploadUsesTheStreamServerWithTheRightHeaders() async throws {
        let client = make(.eu)
        let big = FileManager.default.temporaryDirectory.appendingPathComponent("big-\(UUID().uuidString)")
        try Data(count: 1000).write(to: big)
        client.streamThreshold = 500   // stands in for the 250 MB line
        defer { try? FileManager.default.removeItem(at: big) }
        StubProtocol.queue = [(200, "{}"), (200, #"{"data":[{"id":"B1","attributes":{"name":"é big.mov"}}]}"#)]
        let item = try await client.upload(fileURL: big, name: "é big.mov", parentID: "P1", overwrite: false, control: TransferControl(), progress: { _ in })
        let r = StubProtocol.seen[0]
        XCTAssertEqual(r.url?.absoluteString, "https://upload.zoho.eu/workdrive-api/v1/stream/upload")
        XCTAssertEqual(r.value(forHTTPHeaderField: "x-parent_id"), "P1")
        XCTAssertEqual(r.value(forHTTPHeaderField: "x-streammode"), "1")
        XCTAssertEqual(r.value(forHTTPHeaderField: "x-filename"), "%C3%A9%20big.mov")
        XCTAssertFalse((r.value(forHTTPHeaderField: "upload-id") ?? "").isEmpty)
        XCTAssertEqual(r.value(forHTTPHeaderField: "x-override-name-exist"), "false")
        XCTAssertEqual(item.id, "B1")
    }

    func testErrorsBecomePlainProblems() async {
        let client = make()
        let cases: [(Int, String, ShareProblem)] = [
            (409, "{}", .nameExists), (413, "{}", .tooBig), (507, "{}", .storageFull(organization: true)),
            (509, "{}", .storageFull(organization: false)), (401, #"{"errors":[{"id":"F7003","title":"Invalid OAuth token"}]}"#, .signedOut),
            (403, #"{"errors":[{"id":"X","title":"Access restricted by your administrator"}]}"#, .adminBlock),
            (404, #"{"errors":[{"id":"R004","title":"Resource not found"}]}"#, .accessRemoved)]
        for (code, body, expected) in cases {
            StubProtocol.queue = [(code, body)]
            do { _ = try await client.upload(data: Data("x".utf8), name: "a", parentID: "P", overwrite: false); XCTFail("\(code)") }
            catch { XCTAssertEqual(error as? ShareProblem, expected, "status \(code)") }
        }
    }

    func testSharedWithMeAsksForFoldersAndFiles() async throws {
        let client = make()
        StubProtocol.queue = [(200, #"{"data":{"id":"Z1","attributes":{}}}"#), (200, #"{"data":[{"id":"T1"}]}"#), (200, #"{"data":{"id":"TM1"}}"#),
                              (200, #"{"data":[{"id":"S1","attributes":{"name":"Maths","is_folder":true,"created_by":"Sam","modified_time_in_millisecond":5}}]}"#),
                              (200, #"{"data":[]}"#)]
        let items = try await client.sharedWithMe()
        XCTAssertEqual(items.map(\.id), ["S1"])
        XCTAssertEqual(items[0].createdBy, "Sam")
        XCTAssertTrue(items[0].isFolder)
        let urls = StubProtocol.seen.map { $0.url!.path }
        XCTAssertTrue(urls.contains("/workdrive/api/v1/users/TM1/incomingfolders"))
        XCTAssertTrue(urls.contains("/workdrive/api/v1/users/TM1/incomingfiles"))
    }

    func testTrashAndShareBodies() async throws {
        let client = make()
        try await client.trash(id: "F1")
        XCTAssertEqual(StubProtocol.seen[0].httpMethod, "PATCH")
        let b = try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: Any]
        XCTAssertEqual(((b?["data"] as? [String: Any])?["attributes"] as? [String: Any])?["status"] as? String, "51")
        try await client.share(itemID: "F1", emails: ["a@x.com", "b@x.com"], role: .editor, note: "hi")
        XCTAssertEqual(StubProtocol.seen.count, 3)
        XCTAssertEqual(StubProtocol.seen[1].url?.path, "/workdrive/api/v1/permissions")
    }
}
