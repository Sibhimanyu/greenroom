import XCTest

/// The direct-edit service for the tests: three folders in a FakeWorkDriveClient, a grant, and a log of what the Mac told it.
final class FakeDirectService: DirectService {
    let drive: FakeWorkDriveClient
    let root: String, versions: String, media: String, renders: String
    var grant: EditGrant?
    var directFailure: ShareProblem?
    var registerFailure: ShareProblem?
    private(set) var rechecks = 0
    private(set) var registered: [(file: String, name: String, size: Int64, media: [DirectFileRef])] = []
    private(set) var created: [String] = []
    private(set) var createdExtras: [RenderExtras] = []
    private(set) var committed: [(rid: String, file: String, size: Int64)] = []
    private(set) var canceled: [String] = []
    private(set) var plays: [String] = []

    init(drive: FakeWorkDriveClient) async throws {
        self.drive = drive
        root = try await drive.createFolder(name: "Session", parentID: drive.myFolders).id
        versions = try await drive.createFolder(name: "versions", parentID: root).id
        media = try await drive.createFolder(name: "shared-media", parentID: root).id
        renders = try await drive.createFolder(name: "renders", parentID: root).id
    }

    func direct(sessionID: String, recheck: Bool) async throws -> DirectInfo {
        if recheck { rechecks += 1 }
        if let directFailure { throw directFailure }
        let files = try await drive.listChildren(folderID: media).map { DirectFileRef(path: "shared-media/" + $0.name, id: $0.id, size: $0.size) }
        return DirectInfo(folderID: root, region: .in, grant: grant, versionsFolder: versions, mediaFolder: media, rendersFolder: renders, files: files)
    }
    func registerVersion(sessionID: String, fileID: String, name: String, size: Int64, media: [DirectFileRef]) async throws {
        if let registerFailure { throw registerFailure }
        registered.append((fileID, name, size, media))
    }
    func createRender(sessionID: String, name: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws -> RenderStart {
        createdExtras.append(extras); created.append(name); return RenderStart(id: "R\(created.count)", fileID: nil, existing: false)
    }
    func renderProgress(sessionID: String, renderID: String, doneBytes: Int64, fileID: String?) async throws {}
    func commitRender(sessionID: String, renderID: String, fileID: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws { committed.append((renderID, fileID, size)) }
    func cancelRender(sessionID: String, renderID: String, fileID: String?) async throws { canceled.append(renderID) }
    func renders(sessionID: String) async throws -> RenderList { RenderList(renders: [], play: nil) }
    func setPlay(sessionID: String, source: String) async throws { plays.append(source) }
}

final class DirectEditorTests: XCTestCase {
    private var dir: URL!
    private var folder: URL!
    private let versionPath = "Take 1.versions/20261218T101500Z-a1b2c3d4.version.json"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("direct-" + UUID().uuidString)
        folder = dir.appendingPathComponent("Session")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Take 1.versions"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    private func writeVersion(music: URL?) throws -> DirectVersionJob {
        var o: [String: Any] = ["format": 1]
        if let music { o["music"] = ["path": music.path, "volume": 1] }
        try JSONSerialization.data(withJSONObject: o).write(to: folder.appendingPathComponent(versionPath))
        return DirectVersionJob(sessionID: "S1", folder: folder.path, path: versionPath)
    }

    private func writeMusic(_ name: String = "song.mp3", bytes: Int = 5000) throws -> URL {
        let u = dir.appendingPathComponent("Music").appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: u)
        return u
    }

    private func make() async throws -> (FakeWorkDriveClient, FakeDirectService, DirectEditor) {
        let drive = FakeWorkDriveClient()
        let svc = try await FakeDirectService(drive: drive)
        return (drive, svc, DirectEditor(client: drive, service: svc, now: { Date(timeIntervalSince1970: 1_766_000_000) }, sleep: { _ in }))
    }

