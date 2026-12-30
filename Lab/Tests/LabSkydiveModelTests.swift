//
//  LabSkydiveModelTests.swift
//
//  Both model clients against a stub of the network: what is sent, what comes back, plain errors, cancelling, and the
//  key staying out of everything (R53). Nothing leaves this Mac.
//
import XCTest

final class LabSkydiveStub: URLProtocol {
    struct Answer { var status = 200; var headers: [String: String] = [:]; var body = "{}"; var error: URLError.Code?; var hang = false }
    static let lock = NSLock()
    static var handler: (URLRequest, Data) -> Answer = { _, _ in Answer() }
    static var seen: [(request: URLRequest, body: Data)] = []
    static var stopped = 0

    static func session(_ answer: @escaping (URLRequest, Data) -> Answer) -> URLSession {
        lock.lock(); handler = answer; seen = []; stopped = 0; lock.unlock()
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [LabSkydiveStub.self]
        return URLSession(configuration: c)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(contentsOf: buffer[0..<n])
            }
            stream.close()
        }
        Self.lock.lock(); Self.seen.append((request, body)); let handler = Self.handler; Self.lock.unlock()
        let answer = handler(request, body)
        if answer.hang { return }
        if let code = answer.error { client?.urlProtocol(self, didFailWithError: URLError(code)); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() { Self.lock.lock(); Self.stopped += 1; Self.lock.unlock() }
}

final class LabSkydiveModelTests: XCTestCase {
    private let secret = "sk-ant-test-SECRET123"
    private let ask = LabSkydiveBrain.request(brief: LabSkydiveBrief(persona: "p", task: "t"), history: [],
                                              pictures: [LabSkydivePicture(jpeg: Data([0xFF, 0xD8]), width: 10, height: 10)])

    private func anthropic(_ answer: LabSkydiveStub.Answer) -> LabSkydiveAnthropic {
        let secret = secret
        return LabSkydiveAnthropic(key: { secret }, session: LabSkydiveStub.session { _, _ in answer })
    }

    private func object(_ data: Data) -> [String: Any] { (try! JSONSerialization.jsonObject(with: data)) as! [String: Any] }

    private func failure(_ client: LabSkydiveModelClient) async -> LabSkydiveModelError? {
        do { _ = try await client.reply(to: ask); return nil }
        catch { XCTAssertFalse("\(error) \(error.localizedDescription)".contains(secret)); return error as? LabSkydiveModelError }
    }

