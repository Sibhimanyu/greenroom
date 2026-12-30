//
//  LabSkydiveBrainTests.swift
//
//  What the tester is told and nothing more, what a tool call means (and bad ones), pixels to 0...1, key names,
//  limits and the screen comparison (docs/specs/lab.md R53).
//
import XCTest

final class LabSkydiveBrainTests: XCTestCase {
    private let brief = LabSkydiveBrief(persona: "A teacher.", task: "Turn on dark mode.")

    private func call(_ name: String, _ input: [String: Any]) -> LabSkydiveToolCall {
        LabSkydiveToolCall(name: name, input: try! JSONSerialization.data(withJSONObject: input))
    }

    private func decode(_ name: String, _ input: [String: Any], width: Int = 1000, height: Int = 500) throws -> LabSkydiveMove {
        var all: [String: Any] = ["thought": "I look for it.", "expect": "It opens."]
        all.merge(input) { _, new in new }
        return try LabSkydiveBrain.decode(call(name, all), width: width, height: height)
    }

    func testARequestHoldsPersonaTaskHistoryAndPicturesOnly() {
        let picture = LabSkydivePicture(jpeg: Data([1]), width: 1000, height: 500)
        let history = [LabSkydiveMemory(action: .click(x: 0.5, y: 0.5, right: false, count: 1), expect: "a menu", screenChanged: false, failed: false),
                       LabSkydiveMemory(action: nil, expect: "", screenChanged: nil, failed: true)]
        let r = LabSkydiveBrain.request(brief: brief, history: history, pictures: [picture, picture])
        XCTAssertTrue(r.system.contains("A teacher.") && r.system.contains("Turn on dark mode."))
        XCTAssertTrue(r.text.contains("1. clicked at 500, 250 (you expected: a menu) [the screen did not change]"), r.text)
        XCTAssertTrue(r.text.contains("2. gave an answer that could not be used [that did not work]"), r.text)
        XCTAssertTrue(r.text.contains("1000 by 500"))
        XCTAssertEqual(r.captions, ["The screen before your last step:", "The screen now:"])
    }

    func testOnlyTheLatestHistoryIsKept() {
        let one = LabSkydiveMemory(action: .key("Tab"), expect: "", screenChanged: true, failed: false)
        let r = LabSkydiveBrain.request(brief: brief, history: Array(repeating: one, count: 35), pictures: [])
        XCTAssertTrue(r.text.contains("(5 earlier steps left out)\n6. pressed Tab"), r.text)
    }

    func testEveryToolRequiresAThoughtAndAnExpectation() {
        XCTAssertEqual(LabSkydiveBrain.tools.map(\.name), ["click", "type", "key", "scroll", "wait", "done", "give_up"])
        for tool in LabSkydiveBrain.tools {
            XCTAssertTrue(tool.required.contains("thought") && tool.required.contains("expect"), tool.name)
        }
    }

    func testPicturePixelsBecomeFractions() throws {
        let move = try decode("click", ["x": 250, "y": "125", "button": "right", "count": 2])
        XCTAssertEqual(move.action, .click(x: 0.25, y: 0.25, right: true, count: 2))
        XCTAssertEqual(move.thought, "I look for it.")
        XCTAssertEqual(move.expect, "It opens.")
    }

    /// A 2560 by 1600 screen is sent at 1280 by 800; the answer is in those pixels.
    func testADownscaledPictureMapsBackToTheWholeScreen() throws {
        let picture = try XCTUnwrap(LabSkydiveScreen.picture(LabSkydiveTestPictures.image(width: 2560, height: 1600)))
        XCTAssertEqual([picture.width, picture.height], [1280, 800])
        let move = try decode("click", ["x": 640, "y": 600], width: picture.width, height: picture.height)
        XCTAssertEqual(move.action, .click(x: 0.5, y: 0.75, right: false, count: 1))
        let small = try XCTUnwrap(LabSkydiveScreen.picture(LabSkydiveTestPictures.image(width: 800, height: 600)))
        XCTAssertEqual([small.width, small.height], [800, 600], "never enlarged")
    }

