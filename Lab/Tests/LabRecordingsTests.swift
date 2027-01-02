//
//  The Recordings place (docs/specs/lab-web.md LW10): the one list, the words, the Activity rows, the server's calls and
//  the streaming of a WorkDrive recording. Made-up data, a fake transport and movies made here: no server, no folder of
//  the person's.
//

import AVFoundation
import XCTest

/// Answers from memory and keeps what it was asked.
private final class FakeTransport: ServiceTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [URLRequest] = []
    private let answer: @Sendable (URLRequest, Int) -> (Int, [String: String], Data)

    init(_ answer: @escaping @Sendable (URLRequest, Int) -> (Int, [String: String], Data)) { self.answer = answer }

    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return asked }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.lock(); asked.append(request); let n = asked.count; lock.unlock()
        let (status, headers, data) = answer(request, n)
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
    }

    /// A file served by ranges, as the signed route does.
    static func ranged(_ file: Data, _ request: URLRequest) -> (Int, [String: String], Data) {
        let text = (request.value(forHTTPHeaderField: "Range") ?? "").dropFirst("bytes=".count).split(separator: "-")
        guard text.count == 2, let from = Int(text[0]), let to = Int(text[1]), from < file.count else { return (416, [:], Data()) }
        let end = min(to, file.count - 1)
        return (206, ["Content-Range": "bytes \(from)-\(end)/\(file.count)"], file.subdata(in: from..<end + 1))
    }
}

private func movie(at url: URL, seconds: Int) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &buffer)
    for i in 0..<seconds * 30 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(i), timescale: 30)))
    }
    input.markAsFinished()
    await writer.finishWriting()
}

private func calendar() -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

private func summary(_ folder: String, _ title: String, _ started: Double, devices: [String] = []) -> LabSessionSummary {
    LabSessionSummary(folderName: folder, title: title, createdAt: Date(timeIntervalSince1970: started), deviceCount: 1,
                      lengthSeconds: 60, deviceNames: devices)
}

private func cloud(_ id: String, _ started: Double, ready: Bool = true, _ change: (inout LabCloudRecording) -> Void = { _ in }) -> LabCloudRecording {
    var c = LabCloudRecording(id: id, title: id, started: started * 1000)
    c.hasPackage = ready
    change(&c)
    return c
}

// MARK: - The one list

