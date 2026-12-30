//
//  ZoomUserAuth.swift
//  Greenroom
//
//  "Sign in with Zoom": the person's own Zoom account, through the system
//  browser, with PKCE and Greenroom's PUBLIC client (no secret anywhere in the
//  app). Gives Greenroom a user access token, from which it creates, lists and
//  ends meetings and fetches the host key (ZAK), the same calls the
//  Server-to-Server client makes, but as the person.
//
//  Tokens: the refresh token lives in the Keychain (SecretStore). The access token stays
//  in memory with its expiry and is renewed a minute early. Zoom rotates the
//  refresh token on each use, so the new one replaces the old.
//
//  Zoom types stay in App/Zoom: outside callers see `ZoomUserProfile`, plain
//  values and the existing `ZoomServerToServerClient` meeting structs.
//
import AppKit
import AuthenticationServices
import Combine
import Foundation

struct ZoomUserProfile: Codable, Equatable {
    var id: String
    var name: String
    var email: String
    var accountID: String
}

enum ZoomUserAuthError: LocalizedError, Equatable {
    case cancelled, timedOut, refused(String)
    case notSignedIn, signInExpired, requestFailed(String), badResponse

    var errorDescription: String? {
        switch self {
        case .cancelled: return "Sign-in was cancelled."
        case .timedOut: return "Zoom didn\u{2019}t answer within five minutes. Try signing in again."
        case .refused(let why): return why
        case .notSignedIn: return "You\u{2019}re not signed in with Zoom. Settings \u{2192} Connections \u{2192} Zoom \u{2192} Sign in with Zoom."
        case .signInExpired: return "Your Zoom sign-in has expired. Sign in again in Settings \u{2192} Connections \u{2192} Zoom."
        case .requestFailed(let why): return "Zoom refused that: \(why)"
        case .badResponse: return "Zoom\u{2019}s answer wasn\u{2019}t what Greenroom expected."
        }
    }
}

/// Which window the system's sign-in sheet belongs to.
private final class SignInAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { NSApp.keyWindow ?? NSApp.mainWindow ?? ASPresentationAnchor() }
    }
}

@MainActor
final class ZoomUserAuth: ObservableObject {

    enum Phase: Equatable { case signedOut, signingIn, signedIn }

    @Published private(set) var phase: Phase
    @Published private(set) var profile: ZoomUserProfile?
    /// Plain-words reason the last sign-in did not finish; nil after success.
    @Published private(set) var lastError: String?
    /// Required scopes the person's sign-in does not carry (empty when fine or unknown).
    @Published private(set) var missingScopes: [String] = []
    /// The stored sign-in was made with a different public client than the current one.
    @Published private(set) var needsRenewal = false

    private static let refreshKey = "zoomUserRefreshToken"   // SecretStore key
    private static let profileKey = "zoomUserProfile"
    private static let scopesKey = "zoomUserGrantedScopes"
    private static let clientIDKey = "zoomUserClientID"

    private let signInAnchor = SignInAnchor()
    private var tokens: ZoomTokenSet?
    private var signInTask: Task<Void, Error>?
    /// The one sign-in waiting for Zoom's answer: its state, and where the
    /// callback (greenroom://zoom/callback) lands. Nil when none is waiting.
    private var pendingCallback: (state: String, deliver: (Result<String, Error>) -> Void)?
    private var refreshTask: Task<ZoomTokenSet, Error>?
    private let defaults = UserDefaults.standard

    init() {
        // Earlier builds kept this token in UserDefaults; SecretStore's one-time
        // migration moves it.
        let hasRefresh = !(SecretStore.get(Self.refreshKey) ?? "").isEmpty
        phase = hasRefresh ? .signedIn : .signedOut
        if hasRefresh, let data = defaults.data(forKey: Self.profileKey) {
            profile = try? JSONDecoder().decode(ZoomUserProfile.self, from: data)
        }
        refreshMissingScopes()
        refreshRenewal()
    }

    var needsMorePermission: Bool { isSignedIn && !missingScopes.isEmpty }
    /// Either calm "sign in again" state; Start waits on it.
    var needsSignInAgain: Bool { needsMorePermission || (isSignedIn && needsRenewal) }
    var attentionTitle: String { needsRenewal ? ZoomCredentialCheck.promptTitle : ZoomScopeCheck.promptTitle }
    var attentionDetail: String { needsRenewal ? ZoomCredentialCheck.promptDetail : ZoomScopeCheck.promptDetail }

