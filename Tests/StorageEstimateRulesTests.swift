import XCTest

final class StorageEstimateRulesTests: XCTestCase {
    private typealias R = StorageEstimateRules
    private let gb: Int64 = 1_000_000_000

    // Spec: studio-recording R148.7
    func testConfiguredMeetingCountsTheLayersAndTheOtherPeople() {
        let bps = R.configuredBytesPerSecond(.init(kind: .meeting))
        XCTAssertEqual(bps, (3_628_000 + 4_000_000 + 5_000_000 + 4 * 1_500_000) / 8, accuracy: 1)
        var nobody = R.Settings(kind: .meeting); nobody.people = 0
        XCTAssertEqual(bps - R.configuredBytesPerSecond(nobody), 4 * 1_500_000 / 8, accuracy: 1)
    }

    func testRecordAddsScreenAndEachCamera() {
        let one = R.configuredBytesPerSecond(.init(kind: .record, cameras: 1))
        let two = R.configuredBytesPerSecond(.init(kind: .record, cameras: 2))
        XCTAssertEqual(one, (3_628_000 + 4_000_000 + 5_000_000) / 8, accuracy: 1)
        XCTAssertEqual(two - one, 5_000_000 / 8, accuracy: 1)
        var noShare = R.Settings(kind: .record); noShare.savesScreenLayer = false
        XCTAssertEqual(one - R.configuredBytesPerSecond(noShare), 4_000_000 / 8, accuracy: 1)
    }

    func testVoicesOnlyCountInMeetings() {
        var m = R.Settings(kind: .meeting); m.savesEachVoice = true
        XCTAssertEqual(R.configuredBytesPerSecond(m) - R.configuredBytesPerSecond(.init(kind: .meeting)), 4 * 64_000 / 8, accuracy: 1)
        var r = R.Settings(kind: .record); r.savesEachVoice = true
        XCTAssertEqual(R.configuredBytesPerSecond(r), R.configuredBytesPerSecond(.init(kind: .record)), accuracy: 1)
    }

    func testMeasuredWinsAndIgnoresOtherKindsAndTinySessions() {
        let samples: [R.Sample] = [
            .init(kind: .record, bytes: 3_600_000_000, seconds: 3600),   // 1 MB/s
            .init(kind: .meeting, bytes: 7_200_000_000, seconds: 3600),  // other kind
            .init(kind: .record, bytes: 50_000_000, seconds: 10),        // too short
        ]
        let rate = R.rate(settings: .init(kind: .record), samples: samples)
        XCTAssertEqual(rate.basis, .measured(sessions: 1))
        XCTAssertEqual(rate.bytesPerSecond, 1_000_000, accuracy: 1)
    }

    func testNoSamplesFallsBackToConfigured() {
        let rate = R.rate(settings: .init(kind: .meeting), samples: [])
        XCTAssertEqual(rate.basis, .configured)
    }

    func testOnlyTheNewestFiveAreAveraged() {
        let newest = (0..<5).map { _ in R.Sample(kind: .record, bytes: 1_000_000_000, seconds: 1000) }
        let old = R.Sample(kind: .record, bytes: 100_000_000_000, seconds: 1000)
        let rate = R.rate(settings: .init(kind: .record), samples: newest + [old])
        XCTAssertEqual(rate.bytesPerSecond, 1_000_000, accuracy: 1)
        XCTAssertEqual(rate.basis, .measured(sessions: 5))
    }

    func testReserveIsKept() {
        let rate = R.Rate(bytesPerSecond: 1_000_000, basis: .configured)
        XCTAssertEqual(R.secondsLeft(freeBytes: 2 * gb, rate: rate), 0)
        XCTAssertEqual(R.secondsLeft(freeBytes: 5 * gb, rate: rate), 3000, accuracy: 0.1)
        XCTAssertEqual(R.secondsLeft(freeBytes: 0, rate: rate), 0)
    }

    func testRatesKeepSeparateAveragesPerKind() {
        let samples: [R.Sample] = [
            .init(kind: .record, bytes: 2_484_000_000, seconds: 3600),
            .init(kind: .meeting, bytes: 1_800_000_000, seconds: 3600),
        ]
        let rates = R.rates(settings: .init(kind: .meeting), samples: samples)
        XCTAssertEqual(rates[.record]?.basis, .measured(sessions: 1))
        XCTAssertEqual(rates[.meeting]?.basis, .measured(sessions: 1))
        XCTAssertEqual(rates[.stage]?.basis, .configured)
    }

    func testKindOfASession() {
        XCTAssertEqual(R.Kind.of(mode: "stage", kind: "recording"), .stage)
        XCTAssertEqual(R.Kind.of(mode: nil, kind: "recording"), .record)
        XCTAssertEqual(R.Kind.of(mode: nil, kind: nil), .meeting)
        XCTAssertEqual(R.Kind.of(mode: "bogus", kind: nil), .meeting)
    }

    func testWordsHoursMinutesAndWarning() {
        let rate = R.Rate(bytesPerSecond: 1_000_000, basis: .measured(sessions: 3))  // 3.6 GB an hour
        let rates: [R.Kind: R.Rate] = [.meeting: rate, .record: rate,
                                       .stage: R.Rate(bytesPerSecond: 500_000, basis: .configured)]
        func line(_ free: Int64, _ name: String? = nil) -> R.Line { R.line(freeBytes: free, current: .meeting, rates: rates, volumeName: name) }
        let hours = line(2 * gb + 50 * gb, "Macintosh HD")
        XCTAssertEqual(hours.text, "About 14 hours of recording left on Macintosh HD")
        XCTAssertFalse(hours.warning)
        XCTAssertTrue(hours.help.hasPrefix("Meeting about 3.6 GB an hour \u{00B7} Record about 3.6 GB an hour \u{00B7} Stage about 1.8 GB an hour (estimate)."))
        XCTAssertTrue(hours.help.contains("Saving an edit makes a new copy."))

        XCTAssertEqual(line(2 * gb + 2_400_000_000).text, "About 40 minutes of recording left")
        XCTAssertEqual(line(2 * gb + 3 * gb).text, "About 50 minutes of recording left")
        let low = line(2 * gb + 300_000_000)
        XCTAssertEqual(low.text, "About 5 minutes of recording left")
        XCTAssertTrue(low.warning)
        XCTAssertEqual(line(gb).text, "Less than a minute of recording left")
        XCTAssertEqual(line(2 * gb + 5_400_000_000).text, "About 1.5 hours of recording left")
        // The line follows the current mode.
        XCTAssertEqual(R.line(freeBytes: 2 * gb + 3_600_000_000, current: .stage, rates: rates, volumeName: nil).text,
                       "About 2 hours of recording left")
    }
}
