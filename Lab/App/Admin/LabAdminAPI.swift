//
//  LabAdminAPI.swift
//
//  The admin calls of `/api/labs/<place>` (server/lab/API-labs.md), as extensions of the one typed client. The server
//  decides who may do what; a refusal comes back as its own words. Nothing here is logged. Tested against a stub.
//

import Foundation

typealias LabAdminResult<T> = Result<T, LabLabsError>

extension LabLabsError {
    var status: Int { if case .refused(let status, _, _, _) = self { return status }; return 0 }
    var taken: [LabTakenSlot] { if case .refused(_, _, _, let taken) = self { return taken }; return [] }
    /// The server's words, or `fallback` where it said nothing worth showing.
    func words(_ fallback: String) -> String {
        if status == 503 { return "Greenroom Lab is not ready. Try again in a moment." }
        if case .refused(_, let code, let message, _) = self, code != "labs_domain" {
            return ["", "not found", "forbidden", "method not allowed"].contains(message) ? fallback : message
        }
        return errorDescription ?? fallback
    }
}

/// One value of a JSON body.
enum LabAdminValue: Encodable {
    case text(String), number(Double), flag(Bool), list([String]), days([LabSlot])
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .text(let v): try c.encode(v)
        case .number(let v): try c.encode(Int64(v))
        case .flag(let v): try c.encode(v)
        case .list(let v): try c.encode(v)
        case .days(let v): try c.encode(v.map { ["starts": Int64($0.starts), "ends": Int64($0.ends)] })
        }
    }
}

extension LabLabsClient {
    private func result<T: Decodable>(_ path: String, _ method: String = "GET", _ body: [String: LabAdminValue]? = nil) async -> LabAdminResult<T> {
        // The cancellation mails word their times in it.
        var body = body
        if method == "DELETE" { body?["tz"] = .text(TimeZone.current.identifier) }
        do {
            let value: T = method == "GET" ? try await get(path) : try await send(path, method: method, body: body)
            return .success(value)
        } catch let error as LabLabsError {
            return .failure(error)
        } catch {
            return .failure(.unreachable)
        }
    }

    // MARK: Requests

    func adminRequests(_ place: String) async -> LabAdminResult<LabAdminRequests> { await result(path(place, "requests")) }

    /// `laptops` and `days`: nil approves what was asked.
    func approve(_ place: String, request: String, laptops: [String]? = nil, days: [LabSlot]? = nil) async -> LabAdminResult<LabAdminApproval> {
        var body: [String: LabAdminValue] = [:]
        if let laptops { body["laptops"] = .list(laptops) }
        if let days { body["days"] = .days(days); body["tz"] = .text(TimeZone.current.identifier) }
        return await result(path(place, "requests", request, "approve"), "POST", body)
    }

    func decline(_ place: String, request: String) async -> LabAdminResult<LabDone> {
        await result(path(place, "requests", request, "decline"), "POST", [:])
    }

    // MARK: Calendar, scheduling and giving (LA8)

    func calendar(_ place: String, from: Double) async -> LabAdminResult<LabAdminCalendar> {
        await result(path(place, "calendar") + "?from=\(Int64(from))")
    }

    /// Somebody else's booking, approved and not started.
    func cancelBooking(_ place: String, request: String, booking: String) async -> LabAdminResult<LabDone> {
        await result(path(place, "requests", request), "DELETE", ["booking": .text(booking)])
    }

    func schedule(_ place: String, email: String, laptops: [String], days: [LabSlot], about: String) async -> Result<LabAdminScheduled, LabAdminBookFailure> {
        var body: [String: LabAdminValue] = ["email": .text(email), "laptops": .list(laptops), "days": .days(days),
                                             "tz": .text(TimeZone.current.identifier)]
        if !about.isEmpty { body["about"] = .text(about) }
        return await book(path(place, "schedule"), body)
    }

    /// The whole booking as it should be now, for the same person. An empty `about` clears it.
    func change(_ place: String, request: String, laptops: [String], days: [LabSlot], about: String) async -> Result<LabAdminScheduled, LabAdminBookFailure> {
        await book(path(place, "requests", request, "change"), ["laptops": .list(laptops), "days": .days(days), "about": .text(about),
                                                              "tz": .text(TimeZone.current.identifier)])
    }

