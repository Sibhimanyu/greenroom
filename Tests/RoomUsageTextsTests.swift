//
//  RoomUsageTextsTests.swift
//  GreenroomTests
//
import XCTest

/// What macOS shows a person when Greenroom asks for a permission: App/Info.plist, the same in both builds.
final class RoomUsageTextsTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    func testNoTextSpeaksOfTheOldScreens() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("App/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let shown = plist.filter { $0.key.hasSuffix("UsageDescription") }.compactMapValues { $0 as? String }
        XCTAssertEqual(shown.keys.sorted(), ["NSAppleEventsUsageDescription", "NSCameraUsageDescription",
                                             "NSLocalNetworkUsageDescription", "NSMicrophoneUsageDescription",
                                             "NSSpeechRecognitionUsageDescription"])
        for (key, text) in shown {
            XCTAssertNil(text.range(of: #"\b(class|Zoom|Cues)\b"#, options: [.regularExpression, .caseInsensitive]),
                         "\(key): \(text)")
        }
        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertFalse(project.contains("UsageDescription -string"), "no build step puts other words over them")
    }
}
