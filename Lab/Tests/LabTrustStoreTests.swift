import CryptoKit
import XCTest

/// R36: the trust store (in memory or in a temporary folder here) and the host's own identity.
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

        XCTAssertEqual(try permissions(dir.appendingPathComponent("lab-host.pass")), 0o600)
        XCTAssertEqual(try permissions(dir.appendingPathComponent("lab-host.p12")), 0o600)
    }

    /// Such a key made `SecPKCS12Import` answer success with no identity, about one first launch or test in 256.
    func testAKeyWithALeadingZeroByteIsNeverUsed() throws {
        var raw = Data(repeating: 7, count: 32)
        let good = try P256.Signing.PrivateKey(rawRepresentation: raw)
        raw[raw.startIndex] = 0
        let short = try P256.Signing.PrivateKey(rawRepresentation: raw)
        var candidates = [short, short, good]
        let used = LabHostIdentity.usableKey { candidates.removeFirst() }
        XCTAssertEqual(used.rawRepresentation, good.rawRepresentation)
        XCTAssertTrue(candidates.isEmpty)
    }

    func testALostPasswordFileFallsBackToTheOldSecret() throws {
        let (dir, defaults, done) = try identityFolder()
        defer { done() }
        let passURL = dir.appendingPathComponent("lab-host.pass")
        let first = try LabHostIdentity.load(directory: dir, secrets: .memory(), defaults: defaults)

        // A Mac from before the file: the password is only in the old store.
        let old = LabHostIdentity.Secrets.memory()
        old.set(LabHostIdentity.passwordKey, try String(contentsOf: passURL, encoding: .utf8))
        try FileManager.default.removeItem(at: passURL)
        let again = try LabHostIdentity.load(directory: dir, secrets: old, defaults: defaults)
        XCTAssertEqual(again.fingerprint, first.fingerprint)
        XCTAssertEqual(try permissions(passURL), 0o600, "the password moved to the file")

        // A wrong file is put right from the old store too.
        try Data("wrong".utf8).write(to: passURL)
        XCTAssertEqual(try LabHostIdentity.load(directory: dir, secrets: old, defaults: defaults).fingerprint, first.fingerprint)
        XCTAssertEqual(try LabHostIdentity.load(directory: dir, secrets: .memory(), defaults: defaults).fingerprint, first.fingerprint)
    }

    func testAnIdentityNoPasswordOpensIsKeptAsideNotOverwritten() throws {
        let (dir, defaults, done) = try identityFolder()
        defer { done() }
        let first = try LabHostIdentity.load(directory: dir, secrets: .memory(), defaults: defaults)
        let kept = try Data(contentsOf: dir.appendingPathComponent("lab-host.p12"))
        try FileManager.default.removeItem(at: dir.appendingPathComponent("lab-host.pass"))

        let fresh = try LabHostIdentity.load(directory: dir, secrets: .memory(), defaults: defaults)
        XCTAssertNotEqual(fresh.fingerprint, first.fingerprint)
        let aside = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("lab-host.p12.broken-") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(try XCTUnwrap(aside.first))), kept)
    }

    // MARK: File store

    func testTheFileStoreRoundTripsAndIsPrivate() throws {
        let (dir, _, done) = try identityFolder()
        defer { done() }
        let store = LabTrustStore(keychain: LabFileKeychain(directory: dir))
        XCTAssertNil(store.agent("a"))
        XCTAssertTrue(store.save(agent("a", name: "Zed")))
        XCTAssertTrue(store.save(agent("b", name: "alpha", seed: 2)))

        let reopened = LabTrustStore(keychain: LabFileKeychain(directory: dir))
        XCTAssertEqual(reopened.all(), [agent("b", name: "alpha", seed: 2), agent("a", name: "Zed")])
        let url = dir.appendingPathComponent(LabFileKeychain.fileName)
        XCTAssertEqual(try permissions(url), 0o600)
        reopened.remove("a")
        XCTAssertNil(store.fingerprint(for: "a"))
        XCTAssertEqual(store.all().map(\.deviceID), ["b"])
        XCTAssertEqual(try permissions(url), 0o600)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [LabFileKeychain.fileName])
    }

    func testItemsInTheOldKeychainMoveIntoTheFile() throws {
        let (dir, _, done) = try identityFolder()
        defer { done() }
        let old = LabMemoryKeychain()
        LabTrustStore(keychain: old).save(agent("a"))
        LabTrustStore(keychain: old).save(agent("b", seed: 2))
        let store = LabTrustStore(keychain: LabFileKeychain(directory: dir, legacy: old))
        store.save(agent("c", seed: 3))
        XCTAssertEqual(Set(store.all().map(\.deviceID)), ["a", "b", "c"], "both places are listed")
        XCTAssertEqual(store.fingerprint(for: "a"), agent("a").fingerprint)

        let fileOnly = LabTrustStore(keychain: LabFileKeychain(directory: dir))
        XCTAssertEqual(fileOnly.fingerprint(for: "a"), agent("a").fingerprint, "a copy is now in the file")
        store.remove("a")
        XCTAssertNil(old.read(account: "a"), "removed from the old store too")
        XCTAssertNil(store.agent("a"))
    }

    func testARemovedDeviceStaysRemovedWhenTheOldItemCannotBeDeleted() throws {
        struct Undeletable: LabKeychain {
            var data: Data
            func read(account: String) -> Data? { data }
            func write(account: String, data: Data) -> Bool { false }
            func delete(account: String) {}
            func accounts() -> [String] { ["a"] }
        }
        let (dir, _, done) = try identityFolder()
        defer { done() }
        let old = Undeletable(data: try JSONEncoder().encode(agent("a")))
        let store = LabTrustStore(keychain: LabFileKeychain(directory: dir, legacy: old))
        XCTAssertNotNil(store.agent("a"))
        store.remove("a")
        XCTAssertNil(store.agent("a"))
        XCTAssertEqual(store.all(), [])
    }

    func testAGarbledTrustFileIsKeptAside() throws {
        let (dir, _, done) = try identityFolder()
        defer { done() }
        try Data("not json".utf8).write(to: dir.appendingPathComponent(LabFileKeychain.fileName))
        let store = LabTrustStore(keychain: LabFileKeychain(directory: dir))
        XCTAssertNil(store.agent("a"))
        XCTAssertTrue(store.save(agent("a")))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains { $0.hasPrefix("lab-trust.json.broken-") })
    }

    private func identityFolder() throws -> (URL, UserDefaults, () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-id-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "lab.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (dir, defaults, { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) })
    }

    private func permissions(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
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
