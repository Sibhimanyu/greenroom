import XCTest

// Spec: stage-mode S8: a zip is judged from its listing before anything is unpacked.
final class PresenterZipRulesTests: XCTestCase {
    private func listing(_ rows: [String], footer: String? = nil) -> String {
        let total = rows.count
        return "Archive:  deck.zip\nZip file size: 1234 bytes, number of entries: \(total)\n" + rows.joined(separator: "\n")
            + "\n" + (footer ?? "\(total) files, 100 bytes uncompressed, 90 bytes compressed:  10.0%") + "\n"
    }
    private func row(_ name: String, perms: String = "-rw-r--r--", size: Int64 = 10) -> String {
        "\(perms)  3.0 unx \(String(format: "%8d", Int(size))) tx \(String(format: "%8d", Int(size))) defN 24-Jan-01 12:00 \(name)"
    }

    func testParsesEntriesAndSymlinksAndNamesWithSpaces() throws {
        let text = listing([row("index.html"), row("css/", perms: "drwxr-xr-x", size: 0), row("my slide 1.png", size: 500), row("evil", perms: "lrwxr-xr-x", size: 5)])
        let entries = try XCTUnwrap(PresenterZipRules.parse(zipinfoLong: text))
        XCTAssertEqual(entries.map(\.name), ["index.html", "css/", "my slide 1.png", "evil"])
        XCTAssertEqual(entries[2].size, 500)
        XCTAssertEqual(entries.map(\.isSymlink), [false, false, false, true])
    }

    func testAnOrdinaryDeckIsOk() throws {
        let entries = try XCTUnwrap(PresenterZipRules.parse(zipinfoLong: listing([row("index.html"), row("a/b.js")])))
        XCTAssertEqual(PresenterZipRules.verdict(entries), .ok)
    }

    func testASymlinkIsRefused() throws {
        let entries = try XCTUnwrap(PresenterZipRules.parse(zipinfoLong: listing([row("index.html"), row("link", perms: "lrwxrwxrwx", size: 11)])))
        guard case .refused = PresenterZipRules.verdict(entries) else { return XCTFail("a symlink must be refused") }
    }

    func testAbsoluteAndDotDotNamesAreRefused() {
        for name in ["/etc/passwd", "../x.html", "a/../../x", "a\\b"] {
            guard case .refused = PresenterZipRules.verdict([.init(name: name, isSymlink: false, size: 1)]) else { return XCTFail(name) }
        }
    }

    func testTooManyEntriesAndTooBigAreRefused() {
        let many = (0...PresenterZipRules.maxEntries).map { PresenterZipRules.Entry(name: "f\($0).txt", isSymlink: false, size: 1) }
        guard case .refused = PresenterZipRules.verdict(many) else { return XCTFail("5001 entries") }
        XCTAssertEqual(PresenterZipRules.verdict(Array(many.prefix(PresenterZipRules.maxEntries))), .ok, "exactly 5000 is allowed")
        let big = [PresenterZipRules.Entry(name: "a.bin", isSymlink: false, size: PresenterZipRules.maxUncompressedBytes),
                   PresenterZipRules.Entry(name: "b.bin", isSymlink: false, size: 1)]
        guard case .refused = PresenterZipRules.verdict(big) else { return XCTFail("over 1 GB in total") }
        XCTAssertEqual(PresenterZipRules.verdict([big[0]]), .ok, "exactly 1 GB is allowed")
        guard case .refused = PresenterZipRules.verdict([]) else { return XCTFail("empty") }
        XCTAssertTrue(PresenterZipRules.unpackedSizeAllowed(PresenterZipRules.maxUncompressedBytes))
        XCTAssertFalse(PresenterZipRules.unpackedSizeAllowed(PresenterZipRules.maxUncompressedBytes + 1))
    }

    func testAListingTheFooterDisagreesWithIsRefusedAsUnreadable() {
        XCTAssertNil(PresenterZipRules.parse(zipinfoLong: listing([row("a.html"), row("b.html")], footer: "3 files, 100 bytes uncompressed, 90 bytes compressed:  10.0%")))
        XCTAssertNil(PresenterZipRules.parse(zipinfoLong: "Archive:  x.zip\nEmpty zipfile.\n"))
        XCTAssertNil(PresenterZipRules.parse(zipinfoLong: ""))
    }
}
