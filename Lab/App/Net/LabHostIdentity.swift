//
//  LabHostIdentity.swift
//
//  Who the control room is on the lab network: a self-signed P-256 certificate and its key, made once, kept in Lab's own
//  Application Support folder as `lab-host.p12`, its random password beside it in `lab-host.pass` (0600). The password
//  used to sit in Lab's Keychain item (`SecretStore` shim, service com.sibhimanyu.greenroom.lab.secrets), which a rebuilt
//  app may not be able to read; it is still read from there when the file is missing or wrong, then copied to the file.
//  A new identity is made only when there is no .p12; one that no password opens is renamed to
//  `lab-host.p12.broken-<seconds>` first. Agents pin the SHA-256 fingerprint; the host pins theirs (`LabTrustStore`).
//
//  The key is made with CryptoKit (`usableKey`), the certificate and the .p12 with openssl.
//
//  Source: the make-and-import pattern is App/WifiCam/WifiCamIdentity.swift (the Mac's own /usr/bin/openssl, a .p12, imported
//  to memory only so nothing lands in the person's keychain list). That file hardcodes Greenroom's folder
//  (~/Library/Application Support/Greenroom) and an RSA key for a browser, so it is not called: this is the same pattern with
//  Lab's folder, an EC P-256 key (what the agent's rustls verifies and the protocol tests) and client plus server use.
//
import CryptoKit
import Foundation
import Network
import os
import Security

final class LabHostIdentity {
    let identity: sec_identity_t
    /// SHA-256 of the DER certificate, lowercase hex.
    let fingerprint: String
    /// An opaque, stable id the agents show in `grlab status` (`open.host_id`).
    let hostID: String

    enum Failure: Error, CustomStringConvertible {
        case openssl(String), importFailed(OSStatus), noIdentity, noCertificate
        var description: String {
            switch self {
            case .openssl(let s): return "openssl failed: \(s)"
            case .importFailed(let st): return "importing the certificate failed (\(st))"
            case .noIdentity: return "the certificate file held no identity"
            case .noCertificate: return "the identity had no certificate"
            }
        }
    }

    /// Where the password of the .p12 was kept before `lab-host.pass`. The app reads Lab's Keychain item; tests pass memory.
    struct Secrets {
        var get: (String) -> String?
        var set: (String, String) -> Void
        static let keychain = Secrets(get: { SecretStore.get($0) }, set: { SecretStore.set($1, forKey: $0) })
        static func memory() -> Secrets {
            var box: [String: String] = [:]
            let lock = NSLock()
            return Secrets(get: { lock.lock(); defer { lock.unlock() }; return box[$0] },
                           set: { lock.lock(); box[$0] = $1; lock.unlock() })
        }
    }

    static let passwordKey = "labHostIdentityPassword"
    private static let log = Logger(subsystem: LabIdentity.bundleID, category: "identity")
    private static let lock = NSLock()
    private static var shared: LabHostIdentity?

    private init(identity: sec_identity_t, fingerprint: String, hostID: String) {
        self.identity = identity; self.fingerprint = fingerprint; self.hostID = hostID
    }

    /// The app's identity. Blocking the first time (it runs openssl): call it off the main thread.
    static func loadShared() throws -> LabHostIdentity {
        lock.lock(); defer { lock.unlock() }
        if let shared { return shared }
        let made = try load(directory: LabIdentity.supportDirectory(), secrets: .keychain, defaults: .standard)
        shared = made
        return made
    }

    /// Loads the kept identity from `directory`, making it the first time.
    static func load(directory: URL, secrets: Secrets, defaults: UserDefaults) throws -> LabHostIdentity {
        let p12URL = directory.appendingPathComponent("lab-host.p12")
        let passURL = directory.appendingPathComponent("lab-host.pass")
        let identity: SecIdentity
        if let kept = open(p12URL, passURL: passURL, secrets: secrets, directory: directory) {
            identity = kept
        } else {
            if FileManager.default.fileExists(atPath: p12URL.path) {
                // Throws if it cannot be renamed: better no identity than writing over the old one.
                let aside = try LabPrivateFile.setAside(p12URL)
                log.error("No password opens the host certificate; kept as \(aside.lastPathComponent, privacy: .public) and making a new one. Devices must be paired again.")
            }
            let password = WifiCamWire.makeToken()
            let data = try makeP12(password: password)
            identity = try importIdentity(data, password: password, directory: directory)
            // Password first: a stop between the two writes leaves no .p12, so the next run simply makes both again.
            try LabPrivateFile.write(Data(password.utf8), to: passURL)
            try LabPrivateFile.write(data, to: p12URL)
        }
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert else { throw Failure.noCertificate }
        let fingerprint = LabFingerprint.sha256Hex(der: SecCertificateCopyData(cert) as Data)
        guard let secIdentity = sec_identity_create(identity) else { throw Failure.noIdentity }
        return LabHostIdentity(identity: secIdentity, fingerprint: fingerprint, hostID: hostID(defaults))
    }

