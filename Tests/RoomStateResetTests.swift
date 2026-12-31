import XCTest

/// Night 3, D2 (n3-Z1, finding 8): the room\u{2019}s state on `CoordinatorController` is cleared by hand, in a few places. A new
/// property that is neither cleared there nor named here would carry into the next room. Read from the source: the
/// engine itself is not test-compiled.
final class RoomStateResetTests: XCTestCase {
    /// Kept from one room to the next on purpose, each with its reason.
    private let kept: [String: String] = [
        "roomSharedWindow": "read only while a window is shared, and sharing a window sets it first",
        "roomHereLooked": "when the folder was last looked at, so it is not looked at twice in 2 s",
        "roomSpaceWatch": "ends itself once the folder is no longer the session\u{2019}s; cancelled as a take closes",
        "roomClosingFolders": "recordings still being written after their room was left",
        "roomWakeObserver": "made once; does nothing unless a room is recording",
        "roomSleepObserver": "made once; does nothing unless a room is recording",
        "roomServicesClosing": "the last room still being saved: no new one opens until it is false",
        "roomLinks": "every room\u{2019}s own link, set by the store",
        "roomLinkSay": "said wherever the person is, and cleared as it is said",
        "webBeside": "the web app\u{2019}s line, made at the first room",
    ]

    private func source(_ file: String) throws -> String {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")
        return try String(contentsOf: app.appendingPathComponent(file), encoding: .utf8)
    }

    /// From `opening`\u{2019}s first brace to the one that closes it.
    private func body(of opening: String, in text: String) throws -> String {
        let start = try XCTUnwrap(text.range(of: opening), opening)
        var depth = 0
        var index = try XCTUnwrap(text[start.lowerBound...].firstIndex(of: "{"))
        let first = index
        while index < text.endIndex {
            if text[index] == "{" { depth += 1 }
            if text[index] == "}" { depth -= 1; if depth == 0 { return String(text[first...index]) } }
            index = text.index(after: index)
        }
        XCTFail("no end to \(opening)")
        return ""
    }

    private func matches(_ pattern: String, _ text: String) throws -> [String] {
        let found = try NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
            .matches(in: text, range: NSRange(text.startIndex..., in: text))
        return found.compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }

    /// Every stored room property: those named so, and every other one declared among them.
    private func properties() throws -> [String] {
        let coordinator = try source("CoordinatorController.swift")
        let stored = #"^    (?:@Published )?(?:private(?:\(set\))? )?(?:lazy )?var (\w+)(?=\s*(?:=|:[^{\n]*(?:\{ *(?:did|will)Set|$)))"#
        let start = try XCTUnwrap(coordinator.range(of: "    @Published var roomIsOpen"))
        let end = try XCTUnwrap(coordinator.range(of: "    @Published var roomLinkSay: String?\n"))
        let among = try matches(stored, String(coordinator[start.lowerBound..<end.upperBound]))
        let named = try matches(stored, coordinator).filter { $0.hasPrefix("room") || $0 == "webBeside" }
        return Array(Set(among + named)).sorted()
    }

    private func cleared() throws -> String {
        let coordinator = try source("CoordinatorController.swift")
        let room = try source("CoordinatorController+Room.swift")
        let people = try source("CoordinatorController+RoomPeople.swift")
        // What opening and closing a room run.
        let opening = try body(of: "func openSoloRoom(", in: room)
        XCTAssertTrue(opening.contains("forgetLastRoomsWords()"))
        let closing = try body(of: "private func restoreRoomSettings()", in: room)
        XCTAssertTrue(closing.contains("forgetRoomPeople()") && closing.contains("roomIsOpen = false"))
        let didSet = try body(of: "@Published var roomIsOpen = false", in: coordinator)
        XCTAssertTrue(didSet.contains("resetRoomOff()"))
        return try [didSet, opening, closing, body(of: "private func forgetLastRoomsWords()", in: room),
                    body(of: "func resetRoomOff()", in: room), body(of: "func forgetRoomPeople()", in: people)]
            .joined(separator: "\n")
    }

    func testEveryRoomPropertyIsClearedOrNamedAsKept() throws {
        let properties = try properties()
        XCTAssertGreaterThan(properties.count, 50, "the reading of the source has broken")
        let cleared = try cleared()
        for name in properties where kept[name] == nil {
            XCTAssertNotNil(cleared.range(of: #"(?<![\w.])"# + name + #"\s*=(?!=)"#, options: .regularExpression),
                            "\(name) carries into the next room: clear it as a room opens or closes, or name it in `kept` with why")
        }
        for name in kept.keys {
            XCTAssertTrue(properties.contains(name), "\(name) is no longer there")
        }
    }
}
