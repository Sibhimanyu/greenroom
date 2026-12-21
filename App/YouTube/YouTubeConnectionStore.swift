//
//  YouTubeConnectionStore.swift
//  Greenroom
//
//  The Mac's view of the account's ONE YouTube connection (docs/specs/youtube-server.md). The server is the truth: this lists
//  its channels (on opening, every 30 seconds while a YouTube view is on screen, and right before an upload), asks it for a
//  connect address and opens it in the browser, polls until the new channel shows, disconnects, and fetches the short-lived
//  access token an upload uses. An existing Mac-only sign-in remains usable until the server holds a channel, at which point
//  its old token is revoked and removed (YouTubeServerRules.migration).
//  The decisions are in YouTubeServerRules; the network is a `YouTubeServerAPI` (the app's is the ServiceClient, tests use a fake).
//
import AppKit
import Combine
import Foundation

enum YouTubeServerReply: Equatable {
    case answer(status: Int, data: Data)
    /// No Greenroom sign-in on this Mac, or the server no longer knows it.
    case signedOut
    case unreachable
}

protocol YouTubeServerAPI: Sendable {
    func channels() async -> YouTubeServerReply
    func connect() async -> YouTubeServerReply
    func disconnect(channelID: String) async -> YouTubeServerReply
    func token(channelID: String) async -> YouTubeServerReply
}

struct ServiceYouTubeAPI: YouTubeServerAPI {
    let service: ServiceClient

    private func send(_ path: String, method: String = "GET", body: [String: String]? = nil) async -> YouTubeServerReply {
        let json = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        switch await service.call(path, method: method, json: json, headers: method == "GET" ? [:] : ["X-Greenroom": "1"]) {
        case .ok(let d): return .answer(status: 200, data: d)
        case .refused(let s, let d): return .answer(status: s, data: d)
        case .signedOut: return .signedOut
        case .unreachable: return .unreachable
        }
    }
    func channels() async -> YouTubeServerReply { await send("/api/connections/youtube/channels") }
    func connect() async -> YouTubeServerReply { await send("/api/connections/youtube/connect", method: "POST", body: [:]) }
    func disconnect(channelID: String) async -> YouTubeServerReply {
        await send("/api/connections/youtube/disconnect", method: "POST", body: ["channelId": channelID])
    }
    func token(channelID: String) async -> YouTubeServerReply {
        await send("/api/connections/youtube/token", method: "POST", body: ["channelId": channelID])
    }
}

/// Why a token could not be had, in words an upload's failure can show.
enum YouTubeConnectionError: Error, LocalizedError, Equatable {
    case notSignedIn, notConnected, reconnect, unreachable
    var errorDescription: String? {
        switch self {
        case .notSignedIn: return YouTubeServerRules.Words.signedOut + "."
        case .notConnected: return "YouTube isn\u{2019}t connected. Connect it in Settings \u{2192} Connections \u{2192} YouTube."
        case .reconnect: return "The YouTube connection has ended. Reconnect it in Settings \u{2192} Connections \u{2192} YouTube."
        case .unreachable: return "Greenroom did not answer."
        }
    }
}

@MainActor
final class YouTubeConnectionStore: ObservableObject {
    static let shared = YouTubeConnectionStore()

    @Published private(set) var listing: YouTubeListing?
    @Published private(set) var connecting = false
    /// A plain sentence about the last connect that did not work.
    @Published private(set) var message: String?
    /// A one-time migration notice, when one is due.
    @Published private(set) var migrationNotice = false
    @Published private(set) var signedIn = false

    /// A channel is connected, or one that needed reconnecting no longer does (from a connect here or one done on the web): what
    /// waited for it goes ahead (CM20).
    var onConnected: (() -> Void)?
    private var api: YouTubeServerAPI
    private let defaults: UserDefaults
    private let open: (URL) -> Void
    private var tokens = YouTubeServerRules.TokenCache()
    private var connectTask: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()
    private static let noticeKey = "youtubeMigrationNoticeShown"
    private static let moveOfferKey = "youtubeMoveToAccountOffered"
    var legacyCredentials: @MainActor () -> (String, String) = { ("", "") }
    private var legacyChannel: YouTubeConnectedChannel? {
        let saved = defaults.data(forKey: "youtubeChannel").flatMap { try? JSONDecoder().decode(YouTubeChannel.self, from: $0) }
        return YouTubeServerRules.legacyChannel(saved: saved, tokenPresent: !(SecretStore.get("youtubeRefreshToken") ?? "").isEmpty,
                                                serverChannelCount: listing?.channels.count ?? 0)
    }

