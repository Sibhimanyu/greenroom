import XCTest

final class NetworkProfileRulesTests: XCTestCase {
    func testFourPresetsInOrder() {
        XCTAssertEqual(LabNetworkPreset.allCases.map(\.title), ["Good Wi-Fi", "Slow 3G", "Patchy Wi-Fi", "Offline"])
        XCTAssertEqual(LabNetworkPreset.default, .goodWifi)
    }

    func testOnlyOfflineIsOffline() {
        XCTAssertEqual(LabNetworkPreset.allCases.filter { $0.values.isOffline }, [.offline])
    }

    func testWorseNetworksAreWorse() {
        let good = LabNetworkPreset.goodWifi.values, patchy = LabNetworkPreset.patchyWifi.values, slow = LabNetworkPreset.slow3G.values
        XCTAssertGreaterThan(good.downKbps, patchy.downKbps)
        XCTAssertGreaterThan(patchy.downKbps, slow.downKbps)
        XCTAssertLessThan(good.lossPercent, patchy.lossPercent)
    }

    func testSummaries() {
        XCTAssertEqual(LabNetworkPreset.slow3G.summary, "0.4 Mbps down \u{00B7} 400 ms \u{00B7} 0.5% loss")
        XCTAssertEqual(LabNetworkPreset.goodWifi.summary, "30 Mbps down \u{00B7} 10 ms \u{00B7} 0% loss")
        XCTAssertEqual(LabNetworkPreset.offline.summary, "No network")
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode([LabNetworkPreset.patchyWifi])
        XCTAssertEqual(try JSONDecoder().decode([LabNetworkPreset].self, from: data), [.patchyWifi])
    }
}