final class LabRecordingsRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_800_000)   // 1 Jan 2027, around 10:00 UTC

    func testARecordingInBothPlacesIsOneRow() {
        let byID = LabLocalRecording(session: summary("A 1", "A", 100), upload: .uploaded(changed: false), sessionID: "s1")
        let byKey = LabLocalRecording(session: summary("B 2", "B", 200), upload: .none)
        let list = LabCloudList(sessions: [cloud("s1", 100),
                                           cloud("s2", 200) { $0.cloud = .init(key: CarrierRules.packageKey(folderName: "B 2")) },
                                           cloud("s3", 300)])
        let rows = LabRecordingsRules.rows(local: [byID, byKey], cloud: list)
        XCTAssertEqual(rows.map(\.id), ["s3", "mac:B 2", "mac:A 1"], "newest first, none twice")
        XCTAssertEqual(rows.map(\.place), [.workDrive, .workDrive, .workDrive])
    }

    func testSomebodyElsesKeyNeverJoinsAFolderHere() {
        let local = LabLocalRecording(session: summary("A", "A", 100))
        let theirs = cloud("s9", 100) { $0.mine = false; $0.owner = .init(name: "Ravi"); $0.cloud = .init(key: "A") }
        let rows = LabRecordingsRules.rows(local: [local], cloud: LabCloudList(sessions: [theirs]))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.local == nil }?.from, "Ravi")
    }

    func testWhereARecordingIs() {
        func place(_ state: LabUploadState) -> LabRecordingPlace {
            LabRecordingsRules.rows(local: [LabLocalRecording(session: summary("A", "A", 1), upload: state)], cloud: LabCloudList())[0].place
        }
        XCTAssertEqual(place(.none), .thisMac)
        XCTAssertEqual(place(.uploading(done: 40, total: 100)), .uploading(percent: 40))
        XCTAssertEqual(place(.uploading(done: 0, total: 0)), .uploading(percent: nil), "no number nobody knows")
        XCTAssertEqual(place(.uploaded(changed: true)), .changedHere)

        let waiting = cloud("w1", 2, ready: false) { $0.upload = .init(state: "waiting") }
        let up = cloud("w2", 3, ready: false) { $0.upload = .init(state: "uploading", percent: nil) }
        let stalled = cloud("w3", 4, ready: false) { $0.upload = .init(state: "stalled") }
        let rows = LabRecordingsRules.rows(local: [], cloud: LabCloudList(sessions: [up, stalled], waiting: [waiting]))
        XCTAssertEqual(rows.map(\.place), [.stopped("The upload stopped"), .uploading(percent: nil), .onLaptop])
        XCTAssertTrue(rows.allSatisfy { !$0.playable && !$0.canRename })
    }

    func testAListWithAnEntryThisBuildCannotReadKeepsTheRest() throws {
        let json = #"{"sessions":[{"id":"a","title":"A","started":1000,"hasPackage":true},{"id":7}],"waiting":[{"id":"w","title":"W","started":2,"parts":[{"n":1,"name":"Find","from":0,"to":9}]}]}"#
        let list = try JSONDecoder().decode(LabCloudList.self, from: Data(json.utf8))
        XCTAssertEqual(list.sessions.map(\.id), ["a"])
        XCTAssertEqual(list.waiting?.first?.parts?.first?.name, "Find")
        let old = try JSONDecoder().decode(LabCloudList.self, from: Data(#"{"sessions":[]}"#.utf8))
        XCTAssertNil(old.waiting, "an older server says nothing")
    }

    func testFilterAndOrder() {
        let mine = cloud("m", now.timeIntervalSince1970 - 60)
        let shared = cloud("t", now.timeIntervalSince1970 - 3 * 86400) { $0.mine = false; $0.owner = .init(name: "Ravi"); $0.device = "Lab-04" }
        let rows = LabRecordingsRules.rows(local: [], cloud: LabCloudList(sessions: [mine, shared]))
        XCTAssertEqual(LabRecordingsRules.filter(rows, scope: .mine, query: "").map(\.id), ["m"])
        XCTAssertEqual(LabRecordingsRules.filter(rows, scope: .shared, query: "").map(\.id), ["t"])
        XCTAssertEqual(LabRecordingsRules.filter(rows, scope: .all, query: "lab-04").map(\.id), ["t"])
        XCTAssertEqual(rows.map(\.id), ["m", "t"])
        let older = cloud("u", 10, ready: false) { $0.upload = .init(state: "uploading", percent: 40) }
        let newer = cloud("w", 20, ready: false) { $0.upload = .init(state: "waiting") }
        let more = LabRecordingsRules.rows(local: [], cloud: LabCloudList(sessions: [older, mine], waiting: [newer]))
        XCTAssertEqual(more.map(\.id), ["m", "w", "u"], "newest first, on the way or not")
        XCTAssertEqual(more.filter(\.onlyOnLaptop).map(\.id), ["w"])
        let noted = cloud("n", 30) { $0.notes = "Could not find the coupon" }
        let found = LabRecordingsRules.rows(local: [], cloud: LabCloudList(sessions: [noted]))
        XCTAssertEqual(LabRecordingsRules.filter(found, scope: .all, query: "coupon").map(\.id), ["n"])
    }

    func testUploadWordsAreTheWebsites() {
        func words(_ u: LabCloudRecording.Upload?, mine: Bool = true, device: String? = "Lab-01") -> LabUploadStatus {
            LabRecordingsRules.uploadStatus(u, device: device, mine: mine, owner: mine ? "" : "Ravi", now: now, calendar: calendar())
        }
        XCTAssertEqual(words(nil).title, "Getting ready on Lab-01")
        XCTAssertEqual(words(.init(state: "uploading", percent: 40)), LabUploadStatus(title: "Uploading 40%", percent: 40))
        XCTAssertEqual(words(.init(state: "uploading", percent: 0)).title, "Uploading")
        XCTAssertEqual(words(.init(state: "stalled")).title, "Upload paused")
        XCTAssertEqual(words(.init(state: "waiting", need: "permission"), mine: false).title, "Ravi must allow uploads")
        XCTAssertEqual(words(.init(state: "waiting", need: "permission"), mine: false).line, "It stays on Lab-01 until then.")
        XCTAssertEqual(words(.init(state: "uploading", percent: 20, offline: true)).line, "Wake it and it carries on from 20%.")
        XCTAssertEqual(words(.init(state: "failed"), device: nil).line, "Open Greenroom Lab on your Mac to try again.")
    }

    func testARowsLine() {
        var r = LabRecordingsRules.rows(local: [], cloud: LabCloudList(sessions: [cloud("a", now.timeIntervalSince1970) {
            $0.device = "Lab-02"; $0.sections = 3; $0.length = 742 }]))[0]
        XCTAssertEqual(LabRecordingsRules.rowLine(r, now: now, calendar: calendar()),
                       "Lab-02 \u{00B7} today, 10:40\u{00A0}AM \u{00B7} 12:22 \u{00B7} 3 sections")
        r.from = "Ravi"
        XCTAssertTrue(LabRecordingsRules.rowLine(r, now: now, calendar: calendar()).hasSuffix("12:22 \u{00B7} Shared by Ravi"))
    }

    func testWords() {
        var r = LabRecordingsRules.rows(local: [], cloud: LabCloudList(sessions: [cloud("a", now.timeIntervalSince1970) { $0.device = "Lab-02"; $0.sections = 2; $0.length = 760 }]))[0]
        XCTAssertEqual(LabRecordingsRules.subtitle(r, now: now, calendar: calendar()), "Lab-02 \u{00B7} 10:40\u{00A0}AM \u{00B7} 2 sections")
        XCTAssertTrue(LabRecordingsRules.playerLine(r, now: now, calendar: calendar()).hasSuffix("12:40"))
        XCTAssertNil(LabRecordingsRules.stateLine(r.place), "in WorkDrive has no badge")
        r.place = .uploading(percent: nil)
        XCTAssertEqual(LabRecordingsRules.stateLine(r.place), "Uploading")
        XCTAssertEqual(LabRecordingsRules.waiting(r).heading, "Uploading")
        XCTAssertEqual(LabRecordingsRules.clock(seconds: 3729), "1:02:09")
        XCTAssertTrue(LabRecordingsRules.deleteFromWorkDriveWords(alsoOnThisMac: true).hasSuffix("The copy on this Mac stays."))
        XCTAssertFalse(LabRecordingsRules.deleteFromWorkDriveWords(alsoOnThisMac: false).contains("this Mac"))
        XCTAssertEqual(LabRecordingsRules.purgeWords("2027-01-31T10:00:00.000Z", calendar: calendar()), "Deleted for good on 31 Jan")
    }
}

// MARK: - The Activity tab

final class LabRecordingActivityTests: XCTestCase {
    func testPagesClicksProblemsAndMostClicked() {
        let web = #"{"events":[{"t":0,"kind":"visit.start","url":"https://www.example.com/","title":"(3) Shop"},{"t":5000,"kind":"visit.start","url":"https://www.example.com/basket"},{"t":6000,"kind":"click","el":{"key":"b1","tag":"button","name":"Pay"}},{"t":7000,"kind":"click","el":{"key":"b1","tag":"button","name":"Pay"}},{"t":8000,"kind":"health","what":"request","status":500},{"t":9000,"kind":"health","what":"slow","ms":2500}]}"#
        let out = LabRecordingActivity.read(web: Data(web.utf8), activity: nil, events: nil)
        XCTAssertEqual(out.pages.map(\.text), ["Shop", "/basket"])
        XCTAssertEqual(out.inputs.map(\.text), ["Clicked \u{201C}Pay\u{201D}", "Clicked \u{201C}Pay\u{201D}"])
        XCTAssertEqual(out.problems.map(\.detail), ["500", "2.5 s"])
        XCTAssertEqual(out.clicked, [LabClickedName(name: "Pay", count: 2)])
        XCTAssertEqual(out.matching("basket").pages.count, 1)
        XCTAssertTrue(out.matching("basket").inputs.isEmpty)
    }

    func testNothingGivenIsNothingShown() {
        XCTAssertTrue(LabRecordingActivity.read(web: nil, activity: Data("junk".utf8), events: nil).isEmpty)
    }
}

// MARK: - The server's calls

final class LabRecordingsClientTests: XCTestCase {
    private func client(_ transport: FakeTransport) -> LabRecordingsClient {
        let service = ServiceClient(origin: "https://account.example.com", labOrigin: "https://lab.example.com", transport: transport,
                                    token: { "made-up" }, onSignedOut: {})
        return LabRecordingsClient(service: service, origin: "https://lab.example.com", transport: transport, pause: { _ in })
    }

    func testRenameSendsTheRevisionAndTrashAsksTheTrashRoute() async throws {
        let t = FakeTransport { _, _ in (200, [:], Data("{}".utf8)) }
        try await client(t).rename("s 1", to: "New", rev: 3)
        try await client(t).trash("s1")
        try await client(t).deleteForGood("s1")
        XCTAssertEqual(t.requests.map { $0.httpMethod! }, ["PATCH", "POST", "DELETE"])
        XCTAssertEqual(t.requests.map { $0.url!.path }, ["/api/lab/sessions/s 1", "/api/lab/sessions/s1/trash", "/api/lab/sessions/s1"])
        let body = try JSONSerialization.jsonObject(with: t.requests[0].httpBody!) as? [String: Any]
        XCTAssertEqual(body?["baseRev"] as? Int, 3)
    }

    /// LW12: a note is added at its time and taken out by its id; who added which is read from the file.
    func testNotesOfAFinishedRecording() async throws {
        let id = UUID()
        let t = FakeTransport { _, _ in (200, [:], Data(#"{"note":{"id":"A","text":"hi","addedBy":"me"}}"#.utf8)) }
        let line = try await client(t).addNote("s1", take: 2, atMs: 1500, text: "hi", noteID: id)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: line) as? [String: Any])?["addedBy"] as? String, "me")
        try await client(t).deleteNote("s1", noteID: id)
        XCTAssertEqual(t.requests.map { $0.httpMethod! }, ["POST", "DELETE"])
        XCTAssertEqual(t.requests.map { $0.url!.path }, ["/api/lab/sessions/s1/notes", "/api/lab/sessions/s1/notes/" + id.uuidString.lowercased()])
        let body = try JSONSerialization.jsonObject(with: t.requests[0].httpBody!) as? [String: Any]
        XCTAssertEqual(body?["take"] as? Int, 2)
        XCTAssertEqual(body?["atMs"] as? Int, 1500)
        XCTAssertEqual(LabCloudTakeRules.addedBy(Data("{\"id\":\"\(id.uuidString)\",\"addedBy\":\"me\"}\n{\"id\":\"\(UUID().uuidString)\"}\n".utf8)), [id: "me"])
    }

    func testTooManyAtOnceIsWaitedOutAndARefusalKeepsItsWords() async throws {
        let t = FakeTransport { _, n in n < 3 ? (429, [:], Data()) : (200, [:], Data("x".utf8)) }
        let data = try await client(t).data(at: "/api/lab/sessions/s1/preview/file?t=made-up")
        XCTAssertEqual(data, Data("x".utf8))
        XCTAssertEqual(t.requests.count, 3)
        XCTAssertEqual(LabRecordingsClient.refusal(status: 404, data: Data(#"{"error":"gone"}"#.utf8)).words, "That did not work. Try again.")
        XCTAssertEqual(LabRecordingsClient.refusal(status: 403, data: Data(#"{"error":"You cannot do that."}"#.utf8)).words, "You cannot do that.")
    }

    func testASignedAddressIsOnlyEverOnLabsServer() {
        XCTAssertNotNil(LabRecordingsClient.signed("/api/lab/x?t=1", origin: "https://lab.example.com"))
        XCTAssertNil(LabRecordingsClient.signed("https://x.org/api/lab/x", origin: "https://lab.example.com"))
        XCTAssertNil(LabRecordingsClient.signed("//x.org/file", origin: "https://lab.example.com"))
    }

    @MainActor
    func testSigningOutForgetsEverything() async {
        let t = FakeTransport { _, _ in (200, [:], Data(#"{"sessions":[{"id":"a","title":"A","started":1}]}"#.utf8)) }
        var signedIn = true
        let store = LabRecordingsStore(client: client(t), signedIn: { signedIn })
        await store.load()
        XCTAssertEqual(store.cloud.sessions.count, 1)
        signedIn = false
        await store.load()
        XCTAssertTrue(store.cloud.sessions.isEmpty)
    }
}

// MARK: - Streaming

final class LabStreamTests: XCTestCase {
    private let file = Data((0..<5000).map { UInt8($0 % 251) })
    private let files = ["0-screen.mp4": LabStreamFile(address: "/api/lab/s/stream?t=old", mime: "video/mp4")]

    func testRanges() async throws {
        let file = self.file
        let t = FakeTransport { r, _ in FakeTransport.ranged(file, r) }
        let fetcher = LabStreamFetcher(files: files, origin: "https://lab.example.com", transport: t, pause: { _ in })
        let length = try await fetcher.length(of: "0-screen.mp4")
        XCTAssertEqual(length, 5000)
        let piece = try await fetcher.bytes(of: "0-screen.mp4", 4990, 100)
        XCTAssertEqual(piece, file.suffix(10))
        XCTAssertEqual(t.requests.last?.value(forHTTPHeaderField: "Range"), "bytes=4990-5089")
    }

    func testARunOutTicketIsAskedForAgainAndBusyIsWaitedOut() async throws {
        let file = self.file
        let t = FakeTransport { r, n in
            if n == 1 { return (429, ["Retry-After": "1"], Data()) }
            if r.url!.query == "t=old" { return (403, [:], Data()) }
            return FakeTransport.ranged(file, r)
        }
        let fresh = ["0-screen.mp4": LabStreamFile(address: "/api/lab/s/stream?t=new", mime: "video/mp4")]
        let fetcher = LabStreamFetcher(files: files, origin: "https://lab.example.com", transport: t, renew: { fresh }, pause: { _ in })
        let piece = try await fetcher.bytes(of: "0-screen.mp4", 0, 4)
        XCTAssertEqual(piece, file.prefix(4))
        XCTAssertEqual(t.requests.map { $0.url!.query }, ["t=old", "t=old", "t=new"])
    }

    func testARefusalEndsIt() async {
        let t = FakeTransport { _, _ in (404, [:], Data()) }
        let fetcher = LabStreamFetcher(files: files, origin: "https://lab.example.com", transport: t, pause: { _ in })
        do { _ = try await fetcher.bytes(of: "0-screen.mp4", 0, 4); XCTFail("it was refused") }
        catch { XCTAssertEqual(error as? LabStreamFetcher.Failure, .refused(404)) }
    }

    /// A real movie, only ever read through the loader: it plays, it lines up in the player's composition, and a clip of it saves.
    @MainActor
    func testAStreamedMovieOpensAndAClipOfItSaves() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-stream-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source.mp4")
        try await movie(at: source, seconds: 3)
        let bytes = try Data(contentsOf: source)
        try FileManager.default.removeItem(at: source)   // nothing of it is left to read from disk
        let t = FakeTransport { r, _ in FakeTransport.ranged(bytes, r) }
        let loader = LabStreamLoader(fetcher: LabStreamFetcher(files: files, origin: "https://lab.example.com", transport: t, pause: { _ in }))

        let url = LabStreamLoader.url(name: "0-screen.mp4")
        XCTAssertFalse(url.absoluteString.contains("t="), "the player is given no ticket")
        let device = LabTakeContents.DeviceTracks(folderName: "Lab-01", screenFile: url, cameraFile: nil, micFile: nil)
        let built = await LabPlayerComposition.build(device: device, control: nil, asset: { loader.asset($0) }, fromZero: true)
        let composition = try XCTUnwrap(built)
        XCTAssertEqual(composition.duration, 3, accuracy: 0.1)

        let clip = dir.appendingPathComponent("clip.mp4")
        let saved = await LabClipExport.export(asset: composition.composition, video: composition.video, audio: nil, rangeMs: 500...2000, to: clip)
        XCTAssertTrue(saved)
        let length = try await AVURLAsset(url: clip).load(.duration)
        XCTAssertEqual(length.seconds, 1.5, accuracy: 0.1)
        XCTAssertFalse(t.requests.isEmpty)
        withExtendedLifetime(loader) {}
    }
}

// MARK: - A WorkDrive recording's take

final class LabCloudTakeTests: XCTestCase {
    /// LW12: the camera lies in the corner over the screen, and can be dragged.
    func testTheCameraStartsInTheCornerAndMoves() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-camera-move-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let screen = dir.appendingPathComponent("screen.mp4"), camera = dir.appendingPathComponent("camera.mp4")
        try await movie(at: screen, seconds: 1)
        try await movie(at: camera, seconds: 1)
        let device = LabTakeContents.DeviceTracks(folderName: "Lab-01", screenFile: screen, cameraFile: camera, micFile: nil, soundFile: nil)
        let made = await LabPlayerComposition.build(device: device, control: nil, fromZero: true)
        let built = try XCTUnwrap(made)
        let box = try XCTUnwrap(built.camera)
        XCTAssertGreaterThan(box.midX, 0.5)
        XCTAssertGreaterThan(box.midY, 0.5)
        let moved = try XCTUnwrap(built.moved)
        XCTAssertEqual(moved(CGPoint(x: -1, y: -1)).camera.origin, .zero)
        XCTAssertEqual(moved(CGPoint(x: 2, y: 2)).camera.maxX, 1, accuracy: 0.001)
        let hidden = await LabPlayerComposition.build(device: device, control: nil, showCamera: false, fromZero: true)
        XCTAssertNil(hidden?.camera)
    }

    private let view = #"{"canEdit":false,"notes":{"url":"/api/lab/n"},"takes":[{"no":2,"name":"Take 2","seconds":30,"controlRoom":{"url":"/api/lab/r","offset":1.5},"devices":[{"name":"Lab-01","screen":{"url":"/api/lab/v","type":"video/mp4"},"mic":{"url":"/api/lab/a","offset":-0.5},"data":{"events":{"url":"/api/lab/secret"},"web":{"url":"/api/lab/secret2"}},"tasks":[]}]}]}"#

    func testNamesOffsetsAndNothingOfDisk() throws {
        let view = try JSONDecoder().decode(LabWebView.self, from: Data(self.view.utf8))
        let take = view.takes[0]
        XCTAssertEqual(Set(LabCloudTakeRules.media(take).keys), ["0-screen.mp4", "0-mic.m4a", "room.m4a"])
        let (contents, offsets) = LabCloudTakeRules.contents(take)
        XCTAssertEqual(contents.devices.first?.screenFile, LabStreamLoader.url(name: "0-screen.mp4"))
        XCTAssertNil(contents.devices.first?.cameraFile)
        XCTAssertEqual(offsets[LabStreamLoader.url(name: "room.m4a")], 1.5)
        XCTAssertEqual(offsets[LabStreamLoader.url(name: "0-mic.m4a")], -0.5)
    }

    func testAViewOnlyPersonsActivityIsNeverAskedFor() async throws {
        let t = FakeTransport { _, _ in (200, [:], Data("{}".utf8)) }
        let service = ServiceClient(origin: "https://account.example.com", labOrigin: "https://lab.example.com", transport: t,
                                    token: { "made-up" }, onSignedOut: {})
        let client = LabRecordingsClient(service: service, origin: "https://lab.example.com", transport: t, pause: { _ in })
        let view = try JSONDecoder().decode(LabWebView.self, from: Data(self.view.utf8))
        let loaded = await LabCloudTakeLoader(client: client, sessionID: "s1", transport: t).load(view, take: 2)
        let take = try XCTUnwrap(loaded)
        XCTAssertFalse(take.canEdit)
        XCTAssertTrue(take.activity.isEmpty && take.keys.isEmpty)
        XCTAssertFalse(t.requests.contains { $0.url!.path.contains("secret") })
    }

    func testOnlyThisTakesNotes() {
        let lines = """
        {"id":"\(UUID().uuidString)","atMs":5000,"text":"Missed the basket","timedFrom":"Take 2","v":2,"markedAt":"2027-01-01T10:00:00Z","tag":"confused","author":"Ada"}
        {"id":"\(UUID().uuidString)","atMs":100,"text":"Other take","timedFrom":"Take 1","v":2,"markedAt":"2027-01-01T10:00:00Z"}
        """
        let (notes, marks) = LabCloudTakeRules.notes(Data(lines.utf8), take: "Take 2", takeCount: 2)
        XCTAssertEqual(notes.map(\.text), ["Missed the basket"])
        XCTAssertEqual(marks.count, 1)
        let items = LabTimelineRules.items(events: [], notes: notes, deviceNames: [:], marks: marks)
        XCTAssertEqual(items.map(\.author), ["Ada"])
    }

    func testHeatKeepsOnlyPointsOnTheScreen() {
        let heat = LabWebHeat(clicks: [[100, 0.5, 0.5], [200, 2, 0]], pointer: [[10, 0.1, 0.2, 1], [20]])
        XCTAssertEqual(heat.track.clicks.count, 1)
        XCTAssertEqual(heat.track.t, [10])
    }
}
