//
//  LabReleaseCheck.swift
//
//  The newest published agent (docs/specs/lab.md R45): asks GitHub's releases API (unauthenticated) when Lab starts and
//  when Devices opens, at most once an hour, and remembers the answer in Lab's own defaults. Offline or rate limited it
//  says nothing and keeps the last answer.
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

    func latest() async -> LabAgentRelease? {
        let last = defaults.object(forKey: Self.checkedKey) as? Double
        guard LabUpdateRules.shouldCheck(lastChecked: last, now: now()) else { return cached }
        // Stamped before asking, so two callers do not both ask.
        defaults.set(now(), forKey: Self.checkedKey)
        do {
            guard let newest = LabUpdateRules.newest(releasesJSON: try await fetch(LabUpdateRules.releasesAPI)) else { return cached }
            if let cached, cached.version == newest.version { return cached }
            guard let sum = LabUpdateRules.sha256(fromAsset: try await fetch(newest.sumURL)) else { return cached }
            let release = LabAgentRelease(version: newest.version, url: newest.url, sha256: sum)
            defaults.set(try? JSONEncoder().encode(release), forKey: Self.releaseKey)
            return release
        } catch {
            return cached
        }
    }

    nonisolated static func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("GreenroomLab", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
