//
//  LabNoNativeMenuTests.swift
//
//  Lab's windows draw their own menus (`Style/LabMenu.swift`): no macOS menu, context menu, popover or pop-up picker
//  comes back into Lab/App. The menu bar at the top of the screen stays the system's.
//
import XCTest

final class LabNoNativeMenuTests: XCTestCase {
    /// File name: the uses it may keep.
    private let allowed = [
        "LabCommands.swift": ["Menu("],             // the menu bar
        "LabSegmented.swift": ["Picker("],          // what VoiceOver hears; never drawn
    ]
    private let banned = [
        "Menu(": #"(?<![A-Za-z])Menu\s*[({]"#,
        ".contextMenu": #"\.contextMenu\b"#,
        ".popover(": #"\.popover\s*\("#,
        "Picker(": #"(?<![A-Za-z])Picker\s*\("#,
        "NSMenu": #"\bNSMenu\(|\bNSPopover\b|\bNSPopUpButton\b"#,
    ]

    func testNoNativeMenus() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 100)
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix("//") }
            for (name, pattern) in banned where allowed[file.lastPathComponent]?.contains(name) != true {
                for line in code where line.range(of: pattern, options: .regularExpression) != nil {
                    XCTFail("\(file.lastPathComponent): \(name) is a system menu; use Style/LabMenu.swift. \(line)")
                }
            }
        }
    }
}
