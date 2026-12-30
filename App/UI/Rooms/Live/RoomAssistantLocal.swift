//
//  RoomAssistantLocal.swift
//  Greenroom Rooms
//
//  "On this Mac": the model already in the person\u{2019}s Ollama, asked over this Mac\u{2019}s own address and no other. Nothing
//  is installed, started or downloaded by us: it is offered only when Ollama already answers and the model is there.
//  Held in memory while the "Describe it" page is up, let go when it closes.
//

import Foundation

struct RoomAssistantLocal {
    /// The only address ever called.
    static let origin = "http://127.0.0.1:11434"
    static let model = "gemma4:latest"
    /// Ollama lets the model go by itself this long after the last call, should the app die before letting it go.
    private static let held = "3m"

    private let session: URLSession

    /// `protocols`: what answers in place of Ollama in the tests.
    init(protocols: [AnyClass]? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        // Never by way of a proxy: what is said stays on this Mac.
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 30
        if let protocols { configuration.protocolClasses = protocols }
        session = URLSession(configuration: configuration, delegate: StayHere(), delegateQueue: nil)
    }

    /// An answer that sends the asker elsewhere is not followed.
    private final class StayHere: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    private func request(_ path: String, _ body: [String: Any]? = nil) -> URLRequest? {
        guard let url = URL(string: Self.origin + path) else { return nil }
        var request = URLRequest(url: url)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// Ollama answers, and the model is a real one on this Mac: not one it would pass on to a service elsewhere.
    static func there(_ listing: Data) -> Bool {
        let value = try? JSONSerialization.jsonObject(with: listing) as? [String: Any]
        return (value?["models"] as? [[String: Any]] ?? []).contains { entry in
            entry["name"] as? String == model && entry["remote_host"] == nil && entry["remote_model"] == nil
                && (entry["size"] as? Int ?? 0) > 1_000_000_000
        }
    }

    func present() async -> Bool {
        guard var request = request("/api/tags") else { return false }
        request.timeoutInterval = 2
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return Self.there(data)
    }

    private func chat(_ message: String, words: Int) -> URLRequest? {
        request("/api/chat", [
            "model": Self.model, "stream": true, "think": false, "keep_alive": Self.held,
            "messages": [["role": "system", "content": RoomAssistantRules.prompt], ["role": "user", "content": message]],
            "options": ["temperature": 0, "num_ctx": 4096, "num_predict": words],
        ])
    }

    /// Loaded, with the instructions read once, so the first answer is quick. Nothing said is in it.
    func warm() async {
        guard let request = chat(RoomAssistantRules.message(words: "hello", room: .init()), words: 1) else { return }
        _ = try? await session.data(for: request)
    }

    struct Failed: Error {}

    /// The answer, a piece at a time.
    func ask(_ message: String, piece: @MainActor (String) -> Void) async throws {
        guard let request = chat(message, words: 300) else { throw Failed() }
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failed() }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let value = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  value["error"] == nil else { throw Failed() }
            if let text = (value["message"] as? [String: Any])?["content"] as? String, !text.isEmpty { await piece(text) }
            if value["done"] as? Bool == true { return }
        }
        // It stopped before saying it had finished.
        throw Failed()
    }

    /// Let out of memory.
    func unload() async {
        guard let request = request("/api/generate", ["model": Self.model, "keep_alive": 0]) else { return }
        _ = try? await session.data(for: request)
    }
}