    func testMediaThenEnvelopeThenRegister() async throws {
        let (drive, svc, editor) = try await make()
        let music = try writeMusic()
        let job = try await editor.sendVersion(try writeVersion(music: music), byName: "Meera Nair")
        XCTAssertEqual(job.stage, .registered)
        let media = drive.tree(svc.media)
        XCTAssertEqual(media.count, 1)
        let mediaName = try XCTUnwrap(media.keys.first)
        XCTAssertTrue(mediaName.hasSuffix("-song.mp3"))
        XCTAssertEqual(mediaName.count, 8 + "-song.mp3".count)
        let envelopes = drive.tree(svc.versions)
        XCTAssertEqual(envelopes.count, 1)
        let envName = try XCTUnwrap(envelopes.keys.first)
        XCTAssertTrue(envName.contains("-Meera-"), envName)
        // The version in the package names the package's copy, never this Mac's path.
        let text = String(decoding: try XCTUnwrap(envelopes[envName]), as: UTF8.self)
        let opened = try XCTUnwrap(CarrierRules.openEnvelope(text))
        XCTAssertEqual(opened.path, versionPath)
        let edit = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(opened.content.utf8)) as? [String: Any])
        let m = try XCTUnwrap(edit["music"] as? [String: Any])
        XCTAssertEqual(m["path"] as? String, "shared-media/" + mediaName)
        XCTAssertEqual(m["relativePath"] as? String, "shared-media/" + mediaName)
        XCTAssertFalse(text.contains(dir.path), "this Mac's own path never leaves it")
        XCTAssertEqual(svc.registered.count, 1)
        XCTAssertEqual(svc.registered[0].name, envName)
        XCTAssertEqual(svc.registered[0].media.map(\.path), ["shared-media/" + mediaName])
    }

    func testMediaAlreadyInThePackageIsNotSentAgain() async throws {
        let (drive, svc, editor) = try await make()
        let music = try writeMusic()
        _ = try await editor.sendVersion(try writeVersion(music: music), byName: "Meera")
        let mediaUploads = drive.uploadLog.filter { $0.hasSuffix("song.mp3") }.count
        XCTAssertEqual(mediaUploads, 1)
        // A second version using the same music (another editor, even): same content, same name, nothing to send.
        _ = try await editor.sendVersion(try writeVersion(music: music), byName: "Ravi")
        XCTAssertEqual(drive.uploadLog.filter { $0.hasSuffix("song.mp3") }.count, 1)
        XCTAssertEqual(svc.registered.count, 2)
        XCTAssertEqual(svc.registered[1].media.count, 1)
    }

    func testA409WithTheSameSizeIsDone() async throws {
        let (drive, svc, editor) = try await make()
        let music = try writeMusic()
        // The file is there but the service's list was stale: WorkDrive answers 409, the sizes agree, so it counts as sent.
        let digest = ShareScanner.hash(music, size: 5000)
        let shared = SharePathRules.contentName(original: music.path, digest: digest)
        let there = try await drive.upload(data: Data(repeating: 7, count: 5000), name: (shared as NSString).lastPathComponent, parentID: svc.media, overwrite: false)
        let staleMedia = svc.media
        let before = drive.uploadLog.count
        let stale = StaleDirect(inner: svc)
        let editor2 = DirectEditor(client: drive, service: stale, sleep: { _ in })
        let job = try await editor2.sendVersion(try writeVersion(music: music), byName: "Meera")
        XCTAssertEqual(job.media.first?.id, there.id)
        XCTAssertEqual(drive.uploadLog.count - before, 2, "one try at the media (409), then the envelope")
        XCTAssertEqual(drive.tree(staleMedia).count, 1)
        XCTAssertEqual(job.stage, .registered)
        _ = editor
    }

    func testOfflineKeepsTheStageAndResumes() async throws {
        let (drive, svc, editor) = try await make()
        let music = try writeMusic()
        let job = try writeVersion(music: music)
        let saved = Box<DirectVersionJob?>(nil)
        // The media goes; the envelope cannot (no network): every upload after the first fails.
        let failing = FailAfter(drive: drive, allowed: 1)
        let flaky = DirectEditor(client: failing, service: svc, sleep: { _ in })
        do { _ = try await flaky.sendVersion(job, byName: "Meera", save: { saved.value = $0 }); XCTFail("should not finish") }
        catch { XCTAssertEqual(error as? ShareProblem, .noNetwork) }
        let failed = try XCTUnwrap(saved.value)
        XCTAssertEqual(failed.stage, .media, "the stage reached is kept")
        XCTAssertEqual(failed.media.count, 1)
        XCTAssertTrue(svc.registered.isEmpty)
        // The network is back: the rest goes, and the media is not sent again.
        let done = try await editor.sendVersion(failed, byName: "Meera")
        XCTAssertEqual(done.stage, .registered)
        XCTAssertEqual(drive.uploadLog.filter { $0.hasSuffix("song.mp3") }.count, 1)
        XCTAssertEqual(svc.registered.count, 1)
    }

    func testARefusalFromWorkDriveAsksTheServiceToCheckAgain() async throws {
        let (drive, svc, editor) = try await make()
        drive.uploadFailures = [(name: nil, error: .accessRemoved, times: 5)]
        do { _ = try await editor.sendVersion(try writeVersion(music: nil), byName: "Meera"); XCTFail() }
        catch { XCTAssertEqual(error as? ShareProblem, .editAccessChanged) }
        XCTAssertEqual(svc.rechecks, 1)
        XCTAssertTrue(svc.registered.isEmpty)
    }

    func testARefusedRegisterAlsoRechecks() async throws {
        let (_, svc, editor) = try await make()
        svc.registerFailure = .accessRemoved
        do { _ = try await editor.sendVersion(try writeVersion(music: nil), byName: "Meera"); XCTFail() }
        catch { XCTAssertEqual(error as? ShareProblem, .editAccessChanged) }
        XCTAssertEqual(svc.rechecks, 1)
    }

    func testAGrantThatIsNotActiveWaits() async throws {
        let (_, svc, editor) = try await make()
        svc.grant = EditGrant(state: .needsConnect)
        do { _ = try await editor.sendVersion(try writeVersion(music: nil), byName: "Meera"); XCTFail() }
        catch { XCTAssertEqual(error as? DirectNotActive, DirectNotActive(grant: EditGrant(state: .needsConnect))) }
    }

    func testAMissingMediaFileStopsWithItsName() async throws {
        let (_, _, editor) = try await make()
        let gone = dir.appendingPathComponent("Music/gone.mp3")
        do { _ = try await editor.sendVersion(try writeVersion(music: gone), byName: "Meera"); XCTFail() }
        catch { XCTAssertEqual(error as? ShareProblem, .other(SharePathRules.missingLine(["gone.mp3"]))) }
    }

    // MARK: renders

    private func renderJob(bytes: Int = 4000) throws -> RenderUploadJob {
        let f = dir.appendingPathComponent("Intro-edit.mp4")
        try Data(repeating: 1, count: bytes).write(to: f)
        return RenderUploadJob(sessionID: "S1", folder: folder.path, file: f.path, title: "Intro", remoteName: "Intro-edit-20261219T1030Z.mp4", size: 0)
    }

    func testARenderIsCreatedUploadedAndCommitted() async throws {
        let (drive, svc, editor) = try await make()
        let done = try await editor.sendRender(try renderJob())
        XCTAssertEqual(done.stage, .committed)
        XCTAssertEqual(drive.tree(svc.renders).keys.sorted(), ["Intro-edit-20261219T1030Z.mp4"])
        XCTAssertEqual(svc.created.count, 1)
        XCTAssertEqual(svc.committed.map(\.size), [4000])
    }

    func testARenderResumesWithoutCreatingAnotherOrSendingTheFileTwice() async throws {
        let (drive, svc, editor) = try await make()
        let saved = Box<RenderUploadJob?>(nil)
        let flaky = DirectEditor(client: FailAfter(drive: drive, allowed: 0), service: svc, sleep: { _ in })
        do { _ = try await flaky.sendRender(try renderJob(), save: { saved.value = $0 }); XCTFail() }
        catch { XCTAssertEqual(error as? ShareProblem, .noNetwork) }
        let resumed = try XCTUnwrap(saved.value)
        XCTAssertEqual(resumed.stage, .created)
        XCTAssertEqual(resumed.renderID, "R1")
        let done = try await editor.sendRender(resumed)
        XCTAssertEqual(done.stage, .committed)
        XCTAssertEqual(svc.created.count, 1, "the render is not created again")
        // A second pass after the file landed (a restart after upload, before commit) sends nothing more.
        var again = done; again.stage = .uploaded
        let before = drive.uploadLog.count
        _ = try await editor.sendRender(again)
        XCTAssertEqual(drive.uploadLog.count, before)
    }

    func testCancelTrashesThePartialFileAndTellsTheService() async throws {
        let (drive, svc, editor) = try await make()
        var job = try renderJob()
        job.renderID = "R1"
        // The partial file is in renders/ but its id never reached the job (cut off).
        let partial = try await drive.upload(data: Data(repeating: 1, count: 10), name: job.remoteName, parentID: svc.renders, overwrite: false)
        await editor.cancelRender(job)
        XCTAssertEqual(svc.canceled, ["R1"])
        XCTAssertEqual(drive.trashed, [partial.id])
        // With the id known it is trashed directly.
        var known = job; known.fileID = "idX"
        await editor.cancelRender(known)
        XCTAssertEqual(drive.trashed.last, "idX")
    }

    func testOnlyAnActiveGrantMaySendRenders() async throws {
        let (_, svc, editor) = try await make()
        svc.grant = EditGrant(state: .applying)
        do { _ = try await editor.sendRender(try renderJob()); XCTFail() } catch { XCTAssertTrue(error is DirectNotActive) }
        XCTAssertTrue(svc.created.isEmpty)
    }

    func testAnOldPendingVersionsFileStillDecodes() throws {
        let old = #"[{"sessionID":"S1","folder":"/x","path":"a.versions/b.version.json"}]"#
        let list = try JSONDecoder().decode([DirectVersionJob].self, from: Data(old.utf8))
        XCTAssertEqual(list, [DirectVersionJob(sessionID: "S1", folder: "/x", path: "a.versions/b.version.json")])
    }
}

