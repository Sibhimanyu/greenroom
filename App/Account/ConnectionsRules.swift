//
//  ConnectionsRules.swift
//  Greenroom
//
//  Pure rules for Connections under the Greenroom account (docs/specs/connections.md, phase 1): the services, the list the server
//  sends, the own-app fields (Zoom's two apps, YouTube's Google app) as plain dictionaries, and the one decision made when this
//  Mac signs in: fill this Mac from the account, send this Mac's to the account, or ask. Foundation only; the network, the
//  Keychain and the coordinator are in ConnectionsStore. Secrets are values here only because the Mac must carry them; nothing
//  in this file prints or logs one.
//
import Foundation

enum ConnectionsRules {
    enum Service: String, CaseIterable {
        case zoom, youtube, workdrive
        var title: String { switch self { case .zoom: "Zoom"; case .youtube: "YouTube"; case .workdrive: "WorkDrive" } }
        /// Zoom and YouTube keep "your own app" credentials in the account; WorkDrive does not.
        var hasOwnApp: Bool { self != .workdrive }
    }

    typealias Fields = [String: String]

    /// The keys the server stores per service (server/questions/appsail/connections-rules.js `OWN_APP`).
    static func ownAppKeys(_ s: Service) -> [String] {
        switch s {
        case .zoom: ["sdkClientId", "sdkClientSecret", "s2sAccountId", "s2sClientId", "s2sClientSecret"]
        case .youtube: ["clientId", "clientSecret"]
        case .workdrive: []
        }
    }

