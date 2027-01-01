import SwiftUI
import XCTest

/// Every page of the set-up window drawn off-screen (no window is shown): one picture per drawing.
@MainActor
final class HelperSetupViewTests: XCTestCase {
    func testEveryPageRendersToItsOwnPicture() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-setup-render-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = NSApplication.shared
        let files = try SetupRender.renderAll(to: dir)
        let pages = files.filter { $0.lastPathComponent.hasPrefix("tester-setup-") && !$0.lastPathComponent.hasSuffix("-1x.png") }
        XCTAssertEqual(pages.count, SetupRender.shots.count)
        for n in 1...20 {
            XCTAssertTrue(pages.contains { $0.lastPathComponent.hasPrefix(String(format: "tester-setup-%02d-", n)) }, "drawing \(n)")
        }
        var seen: Set<Data> = []
        for url in pages {
            let data = try Data(contentsOf: url)
            XCTAssertGreaterThan(data.count, 10_000, url.lastPathComponent)
            seen.insert(data)
        }
        XCTAssertGreaterThanOrEqual(seen.count, pages.count - 3)
    }
}
