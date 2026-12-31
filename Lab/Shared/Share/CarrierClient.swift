//
//  CarrierClient.swift
//
//  Lab's copy of App/Share/CarrierClient.swift: the calls for uploading and sharing, on Lab's own routes
//  (`/api/lab/...`, docs/specs/lab-web.md LW5); WorkDrive's stay `/api/workdrive/...`. Every call goes through
//  `ServiceClient`. Foundation only, so the tests drive it with a fake transport.
//
import Foundation

final class CarrierClient: ZohoTokenProviding, PackageService {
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

    private func sessionPath(_ id: String) -> String { "/api/lab/sessions/\(Self.segment(id))" }

    func createPackage(key: String, title: String, lengthSeconds: Double?, started: Date?) async throws -> String {
        let d = try await call("/api/lab/packages", method: "POST", json: CarrierRules.createBody(key: key, title: title, lengthSeconds: lengthSeconds, started: started))
        guard let id = CarrierRules.decodeCreated(d) else { throw ShareProblem.other("Greenroom sent an answer this version cannot read.") }
        return id
    }

    /// The sessions this account has a package for.
    func mine() async throws -> Set<String>? { CarrierRules.decodeMine(try await call("/api/lab/packages")) }

    func beginUpload(sessionID: String, folderID: String, totalBytes: Int64) async throws {
        _ = try await call(sessionPath(sessionID) + "/package/begin", method: "POST",
                           json: CarrierRules.beginBody(folderID: folderID, totalBytes: totalBytes))
    }

    func reportProgress(sessionID: String, doneBytes: Int64, totalBytes: Int64) async throws {
        _ = try await call(sessionPath(sessionID) + "/package/progress", method: "POST",
                           json: CarrierRules.progressBody(doneBytes: doneBytes, totalBytes: totalBytes))
    }

    func commitUpload(sessionID: String, commit: CloudCommit) async throws {
        _ = try await call(sessionPath(sessionID) + "/package/commit", method: "POST", json: CarrierRules.commitBody(commit))
    }

    func cancelUpload(sessionID: String) async throws -> Bool {
        let d = try await call(sessionPath(sessionID) + "/package/cancel", method: "POST", json: Data("{}".utf8))
        return CarrierRules.decodeRemoved(d)
    }

    func failUpload(sessionID: String) async throws {
        _ = try await call(sessionPath(sessionID) + "/package/fail", method: "POST", json: Data("{}".utf8))
    }

    // MARK: Sharing

    func people(sessionID: String) async throws -> [SharePerson] {
        guard let people = CarrierRules.decodePeople(try await call(sessionPath(sessionID))) else {
            throw ShareProblem.other("Greenroom sent an answer this version cannot read.")
        }
        return people
    }

    /// Invites, or changes what someone can do. Answers what the service said about the invitation email.
    func share(sessionID: String, email: String, role: ShareRole) async throws -> InviteDelivery? {
        let d = try await call(sessionPath(sessionID) + "/share", method: "POST", json: CarrierRules.shareBody(email: email, role: role))
        return ShareConnectRules.decodeDelivery(d)
    }

    func unshare(sessionID: String, email: String) async throws {
        _ = try await call(sessionPath(sessionID) + "/unshare", method: "POST", json: CarrierRules.emailBody(email))
    }
}
