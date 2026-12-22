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
