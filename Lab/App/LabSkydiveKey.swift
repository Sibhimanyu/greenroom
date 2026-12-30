//
//  LabSkydiveKey.swift
//
//  The Anthropic key for Skydive (R53), in the login Keychain under Skydive's own service. Never written anywhere
//  else and never logged.
//
import Foundation
import Security

struct LabSkydiveKey {
    var service = "com.sibhimanyu.greenroom.lab.skydive"
    private let account = "anthropic"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Whether a key is kept, without reading it.
    var exists: Bool {
        var q = query
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    /// An empty key removes it. False when the Keychain refused.
    @discardableResult
    func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return delete() }
        let value = [kSecValueData as String: Data(trimmed.utf8)]
        let update = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        return SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    func delete() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
