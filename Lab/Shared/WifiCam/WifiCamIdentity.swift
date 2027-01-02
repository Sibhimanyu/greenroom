//
//  WifiCamIdentity.swift
//  Greenroom
//
//  Phone over wifi (R39.9): the HTTPS side needs a certificate. Greenroom makes a self-signed one the first time
//  it is needed, with the Mac's own /usr/bin/openssl (LibreSSL ships with macOS, so no new dependency), packs it
//  as a .p12 in Application Support/Greenroom Lab/ and keeps the random .p12 password in the Keychain through
//  `SecretStore`. The phone's browser warns once ("not private"); the QR page tells the person how to go on.
//  Later runs just import the kept file. The identity is imported to memory only, so nothing lands in the
//  person's keychain list.
//

import Foundation
import Network
import Security

enum WifiCamIdentity {
    private static let passwordKey = "wifiCameraIdentityPassword"
    private static let lock = NSLock()
    /// The addresses the kept certificate names (a short list, oldest first, comma-joined). A phone that has accepted the
    /// warning at one of them keeps working when the Mac comes back to it, so a certificate is only made for an address it has
    /// never named. (`ipKey` is the single address an older build noted.)
    private static let ipsKey = "wifiCameraIdentityIPs"
    private static let ipKey = "wifiCameraIdentityIP"

    private static func keptAddresses() -> [String] {
        let d = UserDefaults.standard
        if let list = d.string(forKey: ipsKey) { return list.split(separator: ",").map(String.init) }
        if let one = d.string(forKey: ipKey) { return [one] }
        return []
    }

    private static func keep(_ list: [String]) { UserDefaults.standard.set(list.joined(separator: ","), forKey: ipsKey) }

    /// The kept certificate does not name `lanIP` (so a new one is made on the next `load`).
    static func isStale(for lanIP: String?) -> Bool {
        WifiCamWire.needsNewCertificate(kept: keptAddresses(), now: lanIP)
    }

    enum Failure: Error, CustomStringConvertible {
        case openssl(String), importFailed(OSStatus), noIdentity
        var description: String {
            switch self {
            case .openssl(let s): return "openssl failed: \(s)"
            case .importFailed(let st): return "importing the certificate failed (\(st))"
            case .noIdentity: return "the certificate file held no identity"
            }
        }
    }

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Greenroom Lab", isDirectory: true)
    }
    private static var p12URL: URL { folder.appendingPathComponent("wifi-camera.p12") }

    /// The identity for the HTTPS listener. Blocking (the first call runs openssl): call it off the main thread.
    /// `lanIP` joins the addresses the certificate names when a new one is made.
    static func load(lanIP: String?) throws -> sec_identity_t {
        lock.lock(); defer { lock.unlock() }
        if !isStale(for: lanIP), let password = SecretStore.get(passwordKey), let data = try? Data(contentsOf: p12URL),
           let identity = try? importIdentity(data, password: password) {
            if keptAddresses().isEmpty, let lanIP, WifiCamWire.isUsableIPv4(lanIP) { keep([lanIP]) }
            return identity
        }
        let password = WifiCamWire.makeToken()
        let addresses = WifiCamWire.certificateAddresses(kept: keptAddresses(), now: lanIP)
        let data = try makeP12(password: password, addresses: addresses)
        let identity = try importIdentity(data, password: password)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: p12URL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p12URL.path)
        SecretStore.set(password, forKey: passwordKey)
        keep(addresses)
        return identity
    }

    private static func importIdentity(_ data: Data, password: String) throws -> sec_identity_t {
        var items: CFArray?
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        if #available(macOS 15.0, *) {
            options[kSecImportToMemoryOnly as String] = true
        } else {
            // macOS 14 cannot import to memory: use a keychain of our own (same random password) so the person's
            // login keychain is left alone.
            options[kSecImportExportKeychain as String] = try privateKeychain(password: password)
        }
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess else { throw Failure.importFailed(status) }
        guard let first = (items as? [[String: Any]])?.first, let raw = first[kSecImportItemIdentity as String],
              let identity = sec_identity_create(raw as! SecIdentity) else { throw Failure.noIdentity }
        return identity
    }

    @available(macOS, deprecated: 10.10, message: "Only used before macOS 15")
    private static func privateKeychain(password: String) throws -> SecKeychain {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("wifi-camera.keychain").path
        var kc: SecKeychain?
        var st = SecKeychainOpen(path, &kc)
        if st != errSecSuccess || kc == nil || !FileManager.default.fileExists(atPath: path) {
            st = SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &kc)
        }
        guard st == errSecSuccess, let kc else { throw Failure.importFailed(st) }
        SecKeychainUnlock(kc, UInt32(password.utf8.count), password, true)
        return kc
    }

    private static func makeP12(password: String, addresses: [String]) throws -> Data {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("greenroom-cert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var alt = "DNS.1 = localhost\nDNS.2 = greenroom.local\nIP.1 = 127.0.0.1\n"
        for (i, address) in addresses.enumerated() { alt += "IP.\(i + 2) = \(address)\n" }
        let conf = """
        [req]
        distinguished_name = dn
        x509_extensions = v3
        prompt = no
        [dn]
        CN = Greenroom on this Mac
        [v3]
        basicConstraints = critical,CA:FALSE
        keyUsage = critical,digitalSignature,keyEncipherment
        extendedKeyUsage = serverAuth
        subjectAltName = @alt
        [alt]
        \(alt)
        """
        let confURL = dir.appendingPathComponent("req.cnf")
        try conf.write(to: confURL, atomically: true, encoding: .utf8)
        let key = dir.appendingPathComponent("key.pem"), cert = dir.appendingPathComponent("cert.pem")
        let out = dir.appendingPathComponent("id.p12")
        try run(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "3650", "-config", confURL.path,
                 "-keyout", key.path, "-out", cert.path], env: [:])
        try run(["pkcs12", "-export", "-inkey", key.path, "-in", cert.path, "-out", out.path,
                 "-name", "Greenroom on this Mac", "-passout", "env:GREENROOM_P12_PASS"], env: ["GREENROOM_P12_PASS": password])
        return try Data(contentsOf: out)
    }

    private static func run(_ args: [String], env: [String: String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure.openssl(String(text.suffix(300))) }
    }
}
