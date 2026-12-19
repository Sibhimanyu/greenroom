//
//  CarrierClient.swift
//  Greenroom
//
//  This Mac's calls to the Greenroom service for sharing (docs/specs/workdrive-sharing.md W70 to W99): is WorkDrive
//  connected, a short-lived access token for the sharer's own WorkDrive, the package records, the people, the download
//  addresses and the saved versions. Every call is signed with the Mac's device token by `requestFor` (AccountStore); with no
//  sign-in there is no request and the call says `.signedOut`. Foundation only, so the tests drive it with a fake transport.
//  The one door to Zoho itself is `LiveWorkDriveClient`, which uses `accessToken()` from here.
//
import Foundation

protocol CarrierTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionCarrierTransport: CarrierTransport {
    var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ShareProblem.other("Greenroom did not answer.") }
        return (data, http)
    }
}

final class CarrierClient: ZohoTokenProviding, PackageService, PackageSource {
    /// A request to the service as this account (path, method, JSON body), nil when signed out.
    typealias RequestFor = @Sendable (_ path: String, _ method: String, _ json: Data?) async -> URLRequest?

    private let transport: CarrierTransport
    private let requestFor: RequestFor
    private let now: () -> Date
    private let tokens: TokenCache

    init(transport: CarrierTransport = URLSessionCarrierTransport(), now: @escaping () -> Date = Date.init, requestFor: @escaping RequestFor) {
        self.transport = transport
        self.requestFor = requestFor
        self.now = now
        self.tokens = TokenCache()
    }

    // MARK: plumbing

    private func call(_ path: String, method: String = "GET", json: Data? = nil) async throws -> Data {
        guard let r = await requestFor(path, method, json) else { throw ShareProblem.signedOut }
        do {
            let (data, http) = try await transport.send(r)
            if (200...299).contains(http.statusCode) { return data }
            throw CarrierRules.problem(status: http.statusCode, body: data)
        } catch { throw ShareProblemRules.map(error: error) }
    }

    private static func segment(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id }

    // MARK: WorkDrive connection

    func status() async throws -> CarrierStatus {
        let d = try await call("/api/workdrive/status")
        guard let s = CarrierRules.decodeStatus(d) else { throw ShareProblem.other("Greenroom sent an answer this version cannot read.") }
        return s
    }

    /// The address to open in the browser to connect this account's WorkDrive.
    func connectURL() async throws -> URL {
        let d = try await call("/api/workdrive/connect", method: "POST", json: Data("{}".utf8))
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

    private actor TokenCache {
        private var current: CarrierToken?
        private var inFlight: Task<CarrierToken, Error>?
        private(set) var requests = 0

        func get(now: @escaping () -> Date, fetch: @escaping @Sendable () async throws -> CarrierToken) async throws -> CarrierToken {
            if let c = current, !ZohoTokenRules.needsRefresh(expiresAt: c.expiresAt, now: now()) { return c }
            if let task = inFlight { return try await task.value }
            requests += 1
            let task = Task { try await fetch() }
            inFlight = task
            defer { inFlight = nil }
            do {
                let t = try await task.value
                current = t
                return t
            } catch {
                current = nil
                throw error
            }
        }

        func clear() { current = nil }
    }

    // MARK: PackageService

    func createPackage(key: String, title: String, lengthSeconds: Double?) async throws -> String {
        let d = try await call("/api/library/packages", method: "POST", json: CarrierRules.createBody(key: key, title: title, lengthSeconds: lengthSeconds))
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

    func cancelUpload(sessionID: String) async throws -> Bool {
        let d = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/cancel", method: "POST", json: Data("{}".utf8))
        return CarrierRules.decodeRemoved(d)
    }

    func failUpload(sessionID: String) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/package/fail", method: "POST", json: Data("{}".utf8))
    }

    func share(sessionID: String, email: String, role: ShareRole) async throws {
        _ = try await call("/api/library/sessions/\(Self.segment(sessionID))/share", method: "POST", json: CarrierRules.shareBody(email: email, role: role))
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
