//
//  ZohoRules.swift
//  Greenroom
//
//  Pure decisions for signing in with Zoho (docs/specs/workdrive-sharing.md W1 to W6): data-centre hosts, the PKCE pair,
//  the sign-in address, what the callback and the token answers mean, and when to refresh. Foundation and CryptoKit
//  only, so the test target compiles it (Tests/ZohoRulesTests.swift).
//
import CryptoKit
import Foundation

// MARK: - Data centres

/// One Zoho data centre. The sign-in answer says which one the person's account lives in (`accounts-server`,
/// `location`, `api_domain`); nothing is hardcoded to India.
enum ZohoRegion: String, CaseIterable, Codable {
    case us, eu, `in`, au, jp, ca, cn, sa, ae

    /// Domain suffixes Zoho uses for this centre (accounts and APIs).
    private var suffixes: [String] {
        switch self {
        case .us: return ["zoho.com", "zohoapis.com"]
        case .eu: return ["zoho.eu", "zohoapis.eu"]
        case .in: return ["zoho.in", "zohoapis.in"]
        case .au: return ["zoho.com.au", "zohoapis.com.au"]
        case .jp: return ["zoho.jp", "zohoapis.jp"]
        case .ca: return ["zohocloud.ca", "zohoapis.ca"]
        case .cn: return ["zoho.com.cn", "zohoapis.com.cn"]
        case .sa: return ["zoho.sa", "zohoapis.sa"]
        case .ae: return ["zoho.ae", "zohoapis.ae"]
        }
    }

    init?(host: String) {
        let h = host.lowercased()
        for region in Self.allCases where region.suffixes.contains(where: { h == $0 || h.hasSuffix("." + $0) }) {
            self = region
            return
        }
        return nil
    }

    init?(url: URL) {
        guard let host = url.host else { return nil }
        self.init(host: host)
    }

    /// The `location` value Zoho adds to the sign-in callback ("in", "us", "eu"...).
    init?(location: String) {
        self.init(rawValue: location.lowercased())
    }

    var accounts: URL {
        switch self {
        case .us: return URL(string: "https://accounts.zoho.com")!
        case .eu: return URL(string: "https://accounts.zoho.eu")!
        case .in: return URL(string: "https://accounts.zoho.in")!
        case .au: return URL(string: "https://accounts.zoho.com.au")!
        case .jp: return URL(string: "https://accounts.zoho.jp")!
        case .ca: return URL(string: "https://accounts.zohocloud.ca")!
        case .cn: return URL(string: "https://accounts.zoho.com.cn")!
        case .sa: return URL(string: "https://accounts.zoho.sa")!
        case .ae: return URL(string: "https://accounts.zoho.ae")!
        }
    }

    var api: URL {
        switch self {
        case .us: return URL(string: "https://www.zohoapis.com")!
        case .eu: return URL(string: "https://www.zohoapis.eu")!
        case .in: return URL(string: "https://www.zohoapis.in")!
        case .au: return URL(string: "https://www.zohoapis.com.au")!
        case .jp: return URL(string: "https://www.zohoapis.jp")!
        case .ca: return URL(string: "https://www.zohoapis.ca")!
        case .cn: return URL(string: "https://www.zohoapis.com.cn")!
        case .sa: return URL(string: "https://www.zohoapis.sa")!
        case .ae: return URL(string: "https://www.zohoapis.ae")!
        }
    }

    /// Where large uploads go (docs: upload-large-file-250mb).
    var upload: URL {
        switch self {
        case .us: return URL(string: "https://upload.zoho.com")!
        case .au: return URL(string: "https://upload.zoho.com.au")!
        case .eu: return URL(string: "https://upload.zoho.eu")!
        case .in: return URL(string: "https://upload.zoho.in")!
        case .cn: return URL(string: "https://upload.zoho.com.cn")!
        case .jp: return URL(string: "https://upload.zoho.jp")!
        case .ae: return URL(string: "https://files.zoho.ae")!
        case .ca: return URL(string: "https://upload.zohocloud.ca")!
        case .sa: return URL(string: "https://files.zoho.sa")!
        }
    }

