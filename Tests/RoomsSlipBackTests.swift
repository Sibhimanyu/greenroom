import XCTest

/// Nothing from the old app on a rooms screen (plans/rooms/briefs/step12-all-native.md).
final class RoomsSlipBackTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// Views from outside rooms that a rooms file may name: drawing cores only, each with why.
    private static let drawingCores = [
        "ProgramPicture": "the program picture, the one that is recorded",
        "MeetingViewContentView": "the call's video element",
        "RoomsMadePanel": "the register's base of every panel: a window, with nothing drawn by it",
    ]
    /// Names that are not a view from outside (a generic word that also names one there).
    private static let sameName: Set<String> = ["Anchor"]
    private static let systemPieces = [#"(?<![\w.])Menu\s*[({]"#, #"\.contextMenu\b"#, #"\.popover\("#, #"\bNSMenu\b"#,
                                       #"\bNSAlert\b"#, #"\.alert\("#, #"\.confirmationDialog\("#, #"\.help\("#]
    private static let allowedPieces = [
        "App/UI/Rooms/RoomsDialogs.swift": "draws an NSAlert's question as the rooms dialog",
        "App/UI/Rooms/Live/LiveRoomStore.swift": "builds the question; it is shown with runRoomsModal()",
        "App/UI/Rooms/Live/RoomMenuBar.swift": "the menu bar\u{2019}s own Room menu, which stays macOS\u{2019}s look",
    ]

    private func swiftFiles(under folder: String) -> [(path: String, code: String)] {
        let base = Self.root.appendingPathComponent(folder)
        let found = FileManager.default.enumerator(atPath: base.path)?.compactMap { $0 as? String } ?? []
        return found.filter { $0.hasSuffix(".swift") }.map { name in
            let text = (try? String(contentsOf: base.appendingPathComponent(name), encoding: .utf8)) ?? ""
            let code = text.replacingOccurrences(of: "//[^\n]*", with: "", options: .regularExpression)
            return ("\(folder)/\(name)", code)
        }
    }

    private func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let all = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: all).compactMap {
            Range($0.range(at: $0.numberOfRanges > 1 ? 1 : 0), in: text).map { String(text[$0]) }
        }
    }

    func testNoSystemMenusAlertsOrTooltipsInRooms() {
        let files = swiftFiles(under: "App/UI/Rooms")
        XCTAssertFalse(files.isEmpty)
        for file in files where Self.allowedPieces[file.path] == nil {
            for piece in Self.systemPieces {
                XCTAssertEqual(matches(piece, in: file.code), [], "\(file.path): use the rooms menu, dialog or label")
            }
        }
    }

    func testRoomsNamesNoViewFromOutside() {
        let inside = swiftFiles(under: "App/UI/Rooms")
        let own = Set(inside.flatMap { matches(#"\b(?:struct|class)\s+(\w+)"#, in: $0.code) })
        let kinds = #"View|NSViewRepresentable|NSViewControllerRepresentable|ViewModifier|NSView|NSHostingView|NSPanel|NSWindow"#
        let outside = Set(swiftFiles(under: "App").filter { !$0.path.hasPrefix("App/UI/Rooms/") }.flatMap {
            matches(#"\b(?:struct|class)\s+(\w+)\s*(?:<[^>]*>)?\s*:\s*[^{\n]*\b(?:"# + kinds + #")\b"#, in: $0.code)
        }).subtracting(own).subtracting(Self.drawingCores.keys).subtracting(Self.sameName)
        for file in inside {
            let used = Set(matches(#"(?<![\w.])([A-Z]\w+)\s*[({<]"#, in: file.code)).intersection(outside)
            XCTAssertEqual(used, [], "\(file.path): draw it in rooms")
        }
    }
}
