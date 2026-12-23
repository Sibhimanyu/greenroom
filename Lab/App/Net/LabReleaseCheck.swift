//
//  LabReleaseCheck.swift
//
//  The newest published agent (docs/specs/lab.md R45): reads the site's `lab/latest` file (what the installer reads),
//  falling back to GitHub's releases API, at most every 10 minutes, and remembers the answer in Lab's own defaults. The
//  checksum comes from the release's `.sha256` download, not the API. Offline or rate limited it says nothing and keeps
//  the last answer.
//
import Foundation

@MainActor
final class LabReleaseCheck {
    private static let releaseKey = "labAgentRelease"
    private static let checkedKey = "labAgentReleaseCheckedAt"

    private let defaults: UserDefaults
    private let fetch: (URL) async throws -> Data
    private let now: () -> Double

    init(defaults: UserDefaults = .standard, fetch: @escaping (URL) async throws -> Data = LabReleaseCheck.download,
         now: @escaping () -> Double = { Date().timeIntervalSince1970 }) {
        self.defaults = defaults
        self.fetch = fetch
        self.now = now
    }

    var cached: LabAgentRelease? {
        defaults.data(forKey: Self.releaseKey).flatMap { try? JSONDecoder().decode(LabAgentRelease.self, from: $0) }
    }

    /// `force`: the observer asked (Agent › Check for Updates); the 10-minute pause does not apply.
    func latest(force: Bool = false) async -> LabAgentRelease? {
        let last = defaults.object(forKey: Self.checkedKey) as? Double
        guard force || LabUpdateRules.shouldCheck(lastChecked: last, now: now()) else { return cached }
        // Stamped before asking, so two callers do not both ask.
        defaults.set(now(), forKey: Self.checkedKey)
        do {
            guard let newest = await newestRelease() else { return cached }
            if let cached, cached.version == newest.version { return cached }
            guard let sum = LabUpdateRules.sha256(fromAsset: try await fetch(newest.sumURL)) else { return cached }
            let release = LabAgentRelease(version: newest.version, url: newest.url, sha256: sum)
            defaults.set(try? JSONEncoder().encode(release), forKey: Self.releaseKey)
            return release
        } catch {
            return cached
        }
    }

    private func newestRelease() async -> (version: String, url: String, sumURL: URL)? {
        // The site sits behind a CDN that keeps a file for 10 minutes; a query string asks for a fresh copy.
        if let data = try? await fetch(LabUpdateRules.freshSiteLatest(now: now())), let version = LabUpdateRules.version(fromSiteLatest: data) {
            let url = LabUpdateRules.downloadURL(version: version)
            if let sum = URL(string: url + ".sha256") { return (version, url, sum) }
        }
        guard let listing = try? await fetch(LabUpdateRules.releasesAPI) else { return nil }
        return LabUpdateRules.newest(releasesJSON: listing)
    }

    nonisolated static func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("GreenroomLab", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
