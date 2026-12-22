//
//  ZoomPresenceRules.swift
//  Greenroom
//
//  Zoom on this Mac, told to the account (docs/specs/connect-when-needed.md CM30 to CM34; Tests/ZoomPresenceTests.swift). The Mac says
//  whether Zoom works here, as whom, and whether its own Zoom app keys were turned down when it last tried them. The web Account
//  page shows it ("Zoom: connected on your Mac (name) · checked 2:05 pm"). Foundation only. `ConnectionsStore` sends it.
//
import Foundation

enum ZoomPresenceRules {
    /// What the last try of the own Zoom app keys said. `unknown`: not tried since they were typed, or the try never reached Zoom.
    enum Health: Equatable { case unknown, ok, ownAppBroken }

    /// Why the Meeting SDK's sign-in failed, as far as the keys go.
    enum AuthFailure: Equatable {
        /// Zoom refused the key and secret, or a token could not be made from them.
        case keysRefused
        /// The network, a timeout, the SDK not starting: says nothing about the keys.
        case other
    }

    /// A failure counts against the keys only when this Mac signs with its own keys and Zoom refused them. Success clears it.
    static func health(afterFailure f: AuthFailure, usingOwnKeys: Bool, before: Health) -> Health {
        guard usingOwnKeys, f == .keysRefused else { return before }
        return .ownAppBroken
    }
    static func health(afterSuccessUsingOwnKeys own: Bool, before: Health) -> Health { own ? .ok : before }

    struct Report: Equatable {
        var connected: Bool
        var name: String
        var ownAppBroken: Bool
    }

    /// `route`: Zoom works here (a sign-in or both own apps filled in). `account`: who the Greenroom Zoom app is signed in as, if it is.
    static func report(usable: Bool, account: String?, usingOwnApps: Bool, health: Health) -> Report {
        let name = (account ?? "").trimmingCharacters(in: .whitespaces)
        return Report(connected: usable, name: usable ? (name.isEmpty ? (usingOwnApps ? "your own Zoom app" : "") : name) : "",
                      ownAppBroken: usingOwnApps && health == .ownAppBroken)
    }

    /// `POST /api/account/connections/zoom/presence`.
    static func body(_ r: Report, at: Date) -> Data {
        let o: [String: Any] = ["connected": r.connected, "name": String(r.name.prefix(80)), "at": Int(at.timeIntervalSince1970 * 1000),
                                "ownAppBroken": r.ownAppBroken]
        return (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8)
    }

    /// Sent when it changed, and again every 20 minutes so "checked" stays honest.
    static let refreshEvery: TimeInterval = 20 * 60
    static func shouldSend(last: (report: Report, at: Date)?, now: Report, at: Date) -> Bool {
        guard let last else { return true }
        return last.report != now || at.timeIntervalSince(last.at) >= refreshEvery
    }

    // MARK: Words

    static let brokenTitle = "Zoom turned down your own Zoom app"
    static let brokenDetail = "A key is wrong or the app was deleted. Remove the saved details to start again, or fix them in the setup guide."
    static let removeTitle = "Remove"
    /// The Mac's and the account's view agree: show the problem when either says so.
    static func showsBroken(local: Health, account: String?) -> Bool { local == .ownAppBroken || account == "own_app_broken" }
}