    /// Where files are downloaded from (docs: download-file).
    var download: URL {
        switch self {
        case .us: return URL(string: "https://download.zoho.com")!
        case .au: return URL(string: "https://download.zoho.com.au")!
        case .eu: return URL(string: "https://download.zoho.eu")!
        case .in: return URL(string: "https://download.zoho.in")!
        case .cn: return URL(string: "https://download.zoho.com.cn")!
        case .jp: return URL(string: "https://download.zoho.jp")!
        case .ae: return URL(string: "https://files.zoho.ae")!
        case .ca: return URL(string: "https://download.zohocloud.ca")!
        case .sa: return URL(string: "https://files.zoho.sa")!
        }
    }

    /// For Settings: "India", "United States"...
    var label: String {
        switch self {
        case .us: return "United States"
        case .eu: return "Europe"
        case .in: return "India"
        case .au: return "Australia"
        case .jp: return "Japan"
        case .ca: return "Canada"
        case .cn: return "China"
        case .sa: return "Saudi Arabia"
        case .ae: return "United Arab Emirates"
        }
    }

    /// The region for a sign-in answer: the token's `api_domain` first, then the callback's `accounts-server`, then
    /// `location`. Nil when none is known.
    static func resolve(apiDomain: String?, accountsServer: String?, location: String?) -> ZohoRegion? {
        if let s = apiDomain, let u = URL(string: s), let r = ZohoRegion(url: u) { return r }
        if let s = accountsServer, let u = URL(string: s), let r = ZohoRegion(url: u) { return r }
        if let s = location, let r = ZohoRegion(location: s) { return r }
        return nil
    }
}

// MARK: - PKCE

enum ZohoPKCE {
    /// 43 characters from 32 random bytes (RFC 7636: 43 to 128).
    static func verifier(from bytes: [UInt8]) -> String { base64URL(Data(bytes)) }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func randomBytes(_ count: Int = 32) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
    }
}

// MARK: - Sign in

enum ZohoConfig {
    /// The Mobile-based (public) client registered for Greenroom.
    static let defaultClientID = "1000.L67SV1H5E5IMX9HN4DCOAWJWH9AXDK"
    static let redirectURI = "greenroom://oauth/zoho"
    static let callbackScheme = "greenroom"
    /// `WorkDrive.users.READ`: who I am. `WorkDrive.team.READ`: my team member id. `WorkDrive.files.ALL`: create folders,
    /// upload, list, share (permissions), trash. `ZohoFiles.files.ALL`: the upload and download servers.
    /// Sharing with a person is a files action; if the live API asks for a permissions scope, add it here (W5).
    static let scopes = "WorkDrive.users.READ,WorkDrive.team.READ,WorkDrive.files.ALL,ZohoFiles.files.ALL"
    static let entryAccounts = URL(string: "https://accounts.zoho.com")!
}

/// What the sign-in callback said.
enum ZohoCallback: Equatable {
    case code(String, accountsServer: String?, location: String?)
    /// The person closed the window or pressed Cancel.
    case cancelled
    /// Zoho's page said the account's administrator has not allowed Greenroom.
    case adminBlocked
    case failed(String)
}

