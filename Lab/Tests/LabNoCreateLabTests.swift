import XCTest

/// A lab is created from a link only, on the web (lab-admin.md LA11): the app neither offers it, names it nor can do it.
final class LabNoCreateLabTests: XCTestCase {
    func testTheSourcesHaveNoWayToCreateALab() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        // Words, then the calls: a POST of the labs' own route is what creates one.
        let banned = ["create a lab", "create lab", "creating a lab", "createlab", "create_link", "set up a lab", "make a lab",
                      "start a lab", "your own lab", "your own test laptops", #"send\(Self\.route, method: "POST""#,
                      #"send\("/api/labs", method: "POST""#]
        var read = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)
            read += 1
            for pattern in banned {
                XCTAssertNil(source.range(of: pattern, options: [.regularExpression, .caseInsensitive]),
                             "\(url.lastPathComponent): \(pattern)")
            }
        }
        XCTAssertGreaterThan(read, 100, "the sources were not found")
    }
}
