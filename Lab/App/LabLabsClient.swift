//
//  LabLabsClient.swift
//
//  Signed-in calls to the labs server (server/lab/API-labs.md), typed, with the server's own words for a refusal.
//  One door: `send` (and `get`), which Admin's calls use from extensions in files of their own:
//
//      extension LabLabsClient {
//          func history(_ place: String) async throws -> LabHistory { try await get(path(place, "history")) }
//      }
//
//  The account's device token goes with every call (`ServiceClient`), so no `x-greenroom` header is needed. Never log
//  an answer: it holds names, emails and what is tested.
//
import Foundation

/// Why a call did not answer what was asked.
enum LabLabsError: Error, Equatable, LocalizedError {
    case signedOut
    /// This build has no Lab server.
    case unavailable
    /// No answer at all.
    case unreachable
    /// Refused: `message` is the server's `error`, to show as it is; `code` its `code`. `taken`: the times in the way.
    case refused(status: Int, code: String, message: String, taken: [LabTakenSlot])
    /// An answer this app cannot read.
    case badAnswer

    var errorDescription: String? {
        switch self {
        case .signedOut: return "You are signed out."
        case .unavailable: return "This build has no Lab server."
        case .unreachable: return "Greenroom Lab\u{2019}s server could not be reached. Check your internet connection and try again."
        case .refused(let status, let code, let message, _): return Self.words(status: status, code: code, message: message)
        case .badAnswer: return "The server\u{2019}s answer could not be read. Try again."
        }
    }

    var code: String { if case .refused(_, let code, _, _) = self { return code }; return "" }

    /// The server's words, made a sentence; a route that says nothing useful gets ours.
    private static func words(status: Int, code: String, message: String) -> String {
        if code == "not_found" { return "That is not there any more." }
        if code == "labs_domain" { return "Labs are for company accounts." }
        if code == "not_ready" || code == "unavailable" { return "The server is not ready. Try again in a moment." }
        if message.isEmpty || message == "forbidden" || message == "method not allowed" { return "That did not work (\(status))." }
        return message
    }
}

struct LabLabsClient: Sendable {
    let service: ServiceClient
    /// False in a build without a Lab server: nothing is sent.
    var available = LabService.hasLabServer(LabService.labOrigin)

    static let route = "/api/labs"

    /// `/api/labs/<place>/<part>/…`. Each part is escaped, so an email is safe.
    func path(_ place: String, _ parts: String...) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        return ([place] + parts).reduce(Self.route) { $0 + "/" + ($1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }
    }

