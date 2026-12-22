import XCTest

/// The cases the server's tests use (`server/questions/test/section-fixtures.json`, sections.md SC3 and SC5), run against the Mac's copy of the rules.
final class SectionFixturesTests: XCTestCase {

    private func fixtures() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("server/questions/test/section-fixtures.json")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func line(_ o: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    func testResolveMatchesTheServerFixtures() throws {
        let cases = try XCTUnwrap(try fixtures()["resolve"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let all = ((c["recEvents"] as? [[String: Any]]) ?? []) + ((c["events"] as? [[String: Any]]) ?? [])
            let sorted = all.sorted { (Int($0["seq"] as? String ?? "") ?? 0) < (Int($1["seq"] as? String ?? "") ?? 0) }
            let length = (c["length"] as? NSNumber).map { $0.intValue }
            let got = SectionRules.sections(ledgerText: sorted.map(line).joined(separator: "\n"), recordingLengthMs: length)
            let want = (c["expect"] as? [[String: Any]]) ?? []
            XCTAssertEqual(got.map(\.id), want.map { $0["id"] as? String ?? "" }, name)
            XCTAssertEqual(got.map(\.name), want.map { $0["name"] as? String ?? "" }, name)
            XCTAssertEqual(got.map(\.takeNo), want.map { ($0["takeNo"] as? NSNumber)?.intValue ?? 0 }, name)
            XCTAssertEqual(got.map(\.startMs), want.map { ($0["startMs"] as? NSNumber)?.intValue ?? 0 }, name)
            XCTAssertEqual(got.map(\.source.rawValue), want.map { $0["source"] as? String ?? "" }, name)
        }
    }

    func testAutoActionMatchesTheServerFixtures() throws {
        let cases = try XCTUnwrap(try fixtures()["autoAction"] as? [[String: Any]])
        for c in cases {
            let name = c["name"] as? String ?? "?"
            // On the Mac a presenter with no name is still a presenter ("Presenter 2"); only the crew page's rule skips it.
            if name == "a blank name does nothing" { continue }
            let i = try XCTUnwrap(c["in"] as? [String: Any])
            let next = (i["next"] as? String).map { SectionRules.Presenter(slot: 2, name: $0) }
            let last = (i["lastAutoAt"] as? NSNumber).map { $0.doubleValue / 1000 }
            let now = (i["now"] as? NSNumber)?.doubleValue ?? 0
            let got = SectionRules.autoAction(prev: nil, next: next, lastAutoAt: last, now: now / 1000,
                                              recording: (i["recording"] as? Bool) ?? false, enabled: (i["enabled"] as? Bool) ?? true)
            let e = try XCTUnwrap(c["expect"] as? [String: Any])
            switch (got, e["kind"] as? String) {
            case (.none, "none"): break
            case (.start(let n, _), "start"): XCTAssertEqual(n, e["name"] as? String, name)
            case (.renameLast(let n, _), "rename"): XCTAssertEqual(n, e["name"] as? String, name)
            default: XCTFail("\(name): got \(got)")
            }
        }
    }
}
