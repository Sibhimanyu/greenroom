//
//  ZoomUserAuthRules.swift
//  Greenroom
//
//  The pure half of "Sign in with Zoom": PKCE, the authorize URL, reading the
//  browser's callback, when a token needs renewing, and the two decisions about
//  where credentials come from. No network, no SDK, no UI, so Tests/ compiles
//  it on its own.
//
//  The client below is Greenroom's PUBLIC Zoom client: it has no secret to hide
//  (that is the point of PKCE), so its ID can sit in the source. The matching
//  confidential client's secret must never be in the app or the repo; it lives
//  only as a secret on the signature worker (server/sdk-signature).
//
import CryptoKit
import Foundation

enum ZoomOAuth {
    /// The public (PKCE, no secret) Client ID of Greenroom's General app.
    /// To switch to the Production client once Zoom approves the app: change
    /// this constant, ship; people sign in once (see ZoomCredentialCheck).
    static let publicClientID = productionClientID
    /// The Production public client (live since Zoom approved beta sharing,
    /// 2026-11-20). The signing function picks the matching secret from `environment`.
    static let productionClientID = "S10xESdMTI2yYMScKbkfOw"
    /// Sent to the signing function so it signs with the matching pair.
    static var environment: String { publicClientID == productionClientID ? "production" : "development" }
    /// The Development public client. A sign-in stored before client IDs were
    /// recorded is treated as this one.
    static let developmentClientID = "Ug3v8EwRZS4jii6_g8crg"
    static let authorizeURL = "https://zoom.us/oauth/authorize"
    static let tokenURL = "https://zoom.us/oauth/token"
    static let revokeURL = "https://zoom.us/oauth/revoke"
    /// THE list of scopes the signed-in path needs. To change what Greenroom asks
    /// of Zoom: add the scope to the Marketplace app first, then here, then ship.
    /// People who signed in before see "Greenroom needs one more Zoom permission"
    /// with a Sign in again button (see ZoomScopeCheck).
    ///
    /// What each call needs (granular names; classic `user:read` style names are
    /// also accepted when granted):
    ///   GET  /users/me                      user:read:user
    ///   GET  /users/me/token?type=zak       user:read:token (user:read:zak also granted)
    ///   POST /users/me/meetings             meeting:write:meeting
    ///   GET  /users/me/meetings (list, live) meeting:read:list_meetings
    /// Calls the app makes that these do NOT cover yet (each fails with a scope
    /// error, none blocks a start):
    ///   PUT    /meetings/{id}/status        meeting:update:status
    ///   GET    /meetings/{id}               meeting:read:meeting
    ///   PATCH  /meetings/{id}               meeting:update:meeting
    ///   DELETE /meetings/{id}               meeting:delete:meeting
    static let requiredScopes = [
        "user:read:user", "user:read:token", "user:read:zak",
        "meeting:read:list_meetings", "meeting:write:meeting",
        "meeting:read:meeting", "meeting:update:meeting",
        "meeting:update:status", "meeting:delete:meeting",
    ]

    /// The two user-level scopes the "Zoom recording" group needs (GET and PATCH
    /// /users/me/settings). Not in `requiredScopes` on purpose: the group says so
    /// itself when they are missing, and nobody already signed in is stopped at Start.
    /// To use it signed in: add both to the Marketplace app, then sign in again.
    static let settingsScopes = ["user:read:settings", "user:update:settings"]

    /// Where Zoom sends the browser after sign-in: a static page on the
    /// website (Zoom's review forbids loopback redirects) that hands the code
    /// to the app through its `greenroom://` address. The authorize URL and
    /// the code exchange use this identical string.
    static let redirectURI = "https://sibhimanyu.github.io/greenroom/zoom/callback.html"
    /// How long the browser tab gets before Greenroom stops waiting.
    static let signInTimeout: TimeInterval = 300

    /// Where the Meeting SDK's JWT is signed for people who signed in with
    /// Zoom: the Catalyst function in server/sdk-signature. Empty until the
    /// owner deploys it, then
    /// https://<project>.catalystserverless.com/server/sdk_signature/execute/signature
    /// Release builds use the PRODUCTION function, Debug builds the DEVELOPMENT one (like `QuestionsRules.origin`),
    /// so a test deploy never reaches people on the released app. Production needs ZOOM_CLIENT_ID and
    /// ZOOM_CLIENT_SECRET set on the function before a release ships with this.
    static let sdkSignatureProduction = "https://greenroom-60083782173.catalystserverless.in/server/sdk_signature/execute/signature"
    static let sdkSignatureDevelopment = "https://greenroom-60083782173.development.catalystserverless.in/server/sdk_signature/execute/signature"
    static func sdkSignature(isDebug: Bool) -> String { isDebug ? sdkSignatureDevelopment : sdkSignatureProduction }
    static let sdkSignatureEndpoint: String = {
        #if DEBUG
        return sdkSignature(isDebug: true)
        #else
        return sdkSignature(isDebug: false)
        #endif
    }()

