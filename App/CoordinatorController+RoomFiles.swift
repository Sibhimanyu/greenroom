//
//  CoordinatorController+RoomFiles.swift
//  Greenroom Rooms
//
//  The room's service as `RoomServiceFiles` calls it, with the host key. Nothing is cached: a private picture is
//  never written by the system either.
//

import Foundation

extension CoordinatorController: RoomServiceFileLine {
    private static let fileSession: URLSession = {
        let made = URLSessionConfiguration.ephemeral
        made.urlCache = nil
        return URLSession(configuration: made)
    }()

    var roomFilesReady: Bool { roomCrewAsked && !roomServicesClosing && CoHostService.shared.canPostNotes }
    var roomFileSeats: [String] { CoHostService.shared.panel.people.filter(\.takesFiles).map(\.id) }

    func roomFile(_ method: String, path: [String], query: [String: String], json: [String: Any]?, raw: Data?) async -> RoomServiceAnswer? {
        guard roomFilesReady, let keys = QuestionsService.shared.credentials,
              let url = CoHostRules.url(origin: QuestionsRules.serviceOrigin, code: keys.teamCode, path: ["file"] + path,
                                        query: query.map { ($0.key, $0.value) }) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 60)
        GreenroomServerVersion.add(to: &request)
        request.httpMethod = method
        request.setValue(keys.hostKey, forHTTPHeaderField: "X-Host-Key")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: json)
        } else if let raw {
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = raw
        }
        guard let (data, response) = try? await Self.fileSession.greenroomData(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields { headers["\(key)".lowercased()] = "\(value)" }
        return RoomServiceAnswer(status: http.statusCode, body: data, headers: headers)
    }
}
