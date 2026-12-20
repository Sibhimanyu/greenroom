//
//  DirectoryClient.swift
//  Greenroom
//
//  This Mac's calls for live email suggestions (people-picker contract, .context/plans/people-picker.md): GET /api/directory/search?q=
//  (people I worked with first, then my organisation's, with `org` saying how the organisation lookup went) and GET /api/directory/recent.
//  Through ServiceClient (account auth). Signed out, or any failure, is an empty answer: the box is then a plain field. Foundation only.
//  The reply is read forgivingly (a missing key, an unknown `org` word or a different spelling of a key never throws).
//
import Foundation

/// One suggested person.
struct PersonSuggestion: Equatable, Identifiable, Sendable {
    var email: String
    var name: String?
    var recent: Bool
    var id: String { email.lowercased() }
}

/// How the organisation lookup went, as the service says it.
enum DirectoryOrg: Equatable, Sendable {
    case ok, needsConnect, needsReconnect, refused, unavailable

    /// Reads "needs_connect", "needs-connect", "NeedsConnect" alike; a word it does not know is nil (no notice).
    init?(word: String) {
        switch word.lowercased().filter({ $0.isLetter }) {
        case "ok": self = .ok
        case "needsconnect": self = .needsConnect
        case "needsreconnect": self = .needsReconnect
        case "refused": self = .refused
        case "unavailable": self = .unavailable
        default: return nil
        }
    }

    var needsConnect: Bool { self == .needsConnect || self == .needsReconnect }
}

struct DirectoryAnswer: Equatable, Sendable {
    var people: [PersonSuggestion] = []
    var org: DirectoryOrg?
    static let empty = DirectoryAnswer()
}

/// What the suggestion box asks. The app's is `DirectoryClient`; the render and the tests use fakes.
@MainActor
protocol PeopleDirectory {
    /// Recent people first, then the organisation's. `query` shorter than two characters is recent only.
    func search(_ query: String) async -> DirectoryAnswer
    func recent() async -> DirectoryAnswer
}

/// No directory (signed out, or nothing wired): never suggests.
struct NoDirectory: PeopleDirectory {
    func search(_ query: String) async -> DirectoryAnswer { .empty }
    func recent() async -> DirectoryAnswer { .empty }
}

enum DirectoryRules {
    /// `{people:[{email,name,source}], org}`; also reads a bare array, `mail`/`emailAddress`, `displayName`/`full_name`, `recent: true`.
    static func decode(_ data: Data) -> DirectoryAnswer {
        guard let any = try? JSONSerialization.jsonObject(with: data) else { return .empty }
        var list: [Any] = []
        var org: DirectoryOrg?
        if let obj = any as? [String: Any] {
            list = (obj["people"] as? [Any]) ?? (obj["results"] as? [Any]) ?? []
            if let w = obj["org"] as? String { org = DirectoryOrg(word: w) }
        } else if let arr = any as? [Any] { list = arr }
        var seen = Set<String>()
        var out: [PersonSuggestion] = []
        for item in list {
            guard let p = item as? [String: Any] else { continue }
            let raw = (p["email"] ?? p["mail"] ?? p["emailAddress"]) as? String ?? ""
            let email = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard email.contains("@"), seen.insert(email.lowercased()).inserted else { continue }
            let nameRaw = (p["name"] ?? p["displayName"] ?? p["full_name"]) as? String
            let name = nameRaw?.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = (p["source"] as? String)?.lowercased()
            let recent = source == "recent" || (source == nil && (p["recent"] as? Bool) == true)
            out.append(PersonSuggestion(email: email, name: (name?.isEmpty ?? true) ? nil : name, recent: recent))
        }
        return DirectoryAnswer(people: out, org: org)
    }

    /// The path for a search. An empty query is allowed (recent only, and `org` says whether the organisation can be searched).
    static func searchPath(_ query: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?")
        return "/api/directory/search?q=" + (query.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }
}

@MainActor
final class DirectoryClient: PeopleDirectory {
    private let service: ServiceClient
    private let isSignedIn: () -> Bool

    init(service: ServiceClient, isSignedIn: @escaping () -> Bool) {
        self.service = service; self.isSignedIn = isSignedIn
    }

    func search(_ query: String) async -> DirectoryAnswer {
        guard isSignedIn() else { return .empty }
        switch await service.call(DirectoryRules.searchPath(query)) {
        case .ok(let data): return DirectoryRules.decode(data)
        case .refused(let code, _) where code == 404 || code == 501: return await recent()
        case .refused, .signedOut, .unreachable: return .empty
        }
    }

    func recent() async -> DirectoryAnswer {
        guard isSignedIn() else { return .empty }
        guard case .ok(let data) = await service.call("/api/directory/recent") else { return .empty }
        var a = DirectoryRules.decode(data)
        a.people = a.people.map { var p = $0; p.recent = true; return p }
        return a
    }
}
