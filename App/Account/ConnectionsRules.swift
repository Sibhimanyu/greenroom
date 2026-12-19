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
                       ownAppSet: own?["set"] as? Bool ?? false, ownAppBroken: own?["broken"] as? Bool ?? false)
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

    /// The two buttons of the question, in words a person can answer.
    static let useAccountButton = "Use the ones saved in your Greenroom account"
    static let keepThisMacButton = "Keep this Mac\u{2019}s and save them to the account"
    static func conflictText(_ s: Service) -> String {
        "This Mac and your Greenroom account have different details for your own \(s.title) app."
    }

    // MARK: Words for the Account tab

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
