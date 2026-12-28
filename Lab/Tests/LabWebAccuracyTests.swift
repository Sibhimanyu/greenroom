//
//  LabWebAccuracyTests.swift
//
//  The website analysis against made-up studies with known truth. Each test prints its errors and holds them to a floor.
//  `TEST_RUNNER_LAB_WEB_SEEDS=first-count` runs other seeds.
//
import XCTest

final class LabWebAccuracyTests: XCTestCase {
    private func seeds(_ normal: ClosedRange<UInt64>) -> ClosedRange<UInt64> {
        guard let text = ProcessInfo.processInfo.environment["LAB_WEB_SEEDS"] else { return normal }
        let parts = text.split(separator: "-").compactMap { UInt64($0) }
        return parts.count == 2 ? parts[0]...(parts[0] + parts[1] - 1) : normal
    }

    private func score(_ noise: LabWebNoise, _ normal: ClosedRange<UInt64>, _ name: String) -> LabWebScore {
        var score = LabWebScore()
        for seed in seeds(normal) {
            let study = LabWebSynthTester.study(seed: seed, testers: 5, noise: noise)
            score.add(study.takes, study.truth)
        }
        print("LABWEB \(name)\n" + score.description.split(separator: "\n").map { "LABWEB   \($0)" }.joined(separator: "\n"))
        return score
    }

    func testCleanStudies() {
        let s = score(.none, 1...12, "clean")
        XCTAssertEqual(s.pairsRight, s.pairs)
        XCTAssertLessThan(s.dwellError / max(1, s.dwellTruth), 0.02)
        XCTAssertEqual(s.exitsRight, s.exitsTruth)
        XCTAssertEqual(s.exitsExtra, 0)
        XCTAssertEqual(s.clicksFound, s.clicksTruth)
        XCTAssertEqual(s.fieldsRight, s.fields)
    }

    func testNoisyStudies() {
        let s = score(.real, 101...112, "noisy")
        XCTAssertGreaterThan(Double(s.pairsRight) / Double(s.pairs), 0.98)
        XCTAssertLessThan(s.dwellError / max(1, s.dwellTruth), 0.04)
        XCTAssertGreaterThan(Double(s.exitsRight) / Double(s.exitsTruth), 0.95)
        XCTAssertEqual(s.clicksFound, s.clicksTruth)
    }
}