/// A service whose list of files is always empty (it has not heard of what is already there).
private final class StaleDirect: DirectService {
    let inner: FakeDirectService
    init(inner: FakeDirectService) { self.inner = inner }
    func direct(sessionID: String, recheck: Bool) async throws -> DirectInfo {
        var i = try await inner.direct(sessionID: sessionID, recheck: recheck); i.files = []; return i
    }
    func registerVersion(sessionID: String, fileID: String, name: String, size: Int64, media: [DirectFileRef]) async throws {
        try await inner.registerVersion(sessionID: sessionID, fileID: fileID, name: name, size: size, media: media)
    }
    func createRender(sessionID: String, name: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws -> RenderStart { try await inner.createRender(sessionID: sessionID, name: name, size: size, lengthSeconds: lengthSeconds, extras: extras) }
    func renderProgress(sessionID: String, renderID: String, doneBytes: Int64, fileID: String?) async throws {}
    func commitRender(sessionID: String, renderID: String, fileID: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws {}
    func cancelRender(sessionID: String, renderID: String, fileID: String?) async throws {}
    func renders(sessionID: String) async throws -> RenderList { RenderList(renders: [], play: nil) }
    func setPlay(sessionID: String, source: String) async throws {}
}

/// A WorkDrive that lets `allowed` uploads through and then loses the network.
private final class FailAfter: WorkDriveClient {
    let drive: FakeWorkDriveClient
    var allowed: Int
    init(drive: FakeWorkDriveClient, allowed: Int) { self.drive = drive; self.allowed = allowed }
    private func gate() throws { if allowed <= 0 { throw ShareProblem.noNetwork }; allowed -= 1 }
    func currentUser() async throws -> WDUser { try await drive.currentUser() }
    func myFoldersID() async throws -> String { try await drive.myFoldersID() }
    func createFolder(name: String, parentID: String) async throws -> WDItem { try await drive.createFolder(name: name, parentID: parentID) }
    func listChildren(folderID: String) async throws -> [WDItem] { try await drive.listChildren(folderID: folderID) }
    func itemInfo(id: String) async throws -> WDItem { try await drive.itemInfo(id: id) }
    func upload(fileURL: URL, name: String, parentID: String, overwrite: Bool, control: TransferControl,
                progress: @escaping @Sendable (Int64) -> Void) async throws -> WDItem {
        try gate(); return try await drive.upload(fileURL: fileURL, name: name, parentID: parentID, overwrite: overwrite, control: control, progress: progress)
    }
    func upload(data: Data, name: String, parentID: String, overwrite: Bool) async throws -> WDItem {
        try gate(); return try await drive.upload(data: data, name: name, parentID: parentID, overwrite: overwrite)
    }
    func download(id: String, to destination: URL, resumeFrom: Int64, control: TransferControl,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64 {
        try await drive.download(id: id, to: destination, resumeFrom: resumeFrom, control: control, progress: progress)
    }
    func trash(id: String) async throws { try await drive.trash(id: id) }
}

final class DirectEditRulesTests: XCTestCase {
    private func grant(_ s: EditGrantState, _ message: String = "", code: String? = nil) -> EditGrant { EditGrant(state: s, message: message, code: code) }

    func testWhoWritesDirectAndWhoWaits() {
        XCTAssertEqual(DirectEditRules.saveRoute(isOwner: true, canEdit: true, grant: nil), .direct)
        XCTAssertEqual(DirectEditRules.saveRoute(isOwner: false, canEdit: true, grant: grant(.active)), .direct)
        XCTAssertEqual(DirectEditRules.saveRoute(isOwner: false, canEdit: true, grant: nil), .direct, "a service that does not say: try")
        for s: EditGrantState in [.needsConnect, .needsCopy, .applying, .refused, .ownerOffline, .removing] {
            XCTAssertEqual(DirectEditRules.saveRoute(isOwner: false, canEdit: true, grant: grant(s)), .queued, "\(s)")
        }
        XCTAssertEqual(DirectEditRules.saveRoute(isOwner: false, canEdit: false, grant: grant(.active)), .viewOnly)
    }

    func testRenderSwitchIsForTheOwnerAndActiveEditorsWithAReadyCopy() {
        XCTAssertTrue(DirectEditRules.canSendRender(isOwner: true, canEdit: true, grant: nil, copyReady: true))
        XCTAssertTrue(DirectEditRules.canSendRender(isOwner: false, canEdit: true, grant: grant(.active), copyReady: true))
        XCTAssertFalse(DirectEditRules.canSendRender(isOwner: false, canEdit: true, grant: grant(.applying), copyReady: true))
        XCTAssertFalse(DirectEditRules.canSendRender(isOwner: false, canEdit: true, grant: nil, copyReady: true))
        XCTAssertFalse(DirectEditRules.canSendRender(isOwner: false, canEdit: false, grant: grant(.active), copyReady: true))
        XCTAssertFalse(DirectEditRules.canSendRender(isOwner: true, canEdit: true, grant: nil, copyReady: false))
    }

    func testMediaIsNamedByContentAndDeduplicated() {
        XCTAssertEqual(SharePathRules.contentName(original: "/Users/a/Music/song.mp3", digest: "sha256:0123456789abcdef"), "shared-media/01234567-song.mp3")
        XCTAssertEqual(SharePathRules.contentName(original: "/x/y:z.mp3", digest: "sample:ffffffff00"), "shared-media/ffffffff-y-z.mp3")
        let a = DirectEditRules.MediaCandidate(original: "/a/song.mp3", size: 10, digest: "sha256:aaaaaaaa11")
        let b = DirectEditRules.MediaCandidate(original: "/b/song.mp3", size: 10, digest: "sha256:aaaaaaaa11")   // same bytes, other place
        let c = DirectEditRules.MediaCandidate(original: "/a/voice.m4a", size: 20, digest: "sha256:bbbbbbbb22")
        let there = DirectFileRef(path: "shared-media/bbbbbbbb-voice.m4a", id: "F9", size: 20)
        let steps = DirectEditRules.mediaPlan([a, b, c], existing: [there])
        XCTAssertEqual(steps.map(\.shared), ["shared-media/aaaaaaaa-song.mp3", "shared-media/bbbbbbbb-voice.m4a"])
        XCTAssertEqual(steps.map(\.needsUpload), [true, false])
        XCTAssertEqual(DirectEditRules.uploadBytes(steps), 10)
        // Same name but another size is not the same file.
        let wrong = DirectFileRef(path: "shared-media/bbbbbbbb-voice.m4a", id: "F9", size: 21)
        XCTAssertTrue(DirectEditRules.mediaPlan([c], existing: [wrong])[0].needsUpload)
    }

    func testRenderFileName() {
        let d = Date(timeIntervalSince1970: 1_766_140_200)   // 2025-12-19T10:30:00Z
        XCTAssertEqual(DirectEditRules.renderFileName(localName: "Intro edit.MP4", at: d), "Intro-edit-20251219T1030Z.mp4")
        XCTAssertEqual(DirectEditRules.renderFileName(localName: "../x", at: d), "x-20251219T1030Z")
    }

    func testWhatAFailureDoesToWhatWasBeingSent() {
        XCTAssertEqual(DirectEditRules.afterFailure(.notConnected), .keep(note: "Your versions will be sent when you connect WorkDrive."))
        XCTAssertEqual(DirectEditRules.afterFailure(.reconnect), .keep(note: DirectEditRules.queuedLine))
        XCTAssertEqual(DirectEditRules.afterFailure(.editAccessChanged), .keep(note: ShareProblem.editAccessChanged.message))
        if case .keep = DirectEditRules.afterFailure(.noNetwork) {} else { XCTFail() }
        XCTAssertEqual(DirectEditRules.afterFailure(.other("x")), .drop)
        XCTAssertEqual(DirectEditRules.afterFailure(.tooBig), .drop)
    }

    func testTheLinesUnderAPerson() {
        func line(_ g: EditGrant, forOwner: Bool = false) -> String? { DirectEditRules.grantLine(g, owner: "Ravi", person: "Meera", forOwner: forOwner) }
        XCTAssertNil(line(grant(.active)))
        XCTAssertEqual(line(grant(.needsConnect)), "Connect WorkDrive to edit this session. Until then you can view it.")
        XCTAssertEqual(line(grant(.needsCopy)), "You can edit once Ravi saves this session to the cloud.")
        XCTAssertEqual(line(grant(.applying)), "Getting edit access in WorkDrive\u{2026}")
        XCTAssertEqual(line(grant(.ownerOffline)), "Ravi needs to reconnect WorkDrive in Greenroom before you can edit.")
        XCTAssertEqual(line(grant(.refused, code: "R910")),
                       "Ravi\u{2019}s Zoho organisation doesn\u{2019}t allow sharing outside it, so you can view this session but not edit it. Ask Ravi to allow outside sharing, or connect a WorkDrive in the same organisation.")
        XCTAssertEqual(line(grant(.refused, code: "R910"), forOwner: true), "Meera can only view: Zoho refused to share with them (outside the organisation).")
        XCTAssertEqual(line(grant(.refused, code: "R214")), "Zoho doesn\u{2019}t know the email you were added with. Connect WorkDrive with the account you use in Zoho.")
        XCTAssertEqual(line(grant(.removing), forOwner: true), "Meera still has WorkDrive access until you reconnect WorkDrive.")
        XCTAssertNil(line(grant(.removing)), "only the owner hears about it")
        XCTAssertEqual(line(grant(.needsConnect), forOwner: true), "Meera needs to connect WorkDrive to edit. Until then they can view it.")
        XCTAssertEqual(line(grant(.needsCopy), forOwner: true), "Meera can edit once this session is saved to the cloud.")
        XCTAssertEqual(line(grant(.refused, "The service's own words")), "The service's own words", "the service's words win")
        for s: EditGrantState in [.needsConnect, .needsCopy, .applying, .refused, .ownerOffline, .removing] {
            for o in [true, false] { XCTAssertFalse((line(grant(s), forOwner: o) ?? "").contains("\u{2014}"), "no em dash") }
        }
    }

    func testFirstNameFromAnEmail() {
        XCTAssertEqual(DirectEditRules.firstName(email: "meera.iyer@x.com"), "Meera")
        XCTAssertEqual(DirectEditRules.firstName(email: "ravi@x.com"), "Ravi")
    }
}

final class DirectContractTests: XCTestCase {
    func testDirectAnswerDecodes() throws {
        let json = #"""
        {"folderId":"F1","dc":"in","grant":{"state":"active","message":""},
         "folders":{"versions":"V1","media":"M1","renders":"R1"},
         "files":[{"path":"shared-media/ab12cd34-a.mp3","id":"X1","size":12},{"path":"bad"}]}
        """#
        let d = try XCTUnwrap(CarrierRules.decodeDirect(Data(json.utf8)))
        XCTAssertEqual(d.folderID, "F1")
        XCTAssertEqual(d.region, .in)
        XCTAssertEqual(d.grant?.state, .active)
        XCTAssertEqual([d.versionsFolder, d.mediaFolder, d.rendersFolder], ["V1", "M1", "R1"])
        XCTAssertEqual(d.files, [DirectFileRef(path: "shared-media/ab12cd34-a.mp3", id: "X1", size: 12)])
        XCTAssertTrue(d.canWrite)
        let refused = try XCTUnwrap(CarrierRules.decodeDirect(Data(#"{"folderId":"F","grant":{"state":"refused","message":"m","code":"R910"}}"#.utf8)))
        XCTAssertEqual(refused.grant, EditGrant(state: .refused, message: "m", code: "R910"))
        XCTAssertFalse(refused.canWrite)
        XCTAssertNil(CarrierRules.decodeDirect(Data(#"{"grant":{}}"#.utf8)))
    }

    func testEditOnRowsAndPeopleDecodes() throws {
        let list = #"{"sessions":[{"id":"S1","title":"T","started":1,"edit":{"state":"needs_copy","message":"You can edit once Ravi saves this session to the cloud."}}]}"#
        let rows = try XCTUnwrap(AccountRules.decodeList(Data(list.utf8)))
        XCTAssertEqual(rows[0].edit?.state, .needsCopy)
        let people = #"{"people":[{"email":"a@x.com","role":"editor","edit":{"state":"owner_offline","message":""}},{"email":"b@x.com","role":"invited"}]}"#
        let p = try XCTUnwrap(AccountRules.decodePeople(Data(people.utf8)))
        XCTAssertEqual(p[0].edit?.state, .ownerOffline)
        XCTAssertNil(p[1].edit)
    }

    func testRendersAndPlayDecode() {
        let json = #"{"renders":[{"id":"r1","name":"a.mp4","by":"Ravi","made":1000,"size":5,"lengthSeconds":61,"state":"ready"},{"id":"r2","name":"b.mp4","made":2000,"state":"uploading"},{"name":"no id"}],"play":"render:r1"}"#
        let l = CarrierRules.decodeRenders(Data(json.utf8))
        XCTAssertEqual(l.renders.map(\.id), ["r2", "r1"], "newest first")
        XCTAssertEqual(l.renders[1].lengthSeconds, 61)
        XCTAssertEqual(l.renders[0].state, .uploading)
        XCTAssertEqual(l.play, "render:r1")
        XCTAssertEqual(CarrierRules.decodeRenders(Data(#"{"renders":[],"play":{"source":"export"}}"#.utf8)).play, "export")
        XCTAssertNil(CarrierRules.decodeRenders(Data("{}".utf8)).play)
        XCTAssertEqual(CarrierRules.decodeRenderCreated(Data(#"{"id":"r9","existing":true,"state":"uploading","folderId":"F","fileId":"X","upDone":5}"#.utf8)),
                       RenderStart(id: "r9", fileID: "X", existing: true))
        XCTAssertEqual(CarrierRules.decodeRenderCreated(Data(#"{"id":"r9"}"#.utf8)), RenderStart(id: "r9", fileID: nil, existing: false))
        XCTAssertNil(CarrierRules.decodeRenders(Data(#"{"renders":[],"play":"","default":"export","sources":{"export":{},"recording":{}}}"#.utf8)).play, "empty means automatic")
    }

    func testRequestBodies() throws {
        func obj(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:] }
        let reg = obj(CarrierRules.registerBody(fileID: "F", name: "n.json", size: 9, media: [DirectFileRef(path: "shared-media/a-b.mp3", id: "M", size: 3)]))
        XCTAssertEqual(reg["fileId"] as? String, "F")
        XCTAssertEqual((reg["media"] as? [[String: Any]])?.first?["path"] as? String, "shared-media/a-b.mp3")
        XCTAssertEqual(obj(CarrierRules.renderCreateBody(name: "a.mp4", size: 5, lengthSeconds: 61.9))["lengthSeconds"] as? Int, 61)
        let commit = obj(CarrierRules.renderCommitBody(fileID: "F", size: 5, lengthSeconds: 61.9))
        XCTAssertEqual(commit["fileId"] as? String, "F")
        XCTAssertEqual(commit["lengthSeconds"] as? Int, 61)
        // The time map and the version ride along when the render has them (docs/specs/time-maps.md TM9).
        let extras = RenderExtras(timeMap: TimeMapRules.identity(length: 5), versionId: "20261220T101500Z-ab12")
        let withMap = obj(CarrierRules.renderCreateBody(name: "a.mp4", size: 5, lengthSeconds: 5, extras: extras))
        XCTAssertEqual(withMap["versionId"] as? String, "20261220T101500Z-ab12")
        XCTAssertEqual((withMap["timeMap"] as? [String: Any])?["v"] as? Int, 1)
        XCTAssertNotNil(obj(CarrierRules.renderCommitBody(fileID: "F", size: 5, lengthSeconds: 5, extras: extras))["timeMap"])
        XCTAssertNil(obj(CarrierRules.renderCreateBody(name: "a.mp4", size: 5, lengthSeconds: 5))["timeMap"], "no map, no field")
        let tooMany = TimeMap(length: 1, segs: Array(repeating: TimeMap.Segment(takeNo: 1, take: nil, src: [0, 1000], media: nil, len: nil, out: 0, rate: 1), count: TimeMapRules.maxSegments + 1))
        XCTAssertNil(RenderExtras(timeMap: tooMany, versionId: nil).fields["timeMap"], "a map the service cannot keep is left out, not cut")
        let clipBody = obj(SectionClipRules.commitBody(fileID: "F", size: 9, clipStartMs: 18_800, lengthMs: 33_200, takeNo: 2))
        XCTAssertEqual(((clipBody["timeMap"] as? [String: Any])?["segs"] as? [[String: Any]])?.first?["src"] as? [Int], [18_800, 52_000])
        XCTAssertEqual(obj(CarrierRules.renderProgressBody(doneBytes: 7, fileID: nil)).keys.sorted(), ["doneBytes"])
        XCTAssertEqual(obj(CarrierRules.renderCancelBody(fileID: "F"))["fileId"] as? String, "F")
        XCTAssertTrue(obj(CarrierRules.renderCancelBody(fileID: nil)).isEmpty)
        XCTAssertEqual(obj(CarrierRules.playBody(source: DirectEditRules.automaticSource))["source"] as? String, "")
        XCTAssertEqual(obj(CarrierRules.playBody(source: "render:r1"))["source"] as? String, "render:r1")
    }

    func testVersionFileNameMatchesTheService() {
        // The same cases as server/questions/test/packages-rules.test.js.
        let d = Date(timeIntervalSince1970: 1_766_074_325)   // any instant: compare against the stamp it prints
        let stamp = CarrierRules.versionFileName(at: d, byName: "Ada", name: "").prefix(16)
        XCTAssertEqual(CarrierRules.versionFileName(at: d, byName: "Meera Nair", name: "Edit 3.json"), stamp + "-Meera-Edit-3.json")
        XCTAssertEqual(CarrierRules.versionFileName(at: d, byName: "", name: "../../x"), stamp + "-someone-x")
        XCTAssertEqual(CarrierRules.versionFileName(at: d, byName: "Ada", name: ""), stamp + "-Ada-version")
        XCTAssertEqual(String(stamp).count, 16)
    }

    func testTheServicesNewCodesBecomePlainProblems() {
        func code(_ c: String, _ status: Int = 409) -> ShareProblem { CarrierRules.problem(status: status, body: Data(#"{"code":"\#(c)","error":"x"}"#.utf8)) }
        XCTAssertEqual(code("verify_failed"), .notVerified)
        XCTAssertEqual(code("size_mismatch"), .notVerified)
        XCTAssertEqual(code("stale"), .sendStale)
        XCTAssertEqual(code("not_active", 403), .editAccessChanged)
        if case .other(let t) = code("wrong_folder", 400) { XCTAssertTrue(t.contains("not in this session")) } else { XCTFail() }
        XCTAssertEqual(DirectEditRules.afterFailure(.notVerified), .keep(note: ShareProblem.notVerified.message))
        XCTAssertEqual(DirectEditRules.afterFailure(.sendStale), .drop)
        for p: ShareProblem in [.notVerified, .sendStale] { XCTAssertFalse(p.message.contains("\u{2014}")) }
    }

    func testTheServicesRefusalCodesBecomePlainProblems() {
        for id in ["R905", "R910", "R911", "R914", "R952", "R953", "R955", "R956", "R260", "R971", "R973", "R974"] {
            XCTAssertEqual(ShareProblemRules.map(status: 403, zohoID: id), .sharingRefused(owner: ""), id)
            XCTAssertEqual(CarrierRules.problem(status: 403, body: Data(#"{"code":"\#(id)","error":"x"}"#.utf8)), .sharingRefused(owner: ""), id)
        }
        XCTAssertEqual(ShareProblemRules.map(status: 400, zohoID: "R214"), .unknownZohoEmail(""))
        XCTAssertEqual(CarrierRules.problem(status: 400, body: Data(#"{"code":"R214"}"#.utf8)), .unknownZohoEmail(""))
        XCTAssertEqual(ShareProblemRules.map(status: 404, zohoID: "R004"), .accessRemoved, "R004 stays a plain no-access")
        XCTAssertTrue(ShareProblemRules.isDirectRefusal(.accessRemoved))
        XCTAssertTrue(ShareProblemRules.isDirectRefusal(.reconnect))
        XCTAssertFalse(ShareProblemRules.isDirectRefusal(.noNetwork))
        XCTAssertEqual(ShareProblem.unknownZohoEmail("sam@x.com").message, "Zoho doesn\u{2019}t know the email sam@x.com. Connect WorkDrive with the account you use in Zoho.")
        XCTAssertEqual(ShareProblem.sharingRefused(owner: "Ravi").message.hasPrefix("Ravi\u{2019}s Zoho organisation"), true)
        XCTAssertEqual(ShareProblem.editAccessChanged.message, "Your edit access in WorkDrive changed. Greenroom is checking it again.")
        for p: ShareProblem in [.sharingRefused(owner: "Ravi"), .sharingRefused(owner: ""), .unknownZohoEmail("a@b.c"), .editAccessChanged] {
            XCTAssertFalse(p.message.contains("\u{2014}"))
            XCTAssertFalse(p.isRetryable)
        }
    }
}