    /// Schedule and Change keep the whole `taken` of a refusal, so the call is made here and not by `send`.
    private func book(_ path: String, _ body: [String: LabAdminValue]) async -> Result<LabAdminScheduled, LabAdminBookFailure> {
        func fail(_ error: LabLabsError) -> Result<LabAdminScheduled, LabAdminBookFailure> { .failure(.init(error: error)) }
        guard available else { return fail(.unavailable) }
        guard let json = try? JSONEncoder().encode(body) else { return fail(.badAnswer) }
        switch await service.call(path, method: "POST", json: json) {
        case .ok(let data):
            guard let value = try? JSONDecoder().decode(LabAdminScheduled.self, from: data) else { return fail(.badAnswer) }
            return .success(value)
        case .signedOut: return fail(.signedOut)
        case .unreachable: return fail(.unreachable)
        case .refused(let status, let data):
            struct Body: Decodable { var taken: [LabAdminTaken]? }
            let taken = (try? JSONDecoder().decode(Body.self, from: data))?.taken ?? []
            return .failure(.init(error: Self.refusal(status: status, data: data), taken: taken))
        }
    }

    /// The whole booking moves: every laptop and day that has not ended.
    func give(_ place: String, request: String, to email: String) async -> LabAdminResult<LabAdminScheduled> {
        await result(path(place, "requests", request, "give"), "POST", ["email": .text(email), "tz": .text(TimeZone.current.identifier)])
    }

    // MARK: Laptops (adding one: `claim` and `joining`)

    func adminLaptops(_ place: String) async -> LabAdminResult<LabAdminLaptopList> { await result(path(place, "laptops")) }
    func adminLaptop(_ place: String, _ laptop: String) async -> LabAdminResult<LabAdminLaptopPageData> { await result(path(place, "laptops", laptop)) }
    func renameLaptop(_ place: String, _ laptop: String, to name: String) async -> LabAdminResult<LabDone> {
        await result(path(place, "laptops", laptop), "PATCH", ["name": .text(name)])
    }
    func removeLaptop(_ place: String, _ laptop: String) async -> LabAdminResult<LabDone> {
        await result(path(place, "laptops", laptop), "DELETE", [:])
    }
    func freeUp(_ place: String, _ laptop: String) async -> LabAdminResult<LabDone> {
        await result(path(place, "laptops", laptop, "free"), "POST", [:])
    }
    func stayOnline(_ place: String, _ laptop: String, _ on: Bool) async -> LabAdminResult<LabDone> {
        await result(path(place, "laptops", laptop), "PATCH", ["stayOnline": .flag(on)])
    }

    func care(_ place: String, _ laptop: String, verb: String) async -> LabAdminResult<LabDone> {
        await result(path(place, "laptops", laptop, "care"), "POST", ["verb": .text(verb)])
    }
    func cancelCare(_ place: String, _ laptop: String, id: String) async -> LabAdminResult<LabDone> {
        await result(path(place, "laptops", laptop, "care", id), "DELETE", [:])
    }
    func updateAll(_ place: String) async -> LabAdminResult<LabAdminUpdatedAll> {
        await result(path(place, "care", "update-all"), "POST", [:])
    }

    // MARK: People (adding one: `addPerson`)

    func adminPeople(_ place: String) async -> LabAdminResult<LabAdminPeople> { await result(path(place, "people")) }

    /// `admin` offers admin, `owner` offers ownership, `host` takes admin or the offer of it away.
    func changePerson(_ place: String, email: String, role: String) async -> LabAdminResult<LabDone> {
        await result(path(place, "people", email), "PATCH", ["role": .text(role)])
    }

    func removePerson(_ place: String, email: String) async -> LabAdminResult<LabDone> {
        await result(path(place, "people", email), "DELETE", [:])
    }

    // MARK: History

    func history(_ place: String, before: Double? = nil) async -> LabAdminResult<LabAdminHistoryPage> {
        await result(path(place, "history") + (before.map { "?before=\(Int64($0))" } ?? ""))
    }
}
