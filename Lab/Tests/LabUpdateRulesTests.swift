//
//  LabUpdateRulesTests.swift
//
import XCTest

final class LabUpdateRulesTests: XCTestCase {
    func testVersionsCompareAsNumbers() {
        XCTAssertTrue(LabUpdateRules.isOlder("0.9.9", than: "0.10.0"))
        XCTAssertFalse(LabUpdateRules.isOlder("0.2.0", than: "0.2.0"))
        XCTAssertFalse(LabUpdateRules.isOlder("1.0.0", than: "0.9.0"))
        for bad in ["", "1.0", "1.0.0-beta", "v1.0.0", "1..0", "1.0.0.0"] { XCTAssertNil(LabAgentVersion(bad), bad) }
        XCTAssertFalse(LabUpdateRules.isOlder("", than: "1.0.0"), "a version not heard yet offers nothing")
    }

    private func release(_ tag: String, draft: Bool = false, sum: Bool = true) -> [String: Any] {
        let version = tag.replacingOccurrences(of: "lab-agent-v", with: "")
        let url = LabUpdateRules.downloadURL(version: version)
        let assets = (sum ? [url, url + ".sha256"] : [url]).map { ["browser_download_url": $0] }
        return ["tag_name": tag, "draft": draft, "prerelease": true, "assets": assets]
    }