    /// The kept identity, opened with the password from the file, else the old Keychain's (which is then filed).
    private static func open(_ p12URL: URL, passURL: URL, secrets: Secrets, directory: URL) -> SecIdentity? {
        guard let data = try? Data(contentsOf: p12URL) else { return nil }
        if let filed = try? String(contentsOf: passURL, encoding: .utf8),
           let identity = try? importIdentity(data, password: filed.trimmingCharacters(in: .whitespacesAndNewlines), directory: directory) {
            return identity
        }
        guard let old = secrets.get(passwordKey),
              let identity = try? importIdentity(data, password: old, directory: directory) else { return nil }
        do { try LabPrivateFile.write(Data(old.utf8), to: passURL) }
        catch { log.error("Writing the certificate password file failed: \(error.localizedDescription, privacy: .public)") }
        return identity
    }

    private static func hostID(_ defaults: UserDefaults) -> String {
        let key = "labHostID"
        if let id = defaults.string(forKey: key), id.count == 16 { return id }
        let id = (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        defaults.set(id, forKey: key)
        return id
    }

    /// The name the host gives agents: this Mac's name.
    static var hostName: String { (Host.current().localizedName ?? "Control room").prefix(60).description }

    private static func importIdentity(_ data: Data, password: String, directory: URL) throws -> SecIdentity {
        var items: CFArray?
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        if #available(macOS 15.0, *) {
            options[kSecImportToMemoryOnly as String] = true
        } else {
            // macOS 14 cannot import to memory: a keychain of Lab's own (same random password) keeps the person's login keychain clean.
            options[kSecImportExportKeychain as String] = try privateKeychain(password: password, directory: directory)
        }
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess else { throw Failure.importFailed(status) }
        guard let first = (items as? [[String: Any]])?.first, let raw = first[kSecImportItemIdentity as String] else { throw Failure.noIdentity }
        return raw as! SecIdentity
    }

    @available(macOS, deprecated: 10.10, message: "Only used before macOS 15")
    private static func privateKeychain(password: String, directory: URL) throws -> SecKeychain {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("lab-host.keychain").path
        var kc: SecKeychain?
        var st = SecKeychainOpen(path, &kc)
        if st != errSecSuccess || kc == nil || !FileManager.default.fileExists(atPath: path) {
            st = SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &kc)
        }
        guard st == errSecSuccess, let kc else { throw Failure.importFailed(st) }
        if SecKeychainUnlock(kc, UInt32(password.utf8.count), password, true) != errSecSuccess {
            // Made for another password. It only holds what is imported from the .p12, so it is made again.
            var fresh: SecKeychain?
            SecKeychainDelete(kc)
            st = SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &fresh)
            guard st == errSecSuccess, let fresh else { throw Failure.importFailed(st) }
            return fresh
        }
        return kc
    }

    /// A key `SecPKCS12Import` can use. One whose 32-byte scalar starts with a zero (1 in 256) is written by the
    /// system openssl as 31 bytes, and the import then succeeds with no identity in it. So such a key is never used.
    static func usableKey(_ candidate: () -> P256.Signing.PrivateKey = { P256.Signing.PrivateKey() }) -> P256.Signing.PrivateKey {
        var key = candidate()
        while key.rawRepresentation.first == 0 { key = candidate() }
        return key
    }

    private static func makeP12(password: String) throws -> Data {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("greenroom-lab-cert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let conf = """
        [req]
        distinguished_name = dn
        x509_extensions = v3
        prompt = no
        [dn]
        CN = Greenroom Lab control room
        [v3]
        basicConstraints = critical,CA:FALSE
        keyUsage = critical,digitalSignature
        extendedKeyUsage = clientAuth,serverAuth
        """
        let confURL = dir.appendingPathComponent("req.cnf")
        try conf.write(to: confURL, atomically: true, encoding: .utf8)
        let key = dir.appendingPathComponent("key.pem"), cert = dir.appendingPathComponent("cert.pem"), out = dir.appendingPathComponent("id.p12")
        try LabPrivateFile.write(Data(usableKey().pemRepresentation.utf8), to: key)
        try run(["req", "-x509", "-new", "-key", key.path, "-sha256", "-days", "3650", "-config", confURL.path, "-out", cert.path], env: [:])
        try run(["pkcs12", "-export", "-inkey", key.path, "-in", cert.path, "-out", out.path, "-name", "Greenroom Lab control room",
                 "-passout", "env:GREENROOM_LAB_P12_PASS"], env: ["GREENROOM_LAB_P12_PASS": password])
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