    /// Known keys only, trimmed, empties dropped: the shape two sets are compared in.
    static func normalized(_ f: Fields, _ s: Service) -> Fields {
        var out: Fields = [:]
        for k in ownAppKeys(s) {
            let v = (f[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { out[k] = v }
        }
        return out
    }

    // MARK: What the server sends

    struct Row: Equatable {
        var service: Service
        var connected: Bool
        var configured: Bool
        var label: String
        var since: Date?
        var ownAppSet: Bool
        var ownAppBroken: Bool
        /// The account's verdict on a service's setup ("own_app_broken"), nil when none.
        var problem: String? = nil
    }
    struct Listing: Equatable {
        var vaultReady: Bool
        var rows: [Row]
        func row(_ s: Service) -> Row? { rows.first { $0.service == s } }
    }

    /// GET /api/account/connections. nil for any answer that is not a good list.
    static func decodeList(_ data: Data, status: Int) -> Listing? {
        guard status == 200, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = o["services"] as? [[String: Any]] else { return nil }
        let rows: [Row] = list.compactMap { d in
            guard let id = d["id"] as? String, let s = Service(rawValue: id) else { return nil }
            let own = d["ownApp"] as? [String: Any]
            let since = (d["since"] as? Double).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
            return Row(service: s, connected: d["connected"] as? Bool ?? false, configured: d["configured"] as? Bool ?? true,
                       label: d["label"] as? String ?? "", since: since,
                       ownAppSet: own?["set"] as? Bool ?? false, ownAppBroken: own?["broken"] as? Bool ?? false,
                       problem: d["problem"] as? String)
        }
        return Listing(vaultReady: o["vaultReady"] as? Bool ?? false, rows: rows)
    }

    /// GET /api/account/connections/own-app (only a device token gets it): the account's fields per service, normalized.
    /// `broken` services (the server cannot read them) are left out so they are never mistaken for "empty".
    static func decodePull(_ data: Data, status: Int) -> [Service: Fields]? {
        guard status == 200, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let apps = o["ownApps"] as? [String: Any] else { return nil }
        var out: [Service: Fields] = [:]
        for s in Service.allCases where s.hasOwnApp {
            guard let a = apps[s.rawValue] as? [String: Any], a["broken"] as? Bool != true else { continue }
            let raw = (a["fields"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
            out[s] = normalized(raw, s)
        }
        return out
    }

    /// What the account says about one service's own app on pull: its fields, and when it was removed (ms since 1970) if a
    /// tombstone is all it holds.
    struct Pulled: Equatable {
        var fields: Fields
        var removedAt: Double?
    }

    /// Like `decodePull`, but keeps the tombstone: `{removed:true, at}` (server/questions/appsail/connections.js).
    static func decodePulled(_ data: Data, status: Int) -> [Service: Pulled]? {
        guard status == 200, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let apps = o["ownApps"] as? [String: Any] else { return nil }
        var out: [Service: Pulled] = [:]
        for s in Service.allCases where s.hasOwnApp {
            guard let a = apps[s.rawValue] as? [String: Any], a["broken"] as? Bool != true else { continue }
            let raw = (a["fields"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
            let removed = a["removed"] as? Bool == true
            let at = (a["at"] as? Double) ?? (a["at"] as? Int).map(Double.init)
            out[s] = Pulled(fields: normalized(raw, s), removedAt: removed ? (at ?? 0) : nil)
        }
        return out
    }

    /// The body of a save: every key, "" for the ones this Mac does not have, so a field cleared here is cleared in the account.
    static func pushBody(_ local: Fields, _ s: Service) -> Data {
        let n = normalized(local, s)
        var fields: Fields = [:]
        for k in ownAppKeys(s) { fields[k] = n[k] ?? "" }
        return (try? JSONSerialization.data(withJSONObject: ["fields": fields])) ?? Data("{}".utf8)
    }

    // MARK: Signing in: whose copy wins

    enum Decision: Equatable {
        case nothing
        /// The account has them and this Mac has none: fill this Mac.
        case fillLocal(Fields)
        /// This Mac has them and the account has none: save them to the account.
        case upload(Fields)
        /// Both have them and they differ: ask once.
        case ask
    }

    static func decide(local: Fields, server: Fields, _ s: Service) -> Decision {
        let l = normalized(local, s), r = normalized(server, s)
        if l == r { return .nothing }
        if l.isEmpty { return .fillLocal(r) }
        if r.isEmpty { return .upload(l) }
        return .ask
    }

    // MARK: The account is the single truth: a removal sticks

    enum KeySharing: String { case account, macOnly }

    // AM4: the choice and the edit times are each account's own.
    static func keySharingKey(_ s: Service, account: String?) -> String { "connections.keySharing.\(s.rawValue)" + (account.map { ".\($0)" } ?? "") }
    static func editedAtKey(_ s: Service, account: String?) -> String { "connections.ownAppEditedAt.\(s.rawValue)" + (account.map { ".\($0)" } ?? "") }

    /// The per-Mac values of an earlier build go to the account signed in at the first launch of this one. `account` nil: nobody
    /// was, so they are forgotten and whoever signs in is asked.
    static func assignOwnAppValues(_ defaults: UserDefaults, to account: String?) {
        for s in Service.allCases where s.hasOwnApp {
            for (old, new) in [(keySharingKey(s, account: nil), account.map { keySharingKey(s, account: $0) }),
                               (editedAtKey(s, account: nil), account.map { editedAtKey(s, account: $0) })] {
                if let new, defaults.object(forKey: new) == nil, let value = defaults.object(forKey: old) { defaults.set(value, forKey: new) }
                defaults.removeObject(forKey: old)
            }
        }
    }
    static func mayPushKeys(_ choice: KeySharing?) -> Bool { choice == .account }
    static func askToShareKeys(choice: KeySharing?, hasLocalKeys: Bool, signedIn: Bool) -> Bool {
        signedIn && hasLocalKeys && choice == nil
    }
    static func keySharingQuestion(_ service: Service) -> String {
        "Save your \(service.title) app keys to your Greenroom account so they work on the web and your other Macs?"
    }

    enum PullDecision: Equatable {
        case nothing
        case fillLocal(Fields)
        /// The account removed it after this Mac last edited it: clear this Mac's fields and do not push.
        case clearLocal
        case upload(Fields)
        case ask
    }

    /// The decision on pull. `editedAt` is when a person last edited this service's fields on this Mac (ms), nil if never recorded.
    /// A tombstone newer than the last edit clears this Mac. This Mac pushes only what a person edited here; the one exception is
    /// the migration: fields with no recorded edit and an account with no row and no tombstone are sent once (first-time sync).
    static func decidePull(local: Fields, server: Pulled, editedAt: Double?, _ s: Service) -> PullDecision {
        let l = normalized(local, s)
        if let removed = server.removedAt {
            if editedAt == nil || editedAt! < removed { return l.isEmpty ? .nothing : .clearLocal }
            return l.isEmpty ? .nothing : .upload(l)
        }
        let r = normalized(server.fields, s)
        if l == r { return .nothing }
        if l.isEmpty { return .fillLocal(r) }
        if r.isEmpty { return .upload(l) }   // edited here, or the migration: both are sent
        return .ask
    }

    /// The two buttons of the question, in words a person can answer.
    static let useAccountButton = "Use the ones saved in your Greenroom account"
    static let keepThisMacButton = "Keep this Mac\u{2019}s and save them to the account"
    static func conflictText(_ s: Service) -> String {
        "This Mac and your Greenroom account have different details for your own \(s.title) app."
    }

    // MARK: Words for Settings > Connections

    /// One line under a service: what the account holds, in plain words.
    static func statusLine(_ s: Service, row: Row?, localSet: Bool) -> String {
        switch s {
        case .workdrive:
            guard let row else { return "Checking\u{2026}" }
            if !row.configured { return "Not set up on the server yet." }
            return row.connected ? (row.label.isEmpty ? "Connected" : "Connected \u{00B7} \(row.label)") : "Not connected"
        case .zoom, .youtube:
            let inAccount = row?.ownAppSet ?? false
            switch (inAccount, localSet) {
            case (true, true): return "Your own app is saved in your Greenroom account and set up on this Mac."
            case (true, false): return "Your own app is saved in your Greenroom account."
            case (false, true): return "Your own app is set up on this Mac only."
            case (false, false): return "No app set up yet."
            }
        }
    }
    static let comingSoonNote = "Signing in from your account is coming soon. For now this Mac keeps its own sign-in."
}

// MARK: Settings > Connections: one status word per connector (docs/specs/connections-ux.md)

extension ConnectionsRules {
    /// What the sidebar and the page header say about one connector, in one word or short phrase.
    enum ConnectorState: Equatable {
        /// Works, and (when there is a Greenroom account to keep it in) the account holds it.
        case connected
        /// Nothing to use yet: Connect it or set up your own app.
        case setUpNeeded
        /// The way in is not open yet (Zoom's own sign-in, waiting for Zoom's review).
        case comingSoon
        /// Works on this Mac, but nobody is signed in to Greenroom, so no other Mac has it.
        case thisMacOnly

        var word: String {
            switch self {
            case .connected: "Connected"
            case .setUpNeeded: "Set up needed"
            case .comingSoon: "Coming soon"
            case .thisMacOnly: "On this Mac only"
            }
        }
    }

    /// `ready`: the connector works on this Mac now. `accountAvailable`: the build has the Account tab at all (a build without it
    /// cannot sign in, so "only on this Mac" would point at nothing). `signedIn`: signed in to Greenroom.
    static func connectorState(ready: Bool, signedIn: Bool, accountAvailable: Bool) -> ConnectorState {
        guard ready else { return .setUpNeeded }
        return accountAvailable && !signedIn ? .thisMacOnly : .connected
    }

    /// The one quiet line under the connectors while signed out (and only where signing in exists).
    static let signedOutLine = "Sign in to Greenroom to keep these on every Mac."
    static let signedOutButton = "Sign in to Greenroom"

    /// Zoom's sign-in with Greenroom's own app, as a second line under the Zoom header.
    static let zoomSignInSoon = "Sign in with Zoom: coming soon, waiting for Zoom\u{2019}s review. Your own Zoom app works today."

    /// YouTube's header line: the channels, plainly.
    static func channelsLine(count: Int, firstName: String?) -> String {
        switch count {
        case 0: return "No channel connected"
        case 1: return "Connected as \(firstName ?? "your channel")"
        default: return "\(count) channels connected"
        }
    }

    /// The Settings tab id that holds the connectors.
    static let tabID = "connections"

    /// A deep link's id ("zoom", "youtube", "workdrive", or "connections" for the first one): the connector it opens.
    /// nil for any other tab id.
    static func connector(forTabID id: String) -> Service? {
        switch id {
        case "zoom": .zoom
        case "youtube": .youtube
        case "workdrive": .workdrive
        case tabID: .zoom
        default: nil
        }
    }

    /// The connectors the build lists. WorkDrive is held by the account, so a build without the Account tab leaves it out.
    static func listed(accountAvailable: Bool) -> [Service] {
        accountAvailable ? [.zoom, .youtube, .workdrive] : [.zoom, .youtube]
    }

    /// A neutral icon per connector (no logos: DESIGN.md keeps third-party marks out).
    static func symbol(_ s: Service) -> String {
        switch s {
        case .zoom: "video.bubble"
        case .youtube: "play.rectangle.fill"
        case .workdrive: "externaldrive.badge.icloud"
        }
    }
}

// MARK: The setup guide: Sign in, then Connect your services (docs/specs/connections-ux.md)

extension ConnectionsRules {
    /// One card on the guide's "Connect your services" step.
    struct GuideCard: Equatable, Identifiable {
        var service: Service
        var state: ConnectorState
        /// One plain line: what it is for, or who it is connected as.
        var line: String
        /// The card's one button.
        var primary: String
        /// Why the button is faded (WorkDrive needs a Greenroom sign-in first); nil when it works.
        var primaryReason: String?
        var skipped = false
        var id: String { service.rawValue }
    }

    struct GuideFacts: Equatable {
        var signedIn = false
        var accountAvailable = true
        var zoomReady = false
        var zoomLine = ""
        var youtubeChannels = 0
        var youtubeFirstName: String?
        var workDriveReady = false
        var workDriveConnecting = false
        var skipped: Set<Service> = []
    }

    /// The cards, top to bottom. WorkDrive is held by the account, so a build without the Account tab shows two.
    static func guideCards(_ f: GuideFacts) -> [GuideCard] {
        listed(accountAvailable: f.accountAvailable).map { s in
            var card: GuideCard
            switch s {
            case .zoom:
                card = GuideCard(service: s, state: connectorState(ready: f.zoomReady, signedIn: f.signedIn, accountAvailable: f.accountAvailable),
                                 line: f.zoomReady ? f.zoomLine : "Runs your meetings. Greenroom\u{2019}s own Zoom sign-in is coming soon, so set up your own Zoom app.",
                                 primary: f.zoomReady ? "Edit setup\u{2026}" : "Set up your own Zoom app")
            case .youtube:
                // YouTube is held by the account, like WorkDrive: nobody signed in means sign in first.
                card = GuideCard(service: s, state: f.signedIn ? connectorState(ready: f.youtubeChannels > 0, signedIn: true, accountAvailable: true) : .setUpNeeded,
                                 line: f.youtubeChannels > 0 ? channelsLine(count: f.youtubeChannels, firstName: f.youtubeFirstName)
                                                             : "Optional. Upload recordings to your channels.",
                                 primary: f.youtubeChannels > 0 ? "Add a channel" : "Connect YouTube",
                                 primaryReason: f.signedIn ? nil : "Sign in to Greenroom first.")
            case .workdrive:
                let ready = f.workDriveReady
                card = GuideCard(service: s, state: f.signedIn ? connectorState(ready: ready, signedIn: true, accountAvailable: true) : .setUpNeeded,
                                 line: ready ? "Your sessions are kept in your own WorkDrive."
                                             : "Optional. Keep sessions in your own Zoho WorkDrive and share them.",
                                 primary: f.workDriveConnecting ? "Finish in your browser\u{2026}" : (ready ? "Connected" : "Connect WorkDrive"),
                                 primaryReason: !f.signedIn ? "Sign in to Greenroom first." : (ready ? "Already connected." : nil))
            }
            card.skipped = f.skipped.contains(s) && card.state == .setUpNeeded
            return card
        }
    }

    /// The Sign in step's and the Connect step's words.
    static let guideAccountTitle = "Sign in to Greenroom"
    static let guideAccountWhy = "Optional. Signing in keeps your connections and your sessions with your Greenroom account, so every Mac you sign in on has them. Skip it and everything still works on this Mac."
    static let guideConnectTitle = "Connect your services"
    static let guideConnectWhy = "Zoom runs your meetings. YouTube and WorkDrive are optional. Skip any of them now; they are all in Settings \u{2192} Connections later."
    static func guideNextTitle(onAccountPage signedIn: Bool) -> String { signedIn ? "Connect your services" : "Skip for now" }
}
