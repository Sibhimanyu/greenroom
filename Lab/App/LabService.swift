//
//  LabService.swift
//
//  Where Lab's web calls go (docs/specs/lab-web.md LW5): the two addresses Greenroom uses (Debug is the Development
//  service, Release the real one) and what a request says about itself. Foundation only.
//
import Foundation

enum LabService {
    static let productionOrigin = "https://greenroom.catalystappsail.in"
    static let developmentOrigin = "https://greenroom-50047860247.development.catalystappsail.in"
#if DEBUG
    static let origin = developmentOrigin
#else
    static let origin = productionOrigin
#endif

    /// Lab says which Lab it is, and nothing about Greenroom's versions: the service's Mac-version gate knows this header.
    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    static func identify(_ request: inout URLRequest) {
        request.setValue(appVersion, forHTTPHeaderField: "X-Greenroom-Lab")
    }

    /// Said when the service answers 426: it does not know this Lab yet.
    static let oldServerLine = "The server needs an update before Lab can sign in."

    /// The page for one uploaded recording.
    static func sessionLink(_ sessionID: String, origin: String = LabService.origin) -> URL? {
        var c = URLComponents(string: origin + "/app/lab/session/")
        c?.queryItems = [URLQueryItem(name: "id", value: sessionID)]
        return c?.url
    }
}
