import XCTest

/// R36: the Keychain-backed trust store (in memory here) and the host's own identity.
final class LabTrustStoreTests: XCTestCase {
    private func agent(_ id: String, name: String = "Lab Mac", seed: UInt8 = 1) -> LabTrustedAgent {
        LabTrustedAgent(deviceID: id, name: name, fingerprint: LabFingerprint.sha256Hex(der: Data([seed])), pairedAt: 100)
    }

    func testSaveReadRemove() {
        let store = LabTrustStore(keychain: LabMemoryKeychain())
        XCTAssertNil(store.fingerprint(for: "a"))
        XCTAssertTrue(store.save(agent("a")))
        XCTAssertEqual(store.fingerprint(for: "a"), agent("a").fingerprint)
        XCTAssertEqual(store.agent("a"), agent("a"))
        store.remove("a")
        XCTAssertNil(store.fingerprint(for: "a"), "removing a device forgets its key: the pin then fails")
    }

    func testPairingAgainReplacesTheFingerprint() {
        let store = LabTrustStore(keychain: LabMemoryKeychain())
        store.save(agent("a", seed: 1))
        store.save(agent("a", seed: 2))
        XCTAssertEqual(store.fingerprint(for: "a"), agent("a", seed: 2).fingerprint)
        XCTAssertEqual(store.all().count, 1)
    }

    func testOnlyAWellFormedFingerprintIsKept() {
        let store = LabTrustStore(keychain: LabMemoryKeychain())
        var bad = agent("a")
        bad.fingerprint = "AB:CD"
        XCTAssertFalse(store.save(bad))
        XCTAssertNil(store.agent("a"))
    }

    func testAllIsSortedByName() {
        let store = LabTrustStore(keychain: LabMemoryKeychain())
        store.save(agent("1", name: "Zed"))
        store.save(agent("2", name: "alpha"))
        XCTAssertEqual(store.all().map(\.name), ["alpha", "Zed"])
    }

    func testTheServiceNameIsLabs() {
        XCTAssertEqual(LabTrustStore.service, "com.sibhimanyu.greenroom.lab.trust")
        XCTAssertTrue(LabTrustStore.service.hasPrefix(LabIdentity.keychainPrefix))
    }

    // MARK: Host identity

    func testTheHostMakesAP256CertificateOnceAndKeepsIt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-id-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "lab.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let secrets = LabHostIdentity.Secrets.memory()

        let first = try LabHostIdentity.load(directory: dir, secrets: secrets, defaults: defaults)
        XCTAssertTrue(LabFingerprint.isValid(first.fingerprint))
        XCTAssertEqual(first.hostID.count, 16)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("lab-host.p12").path))

        let again = try LabHostIdentity.load(directory: dir, secrets: secrets, defaults: defaults)
        XCTAssertEqual(again.fingerprint, first.fingerprint, "the second run reads the kept file")
        XCTAssertEqual(again.hostID, first.hostID)

        // The password is gone (a new Keychain): the old file cannot be opened, so a new identity is made.
        let fresh = try LabHostIdentity.load(directory: dir, secrets: .memory(), defaults: defaults)
        XCTAssertNotEqual(fresh.fingerprint, first.fingerprint)
    }

    func testTheIdentityLivesUnderLabsFolderNotGreenrooms() {
        XCTAssertEqual(LabIdentity.supportDirectory().lastPathComponent, "Greenroom Lab")
    }

    // MARK: FFI

    func testThePairingLibraryIsLinkedAndOnlyTakesSixDigits() {
        XCTAssertNil(LabPairingSession(role: .host, code: "12345"))
        XCTAssertNil(LabPairingSession(role: .host, code: "12345a"))
        let s = LabPairingSession(role: .host, code: "000123")
        XCTAssertEqual(s?.message.count, 33)
        XCTAssertEqual(s?.message.first, 0x41, "the host is side A")
    }
}

final class LabCustomProfileTests: XCTestCase {
    func testTheStartingProfileIsAcceptable() {
        XCTAssertNil(LabCustomProfile.starting.blockReason)
    }

    func testEachLimitIsTheAgents() {
        var p = LabCustomProfile.starting
        p.values.downKbps = 7; XCTAssertNotNil(p.blockReason)
        p.values.downKbps = 0; XCTAssertNil(p.blockReason, "0 is unlimited")
        p.values.downKbps = 1_000_001; XCTAssertNotNil(p.blockReason)
        p = .starting; p.values.upKbps = 5; XCTAssertTrue(p.blockReason?.contains("Upload") == true)
        p = .starting; p.values.delayMs = 10_001; XCTAssertTrue(p.blockReason?.contains("Delay") == true)
        p = .starting; p.values.jitterMs = 5_001; XCTAssertTrue(p.blockReason?.contains("Jitter") == true)
        p = .starting; p.values.lossPercent = 100.5; XCTAssertTrue(p.blockReason?.contains("Loss") == true)
        p = .starting; p.values.lossPercent = .nan; XCTAssertNotNil(p.blockReason)
        p = .starting; p.name = "  "; XCTAssertTrue(p.blockReason?.contains("name") == true)
    }

    func testTheNameIsTrimmedAndCapped() {
        var p = LabCustomProfile.starting
        p.name = "  " + String(repeating: "n", count: 60) + " "
        XCTAssertEqual(p.cleanName.count, 40)
    }

    func testAChoiceKnowsItsTitleValuesAndLogKey() {
        XCTAssertEqual(LabProfileChoice.preset(.slow3G).title, "Slow 3G")
        XCTAssertEqual(LabProfileChoice.preset(.slow3G).eventKey, "slow3G")
        var p = LabCustomProfile.starting; p.name = "Hotel"
        XCTAssertEqual(LabProfileChoice.custom(p).title, "Hotel")
        XCTAssertEqual(LabProfileChoice.custom(p).eventKey, "custom")
        XCTAssertEqual(LabProfileChoice.custom(p).values, p.values)
    }

    func testTheLogNamesACustomProfileAndKeepsTheConfirmedValues() {
        var p = LabCustomProfile.starting; p.name = "Hotel"
        let e = LabEventRules.network(choice: .custom(p), confirmed: p.values, at: 5, device: "d1")
        XCTAssertEqual(e.payload.preset, "custom")
        XCTAssertEqual(e.payload.title, "Hotel")
        XCTAssertEqual(e.payload.values, p.values)
        let preset = LabEventRules.network(preset: .slow3G, confirmed: nil, at: 5, device: "d1")
        XCTAssertEqual(preset.payload.preset, "slow3G")
        XCTAssertNil(preset.payload.title)
    }

    func testFractionsOfAPercentSurviveTheLog() throws {
        let e = LabEventRules.network(preset: .slow3G, confirmed: LabNetworkPreset.slow3G.values, at: 0, device: "d")
        let back = try JSONDecoder().decode(LabEvent.self, from: try XCTUnwrap(LabEventRules.jsonLine(e)))
        XCTAssertEqual(back.payload.values?.lossPercent, 0.5)
    }

    func testOldLogsWithWholeNumberLossStillRead() throws {
        let json = #"{"downKbps":400,"upKbps":400,"delayMs":400,"jitterMs":100,"lossPercent":1}"#
        XCTAssertEqual(try JSONDecoder().decode(NetworkProfileValues.self, from: Data(json.utf8)).lossPercent, 1)
    }
}