    func testNewestReleaseSkipsDraftsOtherTagsAndReleasesWithoutAChecksum() throws {
        let list: [[String: Any]] = [release("v9.0.0"), release("lab-agent-v0.2.0"), release("lab-agent-v0.10.0"),
                                     release("lab-agent-v0.11.0", draft: true), release("lab-agent-v0.12.0", sum: false)]
        let found = try XCTUnwrap(LabUpdateRules.newest(releasesJSON: JSONSerialization.data(withJSONObject: list)))
        XCTAssertEqual(found.version, "0.10.0")
        XCTAssertEqual(found.url, "https://github.com/Sibhimanyu/greenroom/releases/download/lab-agent-v0.10.0/grlab-macos-0.10.0.tar.gz")
        XCTAssertEqual(found.sumURL.absoluteString, found.url + ".sha256")
        XCTAssertNil(LabUpdateRules.newest(releasesJSON: Data(#"{"message":"rate limited"}"#.utf8)))
    }

    func testChecksumFile() {
        let hash = String(repeating: "AB", count: 32)
        XCTAssertEqual(LabUpdateRules.sha256(fromAsset: Data("\(hash)  grlab.tar.gz\n".utf8)), hash.lowercased())
        XCTAssertNil(LabUpdateRules.sha256(fromAsset: Data("Not Found".utf8)))
    }

    func testAskedAtMostEveryTenMinutes() {
        XCTAssertTrue(LabUpdateRules.shouldCheck(lastChecked: nil, now: 0))
        XCTAssertFalse(LabUpdateRules.shouldCheck(lastChecked: 100, now: 100 + 599))
        XCTAssertTrue(LabUpdateRules.shouldCheck(lastChecked: 100, now: 100 + 600))
        XCTAssertTrue(LabUpdateRules.shouldCheck(lastChecked: 5000, now: 100), "a clock set back does not freeze it")
    }

    func testWhyUpdateCannotBePressed() {
        XCTAssertNil(LabUpdateRules.blockReason(name: "Lab-1", link: .ready, inSession: false))
        XCTAssertNil(LabUpdateRules.blockReason(name: "Lab-1", link: .connected, inSession: false))
        XCTAssertEqual(LabUpdateRules.blockReason(name: "Lab-1", link: .connected, inSession: true), "Lab-1 is being recorded or controlled. Stop that, then update it.")
        XCTAssertTrue(LabUpdateRules.blockReason(name: "Lab-1", link: .notConnected, inSession: false)!.contains("not on the network"))
    }

    func testStepsAndWords() {
        XCTAssertEqual(LabUpdateStep.allCases.map(LabUpdateRules.updatingWords),
                       ["Updating\u{2026} Downloading", "Updating\u{2026} Checking", "Updating\u{2026} Installing", "Updating\u{2026} Restarting"])
        XCTAssertEqual(LabUpdateRules.availableWords(from: "0.1.0", to: "0.2.0"), "Update available (0.1.0 \u{2192} 0.2.0)")
    }

    func testAnUpdateFromStartToDone() {
        var phase: LabUpdatePhase? = .updating(.downloading, target: "0.2.0")
        for step in [LabUpdateStep.checking, .installing, .restarting] { phase = LabUpdateRules.advance(phase, .progress(step)) }
        phase = LabUpdateRules.advance(phase, .progress(.downloading))
        XCTAssertEqual(phase, .updating(.restarting, target: "0.2.0"), "a repeated step never goes back")
        phase = LabUpdateRules.advance(phase, .hello("0.2.0"))
        XCTAssertEqual(phase, .done("0.2.0"))
        XCTAssertEqual(LabUpdateRules.display(installed: "0.2.0", latest: "0.2.0", phase: phase, blockReason: nil), .updated("Updated to 0.2.0"))
    }

    func testFailures() {
        let restarting = LabUpdatePhase.updating(.restarting, target: "0.2.0")
        let back = LabUpdateRules.advance(restarting, .hello("0.1.0"))
        XCTAssertEqual(back, .failed("It came back still on 0.1.0."))
        XCTAssertEqual(LabUpdateRules.advance(back, .failed("Version 0.2.0 did not start.")), .failed("Version 0.2.0 did not start."),
                       "the device's own reason replaces the guess")
        let downloading = LabUpdatePhase.updating(.downloading, target: "0.2.0")
        XCTAssertEqual(LabUpdateRules.advance(downloading, .hello("0.1.0")), downloading, "a dropped link during the download")
        XCTAssertEqual(LabUpdateRules.advance(downloading, .timedOut), .failed("The update stopped answering."))
        XCTAssertEqual(LabUpdateRules.advance(nil, .failed("rolled back")), .failed("rolled back"))
        XCTAssertNil(LabUpdateRules.advance(nil, .hello("0.1.0")))
        XCTAssertEqual(LabUpdateRules.display(installed: "0.1.0", latest: "0.2.0", phase: back, blockReason: "why"),
                       .failed(reason: "It came back still on 0.1.0.", blockReason: "why"))
    }

    func testWhatATileShows() {
        XCTAssertEqual(LabUpdateRules.display(installed: "0.1.0", latest: "0.2.0", phase: nil, blockReason: nil),
                       .available(words: "Update available (0.1.0 \u{2192} 0.2.0)", version: "0.2.0", blockReason: nil))
        XCTAssertEqual(LabUpdateRules.display(installed: "0.2.0", latest: "0.2.0", phase: nil, blockReason: nil), .none)
        XCTAssertEqual(LabUpdateRules.display(installed: nil, latest: "0.2.0", phase: nil, blockReason: nil), .none)
        XCTAssertEqual(LabUpdateRules.display(installed: "0.1.0", latest: nil, phase: nil, blockReason: nil), .none)
        XCTAssertEqual(LabUpdateRules.display(installed: "0.2.0", latest: "0.3.0", phase: .done("0.2.0"), blockReason: nil),
                       .available(words: "Update available (0.2.0 \u{2192} 0.3.0)", version: "0.3.0", blockReason: nil))
    }

    @MainActor
    func testReleaseCheckCachesAsksHourlyAndStaysQuietOffline() async throws {
        let suite = "labrel-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let hash = String(repeating: "a", count: 64)
        let listing = try JSONSerialization.data(withJSONObject: [release("lab-agent-v0.2.0")])
        var asked = 0, offline = false
        var now = 1000.0
        let check = LabReleaseCheck(defaults: defaults, fetch: { url in
            asked += 1
            if offline { throw URLError(.notConnectedToInternet) }
            if url.absoluteString.hasPrefix(LabUpdateRules.siteLatest.absoluteString) { throw URLError(.fileDoesNotExist) }
            return url == LabUpdateRules.releasesAPI ? listing : Data("\(hash)  x\n".utf8)
        }, now: { now })
        let first = await check.latest()
        XCTAssertEqual(first, LabAgentRelease(version: "0.2.0", url: LabUpdateRules.downloadURL(version: "0.2.0"), sha256: hash))
        _ = await check.latest()
        XCTAssertEqual(asked, 3, "the site file (missing), the listing and the checksum, once")
        now += 3600; offline = true
        let later = await check.latest()
        XCTAssertEqual(later, first, "offline keeps the last answer")
        XCTAssertEqual(asked, 5, "site file and listing, both offline")
    }

    @MainActor
    func testReleaseCheckReadsTheSiteFileBeforeGitHubsAPI() async throws {
        let suite = "labrel-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let hash = String(repeating: "b", count: 64)
        var asked: [URL] = []
        let check = LabReleaseCheck(defaults: defaults, fetch: { url in
            asked.append(url)
            if url.absoluteString.hasPrefix(LabUpdateRules.siteLatest.absoluteString) { return Data("0.1.4\n".utf8) }
            if url == LabUpdateRules.releasesAPI { throw URLError(.badServerResponse) }
            return Data("\(hash)  grlab-macos-0.1.4.tar.gz\n".utf8)
        }, now: { 1000 })
        let got = await check.latest()
        XCTAssertEqual(got, LabAgentRelease(version: "0.1.4", url: LabUpdateRules.downloadURL(version: "0.1.4"), sha256: hash))
        XCTAssertFalse(asked.contains(LabUpdateRules.releasesAPI), "the API is not asked when the site answers")
        XCTAssertNil(LabUpdateRules.version(fromSiteLatest: Data("<html>".utf8)))
    }

    @MainActor
    func testForcedCheckSkipsTheTenMinutePauseAndAsksForAFreshCopy() async throws {
        let suite = "labrel-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var site = "0.1.9", asked: [URL] = []
        let check = LabReleaseCheck(defaults: defaults, fetch: { url in
            asked.append(url)
            if url.absoluteString.hasPrefix(LabUpdateRules.siteLatest.absoluteString) { return Data("\(site)\n".utf8) }
            return Data("\(String(repeating: "c", count: 64))  x\n".utf8)
        }, now: { 1000 })
        let first = await check.latest()
        XCTAssertEqual(first?.version, "0.1.9")
        site = "0.1.10"
        let paused = await check.latest()
        XCTAssertEqual(paused?.version, "0.1.9", "within ten minutes the last answer stands")
        let forced = await check.latest(force: true)
        XCTAssertEqual(forced?.version, "0.1.10", "Check for Updates asks again")
        XCTAssertTrue(asked.first?.query?.hasPrefix("t=") == true, "the site file is fetched past the CDN cache")
    }
}
