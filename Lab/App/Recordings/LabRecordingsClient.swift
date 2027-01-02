//
//  LabRecordingsClient.swift
//
//  The calls of the Recordings place (docs/specs/lab-web.md LW5), through `ServiceClient`: the list, Recently deleted,
//  rename and delete, what a WorkDrive recording is made of, and the signed addresses. Nothing here logs; the signed
//  addresses are never stored.
//
import Foundation

enum LabRecordingsError: Error, Equatable {
    case signedOut
    case offline
    /// The server said no, in its own words.
    case refused(status: Int, message: String, code: String?)

    var words: String {
        switch self {
        case .signedOut: return "Sign in to see your recordings in WorkDrive."
        case .offline: return "Greenroom Lab can\u{2019}t be reached. Check your connection."
        case .refused(_, let message, _): return message
        }
    }

    var code: String? { if case .refused(_, _, let code) = self { return code }; return nil }
}

struct LabRecordingsClient {
    let service: ServiceClient
    /// Where a signed address (a path on Lab's server) is fetched from.
    let origin: String
    var transport: ServiceTransport = URLSessionServiceTransport()
    var pause: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    private func call(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        let json = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        switch await service.call(path, method: method, json: json) {
        case .ok(let data): return data
        case .signedOut: throw LabRecordingsError.signedOut
        case .unreachable: throw LabRecordingsError.offline
        case .refused(let status, let data): throw Self.refusal(status: status, data: data)
        }
    }

    static func refusal(status: Int, data: Data) -> LabRecordingsError {
        struct Said: Decodable { var error: String?; var code: String? }
        let said = try? JSONDecoder().decode(Said.self, from: data)
        var message = said?.error ?? ""
        // A few answers are one word for the program, not for a person.
        if message.isEmpty || !message.contains(" ") { message = "That did not work. Try again." }
        return .refused(status: status, message: message, code: said?.code ?? said?.error)
    }

    private static func path(_ id: String, _ tail: String = "") -> String {
        "/api/lab/sessions/" + (id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id) + tail
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw LabRecordingsError.refused(status: 200, message: "The server sent an answer this version cannot read.", code: nil) }
    }

    func list() async throws -> LabCloudList { try decode(LabCloudList.self, await call("/api/lab/sessions")) }

    /// Recently deleted.
    func trashed() async throws -> [LabCloudRecording] { try decode(LabCloudList.self, await call("/api/lab/sessions?trashed=1")).sessions }

    /// The new revision. A 409 means somebody else renamed it first.
    func rename(_ id: String, to title: String, rev: Int) async throws {
        _ = try await call(Self.path(id), method: "PATCH", body: ["title": title, "baseRev": rev])
    }

    func trash(_ id: String) async throws { _ = try await call(Self.path(id, "/trash"), method: "POST", body: [:]) }
    func restore(_ id: String) async throws { _ = try await call(Self.path(id, "/restore"), method: "POST", body: [:]) }
    func deleteForGood(_ id: String) async throws { _ = try await call(Self.path(id), method: "DELETE", body: [:]) }

    func view(_ id: String) async throws -> LabWebView { try decode(LabWebView.self, await call(Self.path(id, "/view"))) }

    /// A note added to a finished recording (API-live.md "Notes in a finished recording"): the line as written.
    func addNote(_ id: String, take: Int, atMs: Int, text: String, noteID: UUID) async throws -> Data {
        let data = try await call(Self.path(id, "/notes"), method: "POST", body: ["take": take, "atMs": atMs, "text": text, "id": noteID.uuidString.lowercased()])
        guard let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let note = said["note"] as? [String: Any],
              let line = try? JSONSerialization.data(withJSONObject: note) else {
            throw LabRecordingsError.refused(status: 200, message: "Couldn\u{2019}t save the note.", code: nil)
        }
        return line
    }

    func deleteNote(_ id: String, noteID: UUID) async throws {
        _ = try await call(Self.path(id, "/notes/" + noteID.uuidString.lowercased()), method: "DELETE", body: [:])
    }

    /// One data file of a recording, by the address `view` gave. "Too many at once" is waited out.
    func data(at address: String) async throws -> Data { try await busy { try await call(address) } }

    func heat(_ id: String, take: Int, device: Int) async throws -> LabWebHeat {
        try decode(LabWebHeat.self, await busy { try await call(Self.path(id, "/heat?take=\(take)&device=\(device)")) })
    }

    private func busy(_ work: () async throws -> Data) async throws -> Data {
        for _ in 0..<4 {
            do { return try await work() }
            catch LabRecordingsError.refused(429, _, _) { await pause(1) }
        }
        return try await work()
    }

    /// A signed address as a whole URL on Lab's server; nil for anything that is not a path of it.
    func signed(_ address: String) -> URL? { Self.signed(address, origin: origin) }

    static func signed(_ address: String, origin: String) -> URL? {
        guard address.hasPrefix("/api/lab/"), let base = URL(string: origin), base.host != nil else { return nil }
        return URL(string: address, relativeTo: base)?.absoluteURL
    }

    /// A card's picture, kept in memory by whoever asked.
    func picture(_ address: String) async -> Data? {
        guard let url = signed(address) else { return nil }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await transport.send(request), response.statusCode == 200 else { return nil }
        return data
    }
}
