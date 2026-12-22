//
//  YouTubeServerRules.swift
//  Greenroom
//
//  ONE YouTube connection per Greenroom account, held by the server (docs/specs/youtube-server.md YT1-YT6, Mac side in
//  docs/specs/youtube-channels.md). The Mac keeps no YouTube sign-in of its own: it lists the account's channels, asks the
//  server for a connect address, and asks it for a short-lived access token before an upload. This file is the plain-value
//  side: what the server's answers mean, the token cache, which channel an upload uses, the migration off the old Mac-only
//  sign-in, and the words for Settings. Foundation only; the network is in YouTubeConnectionStore.
//
import Foundation

/// One channel connected to the account.
struct YouTubeConnectedChannel: Equatable, Identifiable {
    var id: String
    var name: String
    var avatarURL: String?
    /// The server holds the channel but its sign-in is no longer good (another Google app, or Google ended it).
    var needsReconnect = false

    var channel: YouTubeChannel { YouTubeChannel(id: id, name: name, avatarURL: avatarURL) }
}

/// One channel of the old Mac-only sign-in, as it was saved: only the id matters (it names the Keychain item).
struct YouTubeLegacyChannel: Codable, Equatable {
    var id: String
}

enum YouTubeAppProblem: String, Equatable {
    case ownAppBroken = "own_app_broken"
    case greenroomAppBroken = "greenroom_app_broken"
}

/// GET /api/connections/youtube/channels.
struct YouTubeListing: Equatable {
    var configured: Bool
    var channels: [YouTubeConnectedChannel]
    /// The client in use is the account's own Google app.
    var ownApp: Bool
    /// "…" and the last characters of that client's id; empty when none.
    var clientIdTail: String
    var problem: YouTubeAppProblem?
}

enum YouTubeStatusTone: Equatable { case good, waiting, problem }

enum YouTubeServerRules {

    // MARK: What the server says

