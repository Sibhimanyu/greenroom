//
//  RoomWebServiceClients.swift
//  Greenroom Rooms
//
//  The two calls an open room makes to the service with this Mac's device token: `POST /api/rooms/here` (what the
//  room is) and `POST /api/rooms/helpers` (the helper code). The service holds either up to 25 s. Foundation only,
//  so the rehearsal runs them against a service on this Mac (`Tests/RoomRehearsalTests.swift`).
//

import Foundation

@MainActor final class RoomWebServiceClient: RoomWebService {
    private let client: ServiceClient

    init() { client = Self.client(QuestionsRules.serviceOrigin) }

    #if DEBUG
    /// The rehearsal only: a service on this Mac or nothing. It never falls back to the real one.
    init(rehearsalOrigin: String) {
        precondition(URL(string: rehearsalOrigin)?.host == "127.0.0.1", "a rehearsal calls this Mac only")
        client = Self.client(rehearsalOrigin)
    }
    #endif

    fileprivate static func client(_ origin: String) -> ServiceClient {
        ServiceClient(origin: origin, transport: URLSessionServiceTransport(timeout: 40), token: { nil }, onSignedOut: {})
    }

    func send(_ body: Data, account: String) async -> RoomWebAnswer {
        switch await client.call("/api/rooms/here", method: "POST", json: body, as: .token(account)) {
        case .ok(let data): return .of(status: 200, data: data)
        case .signedOut: return .signedOut
        case .refused(let status, let data): return .of(status: status, data: data)
        case .unreachable: return .failed
        }
    }
}

/// A room\u{2019}s card and its share link (`/api/rooms/cards`, `/api/rooms/share`).
@MainActor final class RoomCardServiceClient: RoomCardService {
    private let client: ServiceClient

    init() { client = RoomWebServiceClient.client(QuestionsRules.serviceOrigin) }

    func call(_ path: String, method: String, body: Data?, token: String) async -> (status: Int, data: Data) {
        switch await client.call(path, method: method, json: body, as: .token(token)) {
        case .ok(let data): return (200, data)
        case .signedOut: return (401, Data())
        case .refused(let status, let data): return (status, data)
        case .unreachable: return (0, Data())
        }
    }
}

@MainActor final class RoomHelperCodeServiceClient: RoomHelperCodeService {
    private let client: ServiceClient

    init() { client = RoomWebServiceClient.client(QuestionsRules.serviceOrigin) }

    #if DEBUG
    init(rehearsalOrigin: String) {
        precondition(URL(string: rehearsalOrigin)?.host == "127.0.0.1", "a rehearsal calls this Mac only")
        client = RoomWebServiceClient.client(rehearsalOrigin)
    }
    #endif

    func helpers(_ body: Data, account: String) async -> (status: Int, data: Data) {
        switch await client.call(RoomHelperCodeRules.path, method: "POST", json: body, as: .token(account)) {
        case .ok(let data): return (200, data)
        case .signedOut: return (401, Data())
        case .refused(let status, let data): return (status, data)
        case .unreachable: return (0, Data())
        }
    }
}
