//
//  CarrierClient.swift
//  Greenroom
//
//  This Mac's calls to the Greenroom service for sharing (docs/specs/workdrive-sharing.md W70 to W99): is WorkDrive
//  connected, a short-lived access token for the sharer's own WorkDrive, the package records, the people, the download
//  addresses and the saved versions. Every call goes through `ServiceClient` (App/Account), which signs it with the Mac's device
//  token; with no sign-in, or a 401, the call says `.signedOut`. Foundation only, so the tests drive it with a fake transport.
//  The one door to Zoho itself is `LiveWorkDriveClient`, which uses `accessToken()` from here.
//
import Foundation

final class CarrierClient: ZohoTokenProviding, PackageService, PackageSource, DirectService {
    private let service: ServiceClient
    private let now: () -> Date
    private let tokens: TokenCache

    init(service: ServiceClient, now: @escaping () -> Date = Date.init) {
        self.service = service
        self.now = now
        self.tokens = TokenCache()
    }

    // MARK: plumbing

    private func call(_ path: String, method: String = "GET", json: Data? = nil) async throws -> Data {
        switch await service.call(path, method: method, json: json) {
        case .ok(let data): return data
        case .signedOut: throw ShareProblem.signedOut
        case .refused(let status, let body): throw CarrierRules.problem(status: status, body: body)
        case .unreachable(let error): throw ShareProblemRules.map(error: error)
        }
    }

    private static func segment(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id }

    // MARK: WorkDrive connection

    func status() async throws -> CarrierStatus {
        let d = try await call("/api/workdrive/status")
        guard let s = CarrierRules.decodeStatus(d) else { throw ShareProblem.other("Greenroom sent an answer this version cannot read.") }
        return s
    }

    /// The address to open in the browser to connect this account's WorkDrive.
    /// `mail: true` ("Allow Zoho Mail") also asks for permission to send from the account's own Zoho Mail; the service goes round again
    /// without it if Zoho refuses, and remembers that. A plain connect asks WorkDrive only.
    func connectURL(mail: Bool = false) async throws -> URL {
        let d = try await call("/api/workdrive/connect" + (mail ? "?mail=1" : ""), method: "POST", json: Data("{}".utf8))
        guard let u = CarrierRules.decodeConnectURL(d) else { throw ShareProblem.other("Greenroom sent an answer this version cannot read.") }
        return u
    }

    func disconnect() async throws {
        _ = try await call("/api/workdrive/disconnect", method: "POST", json: Data("{}".utf8))
        await tokens.clear()
    }

    /// A WorkDrive access token for this account's WorkDrive: from memory until two minutes before it runs out, once however
    /// many calls ask.
    func accessToken() async throws -> (token: String, region: ZohoRegion) {
        let t = try await tokens.get(now: now) { [self] in
            let d = try await call("/api/workdrive/token")
            guard let t = CarrierRules.decodeToken(d, now: now()) else { throw ShareProblem.other("Greenroom sent an answer this version cannot read.") }
            return t
        }
        return (t.accessToken, t.region)
    }

    /// How many token requests went out (the tests check single flight).
    var tokenRequests: Int { get async { await tokens.requests } }

    /// The Greenroom account changed: a WorkDrive token of the last one is never used for the next.
    func forgetToken() async { await tokens.clear() }

    private actor TokenCache {
        /// Bumped by `clear`, so a fetch that was already out is not kept.
        private var era = 0
        private var current: CarrierToken?
        private var inFlight: Task<CarrierToken, Error>?
        private(set) var requests = 0

        func get(now: @escaping () -> Date, fetch: @escaping @Sendable () async throws -> CarrierToken) async throws -> CarrierToken {
            if let c = current, !ZohoTokenRules.needsRefresh(expiresAt: c.expiresAt, now: now()) { return c }
            if let task = inFlight { return try await task.value }
            requests += 1
            let task = Task { try await fetch() }
            inFlight = task
            let mine = era
            defer { if era == mine { inFlight = nil } }
            do {
                let t = try await task.value
                if era == mine { current = t }
                return t
            } catch {
                if era == mine { current = nil }
                throw error
            }
        }

        func clear() { era += 1; current = nil; inFlight = nil }
    }

    // MARK: PackageService

    func createPackage(key: String, title: String, lengthSeconds: Double?) async throws -> String {
        try await createPackage(key: key, title: title, lengthSeconds: lengthSeconds, sessionID: nil, started: nil, mode: nil)
    }

    func createPackage(key: String, title: String, lengthSeconds: Double?, sessionID: String?, started: Date?, mode: String?) async throws -> String {
        let d = try await call("/api/library/packages", method: "POST", json: CarrierRules.createBody(key: key, title: title, lengthSeconds: lengthSeconds, sessionID: sessionID, started: started, mode: mode))
        guard let id = CarrierRules.decodeCreated(d) else { throw ShareProblem.other("Greenroom sent an answer this version cannot read.") }
        return id
    }