    init(api: YouTubeServerAPI? = nil, defaults: UserDefaults = .standard,
         open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.api = api ?? ServiceYouTubeAPI(service: AccountStore.shared.service)
        self.defaults = defaults
        self.open = open
    }

    /// Follow the Greenroom sign-in: signed in lists the channels, signed out forgets them.
    func attach(account: AccountStore = .shared) {
        guard bag.isEmpty else { return }
        account.$state.map { $0.isSignedInValue }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] signedIn in
                guard let self else { return }
                self.signedIn = signedIn
                if signedIn { Task { await self.refresh() } } else { self.forgetAll() }
            }
            .store(in: &bag)
    }

    var channels: [YouTubeConnectedChannel] { if let legacyChannel { return [legacyChannel] }; return listing?.channels ?? [] }

    func page(defaultID: String, accountAvailable: Bool = SettingsTabs.buildHasAccount) -> YouTubeServerRules.Page {
        var page = YouTubeServerRules.page(.init(signedIn: signedIn, accountAvailable: accountAvailable, listing: listing,
                                      connecting: connecting, defaultID: defaultID, notice: migrationNotice))
        if let legacyChannel {
            page.status = "Connected as \(legacyChannel.name) · on this Mac"
            page.tone = .good; page.readyToUpload = true
            page.rows = [.init(id: legacyChannel.id, name: legacyChannel.name, avatarURL: legacyChannel.avatarURL, isDefault: false, needsReconnect: false, actions: [])]
        }
        return page
    }

    private func forgetAll() {
        connectTask?.cancel(); connecting = false
        listing = nil; message = nil; tokens.forgetAll()
        migrationNotice = false
    }

    // MARK: Listing

    @discardableResult
    func refresh() async -> Bool {
        guard signedIn else { return false }
        guard case .answer(let status, let data) = await api.channels(), let l = YouTubeServerRules.decodeListing(data, status: status) else { return false }
        let before = listing?.channels
        listing = l
        if let before, YouTubeServerRules.connectFinished(before: before, now: l.channels) { onConnected?() }
        for c in l.channels where c.needsReconnect { tokens.forget(channelID: c.id) }
        decideMigration(serverChannels: l.channels.count, markShown: false)
        if YouTubeServerRules.offerMove(signedIn: signedIn, tokenPresent: legacyChannel != nil,
                                       serverChannelCount: l.channels.count, offered: defaults.bool(forKey: Self.moveOfferKey)) {
            // NSAlert runs a nested event loop; mark first so another refresh cannot offer it twice.
            defaults.set(true, forKey: Self.moveOfferKey)
            let alert = NSAlert()
            alert.messageText = "Move YouTube to your account"
            alert.informativeText = "Connect your channel to use it on the web and your other Macs. Your current connection stays until the new one is ready."
            alert.addButton(withTitle: "Move YouTube to your account")
            alert.addButton(withTitle: "Not now")
            let answer = alert.runModal()
            if answer == .alertFirstButtonReturn { Task { await self.connect() } }
        }
        return true
    }

    /// Runs while a YouTube view is on screen (call from `.task`; it ends when the view goes away).
    func watch() async {
        await refresh()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(YouTubeServerRules.refreshEvery * 1_000_000_000))
            if Task.isCancelled { break }
            await refresh()
        }
    }

    // MARK: Connect, disconnect

    /// Asks for the Google address, opens it, and polls until a new channel shows (every 3 s, up to 3 min).
    func connect() async {
        guard signedIn, !connecting else { return }
        connecting = true; message = nil
        let before = channels
        switch await api.connect() {
        case .answer(let status, let data):
            switch YouTubeServerRules.decodeConnect(data, status: status) {
            case .open(let url):
                open(url)
                connectTask?.cancel()
                connectTask = Task { [weak self] in await self?.poll(before: before) }
                return
            case .refused(_, let said):
                message = said; await refresh()
            case .failed: message = YouTubeServerRules.Words.connectFailed
            }
        case .signedOut: break
        case .unreachable: message = YouTubeServerRules.Words.connectFailed
        }
        connecting = false
    }

    private func poll(before: [YouTubeConnectedChannel]) async {
        defer { connecting = false }
        let deadline = Date().addingTimeInterval(YouTubeServerRules.pollFor)
        while !Task.isCancelled, Date() < deadline {
            try? await Task.sleep(nanoseconds: UInt64(YouTubeServerRules.pollEvery * 1_000_000_000))
            if Task.isCancelled { return }
            if await refresh(), YouTubeServerRules.connectFinished(before: before, now: channels) { return }
        }
    }

    func disconnect(_ channelID: String) async {
        guard signedIn else { return }
        message = nil
        switch await api.disconnect(channelID: channelID) {
        case .answer(let status, _) where (200...299).contains(status): tokens.forget(channelID: channelID)
        default: message = "Couldn\u{2019}t disconnect the channel. Try again."
        }
        await refresh()
    }

    // MARK: Tokens

    /// A good access token for the channel: the cached one until 60 s before it expires, else a new one from the server.
    func accessToken(channelID: String) async throws -> String {
        if let legacyChannel, legacyChannel.id == channelID {
            let (id, secret) = legacyCredentials()
            return try await YouTubeLegacyTokens.accessToken(clientID: id, clientSecret: secret, defaults: defaults)
        }
        if let t = tokens.valid(channelID: channelID, now: Date()) { return t }
        guard signedIn else { throw YouTubeConnectionError.notSignedIn }
        switch await api.token(channelID: channelID) {
        case .signedOut: throw YouTubeConnectionError.notSignedIn
        case .unreachable: throw YouTubeConnectionError.unreachable
        case .answer(let status, let data):
            switch YouTubeServerRules.decodeToken(data, status: status) {
            case .token(let t, let at): tokens.store(t, expiresAt: at, channelID: channelID); return t
            case .reconnect: tokens.forget(channelID: channelID); await refresh(); throw YouTubeConnectionError.reconnect
            case .missing: await refresh(); throw YouTubeConnectionError.notConnected
            case .failed: throw YouTubeConnectionError.unreachable
            }
        }
    }

    // MARK: The old Mac-only sign-in

    private func decideMigration(serverChannels: Int?, markShown: Bool) {
        let ids = SavedSettings.youtubeChannels.load(from: defaults).map(\.id)
        let keys = YouTubeServerRules.oldTokenKeys(savedChannelIDs: ids)
        let present = keys.contains { !(SecretStore.get($0) ?? "").isEmpty }
        let shown = defaults.bool(forKey: Self.noticeKey)
        switch YouTubeServerRules.migration(oldTokenPresent: present, noticeShown: shown || migrationNotice, serverChannels: serverChannels) {
        case .nothing: break
        case .showNotice: migrationNotice = markShown; if markShown { defaults.set(true, forKey: Self.noticeKey) }
        case .cleanUp:
            migrationNotice = false
            Task { await YouTubeLegacyTokens.purge(keys: keys, defaults: defaults) }
        }
    }
}

