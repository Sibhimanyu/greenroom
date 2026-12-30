//
//  LabSkydiveModelTests.swift
//
//  Both model clients against a stub of the network: what is sent, what comes back, plain errors, cancelling, and the
//  key staying out of everything (R53). Nothing leaves this Mac.
//
import ImageIO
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

    /// What Ollama answers a chat with: `content` is the model's words.
    static func said(_ content: String, done: String = "stop") -> LabSkydiveStub.Answer {
        let body = try! JSONSerialization.data(withJSONObject: ["message": ["content": content], "done_reason": done])
        return .init(body: String(decoding: body, as: UTF8.self))
    }

    /// An Ollama client whose chats are answered in turn; the last answer repeats.
    private func ollama(_ answers: [LabSkydiveStub.Answer], model: String = "gemma4:latest") -> LabSkydiveOllama {
        var left = answers
        return LabSkydiveOllama(model: model, session: LabSkydiveStub.session { _, _ in left.count > 1 ? left.removeFirst() : left[0] })
    }

    /// A click request with a full-size screen to look at again, and canaries that must not reach the second look.
    private func clickAsk() -> LabSkydiveRequest {
        let screen = LabSkydiveTestPictures.image(width: 2400, height: 1500)
        var ask = LabSkydiveBrain.request(brief: LabSkydiveBrief(persona: "PERSONA-CANARY", task: "TASK-CANARY"), history: [],
                                          pictures: [LabSkydiveScreen.picture(screen)!], grid: 1000, json: true)
        ask.screen = screen
        return ask
    }

    private let firstClick = #"{"thought":"THOUGHT-CANARY","action":"click","target":"Save button","x":500,"y":900,"expect":"EXPECT-CANARY"}"#

    private func point(_ call: LabSkydiveToolCall) throws -> CGPoint {
        guard case let .click(x, y, _, _) = try LabSkydiveBrain.decode(call, width: 1000, height: 1000).action else { throw LabSkydiveBadAnswer(why: "not a click") }
        return CGPoint(x: x, y: y)
    }

    func testTheOllamaRequestIsASchemaNotTools() async throws {
        let client = ollama([Self.said(#"{"thought":"t","action":"wait","seconds":1,"expect":"e"}"#)])
        let call = try await client.reply(to: clickAsk())
        XCTAssertEqual(call.name, "wait")
        XCTAssertNil(object(call.input)["action"])
        XCTAssertEqual(LabSkydiveStub.seen.count, 1, "only a click is looked at again")
        let sent = try XCTUnwrap(LabSkydiveStub.seen.first)
        XCTAssertEqual(sent.request.url?.absoluteString, "http://127.0.0.1:11434/api/chat")
        let json = object(sent.body)
        XCTAssertEqual(json["model"] as? String, "gemma4:latest")
        XCTAssertNil(json["tools"])
        XCTAssertEqual(json["think"] as? Bool, false)
        XCTAssertEqual((json["options"] as? [String: Any])?["temperature"] as? Int, 0)
        XCTAssertEqual(((json["messages"] as? [[String: Any]])?.last?["images"] as? [String])?.count, 1)
        let branches = try XCTUnwrap((json["format"] as? [String: Any])?["anyOf"] as? [[String: Any]])
        let names = branches.map { (($0["properties"] as? [String: Any])?["action"] as? [String: Any])?["enum"] as? [String] }
        XCTAssertEqual(names, LabSkydiveBrain.tools.map { [$0.name] })
        XCTAssertEqual(branches[0]["required"] as? [String], ["thought", "action", "target", "x", "y", "expect"])
        XCTAssertEqual(branches[1]["required"] as? [String], ["thought", "action", "text", "expect"])
        // The model writes in the schema's order: the thought first, the numbers after the target.
        let schema = LabSkydiveOllama.schema(grid: 1000)
        XCTAssertTrue(schema.hasPrefix(#"{"anyOf":[{"type":"object","properties":{"thought":"#), schema)
        XCTAssertTrue(String(decoding: sent.body, as: UTF8.self).contains(schema))
        let system = try XCTUnwrap((json["messages"] as? [[String: Any]])?.first?["content"] as? String)
        XCTAssertTrue(system.contains("answer with one JSON object"), system)
        XCTAssertFalse(system.contains("tool"), system)
    }

    func testAClickIsLookedAtAgainCarryingOnlyItsTarget() async throws {
        let client = ollama([Self.said(firstClick), Self.said(#"{"found":true,"thought":"low","x":800,"y":200}"#)])
        let call = try await client.reply(to: clickAsk())
        // The crop is a third of 2400 by 1500 around 1200, 1350, kept inside: from (800, 1000), 800 by 500.
        let p = try point(call)
        XCTAssertEqual(p.x, (800 + 0.8 * 800) / 2400, accuracy: 0.001)
        XCTAssertEqual(p.y, (1000 + 0.2 * 500) / 1500, accuracy: 0.001)
        XCTAssertEqual(object(call.input)["thought"] as? String, "THOUGHT-CANARY", "the first thought is the one shown")
        XCTAssertEqual(LabSkydiveStub.seen.count, 2)
        let second = LabSkydiveStub.seen[1].body
        let words = String(decoding: second, as: UTF8.self)
        XCTAssertTrue(words.contains("Save button"))
        for canary in ["PERSONA-CANARY", "TASK-CANARY", "THOUGHT-CANARY", "EXPECT-CANARY"] { XCTAssertFalse(words.contains(canary), canary) }
        let image = try XCTUnwrap(((object(second)["messages"] as? [[String: Any]])?.last?["images"] as? [String])?.first)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(try XCTUnwrap(Data(base64Encoded: image)) as CFData, nil))
        let crop = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual([crop.width, crop.height], [1280, 800], "800 by 500 of the full screen, enlarged")
    }

    func testTheFirstGuessStandsWhenTheSecondLookFails() async throws {
        let seconds: [LabSkydiveStub.Answer] = [
            Self.said(#"{"found":false}"#), Self.said(#"{"found":true,"x":1500,"y":2}"#), Self.said(#"{"found":true}"#),
            Self.said("somewhere"), Self.said(#"{"found":true,"x":1,"y":2}"#, done: "length"), .init(status: 500), .init(error: .timedOut),
        ]
        for second in seconds {
            let call = try await ollama([Self.said(firstClick), second]).reply(to: clickAsk())
            XCTAssertEqual(try point(call), CGPoint(x: 0.5, y: 0.9), second.body)
            XCTAssertEqual(LabSkydiveStub.seen.count, 2)
        }
    }

    func testOnlyAGoodClickIsLookedAtAgain() async throws {
        for first in [#"{"thought":"t","action":"scroll","x":1,"y":1,"direction":"down","amount":3,"expect":"e"}"#,
                      #"{"thought":"t","action":"click","target":"Save","x":4000,"y":1,"expect":"e"}"#,
                      #"{"thought":"t","action":"click","x":5,"y":1,"expect":"e"}"#] {
            _ = try await ollama([Self.said(first)]).reply(to: clickAsk())
            XCTAssertEqual(LabSkydiveStub.seen.count, 1, first)
        }
    }

    func testCancellingStopsTheSecondLookAtOnce() async throws {
        let client = ollama([Self.said(firstClick), .init(hang: true)])
        let ask = clickAsk()
        let task = Task { try await client.reply(to: ask) }
        for _ in 0..<500 where LabSkydiveStub.seen.count < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(LabSkydiveStub.seen.count, 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("the first guess must not be returned once cancelled") }
        catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    }

    func testOllamaFailuresInPlainWords() async {
        var e = await failure(ollama([.init(error: .cannotConnectToHost)]));  XCTAssertEqual(e, .ollamaNotRunning)
        e = await failure(ollama([.init(status: 404)], model: "m"));  XCTAssertEqual(e, .modelMissing("m"))
        e = await failure(ollama([Self.said("hello")]));  XCTAssertEqual(e, .badAnswer("it was not a JSON object"))
        e = await failure(ollama([Self.said(#"{"thought":"t"}"#)]));  XCTAssertEqual(e, .badAnswer("it named no action"))
        e = await failure(ollama([Self.said("{}", done: "length")]));  XCTAssertEqual(e, .badAnswer("it was cut off"))
    }

    func testAMissingFieldIsStillABadAnswerWithItsReason() async throws {
        let call = try await ollama([Self.said(#"{"thought":"t","action":"click","target":"Save","expect":"e"}"#)]).reply(to: clickAsk())
        XCTAssertThrowsError(try point(call)) { XCTAssertEqual($0 as? LabSkydiveBadAnswer, LabSkydiveBadAnswer(why: "click needs the number `x`")) }
    }

    func testOnlyModelsThatSeeAndChatAreListed() async throws {
        let session = LabSkydiveStub.session { request, body in
            if request.url?.path == "/api/tags" { return .init(body: #"{"models":[{"name":"sees"},{"name":"blind"},{"name":"decides"},{"name":"big:120b-cloud"},{"name":"relayed"}]}"#) }
            let name = String(decoding: body, as: UTF8.self)
            // Both run away from this Mac: one says so in its name, the other only here.
            if name.contains("cloud") { return .init(body: #"{"capabilities":["completion","vision"]}"#) }
            if name.contains("relayed") { return .init(body: #"{"capabilities":["completion","vision"],"remote_host":"https://ollama.com:443"}"#) }
            if name.contains("sees") { return .init(body: #"{"capabilities":["completion","vision"]}"#) }
            if name.contains("blind") { return .init(body: #"{"capabilities":["completion","tools"]}"#) }
            // What clef-flash says of itself.
            return .init(body: #"{"capabilities":["decision","vision"]}"#)
        }
        let models = try await LabSkydiveOllama.visionModels(session: session)
        XCTAssertEqual(models, ["sees"])
    }
}