    func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        try await send(path, method: "GET", body: nil, as: type)
    }

    /// A write. `body` nil sends `{}`.
    func send<T: Decodable>(_ path: String, method: String, body: (any Encodable)? = nil, as type: T.Type = T.self) async throws -> T {
        guard available else { throw LabLabsError.unavailable }
        var json: Data?
        if method != "GET" {
            if let body { json = try JSONEncoder().encode(body) } else { json = Data("{}".utf8) }
        }
        switch await service.call(path, method: method, json: json) {
        case .ok(let data):
            guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw LabLabsError.badAnswer }
            return value
        case .signedOut: throw LabLabsError.signedOut
        case .unreachable: throw LabLabsError.unreachable
        case .refused(let status, let data): throw Self.refusal(status: status, data: data)
        }
    }

    /// `send` for starting a session: a refusal names the laptops it is about, in the website's words.
    func startSession<T: Decodable>(_ path: String, body: some Encodable, names: [String: String]) async throws -> T {
        guard available else { throw LabLabsError.unavailable }
        switch await service.call(path, method: "POST", json: try JSONEncoder().encode(body)) {
        case .ok(let data):
            guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw LabLabsError.badAnswer }
            return value
        case .signedOut: throw LabLabsError.signedOut
        case .unreachable: throw LabLabsError.unreachable
        case .refused(let status, let data): throw Self.startRefusal(status: status, data: data, names: names)
        }
    }

    /// docs/specs/lab-words.md, "Starting a session": our sentence for the refusals it lists, else the server's.
    static func startRefusal(status: Int, data: Data, names: [String: String]) -> LabLabsError {
        struct Body: Decodable { var error: String?; var code: String?; var laptops: [String]? }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        let about = (body?.laptops ?? []).map { names[$0] ?? "A laptop" }
        let code = body?.code ?? ""
        let said = body?.error ?? ""
        var words = startWords(code: code, names: about)
        if words == nil {
            let bare = said.isEmpty || said == "forbidden" || said == "method not allowed"
            words = bare ? "Couldn\u{2019}t start the session." : said
        }
        // A code the generic words would rewrite is left out, so the sentence here is the one shown.
        let kept = ["not_found", "labs_domain", "not_ready", "unavailable"].contains(code) ? "" : code
        return .refused(status: status, code: kept, message: words ?? "", taken: [])
    }

    /// `live-rules.js`, startError.
    static func startWords(code: String, names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let who = names.count < 2 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        let one = names.count == 1
        switch code {
        case "busy": return "\(who) \(one ? "is" : "are") in another session."
        case "asleep": return one ? LabWords.asleep(who) + "." : "\(who) are asleep. Open their lids or press a key on each."
        case "offline":
            return one ? "\(who) has not been heard. Check that it is awake and has internet."
                : "\(who) have not been heard. Check that they are awake and have internet."
        case "old_agent": return "\(who) \(one ? "needs" : "need") a newer agent for live sessions. An admin can update it under Laptops."
        case "permissions": return "\(who) \(one ? "is" : "are") missing a permission. See what under Laptops."
        case "no_access": return "You may not use \(who) now."
        default: return nil
        }
    }

    static func refusal(status: Int, data: Data) -> LabLabsError {
        struct Body: Decodable { var error: String?; var code: String?; var taken: [LabTakenSlot]? }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        return .refused(status: status, code: body?.code ?? "", message: body?.error ?? "", taken: body?.taken ?? [])
    }

    // MARK: Labs and membership

    func labs() async throws -> LabOrgs { try await get(Self.route) }

    func rename(_ place: String, to name: String) async throws -> LabOrgName {
        try await send(path(place), method: "PATCH", body: ["name": name])
    }

    /// `name` must be the lab's, typed by the person.
    func delete(_ place: String, name: String) async throws {
        _ = try await send(path(place), method: "DELETE", body: ["name": name, "tz": TimeZone.current.identifier], as: LabDone.self)
    }

    func accept(_ place: String) async throws { _ = try await send(path(place, "accept"), method: "POST", as: LabDone.self) }
    func refuse(_ place: String) async throws { _ = try await send(path(place, "refuse"), method: "POST", as: LabDone.self) }
    func leave(_ place: String) async throws { _ = try await send(path(place, "leave"), method: "POST", as: LabDone.self) }

    // MARK: Recordings still on laptops (M3): asked when the Remove laptop or Delete lab dialog opens, never polled

    private struct Unsent: Decodable { var unsent: Int }

    /// Finished recordings still on the lab's laptops (the owner).
    func unsent(_ place: String) async throws -> Int { try await get(path(place, "unsent"), as: Unsent.self).unsent }

    /// Finished recordings still on one laptop (admins).
    func unsent(_ place: String, laptop: String) async throws -> Int {
        try await get(path(place, "laptops", laptop, "unsent"), as: Unsent.self).unsent
    }

    // MARK: Bookings and access requests (the same route: the owner and admins hold the time, anyone else asks)

    struct Ask: Encodable, Equatable {
        var laptops: [String]
        var days: [LabSlot]
        var about: String
        var tz: String = TimeZone.current.identifier
    }

    func ask(_ place: String, _ ask: Ask) async throws -> LabAskAnswer {
        try await send(path(place, "requests"), method: "POST", body: ask)
    }

    /// Mine: every waiting and held row of the request, or one `booking` of it.
    func cancel(_ place: String, request: String, booking: String? = nil) async throws {
        _ = try await send(path(place, "requests", request), method: "DELETE",
                           body: ["booking": booking, "tz": TimeZone.current.identifier].compactMapValues { $0 }, as: LabDone.self)
    }

    func mine(_ place: String) async throws -> LabMine { try await get(path(place, "mine")) }

    /// How many requests wait for an admin.
    func waitingCount(_ place: String) async throws -> Int {
        struct List: Decodable { struct Row: Decodable {}; var requests: [Row] }
        return try await get(path(place, "requests"), as: List.self).requests.count
    }

    // MARK: Adding a laptop or an admin

    func claim(_ place: String, code: String) async throws -> LabJoin {
        try await send(path(place, "laptops", "claim"), method: "POST", body: ["code": code])
    }

    /// The codes typed for this lab that no laptop has been added for yet, and the ids of the laptops' joins that have.
    struct Joining: Decodable, Equatable {
        struct Added: Decodable, Equatable { var laptop: String; var join: String?; var name: String }
        var laptops: [Added]
        var joining: [LabJoin]
    }

    func joining(_ place: String) async throws -> Joining { try await get(path(place, "laptops")) }

    /// Only admins are added (LA9); a host is whoever has a booking.
    struct NewPerson: Encodable, Equatable {
        var email: String
        var role = "admin"
    }

    func addPerson(_ place: String, _ person: NewPerson) async throws -> LabPersonAnswer {
        try await send(path(place, "people"), method: "POST", body: person)
    }

    func people(_ place: String) async throws -> [LabPerson] {
        struct List: Decodable { var people: [LabPerson] }
        return try await get(path(place, "people"), as: List.self).people
    }
}