    func beginUpload(sessionID: String, folderID: String, totalBytes: Int64) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/begin", method: "POST",
                           json: CarrierRules.beginBody(folderID: folderID, totalBytes: totalBytes))
    }

    func reportProgress(sessionID: String, doneBytes: Int64, totalBytes: Int64) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/progress", method: "POST",
                           json: CarrierRules.progressBody(doneBytes: doneBytes, totalBytes: totalBytes))
    }

    func commitUpload(sessionID: String, commit: CloudCommit) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/commit", method: "POST", json: CarrierRules.commitBody(commit))
    }

    /// Each take\u{2019}s reaction counts, no names (`ReactionLogRules.graphBodies`). A send that fails is left: the service
    /// still has its own totals.
    func sendReactionCounts(sessionID: String, folder: URL) async {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        let made = { (url: URL) in (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast }
        let takes = files.filter(RoomShareEditedOnly.isRecording).sorted { made($0) < made($1) }
        let rev = ReactionLogRules.ms(Date())
        for (index, take) in takes.enumerated() {
            for body in ReactionLogRules.graphBodies(ReactionLogStore.load(for: take), takeNo: index + 1, rev: rev) {
                _ = try? await call("/api/library/sessions/\(Self.segment(sessionID))/event", method: "POST", json: body)
            }
        }
    }

    func cancelUpload(sessionID: String) async throws -> Bool {
        let d = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/cancel", method: "POST", json: Data("{}".utf8))
        return CarrierRules.decodeRemoved(d)
    }

    func failUpload(sessionID: String) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/fail", method: "POST", json: Data("{}".utf8))
    }

    func share(sessionID: String, email: String, role: ShareRole) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/share", method: "POST", json: CarrierRules.shareBody(email: email, role: role, room: RoomsSurface.isOn))
    }

    func share(sessionID: String, email: String, role: ShareRole, scope: SharePersonScope?) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/share", method: "POST",
                           json: CarrierRules.shareBody(email: email, role: role, scope: scope, room: RoomsSurface.isOn))
    }

    func shareReportingDelivery(sessionID: String, email: String, role: ShareRole, scope: SharePersonScope?, resend: Bool) async throws -> InviteDelivery? {
        let d = try await call("/api/library/sessions/\(Self.segment(sessionID))/share", method: "POST",
                               json: CarrierRules.shareBody(email: email, role: role, scope: scope, resend: resend, room: RoomsSurface.isOn))
        return ShareConnectRules.decodeDelivery(d)
    }

    /// A deliberate change of what an existing person sees (nil: back to the whole session).
    func setScope(sessionID: String, email: String, role: ShareRole, scope: SharePersonScope?) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/share", method: "POST",
                           json: CarrierRules.shareBody(email: email, role: role, scope: scope, wholeIfNone: true, room: RoomsSurface.isOn))
    }

    func unshare(sessionID: String, email: String) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/unshare", method: "POST",
                           json: (try? JSONSerialization.data(withJSONObject: ["email": email])) ?? Data())
    }

    func removePackage(sessionID: String, deleteCopy: Bool) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/remove", method: "POST", json: CarrierRules.removeBody(deleteCopy: deleteCopy))
    }

    // MARK: Reading a package

    func packageInfo(sessionID: String) async throws -> CarrierPackageInfo? {
        let d = try await call("/api/library/sessions/\(Self.segment(sessionID))/package")
        return CarrierRules.decodePackage(d)
    }

    // MARK: Versions

    /// Sends one saved version file (`<take>.versions/<id>.version.json`, small) to the people sharing the session.
    func uploadVersion(sessionID: String, path: String, content: String) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/versions", method: "POST",
                           json: CarrierRules.versionBody(path: path, content: content))
    }

    /// One version's file: where it goes in the session folder and its text.
    func version(sessionID: String, versionID: String) async throws -> (path: String, content: String)? {
        let d = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/versions/\(Self.segment(versionID))")
        guard let text = CarrierRules.decodeVersionText(d) else { return nil }
        return CarrierRules.openEnvelope(text)
    }

    // MARK: DirectService

    private func sessionPath(_ id: String) -> String { "/api/library/sessions/\(Self.segment(id))" }

    func direct(sessionID: String, recheck: Bool) async throws -> DirectInfo {
        let d = try await call(sessionPath(sessionID) + "/package/direct" + (recheck ? "?recheck=1" : ""))
        guard let info = CarrierRules.decodeDirect(d) else { throw ShareProblem.other("Greenroom sent an answer this version cannot read.") }
        return info
    }

    func registerVersion(sessionID: String, fileID: String, name: String, size: Int64, media: [DirectFileRef]) async throws {
        _ = try await call(sessionPath(sessionID) + "/package/versions/register", method: "POST",
                           json: CarrierRules.registerBody(fileID: fileID, name: name, size: size, media: media))
    }

    func createRender(sessionID: String, name: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws -> RenderStart {
        let d = try await call(sessionPath(sessionID) + "/renders", method: "POST", json: CarrierRules.renderCreateBody(name: name, size: size, lengthSeconds: lengthSeconds, extras: extras))
        guard let id = CarrierRules.decodeRenderCreated(d) else { throw ShareProblem.other("Greenroom sent an answer this version cannot read.") }
        return id
    }

    func renderProgress(sessionID: String, renderID: String, doneBytes: Int64, fileID: String?) async throws {
        _ = try await call(sessionPath(sessionID) + "/renders/\(Self.segment(renderID))/progress", method: "POST",
                           json: CarrierRules.renderProgressBody(doneBytes: doneBytes, fileID: fileID))
    }

    func commitRender(sessionID: String, renderID: String, fileID: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws {
        _ = try await call(sessionPath(sessionID) + "/renders/\(Self.segment(renderID))/commit", method: "POST",
                           json: CarrierRules.renderCommitBody(fileID: fileID, size: size, lengthSeconds: lengthSeconds, extras: extras))
    }

    func cancelRender(sessionID: String, renderID: String, fileID: String?) async throws {
        _ = try await call(sessionPath(sessionID) + "/renders/\(Self.segment(renderID))/cancel", method: "POST", json: CarrierRules.renderCancelBody(fileID: fileID))
    }

    func renders(sessionID: String) async throws -> RenderList {
        CarrierRules.decodeRenders(try await call(sessionPath(sessionID) + "/renders"))
    }

    func setPlay(sessionID: String, source: String) async throws {
        _ = try await call(sessionPath(sessionID) + "/play", method: "POST", json: CarrierRules.playBody(source: source))
    }

    // MARK: Sections (docs/specs/sections.md)

    /// The session's sections as the service holds them (nil: it did not say).
    func sections(sessionID: String) async throws -> [SectionRules.Section]? {
        SectionClipRules.decodeSections(try await call(sessionPath(sessionID) + "/sections"))
    }

    /// One change from the editor (`POST .../sections`).
    func sectionsCall(sessionID: String, edit: SectionRules.Edit) async throws {
        _ = try await call(sessionPath(sessionID) + "/sections", method: "POST", json: SectionClipRules.editBody(edit))
    }

    /// The clips a `part` share wants made (SC19).
    func wantedClips(sessionID: String) async throws -> [SectionClipRules.Want] {
        SectionClipRules.decodeWanted(try await call(sessionPath(sessionID) + "/sections/clips?wanted=1"))
    }

    func createClip(sessionID: String, body: Data) async throws -> SectionClipRules.Start {
        let d = try await call(sessionPath(sessionID) + "/sections/clips", method: "POST", json: body)
        guard let s = SectionClipRules.decodeStart(d) else { throw ShareProblem.other("Greenroom sent an answer this version cannot read.") }
        return s
    }
    func clipProgress(sessionID: String, clipID: String, body: Data) async throws {
        _ = try await call(sessionPath(sessionID) + "/sections/clips/\(Self.segment(clipID))/progress", method: "POST", json: body)
    }
    func commitClip(sessionID: String, clipID: String, body: Data) async throws {
        _ = try await call(sessionPath(sessionID) + "/sections/clips/\(Self.segment(clipID))/commit", method: "POST", json: body)
    }
    func cancelClip(sessionID: String, clipID: String, body: Data) async throws {
        _ = try await call(sessionPath(sessionID) + "/sections/clips/\(Self.segment(clipID))/cancel", method: "POST", json: body)
    }

    // MARK: PackageSource

    func links(sessionID: String, paths: [String]?) async throws -> [PackageLink] {
        var out: [PackageLink] = []
        let batches: [[String]?] = paths.map { p in stride(from: 0, to: max(p.count, 1), by: 200).map { Array(p[$0..<min($0 + 200, p.count)]) } } ?? [nil]
        for batch in batches {
            let d = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/access", method: "POST", json: CarrierRules.accessBody(paths: batch))
            out += CarrierRules.decodeLinks(d)
        }
        return out
    }

    func download(_ link: PackageLink, to destination: URL, resumeFrom: Int64, control: TransferControl,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64 {
        guard let url = URL(string: link.location) else { throw ShareProblem.accessRemoved }
        return try await LinkDownload.run(url: url, to: destination, resumeFrom: resumeFrom, control: control, progress: progress)
    }
}
