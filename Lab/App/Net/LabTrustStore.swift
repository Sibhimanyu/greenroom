//
//  LabTrustStore.swift
//
//  The agents this Mac trusts: for each paired device its certificate fingerprint, kept in `lab-trust.json` (0600) in
//  Lab's own support folder (R4, R36): one entry per device, device id to JSON. Pinning compares the fingerprint a TLS
//  handshake showed with the one stored here; removing a device forgets it, and a connection to that device then fails
//  the pin.
//
//  It is a file, not the login Keychain, because a legacy Keychain item's access list is tied to the exact app build, so
//  a rebuilt or updated app could not read what it had saved. Items saved there earlier are still read (never with a
//  prompt) and copied into the file.
//
import Foundation
import os
import Security

struct LabTrustedAgent: Codable, Equatable {
    var deviceID: String
    var name: String
    /// SHA-256 of the agent's DER certificate, lowercase hex.
    var fingerprint: String
    /// Seconds since 1970.
    var pairedAt: Double
}

/// What the trust store needs from a key-value store (the file, the old Keychain, or memory in tests).
protocol LabKeychain {
    func read(account: String) -> Data?
    @discardableResult func write(account: String, data: Data) -> Bool
    func delete(account: String)
    func accounts() -> [String]
}

/// Runs old-Keychain work with its dialogs off: an item this build may not read fails instead of asking for a password.
/// The switch is process-wide, so calls take turns.
enum LabKeychainQuiet {
    private static let lock = NSLock()
    static func run<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        var was: DarwinBoolean = true
        SecKeychainGetUserInteractionAllowed(&was)
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(was.boolValue) }
        return body()
    }
}

/// Files only this user can read, replaced in one step.
enum LabPrivateFile {
    static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temp) }
        // Made 0600 before it holds anything, then renamed over the old file.
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(temp.path, url.path) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    /// Renames a file Lab cannot use to `<name>.broken-<seconds>`, so it is kept and not written over.
    @discardableResult
    static func setAside(_ url: URL) throws -> URL {
        let aside = url.appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970))")
        try FileManager.default.moveItem(at: url, to: aside)
        return aside
    }
}

/// The store in Lab's folder: one JSON file, account to base64 data. An empty value marks a removed account, so an old
/// Keychain item that could not be deleted never brings it back.
struct LabFileKeychain: LabKeychain {
    static let fileName = "lab-trust.json"
    private static let lock = NSLock()
    private static let log = Logger(subsystem: LabIdentity.bundleID, category: "trust")

    var url: URL
    /// Where items were kept before the file, read when the file has no entry.
    var legacy: LabKeychain?

    init(directory: URL = LabIdentity.supportDirectory(), legacy: LabKeychain? = nil) {
        url = directory.appendingPathComponent(Self.fileName)
        self.legacy = legacy
    }

    /// The file's entries; empty when there is no file yet, nil when it is there but cannot be read.
    private func load() -> [String: Data]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let items = try? JSONDecoder().decode([String: Data].self, from: data) { return items }
        guard let aside = try? LabPrivateFile.setAside(url) else { return nil }
        Self.log.error("The trust file could not be read as JSON; kept as \(aside.lastPathComponent, privacy: .public)")
        return [:]
    }

    @discardableResult
    private func store(_ account: String, _ data: Data, into items: [String: Data]) -> Bool {
        var items = items
        items[account] = data
        do {
            try LabPrivateFile.write(try JSONEncoder().encode(items), to: url)
            return true
        } catch {
            Self.log.error("Writing the trust file failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func read(account: String) -> Data? {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let items = load()
        if let data = items?[account] { return data.isEmpty ? nil : data }
        guard let old = legacy?.read(account: account) else { return nil }
        if let items { store(account, old, into: items) }
        return old
    }

    @discardableResult
    func write(account: String, data: Data) -> Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard let items = load() else { return false }
        return store(account, data, into: items)
    }

    func delete(account: String) {
        Self.lock.lock(); defer { Self.lock.unlock() }
        if let items = load() { store(account, Data(), into: items) }
        legacy?.delete(account: account)
    }

    func accounts() -> [String] {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let items = load() ?? [:]
        var all = Set(legacy?.accounts() ?? [])
        for (account, data) in items {
            if data.isEmpty { all.remove(account) } else { all.insert(account) }
        }
        return Array(all)
    }
}

/// The login Keychain, where trust was kept before `LabFileKeychain`. Never shows a dialog.
struct LabSystemKeychain: LabKeychain {
    var service: String

    private func query(_ account: String? = nil) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if let account { q[kSecAttrAccount as String] = account }
        return q
    }

    func read(account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        return LabKeychainQuiet.run { SecItemCopyMatching(q as CFDictionary, &out) } == errSecSuccess ? out as? Data : nil
    }

    @discardableResult
    func write(account: String, data: Data) -> Bool {
        let update: [String: Any] = [kSecValueData as String: data]
        let st = SecItemUpdate(query(account) as CFDictionary, update as CFDictionary)
        if st == errSecSuccess { return true }
        guard st == errSecItemNotFound else { return false }
        var add = query(account)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    func delete(account: String) { _ = LabKeychainQuiet.run { SecItemDelete(query(account) as CFDictionary) } }

    func accounts() -> [String] {
        var q = query()
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        guard LabKeychainQuiet.run({ SecItemCopyMatching(q as CFDictionary, &out) }) == errSecSuccess, let items = out as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }
}

final class LabMemoryKeychain: LabKeychain {
    private var items: [String: Data] = [:]
    private let lock = NSLock()
    func read(account: String) -> Data? { lock.lock(); defer { lock.unlock() }; return items[account] }
    @discardableResult func write(account: String, data: Data) -> Bool { lock.lock(); items[account] = data; lock.unlock(); return true }
    func delete(account: String) { lock.lock(); items[account] = nil; lock.unlock() }
    func accounts() -> [String] { lock.lock(); defer { lock.unlock() }; return Array(items.keys) }
}

struct LabTrustStore {
    static let service = LabIdentity.keychainPrefix + ".trust"

    var keychain: LabKeychain

    init(keychain: LabKeychain = LabFileKeychain(legacy: LabSystemKeychain(service: LabTrustStore.service))) { self.keychain = keychain }

    func agent(_ deviceID: String) -> LabTrustedAgent? {
        keychain.read(account: deviceID).flatMap { try? JSONDecoder().decode(LabTrustedAgent.self, from: $0) }
    }

    /// The fingerprint to pin for a device, nil when it is not trusted.
    func fingerprint(for deviceID: String) -> String? { agent(deviceID)?.fingerprint }

    func all() -> [LabTrustedAgent] { keychain.accounts().compactMap(agent).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }

    /// Pairing the same device again replaces its fingerprint.
    @discardableResult
    func save(_ agent: LabTrustedAgent) -> Bool {
        guard LabFingerprint.isValid(agent.fingerprint), let data = try? JSONEncoder().encode(agent) else { return false }
        return keychain.write(account: agent.deviceID, data: data)
    }

    func remove(_ deviceID: String) { keychain.delete(account: deviceID) }
}
