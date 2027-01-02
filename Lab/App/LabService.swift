//
//  LabService.swift
//
//  Where Lab's web calls go (docs/specs/lab-web.md LW5): sign-in and Lab's own routes go to Lab's server, WorkDrive
//  and the account's connectors to Greenroom's (Debug is the Development one, Release the real one). While Lab's server
//  has no address, sign-in goes to Greenroom's. The token is good at both, and goes to these two hosts and no other
//  (`ServiceClient`). Foundation only.
//
import Foundation

enum LabService {
    static let productionOrigin = "https://greenroom.catalystappsail.in"
    static let developmentOrigin = "https://greenroom-50047860247.development.catalystappsail.in"
    /// Stands in until Lab's web app has its address. While it does, nothing is sent to it, and Upload and Share say
    /// they are not available yet.
    static let placeholderLabOrigin = "https://greenroom-lab.invalid"
#if DEBUG
    static let accountOrigin = developmentOrigin
    static let labOrigin = "https://greenroom-lab-50047860247.development.catalystappsail.in"
#else
    static let accountOrigin = productionOrigin
    static let labOrigin = placeholderLabOrigin
#endif

    /// Whether `origin` is a real address for Lab's server.
    static func hasLabServer(_ origin: String) -> Bool { origin != placeholderLabOrigin }

    /// The sign-in routes Lab's server has (and `link/<code>` under the first). The account's connectors are not among them.
    private static let signInPaths: Set<String> = ["/api/account/link", "/api/account/me", "/api/account/devices/current/revoke"]

    /// Which of the two a route belongs to; nil for any other, which is not sent at all.
    static func origin(for path: String, account: String, lab: String) -> String? {
        if path.hasPrefix("/api/lab/") || path == "/api/labs" || path.hasPrefix("/api/labs/") { return hasLabServer(lab) ? lab : nil }
        if path.hasPrefix("/api/workdrive/") || path == "/api/account/connections" { return account }
        if signInPaths.contains(path) || path.hasPrefix("/api/account/link/") { return hasLabServer(lab) ? lab : account }
        return nil
    }

    /// Lab says which Lab it is, and nothing about Greenroom's versions: the service's Mac-version gate knows this header.
    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    static func identify(_ request: inout URLRequest) {
        request.setValue(appVersion, forHTTPHeaderField: "X-Greenroom-Lab")
    }

    /// Said when the service answers 426: it does not know this Lab yet.
    static let oldServerLine = "The server needs an update before Lab can sign in."

    /// Posted when Lab's server refuses this version (LW13): the update card says so.
    static let updateRequired = Notification.Name("greenroom.lab.updateRequired")

    /// Lab's server's refusal of an old app: 426 `lab_update_required`.
    static func refusesThisVersion(_ status: Int, _ body: Data) -> Bool {
        status == 426 && (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? String == "lab_update_required"
    }

    /// What a 426 says on the sign-in screen.
    static func line426(_ body: Data) -> String {
        refusesThisVersion(426, body) ? "Update Greenroom Lab to go on." : oldServerLine
    }

    /// The page for one uploaded recording; nil while Lab's server has no address.
    static func sessionLink(_ sessionID: String, origin: String = LabService.labOrigin) -> URL? {
        guard hasLabServer(origin) else { return nil }
        var c = URLComponents(string: origin + "/session/")
        c?.queryItems = [URLQueryItem(name: "id", value: sessionID)]
        return c?.url
    }
}
