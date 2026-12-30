//
//  LabSkydiveModels.swift
//
//  The two brains of Skydive (R53): Claude Haiku 5.5 over the Anthropic Messages API, and a model Ollama has on this Mac.
//  Both get the same prompt, pictures and tools, one fresh conversation per step (nothing is replayed). Errors are in
//  plain words and never hold a key. Cancelling the task stops the request at once.
//
import Foundation

protocol LabSkydiveModelClient: Sendable {
    /// Exactly one tool call, or a `LabSkydiveModelError`.
    func reply(to request: LabSkydiveRequest) async throws -> LabSkydiveToolCall
    /// Set for a model that points on a 0...n grid rather than in pixels.
    var positionGrid: Int? { get }
}

extension LabSkydiveModelClient {
    var positionGrid: Int? { nil }
}

enum LabSkydiveModelError: Error, Equatable, LocalizedError {
    case noKey, wrongKey, ollamaNotRunning
    case modelMissing(String)
    case rateLimited(retryAfter: Double)
    case declined
    case badAnswer(String)
    case server(String)
    case offline

    var errorDescription: String? {
        switch self {
        case .noKey: return "No Anthropic key yet. Add one to use Claude Haiku."
        case .wrongKey: return "Anthropic did not accept the key."
        case .ollamaNotRunning: return "Ollama isn\u{2019}t running on this Mac. Open Ollama and try again."
        case .modelMissing(let name): return "The model \(name) isn\u{2019}t available."
        case .rateLimited: return "The model is rate limited. Wait a moment and try again."
        case .declined: return "The model declined to answer."
        case .badAnswer(let why): return "The model\u{2019}s answer could not be used: \(why)."
        case .server(let why): return "The model service failed: \(why)"
        case .offline: return "The model service could not be reached."
        }
    }

    /// Nothing a second try would fix.
    var isFatal: Bool {
        switch self {
        case .noKey, .wrongKey, .ollamaNotRunning, .modelMissing: return true
        case .rateLimited, .declined, .badAnswer, .server, .offline: return false
        }
    }
}

enum LabSkydiveModels {
    static let haikuID = "claude-haiku-5-5"

    static func client(for model: LabSkydiveModel) -> LabSkydiveModelClient {
        switch model {
        case .haiku: return LabSkydiveAnthropic(key: { LabSkydiveKey().read() })
        case .ollama(let name): return LabSkydiveOllama(model: name)
        }
    }

    /// A JSON POST or GET. A cancelled request throws `CancellationError`.
    fileprivate static func send(_ request: URLRequest, session: URLSession) async throws -> (status: Int, headers: HTTPURLResponse, body: Data) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (http.statusCode, http, data)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    fileprivate static func object(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }
}

struct LabSkydiveAnthropic: LabSkydiveModelClient {
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2026-10-21"

    /// Read at each request; only ever goes into the `x-api-key` header.
    var key: @Sendable () -> String?
    var session: URLSession = .shared

    static func body(_ request: LabSkydiveRequest) throws -> Data {
        var content: [[String: Any]] = [["type": "text", "text": request.text]]
        for (caption, picture) in zip(request.captions, request.pictures) {
            content.append(["type": "text", "text": caption])
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": picture.jpeg.base64EncodedString()]])
        }
        // No thinking budget and no sampling settings: Haiku 5.5 refuses both. Thinking counts toward max_tokens.
        return try JSONSerialization.data(withJSONObject: [
            "model": LabSkydiveModels.haikuID,
            "max_tokens": 8000,
            "output_config": ["effort": "medium"],
            "system": request.system,
            "tools": LabSkydiveBrain.tools.map { ["name": $0.name, "description": $0.description, "input_schema": $0.schema] },
            "tool_choice": ["type": "auto", "disable_parallel_tool_use": true],
            "messages": [["role": "user", "content": content]],
        ] as [String: Any], options: [.sortedKeys])
    }

    func reply(to request: LabSkydiveRequest) async throws -> LabSkydiveToolCall {
        guard let key = key(), !key.isEmpty else { throw LabSkydiveModelError.noKey }
        var http = URLRequest(url: Self.endpoint, timeoutInterval: 90)
        http.httpMethod = "POST"
        http.setValue(key, forHTTPHeaderField: "x-api-key")
        http.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        http.setValue("application/json", forHTTPHeaderField: "content-type")
        http.httpBody = try Self.body(request)
        let answer: (status: Int, headers: HTTPURLResponse, body: Data)
        do { answer = try await LabSkydiveModels.send(http, session: session) }
        catch is CancellationError { throw CancellationError() }
        catch { throw LabSkydiveModelError.offline }
        let json = LabSkydiveModels.object(answer.body)
        guard answer.status == 200 else {
            let said = ((json?["error"] as? [String: Any])?["message"] as? String ?? "status \(answer.status)")
                .replacingOccurrences(of: key, with: "[key]")
            switch answer.status {
            case 401, 403: throw LabSkydiveModelError.wrongKey
            case 404: throw LabSkydiveModelError.modelMissing(LabSkydiveModels.haikuID)
            case 429: throw LabSkydiveModelError.rateLimited(retryAfter: answer.headers.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? 10)
            default: throw LabSkydiveModelError.server(String(said.prefix(200)))
            }
        }
        guard let json, let content = json["content"] as? [[String: Any]] else { throw LabSkydiveModelError.badAnswer("it could not be read") }
        // The stop reason first: a refused or cut-off answer is not acted on.
        switch json["stop_reason"] as? String {
        case "refusal": throw LabSkydiveModelError.declined
        case "max_tokens": throw LabSkydiveModelError.badAnswer("it was cut off")
        default: break
        }
        // Blocks by type: an answer can begin with thinking.
        guard let block = content.first(where: { $0["type"] as? String == "tool_use" }), let name = block["name"] as? String,
              let input = block["input"] as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: input) else {
            throw LabSkydiveModelError.badAnswer("it made no tool call")
        }
        return LabSkydiveToolCall(name: name, input: data)
    }
}

