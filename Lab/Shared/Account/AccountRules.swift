//
//  AccountRules.swift
//
//  Lab's copy of App/Account/AccountRules.swift, cut to the device link, who is signed in and whose upload it is. Cut:
//  the session library. Foundation only.
//
import Foundation

enum AccountRules {
    /// The Keychain key (Lab's own item, `SecretStore` shim) holding this Mac's device token for Lab.
    static func tokenKey(origin: String) -> String { key("greenroomLabDeviceToken", origin: origin) }

    /// Test builds talk to another service, which refuses the real one's token, and a refused token is deleted: each
    /// keeps its own. The real service keeps the plain key.
    static func key(_ base: String, origin: String) -> String {
        origin == LabService.developmentOrigin ? base + ".development" : base
    }

    // MARK: The device link

    struct LinkStart: Equatable {
        var deviceCode: String
        var userCode: String
        /// "/app/link?d=<deviceCode>", relative to the service.
        var path: String
        var expiresIn: Int
        var interval: Int
    }

    static func decodeLinkStart(_ data: Data) -> LinkStart? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let dc = o["deviceCode"] as? String, isDeviceCode(dc),
              let path = o["path"] as? String ?? o["url"] as? String, path.hasPrefix("/app/link?d=") else { return nil }
        return LinkStart(deviceCode: dc, userCode: o["userCode"] as? String ?? "", path: path,
                         expiresIn: o["expiresIn"] as? Int ?? 600, interval: max(1, o["interval"] as? Int ?? 3))
    }

    static func isDeviceCode(_ s: String) -> Bool {
        s.count == 40 && s.allSatisfy { $0.isHexDigit && ($0.isNumber || $0.isLowercase) }
    }

    static func isToken(_ s: String) -> Bool {
        s.count == 64 && s.allSatisfy { $0.isHexDigit && ($0.isNumber || $0.isLowercase) }
    }

    enum Poll: Equatable { case pending, approved(token: String), expired, slowDown, failed }

    /// One answer of `GET /api/account/link/<code>`. A network or server hiccup is `.failed` (try again), never "expired".
    static func decodePoll(_ data: Data, status: Int) -> Poll {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        switch status {
        case 200:
            if o?["state"] as? String == "approved", let t = o?["token"] as? String, isToken(t) { return .approved(token: t) }
            return o?["state"] as? String == "pending" ? .pending : .failed
        case 404: return .expired
        case 429: return .slowDown
        default: return .failed
        }
    }

    /// Seconds to wait before the next poll: the service's interval, longer after "slow down".
    static func pollDelay(interval: Int, slowDowns: Int) -> TimeInterval {
        TimeInterval(max(1, interval) + 2 * min(slowDowns, 5))
    }

    /// The link page address to open in the browser.
    static func linkPage(origin: String, path: String) -> URL? { URL(string: origin + path) }

    // MARK: Who is signed in

    struct Profile: Equatable {
        var name: String
        var email: String
        /// The server's `userId` (/api/account/me); nil until it has said.
        var userId: String? = nil
        var initials: String {
            let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
            return String(letters).uppercased()
        }
    }
    /// What `AccountStore` calls the person until the service has said who they are.
    static let unknownName = "Signed in"
    enum Me: Equatable { case signedIn(Profile), signedOut, unknown }

    /// `GET /api/account/me` with the token: signed out means the token was revoked, anything unreadable is unknown (keep the token).
    static func decodeMe(_ data: Data, status: Int) -> Me {
        guard status == 200, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .unknown }
        guard o["signedIn"] as? Bool == true else { return .signedOut }
        let email = o["email"] as? String ?? ""
        let name = (o["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? email
        return .signedIn(Profile(name: name, email: email, userId: (o["userId"] as? String).flatMap { $0.isEmpty ? nil : $0 }))
    }

    // MARK: Whose upload it is

    /// The account that signed in last. `email` is only for the waiting line.
    struct Owner: Codable, Equatable { var id: String; var email: String }

    static func waitingLine(_ email: String?) -> String {
        "Waiting for \(email.flatMap { $0.isEmpty ? nil : $0 } ?? "its owner") to sign in"
    }

    // MARK: Keeping the sign-in

    static let notSavedLine = "Your Mac couldn\u{2019}t save the sign-in. Try again."

    /// Keeps an approved token. When the Keychain refuses, the fresh token is revoked so nothing is left linked. False: not signed in.
    static func keepToken(_ token: String, save: (String) -> Bool, revoke: (String) async -> Void) async -> Bool {
        if save(token) { return true }
        await revoke(token)
        return false
    }

    /// What this Mac's Lab calls itself on the link page and in the account's list of devices.
    static func deviceName(_ localized: String?) -> String {
        let n = (localized ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return String((n.isEmpty ? "A Mac" : n).prefix(42)) + " \u{B7} Greenroom Lab"
    }
}