enum ZohoAuthRules {
    static func authURL(clientID: String, state: String, challenge: String,
                        scopes: String = ZohoConfig.scopes, redirect: String = ZohoConfig.redirectURI,
                        base: URL = ZohoConfig.entryAccounts) -> URL {
        var c = URLComponents(url: base.appendingPathComponent("oauth/v2/auth"), resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        return c.url!
    }

    /// True when words from Zoho say the admin has not allowed the app ("Access restricted ... restricted by your
    /// administrator", `access_denied`/`invalid_client` with such a description).
    static func looksLikeAdminBlock(_ text: String?) -> Bool {
        guard let t = text?.lowercased(), !t.isEmpty else { return false }
        return t.contains("restricted") || t.contains("administrator") || t.contains("admin has")
            || t.contains("not allowed by") || t.contains("blocked by")
    }

    static func parseCallback(_ url: URL, expectedState: String) -> ZohoCallback {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") {
            let description = value("error_description")
            if looksLikeAdminBlock(error) || looksLikeAdminBlock(description) { return .adminBlocked }
            if error == "access_denied" { return .cancelled }
            return .failed(description ?? error)
        }
        guard let state = value("state"), state == expectedState else { return .failed("The sign-in answer did not match.") }
        guard let code = value("code"), !code.isEmpty else { return .failed("Zoho sent no sign-in code.") }
        return .code(code, accountsServer: value("accounts-server"), location: value("location"))
    }

    static func randomState(from bytes: [UInt8] = ZohoPKCE.randomBytes(16)) -> String { ZohoPKCE.base64URL(Data(bytes)) }

    // MARK: Token requests (form bodies)

    static func formBody(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let text = fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&")
        return Data(text.utf8)
    }

    /// An empty secret sends no `client_secret` at all.
    static func exchangeFields(clientID: String, secret: String, code: String, verifier: String,
                               redirect: String = ZohoConfig.redirectURI) -> [(String, String)] {
        var f = [("grant_type", "authorization_code"), ("client_id", clientID), ("redirect_uri", redirect),
                 ("code", code), ("code_verifier", verifier)]
        if !secret.isEmpty { f.append(("client_secret", secret)) }
        return f
    }

    static func refreshFields(clientID: String, secret: String, refreshToken: String) -> [(String, String)] {
        var f = [("grant_type", "refresh_token"), ("client_id", clientID), ("refresh_token", refreshToken)]
        if !secret.isEmpty { f.append(("client_secret", secret)) }
        return f
    }
}

// MARK: - Tokens

/// What is kept in the Keychain.
struct ZohoTokenSet: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var region: ZohoRegion
}

enum ZohoTokenAnswer: Equatable {
    case tokens(access: String, refresh: String?, expiresIn: TimeInterval, apiDomain: String?)
    case error(String)
}

enum ZohoTokenRules {
    /// Refresh this long before the access token runs out.
    static let refreshLead: TimeInterval = 120

    static func needsRefresh(expiresAt: Date, now: Date) -> Bool {
        now.addingTimeInterval(refreshLead) >= expiresAt
    }

    /// Zoho answers 200 even for errors ({"error":"invalid_code"}), so read the body.
    static func parse(_ data: Data) -> ZohoTokenAnswer {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .error("unreadable")
        }
        if let error = json["error"] as? String {
            let extra = json["error_description"] as? String ?? json["message"] as? String
            return .error(extra.map { "\(error): \($0)" } ?? error)
        }
        guard let access = json["access_token"] as? String else { return .error("no access token") }
        let seconds = (json["expires_in"] as? Double) ?? (json["expires_in_sec"] as? Double) ?? 3600
        return .tokens(access: access, refresh: json["refresh_token"] as? String,
                       expiresIn: seconds, apiDomain: json["api_domain"] as? String)
    }

    /// A refresh answer has no refresh token: the old one stays.
    static func merge(_ answer: ZohoTokenAnswer, previous: ZohoTokenSet?, accountsServer: String?, location: String?,
                      now: Date) -> ZohoTokenSet? {
        guard case let .tokens(access, refresh, expiresIn, apiDomain) = answer else { return nil }
        guard let refreshToken = refresh ?? previous?.refreshToken else { return nil }
        let region = ZohoRegion.resolve(apiDomain: apiDomain, accountsServer: accountsServer, location: location)
            ?? previous?.region
        guard let region else { return nil }
        return ZohoTokenSet(accessToken: access, refreshToken: refreshToken,
                            expiresAt: now.addingTimeInterval(expiresIn), region: region)
    }
}
