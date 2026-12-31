//
//  ZohoRules.swift
//
//  Lab's copy of App/Share/ZohoRules.swift, unchanged.
//
//  Pure decisions about Zoho (docs/specs/workdrive-sharing.md W4, W50): the data-centre hosts a WorkDrive call goes to, the
//  words that mean "your admin has not allowed Greenroom", and when a short-lived access token needs renewing. The sign-in
//  itself happens on the Greenroom service (server/questions/appsail/workdrive.js), never on this Mac. Foundation only,
//  so the test target compiles it (Tests/ZohoRulesTests.swift).
//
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

// MARK: - Admin block

enum ZohoAuthRules {
    /// True when words from Zoho say the admin has not allowed the app ("Access restricted ... restricted by your
    /// administrator", `access_denied`/`invalid_client` with such a description).
    static func looksLikeAdminBlock(_ text: String?) -> Bool {
        guard let t = text?.lowercased(), !t.isEmpty else { return false }
        return t.contains("restricted") || t.contains("administrator") || t.contains("admin has")
            || t.contains("not allowed by") || t.contains("blocked by")
    }
}

// MARK: - Tokens

enum ZohoTokenRules {
    /// Refresh this long before the access token runs out.
    static let refreshLead: TimeInterval = 120

    static func needsRefresh(expiresAt: Date, now: Date) -> Bool {
        now.addingTimeInterval(refreshLead) >= expiresAt
    }
}