    private func refreshRenewal() {
        guard phase == .signedIn || phase == .signingIn, refreshToken != nil else { needsRenewal = false; return }
        needsRenewal = ZoomCredentialCheck.check(storedClientID: defaults.string(forKey: Self.clientIDKey),
                                                 currentClientID: ZoomOAuth.publicClientID) == .needsSignIn
    }

    /// Compares what the sign-in carries with `ZoomOAuth.requiredScopes`. Run at
    /// launch and whenever the grant changes, so a new requirement shows up as a
    /// calm prompt in Settings and on Home instead of failing mid-meeting.
    private func refreshMissingScopes() {
        guard phase == .signedIn || phase == .signingIn, refreshToken != nil else { missingScopes = []; return }
        let stored = defaults.string(forKey: Self.scopesKey)
        switch ZoomScopeCheck.check(required: ZoomOAuth.requiredScopes, granted: stored.map(ZoomScopeCheck.parse)) {
        case .needsMore(let gap): missingScopes = gap
        case .ok, .unknown: missingScopes = []
        }
    }

    private func storeScopes(from set: ZoomTokenSet) {
        guard let scope = set.scope else { return }
        defaults.set(scope, forKey: Self.scopesKey)
        refreshMissingScopes()
    }

    var isSignedIn: Bool { phase == .signedIn }

    /// The scopes Zoom said it granted, nil when it never said.
    var grantedScopes: Set<String>? {
        defaults.string(forKey: Self.scopesKey).map(ZoomScopeCheck.parse)
    }

    /// Renews the access token now (the sign-in check's first step), so a
    /// dead refresh token shows up here and not at Start.
    func renewTokenNow() async throws {
        tokens = nil
        _ = try await accessToken()
    }
    private var refreshToken: String? {
        let value = SecretStore.get(Self.refreshKey) ?? ""
        return value.isEmpty ? nil : value
    }

    // MARK: Sign in and out

    /// Opens the system browser and waits for Zoom to call back. Runs up to
    /// five minutes; `cancelSignIn()` ends it at once.
    func signIn() async throws {
        guard signInTask == nil else { return }
        phase = .signingIn
        lastError = nil
        let task = Task { try await self.performSignIn() }
        signInTask = task
        defer { signInTask = nil }
        do {
            try await task.value
            phase = .signedIn
        } catch {
            phase = refreshToken == nil ? .signedOut : .signedIn
            let mapped = Self.map(error)
            lastError = mapped.errorDescription
            throw mapped
        }
    }

    func cancelSignIn() { signInTask?.cancel() }

