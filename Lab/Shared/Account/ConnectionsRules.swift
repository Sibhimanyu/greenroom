//
//  ConnectionsRules.swift
//
//  Lab's copy of the list half of App/Account/ConnectionsRules.swift: the services the account holds and the words Lab
//  shows for each. Cut: own-app credentials and their sync, Zoom presence, the setup guide. Foundation only.
//
import Foundation

enum ConnectionsRules {
    enum Service: String, CaseIterable {
        case workdrive, youtube, zoom
        var title: String { switch self { case .zoom: "Zoom"; case .youtube: "YouTube"; case .workdrive: "WorkDrive" } }
        /// Only WorkDrive is used by Lab, and only it has Connect (LW2).
        var usedByLab: Bool { self == .workdrive }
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

    // MARK: Words

    static let notUsed = "Not used by Lab"

    /// One line under a connector the account holds but Lab does not use.
    static let cannotCheck = "Can\u{2019}t check right now"

    static func stateLine(_ s: Service, row: Row?, unreachable: Bool = false) -> String {
        guard let row else { return unreachable ? cannotCheck : "Checking\u{2026}" }
        switch s {
        case .workdrive: return row.connected ? (row.label.isEmpty ? "Connected" : "Connected \u{00B7} \(row.label)") : "Not connected"
        case .youtube: return row.connected ? "Connected" : "Not connected"
        case .zoom: return row.connected || row.ownAppSet ? "Set up" : "Not set up"
        }
    }
}
