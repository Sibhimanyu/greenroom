//
//  RoomServiceWake.swift
//  Greenroom Rooms
//
//  The service sleeps when nobody uses it, and the first thing asked of it then waits for it to start (13 s seen).
//  Its health address is asked early: at the app's start, when a room starts and when Add people opens. One plain
//  GET with no name, code, account or cookie; its answer is not read, and a failure says nothing.
//

import Foundation

@MainActor final class RoomServiceWake {
    /// Not asked again within this.
    static let gap: TimeInterval = 600

    static func due(last: TimeInterval?, now: TimeInterval, online: Bool) -> Bool {
        guard online else { return false }
        return last.map { now - $0 >= gap } ?? true
    }

    static func request(origin: String) -> URLRequest? {
        guard let url = URL(string: origin + "/health") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpShouldHandleCookies = false
        return request
    }

    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var online: () -> Bool = { true }
    /// True when the service answered.
    var send: (URLRequest) async -> Bool = { request in
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let answer = try? await session.data(for: request)
        return (answer?.1 as? HTTPURLResponse)?.statusCode == 200
    }
    /// How long an answer took, for the log.
    var answered: (TimeInterval) -> Void = { _ in }

    private let origin: String
    private var last: TimeInterval?
    /// The request on its way.
    private(set) var asking: Task<Void, Never>?

    init(origin: String) { self.origin = origin }

    func wake() {
        let at = now()
        guard Self.due(last: last, now: at, online: online()), let request = Self.request(origin: origin) else { return }
        last = at
        asking = Task { [weak self] in
            guard let self, await send(request) else { return }
            answered(now() - at)
        }
    }
}
