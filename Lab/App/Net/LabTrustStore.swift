//
//  LabTrustStore.swift
//
//  The agents this Mac trusts: for each paired device its certificate fingerprint, kept in the Keychain under Lab's own
//  service name (R4, R36). One generic-password item per device, account = device id, value = JSON. Pinning compares the
//  fingerprint a TLS handshake showed with the one stored here; removing a device forgets it, and a connection to that
//  device then fails the pin.
//
import Foundation
import Security

struct LabTrustedAgent: Codable, Equatable {
    var deviceID: String
    var name: String
    /// SHA-256 of the agent's DER certificate, lowercase hex.
    var fingerprint: String
    /// Seconds since 1970.
    var pairedAt: Double
}

/// The slice of the Keychain the trust store needs, so tests can use memory.
protocol LabKeychain {
    func read(account: String) -> Data?
    @discardableResult func write(account: String, data: Data) -> Bool
    func delete(account: String)
    func accounts() -> [String]
}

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
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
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

    func delete(account: String) { SecItemDelete(query(account) as CFDictionary) }

    func accounts() -> [String] {
        var q = query()
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let items = out as? [[String: Any]] else { return [] }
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

    init(keychain: LabKeychain = LabSystemKeychain(service: LabTrustStore.service)) { self.keychain = keychain }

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