    static func decodeListing(_ data: Data, status: Int) -> YouTubeListing? {
        guard status == 200, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let items = o["channels"] as? [[String: Any]] ?? []
        let channels: [YouTubeConnectedChannel] = items.compactMap { d in
            guard let id = d["id"] as? String, !id.isEmpty else { return nil }
            let avatar = (d["avatar"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return YouTubeConnectedChannel(id: id, name: d["name"] as? String ?? "", avatarURL: avatar,
                                           needsReconnect: d["needsReconnect"] as? Bool ?? false)
        }
        let app = o["app"] as? [String: Any]
        return YouTubeListing(configured: o["configured"] as? Bool ?? true, channels: channels,
                              ownApp: app?["own"] as? Bool ?? false, clientIdTail: app?["clientIdTail"] as? String ?? "",
                              problem: (o["problem"] as? String).flatMap(YouTubeAppProblem.init(rawValue:)))
    }

    enum ConnectAnswer: Equatable {
        case open(URL)
        /// The server would not start a connect; `message` is its own plain sentence, or ours.
        case refused(problem: YouTubeAppProblem?, message: String)
        case failed
    }

    static func decodeConnect(_ data: Data, status: Int) -> ConnectAnswer {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if status == 200, let s = o["url"] as? String, let url = URL(string: s), url.scheme == "https" || url.scheme == "http" {
            return .open(url)
        }
        let said = (o["message"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        switch (status, o["error"] as? String) {
        case (409, "own_app_broken"): return .refused(problem: .ownAppBroken, message: said.isEmpty ? Words.ownAppBroken : said)
        case (503, "greenroom_app_broken"): return .refused(problem: .greenroomAppBroken, message: said.isEmpty ? Words.greenroomAppBroken : said)
        default: return .failed
        }
    }

    enum TokenAnswer: Equatable {
        case token(String, expiresAt: Date)
        /// 410: the sign-in is gone or no longer good.
        case reconnect
        /// 404: the account has no such channel.
        case missing
        case failed
    }

    static func decodeToken(_ data: Data, status: Int) -> TokenAnswer {
        switch status {
        case 200:
            guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let token = o["accessToken"] as? String, !token.isEmpty, let ms = o["expiresAt"] as? Double else { return .failed }
            return .token(token, expiresAt: Date(timeIntervalSince1970: ms / 1000))
        case 410: return .reconnect
        case 404: return .missing
        default: return .failed
        }
    }

    // MARK: The token cache

    /// Access tokens by channel, kept until 60 seconds before they expire.
    struct TokenCache: Equatable {
        static let margin: TimeInterval = 60
        private var entries: [String: (token: String, expiresAt: Date)] = [:]

        static func == (a: TokenCache, b: TokenCache) -> Bool {
            a.entries.keys.sorted() == b.entries.keys.sorted()
                && a.entries.keys.allSatisfy { a.entries[$0]?.token == b.entries[$0]?.token && a.entries[$0]?.expiresAt == b.entries[$0]?.expiresAt }
        }

        func valid(channelID: String, now: Date) -> String? {
            guard let e = entries[channelID], e.expiresAt.timeIntervalSince(now) > Self.margin else { return nil }
            return e.token
        }
        mutating func store(_ token: String, expiresAt: Date, channelID: String) { entries[channelID] = (token, expiresAt) }
        mutating func forget(channelID: String) { entries[channelID] = nil }
        mutating func forgetAll() { entries = [:] }
    }

    // MARK: Connecting

    static let pollEvery: TimeInterval = 3
    static let pollFor: TimeInterval = 180
    static let refreshEvery: TimeInterval = 30

    /// The connect is done when a channel is there that was not, or one that needed reconnecting no longer does.
    static func connectFinished(before: [YouTubeConnectedChannel], now: [YouTubeConnectedChannel]) -> Bool {
        let known = Set(before.map(\.id))
        let stale = Set(before.filter(\.needsReconnect).map(\.id))
        return now.contains { !known.contains($0.id) || (stale.contains($0.id) && !$0.needsReconnect) }
    }

    // MARK: Which channel

    /// The default channel among `list`: the one with `defaultID`, else the first usable one, else the first.
    static func defaultChannel(in list: [YouTubeConnectedChannel], defaultID: String) -> YouTubeConnectedChannel? {
        list.first { $0.id == defaultID } ?? list.first { !$0.needsReconnect } ?? list.first
    }

    /// The channel an upload, rename or delete uses. A named channel is that one or none: never another in its place
    /// (account-safety.md AM1). No name (old records, or "legacy" from the 1.16 sign-in) is the default.
    static func resolved(requested: String?, in list: [YouTubeConnectedChannel], defaultID: String) -> YouTubeConnectedChannel? {
        if let requested, !requested.isEmpty, requested != "legacy" { return list.first { $0.id == requested } }
        return defaultChannel(in: list, defaultID: defaultID)
    }

    /// The request names a channel that is not connected.
    static func isMissing(requested: String?, in list: [YouTubeConnectedChannel]) -> Bool {
        guard let requested, !requested.isEmpty, requested != "legacy" else { return false }
        return !list.contains { $0.id == requested }
    }

    /// The upload sheet starts on the default channel that can take an upload.
    static func initialSelection(_ list: [YouTubeConnectedChannel], defaultID: String) -> String? {
        let usable = list.filter { !$0.needsReconnect }
        return defaultChannel(in: usable, defaultID: defaultID)?.id
    }

    static func displayName(_ c: YouTubeConnectedChannel) -> String {
        let name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "YouTube channel" : name
    }

    // MARK: Moving off the old Mac-only sign-in

    /// The 1.16 sign-in remains usable until the account has a channel.
    static func legacyChannel(saved: YouTubeChannel?, tokenPresent: Bool, serverChannelCount: Int) -> YouTubeConnectedChannel? {
        guard tokenPresent, serverChannelCount == 0, let saved else { return nil }
        return YouTubeConnectedChannel(id: saved.id.isEmpty ? "legacy" : saved.id, name: saved.name, avatarURL: saved.avatarURL)
    }
    /// A 1.16 channel without an ID uses a display sentinel, not a real YouTube channel ID.
    static func recordedChannelID(_ id: String?) -> String? { id == "legacy" ? nil : id }
    static func legacyClientIsShared(issuedBy: String?) -> Bool { issuedBy == "shared" }
    static func warnAutomaticUpload(automatic: Bool, ready: Bool) -> Bool { automatic && !ready }
    static func offerMove(signedIn: Bool, tokenPresent: Bool, serverChannelCount: Int?, offered: Bool) -> Bool {
        signedIn && tokenPresent && serverChannelCount == 0 && !offered
    }

    enum Migration: Equatable {
        case nothing
        /// Tell the person, once: the old sign-in is gone, connect again.
        case showNotice
        /// The account has a channel now: revoke the old token and delete it.
        case cleanUp
    }

    /// `serverChannels`: how many the account holds; nil when that is not known yet (signed in, no answer).
    static func migration(oldTokenPresent: Bool, noticeShown: Bool, serverChannels: Int?) -> Migration {
        guard oldTokenPresent, let serverChannels else { return .nothing }
        if serverChannels > 0 { return .cleanUp }
        return noticeShown ? .nothing : .showNotice
    }

    /// The old per-channel Keychain keys, from the ids the Mac had saved, plus the plain key from before channels were listed.
    static func oldTokenKeys(savedChannelIDs: [String]) -> [String] {
        let base = "youtubeRefreshToken"
        return [base] + savedChannelIDs.filter { !$0.isEmpty && $0 != "legacy" }.map { "\(base).\($0)" }
    }

    // MARK: Words

    enum Words {
        static let signedOut = "Sign in to Greenroom to connect YouTube"
        static let signInFirst = "Sign in to Greenroom first."
        static let checking = "Checking YouTube\u{2026}"
        static let noChannel = "No channel connected"
        static let waiting = "Waiting for Google in your browser. Finish there first."
        static let notSetUp = "Connecting YouTube isn\u{2019}t set up on Greenroom\u{2019}s server yet."
        static let ownAppBroken = "Your own Google app no longer works (it was deleted or its secret changed)."
        static let greenroomAppBroken = "Greenroom\u{2019}s YouTube connection isn\u{2019}t working right now. Try again later."
        static let removeOwnFirst = "Remove your own Google app first."
        static let notice = "YouTube is now shared with your Greenroom account on the web. Connect once more."
        static let connectFailed = "Couldn\u{2019}t start the connection. Check the internet connection and try again."
        static let signInTitle = "Sign in to Greenroom"
        static let reconnectNote = "Needs to be connected again."
        static let useOwnTitle = "Use your own Google app\u{2026}"
        static let removeOwnTitle = "Remove"

        static let greenroomApp = "Using Greenroom\u{2019}s Google app"
        static func ownApp(tail: String) -> String {
            tail.isEmpty ? "Using your own Google app" : "Using your own Google app (\(tail))"
        }
        static func channels(count: Int, firstName: String?) -> String {
            switch count {
            case 0: return noChannel
            case 1: return "Connected as \(firstName ?? "your channel")"
            default: return "\(count) channels connected"
            }
        }
    }

    // MARK: Settings, as one value

    struct Facts: Equatable {
        var signedIn: Bool
        /// nil until the first answer.
        var listing: YouTubeListing?
        var connecting = false
        var defaultID = ""
        var notice = false
    }

    enum RowAction: Equatable { case makeDefault, reconnect, disconnect }

    struct Row: Equatable, Identifiable {
        var id: String
        var name: String
        var avatarURL: String?
        var isDefault: Bool
        var needsReconnect: Bool
        var actions: [RowAction]
    }

    struct ConnectButton: Equatable {
        var title: String
        /// Why it is faded; nil when it can run.
        var reason: String?
    }

    struct ProblemLine: Equatable {
        var message: String
        /// Remove the own app; nil when there is nothing to do.
        var canRemoveOwnApp: Bool
    }

    struct Page: Equatable {
        var status: String
        var tone: YouTubeStatusTone
        /// Show the Sign in to Greenroom button.
        var offersSignIn: Bool
        var rows: [Row]
        /// nil while signed out.
        var connect: ConnectButton?
        var ownAppLine: String?
        var problem: ProblemLine?
        var notice: String?
        /// "Use your own Google app…": nothing own is saved and nothing is wrong.
        var offersOwnAppSetup: Bool
        /// An upload can start now.
        var readyToUpload: Bool
        var connecting: Bool
        /// Signed in, listed, and no own Google app: the card says Greenroom’s is in use.
        var usesGreenroomApp = false
    }

    static func page(_ f: Facts) -> Page {
        guard f.signedIn else {
            return Page(status: Words.signedOut, tone: .waiting,
                        offersSignIn: true, rows: [], connect: nil, ownAppLine: nil, problem: nil,
                        notice: f.notice ? Words.notice : nil, offersOwnAppSetup: false, readyToUpload: false, connecting: false)
        }
        guard let l = f.listing else {
            return Page(status: Words.checking, tone: .waiting, offersSignIn: false, rows: [],
                        connect: ConnectButton(title: "Connect YouTube", reason: Words.checking), ownAppLine: nil, problem: nil,
                        notice: f.notice ? Words.notice : nil, offersOwnAppSetup: false, readyToUpload: false, connecting: f.connecting)
        }
        let chosen = defaultChannel(in: l.channels, defaultID: f.defaultID)?.id
        let rows = l.channels.map { c in
            Row(id: c.id, name: displayName(c), avatarURL: c.avatarURL, isDefault: c.id == chosen && l.channels.count > 1,
                needsReconnect: c.needsReconnect,
                actions: (c.id == chosen || l.channels.count < 2 || c.needsReconnect ? [] : [.makeDefault])
                    + (c.needsReconnect ? [.reconnect] : []) + [.disconnect])
        }
        let usable = l.channels.filter { !$0.needsReconnect }
        let status: String, tone: YouTubeStatusTone
        if let p = l.problem, usable.isEmpty || p == .greenroomAppBroken {
            (status, tone) = (p == .ownAppBroken ? "Your own Google app isn\u{2019}t working" : "YouTube isn\u{2019}t working right now", .problem)
        } else if !l.channels.isEmpty && usable.isEmpty {
            (status, tone) = ("Reconnect YouTube", .problem)
        } else {
            (status, tone) = (Words.channels(count: usable.count, firstName: usable.first.map(displayName)), usable.isEmpty ? .waiting : .good)
        }
        let problem: ProblemLine? = l.problem.map {
            $0 == .ownAppBroken ? ProblemLine(message: Words.ownAppBroken, canRemoveOwnApp: true)
                                : ProblemLine(message: Words.greenroomAppBroken, canRemoveOwnApp: false)
        }
        let reason: String?
        if f.connecting { reason = Words.waiting }
        else if !l.configured { reason = Words.notSetUp }
        else if l.problem == .ownAppBroken { reason = Words.removeOwnFirst }
        else if l.problem == .greenroomAppBroken { reason = Words.greenroomAppBroken }
        else { reason = nil }
        return Page(status: status, tone: tone, offersSignIn: false, rows: rows,
                    connect: ConnectButton(title: l.channels.isEmpty ? "Connect YouTube" : "Add a channel", reason: reason),
                    ownAppLine: l.ownApp && l.problem != .ownAppBroken ? Words.ownApp(tail: l.clientIdTail) : nil,
                    problem: problem, notice: f.notice ? Words.notice : nil,
                    offersOwnAppSetup: !l.ownApp && l.problem == nil && l.configured,
                    readyToUpload: !usable.isEmpty && l.problem == nil, connecting: f.connecting,
                    usesGreenroomApp: !l.ownApp && l.problem != .greenroomAppBroken)
    }

    static func title(_ a: RowAction) -> String {
        switch a {
        case .makeDefault: return "Make default"
        case .reconnect: return "Reconnect"
        case .disconnect: return "Disconnect"
        }
    }

    static func help(_ a: RowAction, channel: String) -> String {
        switch a {
        case .makeDefault: return "Uploads start on \(channel), and automatic uploads go there."
        case .reconnect: return "Opens Google in your browser to connect \(channel) again."
        case .disconnect: return "Disconnects \(channel) from your Greenroom account, here and on the web. Videos already on YouTube stay."
        }
    }

    static let defaultTag = "Default"
    static let addHint = "Brand-account channels you own or manage show up when Google asks which channel. Channels you were only added to in YouTube Studio can\u{2019}t take uploads from apps; the owner can make you a manager of the brand account."
}

/// Making your own Google app, step by step: the setup guide's own-app part.
enum YouTubeCloudGuide {
    static let url = URL(string: "https://console.cloud.google.com/apis/credentials")!
    static let linkTitle = "Open Google Cloud"
    static let steps = [
        "In Google Cloud, choose or create a project.",
        "In APIs & Services \u{2192} Library, turn on YouTube Data API v3.",
        "Set up the OAuth consent screen. While it is in Testing, add your Google account as a test user.",
        "In Credentials, create an OAuth client ID of type Web application.",
        "Paste its Client ID and Client Secret here. They are saved to your Greenroom account.",
    ]
    static let testingNote = "While the Google project is in Testing, the connection lasts seven days. Publish it in the consent screen to keep it."
    static let clientHelp = "From a Google Cloud OAuth client with YouTube Data API v3 turned on. While the Google project is in Testing, the connection lasts seven days."
}