/// The old Mac-only sign-in's leftovers: each refresh token is revoked at Google (best effort), then deleted.
enum YouTubeLegacyTokens {
    private static let revokeEndpoint = URL(string: "https://oauth2.googleapis.com/revoke")!
    @MainActor private static var cached: (id: String, token: String, expires: Date)?

    @MainActor static func accessToken(clientID: String, clientSecret: String, defaults: UserDefaults) async throws -> String {
        guard let refresh = SecretStore.get("youtubeRefreshToken"), !refresh.isEmpty else { throw YouTubeConnectionError.notConnected }
        let shared = YouTubeServerRules.legacyClientIsShared(issuedBy: defaults.string(forKey: "youtubeTokenApp"))
        let sharedID = "586090482136-7v050te76etsgj9dk2nugtskciv3f5v3.apps.googleusercontent.com"
        let sharedSecret = Bundle.main.url(forResource: "GoogleOAuth", withExtension: "plist").flatMap { NSDictionary(contentsOf: $0)?["ClientSecret"] as? String } ?? ""
        let id = shared ? sharedID : clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = shared ? sharedSecret : clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !secret.isEmpty else { throw YouTubeConnectionError.reconnect }
        if let cached, cached.id == id, cached.expires.timeIntervalSinceNow > 300 { return cached.token }
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        let fields = ["refresh_token": refresh, "client_id": id, "client_secret": secret, "grant_type": "refresh_token"]
        let form = fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&")
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = object["access_token"] as? String, !token.isEmpty else { throw YouTubeConnectionError.reconnect }
        cached = (id, token, Date().addingTimeInterval((object["expires_in"] as? Double) ?? 3600))
        return token
    }

    @MainActor static func purge(keys: [String], defaults: UserDefaults) async {
        for key in keys {
            guard let token = SecretStore.get(key), !token.isEmpty else { continue }
            var request = URLRequest(url: revokeEndpoint)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
            request.httpBody = "token=\(token.addingPercentEncoding(withAllowedCharacters: allowed) ?? token)".data(using: .utf8)
            _ = try? await URLSession.shared.data(for: request)
            SecretStore.remove(key)
        }
        for key in ["youtubeChannels", "youtubeChannel", "youtubeUsesOwnApp", "youtubeTokenApp"] { defaults.removeObject(forKey: key) }
    }
}