    /// gemma4 points on a 0 to 1000 grid: it is asked in those terms and read back in them.
    func testAModelThatPointsOnAGrid() throws {
        XCTAssertEqual(LabSkydiveOllama(model: "gemma4:latest").positionGrid, 1000)
        XCTAssertNil(LabSkydiveOllama(model: "llava").positionGrid)
        XCTAssertNil(LabSkydiveAnthropic(key: { nil }).positionGrid)
        let picture = LabSkydivePicture(jpeg: Data([1]), width: 1280, height: 800)
        let history = [LabSkydiveMemory(action: .click(x: 0.5, y: 0.5, right: false, count: 1), expect: "", screenChanged: true, failed: false)]
        let r = LabSkydiveBrain.request(brief: brief, history: history, pictures: [picture], grid: 1000)
        XCTAssertTrue(r.system.contains("from 0 to 1000"), r.system)
        XCTAssertTrue(r.text.contains("clicked at 500, 500"), r.text)
        XCTAssertFalse(r.text.contains("1280"))
        let body = String(decoding: try LabSkydiveOllama.body(r, model: "gemma4:latest"), as: UTF8.self)
        XCTAssertTrue(body.contains("from 0 to 1000 across"), body)
    }

    /// Facts only: a repeated action says so, and nothing about what to do instead.
    func testARepeatedActionSaysSo() {
        func memory(_ action: LabSkydiveAction) -> LabSkydiveMemory { LabSkydiveMemory(action: action, expect: "", screenChanged: true, failed: false) }
        let history = [memory(.click(x: 0.5, y: 0.5, right: false, count: 1)), memory(.type("Ann")),
                       memory(.click(x: 0.508, y: 0.495, right: false, count: 1)), memory(.click(x: 0.52, y: 0.5, right: false, count: 1)),
                       memory(.type("Ann")), memory(.type("Bo")), memory(.click(x: 0.5, y: 0.5, right: false, count: 1))]
        let text = LabSkydiveBrain.request(brief: brief, history: history, pictures: []).text
        let lines = text.split(separator: "\n").filter { $0.first?.isNumber == true }.map(String.init)
        XCTAssertEqual(lines.map { $0.contains("you have now done this") }, [false, false, true, false, true, false, true], text)
        XCTAssertTrue(lines[2].hasSuffix("[you have now done this 2 times]"), lines[2])
        XCTAssertTrue(lines[6].hasSuffix("[you have now done this 3 times]"), lines[6])
    }