    /// Revokes at Zoom when the public client is allowed to, and always
    /// forgets the account here. Returns true when Zoom confirmed the revoke,
    /// false when only the local copy was deleted.
    @discardableResult
    func signOut() async -> Bool {
        var revoked = false
        let current = try? await accessToken()
        if let token = current {
            var request = URLRequest(url: URL(string: ZoomOAuth.revokeURL)!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = ZoomAuthRequest.formBody(["token": token, "client_id": ZoomOAuth.publicClientID])
            if let (_, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                revoked = true
            }
        }
        clearLocal()
        lastError = nil
        return revoked
    }

    /// The app was opened with a greenroom://zoom/callback address (the website
    /// page's hand-off). Delivers the code to the one pending sign-in; with
    /// none waiting, or a state that does not match, nothing is believed.
    func handleCallback(_ url: URL) {
        let outcome = ZoomCallback.parse(url: url, expectedState: pendingCallback?.state)
        switch outcome {
        case .notCallback:
            CoordinatorController.sessionLog("Zoom sign-in: ignored an address that is not a callback")
        case .noPendingSignIn:
            CoordinatorController.sessionLog("Zoom sign-in: ignored a callback, no sign-in was waiting")
        case .code(let code):
            finishPending(.success(code))
        case .refused(let error, let description):
            let words = ZoomSignInWords.refusal(error: error, description: description)
            finishPending(.failure(error == "access_denied" ? ZoomUserAuthError.cancelled : ZoomUserAuthError.refused(words)))
        case .stateMismatch:
            CoordinatorController.sessionLog("Zoom sign-in: rejected a callback whose state did not match")
            finishPending(.failure(ZoomUserAuthError.refused("The sign-in did not match the one Greenroom started. Try again.")))
        }
    }

    private func finishPending(_ result: Result<String, Error>) {
        guard let pending = pendingCallback else { return }
        pendingCallback = nil
        pending.deliver(result)
    }

    private func waitForCallback(state: String) async throws -> String {
        let timeout = ZoomOAuth.signInTimeout
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                pendingCallback = (state, { continuation.resume(with: $0) })
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    self?.finishPendingIfState(state, .failure(ZoomUserAuthError.timedOut))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finishPendingIfState(state, .failure(ZoomUserAuthError.cancelled)) }
        }
    }

    private func finishPendingIfState(_ state: String, _ result: Result<String, Error>) {
        guard pendingCallback?.state == state else { return }
        finishPending(result)
    }

    private func performSignIn() async throws {
        let pkce = ZoomPKCE.pair()
        let state = ZoomPKCE.randomState()
        let redirectURI = ZoomOAuth.redirectURI
        guard let url = ZoomAuthRequest.authorizeURL(clientID: ZoomOAuth.publicClientID, redirectURI: redirectURI,
                                                     state: state, challenge: pkce.challenge) else {
            throw ZoomUserAuthError.badResponse
        }
        // The website page sends people back to the everyday app's address, so the system's own sign-in
        // window catches it here, and it never leaves this app. Untested against Zoom.
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: AppIdentity.webCallbackScheme) { @Sendable [weak self] callback, _ in
            Task { @MainActor in
                if let callback { self?.handleCallback(callback) }
                else { self?.finishPendingIfState(state, .failure(ZoomUserAuthError.cancelled)) }
            }
        }
        session.presentationContextProvider = signInAnchor
        guard session.start() else { throw ZoomUserAuthError.requestFailed("The sign-in window could not open.") }
        defer { session.cancel() }
        let code = try await waitForCallback(state: state)
        // Signing in again while signed in must not sign anyone out if it fails.
        let previousTokens = tokens, previousProfile = profile
        do {
            let form = ZoomAuthRequest.codeExchangeForm(code: code, verifier: pkce.verifier,
                                                        redirectURI: redirectURI, clientID: ZoomOAuth.publicClientID)
            let set = try await tokenRequest(form)
            guard let refresh = set.refreshToken else { throw ZoomUserAuthError.badResponse }
            tokens = set
            profile = try await loadProfile()
            guard SecretStore.set(refresh, forKey: Self.refreshKey) else {
                throw ZoomUserAuthError.requestFailed(AccountRules.notSavedLine)
            }
            if let scope = set.scope { defaults.set(scope, forKey: Self.scopesKey) }
            else { defaults.removeObject(forKey: Self.scopesKey) }
            defaults.set(ZoomOAuth.publicClientID, forKey: Self.clientIDKey)
            refreshMissingScopes()
            refreshRenewal()
        } catch {
            tokens = previousTokens
            profile = previousProfile
            if let data = previousProfile.flatMap({ try? JSONEncoder().encode($0) }) { defaults.set(data, forKey: Self.profileKey) }
            throw error
        }
    }

    private func clearLocal() {
        SecretStore.remove(Self.refreshKey)
        defaults.removeObject(forKey: Self.profileKey)
        defaults.removeObject(forKey: Self.scopesKey)
        defaults.removeObject(forKey: Self.clientIDKey)
        missingScopes = []
        needsRenewal = false
        tokens = nil
        profile = nil
        phase = .signedOut
    }

    private static func map(_ error: Error) -> ZoomUserAuthError {
        if let mine = error as? ZoomUserAuthError { return mine }
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return .cancelled }
        return .requestFailed(error.localizedDescription)
    }

    // MARK: Tokens

    /// A valid access token, renewed first when it is about to expire.
    func accessToken() async throws -> String {
        switch ZoomTokenRules.decide(cachedExpiry: tokens?.expiresAt, hasRefreshToken: refreshToken != nil, now: Date()) {
        case .useCached: return tokens!.accessToken
        case .refresh: return try await refresh().accessToken
        case .signIn: throw ZoomUserAuthError.notSignedIn
        }
    }

    private func refresh() async throws -> ZoomTokenSet {
        if let running = refreshTask { return try await running.value }
        guard let old = refreshToken else { throw ZoomUserAuthError.notSignedIn }
        // The old client's refresh token would be rejected; wait for a new sign-in.
        refreshRenewal()
        if needsRenewal { throw ZoomUserAuthError.signInExpired }
        let task = Task { try await self.tokenRequest(ZoomAuthRequest.refreshForm(refreshToken: old, clientID: ZoomOAuth.publicClientID)) }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let set = try await task.value
            SecretStore.set(ZoomTokenRules.refreshToStore(old: old, response: set), forKey: Self.refreshKey)
            tokens = set
            storeScopes(from: set)
            return set
        } catch ZoomUserAuthError.signInExpired {
            clearLocal()
            lastError = ZoomUserAuthError.signInExpired.errorDescription
            throw ZoomUserAuthError.signInExpired
        }
    }

    private func tokenRequest(_ form: [String: String]) async throws -> ZoomTokenSet {
        var request = URLRequest(url: URL(string: ZoomOAuth.tokenURL)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = ZoomAuthRequest.formBody(form)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if (json["error"] as? String) == "invalid_grant", form["grant_type"] == "refresh_token" {
                throw ZoomUserAuthError.signInExpired
            }
            let why = (json["reason"] as? String) ?? (json["error_description"] as? String)
                ?? (json["error"] as? String) ?? "HTTP \(status)"
            throw ZoomUserAuthError.refused("Zoom refused the sign-in: \(why)")
        }
        guard let set = ZoomTokenSet.parse(json, now: Date()) else { throw ZoomUserAuthError.badResponse }
        return set
    }

    // MARK: Profile

    @discardableResult
    func loadProfile() async throws -> ZoomUserProfile {
        let json = try object(try ok(try await call("GET", "/users/me")))
        let first = json["first_name"] as? String ?? ""
        let last = json["last_name"] as? String ?? ""
        let name = (json["display_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? [first, last].filter { !$0.isEmpty }.joined(separator: " ")
        let profile = ZoomUserProfile(id: json["id"] as? String ?? "", name: name,
                                      email: json["email"] as? String ?? "",
                                      accountID: json["account_id"] as? String ?? "")
        self.profile = profile
        defaults.set(try? JSONEncoder().encode(profile), forKey: Self.profileKey)
        return profile
    }

    // MARK: REST (the same endpoints ZoomServerToServerClient calls, as the person)

    /// One call with the user's token; a 401 renews the token once and retries.
    private func call(_ method: String, _ path: String, body: Data? = nil) async throws -> (Data, Int) {
        func send(_ token: String) async throws -> (Data, Int) {
            var request = URLRequest(url: URL(string: "https://api.zoom.us/v2\(path)")!)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let body {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        var result = try await send(try await accessToken())
        if result.1 == 401 {
            tokens = nil
            result = try await send(try await accessToken())
        }
        return result
    }

    private func ok(_ result: (Data, Int)) throws -> Data {
        guard (200...299).contains(result.1) else {
            throw ZoomUserAuthError.requestFailed(ZoomServerToServerError.plainMessage(String(decoding: result.0, as: UTF8.self)))
        }
        return result.0
    }

    private func object(_ data: Data) throws -> [String: Any] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ZoomUserAuthError.badResponse }
        return json
    }

    /// The host key. Short-lived: fetch fresh per start.
    func zak() async throws -> String {
        let json = try object(try ok(try await call("GET", "/users/me/token?type=zak")))
        guard let token = json["token"] as? String, !token.isEmpty else { throw ZoomUserAuthError.badResponse }
        return token
    }

    /// The personal room (PMI) from GET /users/me (`user:read:user`, already asked for).
    func personalRoom() async -> ZoomPersonalRoom.Lookup {
        do {
            let (data, status) = try await call("GET", "/users/me")
            return ZoomPersonalRoom.lookup(status: status, body: data)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// GET /users/me/settings (`user:read:settings`). Raw: ZoomRecordingSettingsRules reads it.
    func userSettings() async throws -> (status: Int, body: Data) {
        let (data, status) = try await call("GET", "/users/me/settings")
        return (status, data)
    }

    /// PATCH /users/me/settings (`user:update:settings`); the caller reads back.
    func patchUserSettings(_ body: [String: Any]) async throws -> (status: Int, body: Data) {
        let (data, status) = try await call("PATCH", "/users/me/settings", body: try JSONSerialization.data(withJSONObject: body))
        return (status, data)
    }

    func startInstantMeeting(topic: String) async throws -> ZoomServerToServerClient.CreatedMeeting {
        let body = try JSONSerialization.data(withJSONObject: ["topic": topic, "type": 1])
        let json = try object(try ok(try await call("POST", "/users/me/meetings", body: body)))
        guard let id = json["id"] as? Int64, let startString = json["start_url"] as? String,
              let startURL = URL(string: startString) else { throw ZoomUserAuthError.badResponse }
        let zak = URLComponents(url: startURL, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "zak" }?.value
        return .init(number: String(id), password: json["password"] as? String ?? "", startURL: startURL, zak: zak)
    }

    func createScheduledMeeting(_ spec: NewMeetingRequest) async throws -> ZoomServerToServerClient.CreatedScheduledMeeting {
        let body = try JSONSerialization.data(withJSONObject: spec.body())
        let json = try object(try ok(try await call("POST", "/users/me/meetings", body: body)))
        guard let id = json["id"] as? Int64, let joinURL = json["join_url"] as? String else { throw ZoomUserAuthError.badResponse }
        return .init(id: id, topic: json["topic"] as? String ?? spec.trimmedName, joinURL: joinURL,
                     password: json["password"] as? String ?? "")
    }

    func listMeetings() async throws -> (meetings: [ZoomServerToServerClient.ScheduledMeeting], warning: String?) {
        let json = try object(try ok(try await call("GET", "/users/me/meetings?type=scheduled&page_size=30")))
        guard let items = json["meetings"] as? [[String: Any]] else { throw ZoomUserAuthError.badResponse }
        let iso = ISO8601DateFormatter()
        var meetings = ZoomServerToServerClient.scheduledMeetings(from: items, iso: iso)
        var warning: String?
        for index in meetings.indices where meetings[index].isRecurring {
            do {
                let token = try await accessToken()
                meetings[index].startTime = try await ZoomServerToServerClient.nextOccurrence(
                    meetingID: meetings[index].id, token: token, iso: iso)
            } catch {
                warning = "Couldn\u{2019}t read the next time of your recurring meetings: \(error.localizedDescription)"
                break
            }
        }
        return (meetings, warning)
    }

    func meetingDetails(id: Int64) async throws -> [String: Any] {
        try object(try ok(try await call("GET", "/meetings/\(id)")))
    }

    /// PATCH with only what changed; the caller reads the meeting back.
    func patchMeeting(id: Int64, body: [String: Any]) async throws {
        _ = try ok(try await call("PATCH", "/meetings/\(id)", body: try JSONSerialization.data(withJSONObject: body)))
    }

    func deleteScheduledMeeting(id: Int64) async throws {
        _ = try ok(try await call("DELETE", "/meetings/\(id)"))
    }

    /// Best-effort, like the S2S one: a pre-flight tidy never blocks a start.
    func liveMeetings() async -> [Int64] {
        guard let data = try? ok(try await call("GET", "/users/me/meetings?type=live")),
              let json = try? object(data), let items = json["meetings"] as? [[String: Any]] else { return [] }
        return items.compactMap { $0["id"] as? Int64 }
    }

    func endMeeting(id: Int64) async -> (ok: Bool, status: Int, code: Int?, detail: String) {
        guard let body = try? JSONSerialization.data(withJSONObject: ["action": "end"]),
              let (data, status) = try? await call("PUT", "/meetings/\(id)/status", body: body)
        else { return (false, 0, nil, "no response") }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let detail = [json?["code"].map { "code=\($0)" }, json?["message"] as? String].compactMap { $0 }.joined(separator: " ")
        return ((200...299).contains(status), status, json?["code"] as? Int, detail)
    }

    // MARK: Meeting SDK signature

    /// Asks the signature worker for the Meeting SDK JWT, proving who is asking
    /// with the person's Zoom access token. `meetingNumber` is omitted for SDK
    /// start-up and given when the worker should check the meeting is theirs.
    func sdkSignature(endpoint: String, meetingNumber: String? = nil, role: Int = 1) async throws -> String {
        guard let url = URL(string: endpoint), url.scheme == "https" else {
            throw ZoomUserAuthError.requestFailed("the signature address isn\u{2019}t a valid https address")
        }
        var payload: [String: Any] = ["role": role]
        if let meetingNumber { payload["meetingNumber"] = meetingNumber }
        payload["env"] = ZoomOAuth.environment
        func send(_ token: String) async throws -> (Data, Int) {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 15
            request.setValue("Bearer \(token)", forHTTPHeaderField: "X-Zoom-Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        var result = try await send(try await accessToken())
        if result.1 == 401 {
            tokens = nil
            result = try await send(try await accessToken())
        }
        let json = (try? JSONSerialization.jsonObject(with: result.0)) as? [String: Any]
        guard (200...299).contains(result.1), let signature = json?["signature"] as? String, !signature.isEmpty else {
            throw ZoomUserAuthError.requestFailed((json?["error"] as? String) ?? "the signature service answered \(result.1)")
        }
        return signature
    }
}