/// Ollama on this Mac only: no picture leaves it.
struct LabSkydiveOllama: LabSkydiveModelClient {
    static let base = URL(string: "http://127.0.0.1:11434")!

    var model: String
    var session: URLSession = .shared

    /// Gemma and Qwen point on a 0...1000 grid whatever they are told (gemma4 did, asked for pixels): ask in their terms.
    var positionGrid: Int? {
        let name = model.lowercased()
        return name.contains("gemma") || name.contains("qwen") ? 1000 : nil
    }

    static func body(_ request: LabSkydiveRequest, model: String) throws -> Data {
        let tools = LabSkydiveBrain.tools(grid: request.grid).map {
            ["type": "function", "function": ["name": $0.name, "description": $0.description, "parameters": $0.schema] as [String: Any]] as [String: Any]
        }
        return try JSONSerialization.data(withJSONObject: [
            "model": model,
            "stream": false,
            "think": false,
            "keep_alive": "10m",
            // Ollama's small default would cut the history and tools on a Mac with less memory.
            "options": ["num_ctx": 8192, "temperature": 0.2],
            "tools": tools,
            "messages": [
                ["role": "system", "content": request.system],
                ["role": "user", "content": request.text, "images": request.pictures.map { $0.jpeg.base64EncodedString() }],
            ],
        ] as [String: Any], options: [.sortedKeys])
    }

    func reply(to request: LabSkydiveRequest) async throws -> LabSkydiveToolCall {
        // The first request loads the model, which can take a while.
        let answer = try await call("api/chat", body: try Self.body(request, model: model), timeout: 180)
        if answer.status == 404 { throw LabSkydiveModelError.modelMissing(model) }
        let json = LabSkydiveModels.object(answer.body)
        guard answer.status == 200 else {
            throw LabSkydiveModelError.server(String((json?["error"] as? String ?? "status \(answer.status)").prefix(200)))
        }
        if json?["done_reason"] as? String == "length" { throw LabSkydiveModelError.badAnswer("it was cut off") }
        guard let message = json?["message"] as? [String: Any], let calls = message["tool_calls"] as? [[String: Any]],
              let function = calls.first?["function"] as? [String: Any], let name = function["name"] as? String else {
            throw LabSkydiveModelError.badAnswer("it made no tool call")
        }
        let input: Data?
        if let object = function["arguments"] as? [String: Any] { input = try? JSONSerialization.data(withJSONObject: object) }
        else { input = (function["arguments"] as? String).map { Data($0.utf8) } }
        guard let input else { throw LabSkydiveModelError.badAnswer("its tool call had no arguments") }
        return LabSkydiveToolCall(name: name, input: input)
    }

    /// The models on this Mac that can see pictures and call tools, by name.
    static func visionModels(session: URLSession = .shared) async throws -> [String] {
        let ollama = LabSkydiveOllama(model: "", session: session)
        let tags = try await ollama.call("api/tags", body: nil, timeout: 10)
        guard tags.status == 200, let list = LabSkydiveModels.object(tags.body)?["models"] as? [[String: Any]] else {
            throw LabSkydiveModelError.server("Ollama\u{2019}s list of models could not be read")
        }
        var out: [String] = []
        for name in list.compactMap({ $0["name"] as? String }) {
            let body = try JSONSerialization.data(withJSONObject: ["model": name])
            let shown = try await ollama.call("api/show", body: body, timeout: 10)
            let can = LabSkydiveModels.object(shown.body)?["capabilities"] as? [String] ?? []
            if can.contains("vision"), can.contains("tools") { out.append(name) }
        }
        return out.sorted()
    }

    private func call(_ path: String, body: Data?, timeout: TimeInterval) async throws -> (status: Int, headers: HTTPURLResponse, body: Data) {
        var http = URLRequest(url: Self.base.appendingPathComponent(path), timeoutInterval: timeout)
        if let body {
            http.httpMethod = "POST"
            http.httpBody = body
            http.setValue("application/json", forHTTPHeaderField: "content-type")
        }
        do { return try await LabSkydiveModels.send(http, session: session) }
        catch is CancellationError { throw CancellationError() }
        catch {
            if (error as? URLError)?.code == .cannotConnectToHost { throw LabSkydiveModelError.ollamaNotRunning }
            throw LabSkydiveModelError.offline
        }
    }
}
