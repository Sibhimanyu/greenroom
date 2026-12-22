//
//  SecretStore.swift (shim)
//
//  The real SecretStore lives in App/Zoom/ (Greenroom's Zoom and YouTube
//  secrets, service com.sibhimanyu.greenroom.secrets), and Lab must not
//  compile App/Zoom. The only shared file that needs it is WifiCamIdentity,
//  which stores a certificate password. This shim has the same three-call
//  shape but keeps its one JSON item under Lab's own Keychain service, so
//  Lab never reads or writes Greenroom's secrets.
//
//  Lab itself now keeps the host certificate's password in a file
//  (`LabHostIdentity`); this item is only read, for Macs that saved it here
//  first, and the read never shows a Keychain dialog.
//
import Foundation
import Security

enum SecretStore {
    static let service = "com.sibhimanyu.greenroom.lab.secrets"
    static let account = "secrets"
    private static let lock = NSLock()

    static func get(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return read()[key]
    }

    static func set(_ value: String, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        var all = read()
        all[key] = value
        write(all)
    }

    static func remove(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        var all = read()
        all.removeValue(forKey: key)
        write(all)
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func read() -> [String: String] {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard LabKeychainQuiet.run({ SecItemCopyMatching(q as CFDictionary, &out) }) == errSecSuccess, let data = out as? Data,
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return dict
    }

    private static func write(_ all: [String: String]) {
        guard let data = try? JSONEncoder().encode(all) else { return }
        let update: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