    func testTheAnthropicRequestAndAnswer() async throws {
        let body = #"{"stop_reason":"tool_use","content":[{"type":"thinking","thinking":"","signature":"x"},{"type":"tool_use","id":"t1","name":"wait","input":{"seconds":1}}]}"#
        let client = anthropic(.init(body: body))
        let call = try await client.reply(to: ask)
        XCTAssertEqual(call.name, "wait")
        XCTAssertEqual(object(call.input)["seconds"] as? Int, 1)

        let sent = try XCTUnwrap(LabSkydiveStub.seen.first)
        XCTAssertEqual(sent.request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(sent.request.value(forHTTPHeaderField: "x-api-key"), secret)
        XCTAssertEqual(sent.request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        let json = object(sent.body)
        XCTAssertEqual(json["model"] as? String, "claude-haiku-5-5")
        for absent in ["temperature", "top_p", "top_k", "thinking", "fallbacks"] { XCTAssertNil(json[absent], absent) }
        XCTAssertEqual((json["messages"] as? [[String: Any]])?.count, 1, "a fresh conversation: nothing is replayed")
        XCTAssertEqual((json["tools"] as? [Any])?.count, 7)
        XCTAssertFalse(String(decoding: sent.body, as: UTF8.self).contains(secret))
    }

    func testAnthropicFailuresInPlainWords() async {
        let echo = #"{"error":{"message":"bad key sk-ant-test-SECRET123"}}"#
        var e = await failure(anthropic(.init(status: 401, body: echo)));  XCTAssertEqual(e, .wrongKey)
        e = await failure(anthropic(.init(status: 404)));  XCTAssertEqual(e, .modelMissing("claude-haiku-5-5"))
        e = await failure(anthropic(.init(status: 429, headers: ["retry-after": "7"])));  XCTAssertEqual(e, .rateLimited(retryAfter: 7))
        e = await failure(anthropic(.init(status: 500, body: echo)));  XCTAssertEqual(e, .server("bad key [key]"))
        e = await failure(anthropic(.init(body: #"{"stop_reason":"refusal","content":[]}"#)));  XCTAssertEqual(e, .declined)
        e = await failure(anthropic(.init(body: #"{"stop_reason":"max_tokens","content":[]}"#)));  XCTAssertEqual(e, .badAnswer("it was cut off"))
        e = await failure(anthropic(.init(body: #"{"stop_reason":"end_turn","content":[{"type":"text","text":"hi"}]}"#)));  XCTAssertEqual(e, .badAnswer("it made no tool call"))
        e = await failure(anthropic(.init(error: .notConnectedToInternet)));  XCTAssertEqual(e, .offline)
        e = await failure(LabSkydiveAnthropic(key: { nil }));  XCTAssertEqual(e, .noKey)
    }

    func testCancellingStopsTheRequestAtOnce() async throws {
        let client = anthropic(.init(hang: true))
        let ask = ask
        let task = Task { try await client.reply(to: ask) }
        try await Task.sleep(nanoseconds: 200_000_000)
        let start = Date()
        task.cancel()
        do { _ = try await task.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testTheOllamaRequestAndAnswer() async throws {
        let body = #"{"message":{"tool_calls":[{"function":{"name":"click","arguments":{"x":3,"y":4}}}]},"done_reason":"stop"}"#
        let client = LabSkydiveOllama(model: "gemma4:latest", session: LabSkydiveStub.session { _, _ in .init(body: body) })
        let call = try await client.reply(to: ask)
        XCTAssertEqual(call.name, "click")
        XCTAssertEqual(object(call.input)["y"] as? Int, 4)
        let sent = try XCTUnwrap(LabSkydiveStub.seen.first)
        XCTAssertEqual(sent.request.url?.absoluteString, "http://127.0.0.1:11434/api/chat")
        let json = object(sent.body)
        XCTAssertEqual(json["model"] as? String, "gemma4:latest")
        XCTAssertEqual((json["tools"] as? [Any])?.count, 7)
        XCTAssertEqual(((json["messages"] as? [[String: Any]])?.last?["images"] as? [String])?.count, 1)
    }

    func testOllamaFailuresInPlainWords() async {
        func client(_ answer: LabSkydiveStub.Answer) -> LabSkydiveOllama {
            LabSkydiveOllama(model: "m", session: LabSkydiveStub.session { _, _ in answer })
        }
        var e = await failure(client(.init(error: .cannotConnectToHost)));  XCTAssertEqual(e, .ollamaNotRunning)
        e = await failure(client(.init(status: 404)));  XCTAssertEqual(e, .modelMissing("m"))
        e = await failure(client(.init(body: #"{"message":{"content":"hello"}}"#)));  XCTAssertEqual(e, .badAnswer("it made no tool call"))
    }

    func testOnlyModelsThatSeeAndCallToolsAreListed() async throws {
        let session = LabSkydiveStub.session { request, body in
            if request.url?.path == "/api/tags" { return .init(body: #"{"models":[{"name":"sees"},{"name":"blind"},{"name":"looks"}]}"#) }
            let name = String(decoding: body, as: UTF8.self)
            if name.contains("sees") { return .init(body: #"{"capabilities":["completion","vision","tools"]}"#) }
            if name.contains("blind") { return .init(body: #"{"capabilities":["completion","tools"]}"#) }
            return .init(body: #"{"capabilities":["vision"]}"#)
        }
        let models = try await LabSkydiveOllama.visionModels(session: session)
        XCTAssertEqual(models, ["sees"])
    }
}