    /// The Zoom account ID that owns Greenroom's Zoom app. Empty: not known to
    /// the app (the JWT carries only the client ID), so the sign-in check says
    /// it can't tell. The owner can fill it in (Zoom web portal, Account
    /// Profile) to make the check exact; nothing else reads it.
    static let appOwnerAccountID = ""
}

// MARK: - PKCE

enum ZoomPKCE {
    /// RFC 7636 S256: base64url(SHA256(verifier)), no padding.
    static func challenge(forVerifier verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// A verifier of `byteCount` random bytes (48 bytes is 64 characters, in
    /// RFC 7636's 43...128 range) and its challenge. `bytes` is injectable so
    /// tests are deterministic.
    static func pair(bytes: [UInt8]? = nil, byteCount: Int = 48) -> (verifier: String, challenge: String) {
        let verifier = base64URL(Data(bytes ?? randomBytes(byteCount)))
        return (verifier, challenge(forVerifier: verifier))
    }

    static func randomState(byteCount: Int = 16) -> String { base64URL(Data(randomBytes(byteCount))) }

    static func randomBytes(_ count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status != errSecSuccess { bytes = (0..<count).map { _ in UInt8.random(in: 0...255) } }
        return bytes
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - URLs and form bodies

enum ZoomAuthRequest {
    static func authorizeURL(clientID: String, redirectURI: String, state: String, challenge: String) -> URL? {
        var components = URLComponents(string: ZoomOAuth.authorizeURL)
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        return components?.url
    }

    /// Public client: the client ID and the verifier in the body, and no secret
    /// and no Basic header anywhere.
    static func codeExchangeForm(code: String, verifier: String, redirectURI: String, clientID: String) -> [String: String] {
        ["grant_type": "authorization_code", "code": code, "redirect_uri": redirectURI,
         "code_verifier": verifier, "client_id": clientID]
    }

    static func refreshForm(refreshToken: String, clientID: String) -> [String: String] {
        ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID]
    }

    static func formBody(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let text = fields.sorted { $0.key < $1.key }.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&")
        return Data(text.utf8)
    }
}

// MARK: - The app's own addresses

enum ZoomDeepLink {
    enum Route: Equatable { case callback, connect, unknown }

    /// greenroom://zoom/callback (the website page's hand-off) and
    /// greenroom://zoom/connect (the Direct Landing page's button).
    static func route(_ url: URL) -> Route {
        // Two addresses: macOS delivers this app's own, and the sign-in window catches the website's.
        guard let scheme = url.scheme?.lowercased(), [AppIdentity.linkScheme, AppIdentity.webCallbackScheme].contains(scheme),
              url.host?.lowercased() == "zoom" else { return .unknown }
        switch url.path {
        case "/callback": return .callback
        case "/connect": return .connect
        default: return .unknown
        }
    }
}

// MARK: - The callback

enum ZoomCallback {
    enum Outcome: Equatable {
        /// A good redirect: the one-time code.
        case code(String)
        /// The person said no, or Zoom refused: `error` (and its description).
        case refused(error: String, description: String?)
        /// The redirect carried a state other than the one Greenroom sent.
        case stateMismatch
        /// A callback arrived but no sign-in was waiting for one.
        case noPendingSignIn
        /// Not the callback at all (another address, or no code or error in it).
        case notCallback
    }

    /// `expectedState` is the state of the one pending sign-in, nil when none is waiting.
    static func parse(url: URL, expectedState: String?) -> Outcome {
        guard ZoomDeepLink.route(url) == .callback,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .notCallback }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("code") != nil || value("error") != nil else { return .notCallback }
        guard let expectedState else { return .noPendingSignIn }
        // The state is checked before anything else is believed, errors included.
        guard value("state") == expectedState else { return .stateMismatch }
        if let error = value("error") { return .refused(error: error, description: value("error_description")) }
        if let code = value("code"), !code.isEmpty { return .code(code) }
        return .notCallback
    }
}

// MARK: - Tokens

struct ZoomTokenSet: Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    /// Space-separated scopes Zoom says the token carries, when it says.
    var scope: String? = nil