    func testTheZoomedPartStaysInsideTheScreen() throws {
        let image = LabSkydiveTestPictures.image(width: 3000, height: 1800)
        let middle = try XCTUnwrap(LabSkydiveScreen.zoom(image, around: CGPoint(x: 0.5, y: 0.5)))
        XCTAssertEqual(middle.part.minX, 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual(middle.part.width, 1.0 / 3, accuracy: 0.001)
        XCTAssertEqual([middle.picture.width, middle.picture.height], [1280, 768])
        let corner = try XCTUnwrap(LabSkydiveScreen.zoom(image, around: CGPoint(x: 1, y: 0)))
        XCTAssertEqual(corner.part.maxX, 1, accuracy: 0.001)
        XCTAssertEqual(corner.part.minY, 0, accuracy: 0.001)
    }

    func testOnlyAJSONModelIsToldToAnswerInJSON() {
        let tool = LabSkydiveBrain.system(brief)
        XCTAssertTrue(tool.contains("call exactly one tool"))
        XCTAssertFalse(tool.contains("JSON"))
        let json = LabSkydiveBrain.system(brief, json: true)
        for spec in LabSkydiveBrain.tools { XCTAssertTrue(json.contains("  - \(spec.name): "), spec.name) }
        XCTAssertTrue(json.contains("target (the exact words"))
        let retried = LabSkydiveBrain.request(brief: brief, history: [], pictures: [], retry: "it named no action", json: true)
        XCTAssertTrue(retried.text.contains("Answer with one JSON object."), retried.text)
    }

    func testTheOtherTools() throws {
        XCTAssertEqual(try decode("type", ["text": "hello"]).action, .type("hello"))
        XCTAssertEqual(try decode("key", ["name": "Cmd+Shift+T"]).action, .key("command+shift+t"))
        XCTAssertEqual(try decode("scroll", ["x": 500, "y": 250, "direction": "up", "amount": 99]).action, .scroll(x: 0.5, y: 0.5, dx: 0, dy: -30))
        XCTAssertEqual(try decode("scroll", ["x": 0, "y": 0, "direction": "right", "amount": 2]).action, .scroll(x: 0, y: 0, dx: 2, dy: 0))
        XCTAssertEqual(try decode("wait", ["seconds": 100]).action, .wait(seconds: 10))
        XCTAssertEqual(try decode("done", ["claim": "it is on"]).action, .done(claim: "it is on"))
        XCTAssertEqual(try decode("give_up", ["reason": "it asks for a password"]).action, .giveUp(reason: "it asks for a password"))
    }

    func testBadAnswersAreRefused() {
        let bad: [(String, [String: Any])] = [
            ("drag", [:]), ("click", ["x": 10]), ("click", ["x": -1, "y": 3]), ("click", ["x": 1001, "y": 3]),
            ("click", ["x": "over there", "y": 3]), ("type", ["text": ""]), ("key", ["name": "hyper+q"]), ("key", ["name": "banana"]),
            ("scroll", ["x": 1, "y": 1, "amount": 3]), ("done", [:]),
        ]
        for (name, input) in bad { XCTAssertThrowsError(try decode(name, input), "\(name) \(input)") }
        XCTAssertThrowsError(try LabSkydiveBrain.decode(LabSkydiveToolCall(name: "click", input: Data("[1]".utf8)), width: 10, height: 10))
    }

    func testKeyNames() {
        func stroke(_ s: String) -> LabKeyStroke? { LabSkydiveBrain.keyStroke(s) }
        XCTAssertEqual(stroke("enter"), LabKeyStroke("Return"))
        XCTAssertEqual(stroke("Page Down"), LabKeyStroke("PageDown"))
        XCTAssertEqual(stroke("down"), LabKeyStroke("ArrowDown"))
        XCTAssertEqual(stroke("ctrl-a"), LabKeyStroke("a", ["control"]))
        XCTAssertEqual(stroke("option+F4"), LabKeyStroke("F4", ["alt"]))
        XCTAssertEqual(stroke("cmd++"), LabKeyStroke("=", ["command", "shift"]))
        XCTAssertEqual(stroke("cmd+-"), LabKeyStroke("-", ["command"]))
        XCTAssertEqual(stroke("A"), LabKeyStroke("a", ["shift"]))
        XCTAssertNil(stroke(""))
        for s in ["command+shift+t", "Return", "control+a"] { XCTAssertEqual(stroke(s).map(LabSkydiveBrain.keyName), s) }
        // Every name we produce is one the machine knows.
        for s in ["enter", "tab", "esc", "space", "backspace", "delete", "home", "end", "pageup", "left", "f12", "cmd+/"] {
            XCTAssertNotNil(stroke(s).flatMap { HelperKeys.code(forName: $0.name) }, s)
        }
    }

    func testCardNumbersAreNeverTyped() throws {
        XCTAssertTrue(LabSkydiveBrain.looksLikeCardNumber("4111 1111 1111 1111"))
        XCTAssertFalse(LabSkydiveBrain.looksLikeCardNumber("4111 1111 1111 1112"))
        XCTAssertFalse(LabSkydiveBrain.looksLikeCardNumber("99999"))
        guard case .giveUp = try decode("type", ["text": "4111-1111-1111-1111"]).action else { return XCTFail() }
    }

    func testLimits() {
        let plan = LabSkydivePlan(persona: "p", tasks: ["t"], model: .haiku, maxSteps: 3, maxMinutes: 1)
        XCTAssertNil(LabSkydiveBrain.limitReason(steps: 2, activeMs: 59_999, plan: plan))
        XCTAssertNotNil(LabSkydiveBrain.limitReason(steps: 3, activeMs: 0, plan: plan))
        XCTAssertNotNil(LabSkydiveBrain.limitReason(steps: 0, activeMs: 60_000, plan: plan))
    }

    func testScreenChanges() {
        let plain = LabSkydiveTestPictures.image(width: 1280, height: 800)
        XCTAssertFalse(LabSkydiveScreen.changed(plain, LabSkydiveTestPictures.image(width: 1280, height: 800)))
        XCTAssertTrue(LabSkydiveScreen.changed(plain, LabSkydiveTestPictures.image(width: 1280, height: 800, box: CGRect(x: 100, y: 100, width: 40, height: 40))), "a ticked box")
        XCTAssertFalse(LabSkydiveScreen.changed(plain, LabSkydiveTestPictures.image(width: 1280, height: 800, box: CGRect(x: 100, y: 100, width: 2, height: 16))), "a caret")
        XCTAssertTrue(LabSkydiveScreen.changed(plain, LabSkydiveTestPictures.image(width: 800, height: 600)))
    }
}

enum LabSkydiveTestPictures {
    static func image(width: Int, height: Int, box: CGRect? = nil) -> CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let box {
            c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            c.fill(box)
        }
        return c.makeImage()!
    }
}
