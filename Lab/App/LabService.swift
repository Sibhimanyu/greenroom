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

    /// The service turns away a Mac app older than its minimum (server `mac-version.js`, 426). Lab counts its own
    /// versions from 0.1, so it says which Greenroom protocol it speaks, and its own version beside it.
    static let protocolVersion = "2.0.0"
    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    static func identify(_ request: inout URLRequest) {
        request.setValue(protocolVersion, forHTTPHeaderField: "X-Greenroom-Version")
        request.setValue(appVersion, forHTTPHeaderField: "X-Greenroom-Lab")
    }

    /// The page for one uploaded recording.
    static func sessionLink(_ sessionID: String, origin: String = LabService.origin) -> URL? {
        var c = URLComponents(string: origin + "/app/lab/session/")
        c?.queryItems = [URLQueryItem(name: "id", value: sessionID)]
        return c?.url
    }
}