    /// Reads Zoom's token response. A refresh grant rotates the refresh token,
    /// so `refreshToken` is nil only when Zoom did not send one.
    static func parse(_ json: [String: Any], now: Date) -> ZoomTokenSet? {
        guard let access = json["access_token"] as? String, !access.isEmpty else { return nil }
        let seconds = (json["expires_in"] as? Double) ?? Double(json["expires_in"] as? Int ?? 3600)
        let refresh = (json["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let scope = (json["scope"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        return ZoomTokenSet(accessToken: access, refreshToken: refresh, expiresAt: now.addingTimeInterval(seconds), scope: scope)
    }
}

enum ZoomTokenRules {
    enum Decision: Equatable { case useCached, refresh, signIn }

    /// Renew a minute early so a token never expires mid-request.
    static let skew: TimeInterval = 60

    static func decide(cachedExpiry: Date?, hasRefreshToken: Bool, now: Date) -> Decision {
        if let expiry = cachedExpiry, expiry.timeIntervalSince(now) > skew { return .useCached }
        return hasRefreshToken ? .refresh : .signIn
    }

    /// Zoom rotates the refresh token on each use; keep the new one, or the old
    /// one when none came back.
    static func refreshToStore(old: String, response: ZoomTokenSet) -> String { response.refreshToken ?? old }
}

// MARK: - Granted scopes versus required

enum ZoomScopeCheck {
    enum Result: Equatable {
        case ok
        /// Zoom never told us what was granted; nothing to compare, so no nagging.
        case unknown
        case needsMore([String])
    }

    static func parse(_ scope: String?) -> Set<String> {
        Set((scope ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
    }

    /// A required scope is met by its own name or the same name with ":admin".
    static func isGranted(_ required: String, in granted: Set<String>) -> Bool {
        granted.contains(required) || granted.contains(required + ":admin")
    }

    static func missing(required: [String], granted: Set<String>) -> [String] {
        required.filter { !isGranted($0, in: granted) }
    }

    static func check(required: [String], granted: Set<String>?) -> Result {
        guard let granted, !granted.isEmpty else { return .unknown }
        let gap = missing(required: required, granted: granted)
        return gap.isEmpty ? .ok : .needsMore(gap)
    }

    static let promptTitle = "Greenroom needs one more Zoom permission"
    static let promptDetail = "Sign in again and approve it in your browser. Your meetings and settings stay as they are."
}

// MARK: - Stored client ID versus current

enum ZoomCredentialCheck {
    enum Result: Equatable { case ok, needsSignIn }

    /// A refresh token only works for the client that issued it. No ID recorded
    /// means it predates recording, so it belongs to the Development client.
    static func check(storedClientID: String?, currentClientID: String,
                      legacyClientID: String = ZoomOAuth.developmentClientID) -> Result {
        let trimmed = (storedClientID ?? "").trimmingCharacters(in: .whitespaces)
        let stored = trimmed.isEmpty ? legacyClientID : trimmed
        return stored == currentClientID ? .ok : .needsSignIn
    }

    static let promptTitle = "Zoom sign-in needs renewing"
    static let promptDetail = "Sign in again in your browser. Your meetings and settings stay as they are."
}

// MARK: - Where credentials come from

enum ZoomCredentialRules {
    /// Who answers the REST calls (meetings, list, ZAK).
    enum RESTSource: Equatable { case signedIn, ownApps, none }

    static func restSource(signedIn: Bool, ownS2SComplete: Bool) -> RESTSource {
        if signedIn { return .signedIn }
        return ownS2SComplete ? .ownApps : .none
    }

    /// Who signs the Meeting SDK's JWT.
    enum SDKAuth: Equatable {
        /// The worker signs it, with the signed-in person's Zoom token as proof.
        case worker
        /// Greenroom signs it from the SDK key and secret the person pasted.
        case ownKeys
        /// Signed in, but no worker is set up and no own keys: say so.
        case notFinished
        /// Not signed in and no own keys.
        case missingKeys
    }

    static func sdkAuth(signedIn: Bool, endpointSet: Bool, ownKeysPresent: Bool) -> SDKAuth {
        if signedIn && endpointSet { return .worker }
        if ownKeysPresent { return .ownKeys }
        return signedIn ? .notFinished : .missingKeys
    }

    static let notFinishedText = "Sign in with Zoom isn\u{2019}t finished setting up yet. Choose Your own Zoom apps in Settings \u{2192} Connections \u{2192} Zoom for now."
}

// MARK: - Plain words for failures

enum ZoomSignInWords {
    static func refusal(error: String, description: String?) -> String {
        switch error {
        case "access_denied": return "Sign-in was cancelled in Zoom."
        default:
            let why = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return why.isEmpty ? "Zoom refused the sign-in (\(error))." : "Zoom refused the sign-in: \(why)"
        }
    }
}
