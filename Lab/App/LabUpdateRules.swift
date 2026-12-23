//
//  LabUpdateRules.swift
//
//  Updating a lab laptop's agent from the host (docs/specs/lab.md R45): which release is newest, when a device is older,
//  what its tile says at each step and why Update cannot be pressed. Updates happen only when the person presses Update.
//  Pure: Foundation only; tested in Lab/Tests/LabUpdateRulesTests.swift.
//
import Foundation

/// `x.y.z`, digits only (the agent's rule, `update::parse_version`).
struct LabAgentVersion: Comparable, CustomStringConvertible {
    var major: Int, minor: Int, patch: Int

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.count <= 6 && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        (major, minor, patch) = (Int(parts[0])!, Int(parts[1])!, Int(parts[2])!)
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (a: LabAgentVersion, b: LabAgentVersion) -> Bool { (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) }
}

/// A published agent the host can hand to a device.
struct LabAgentRelease: Codable, Equatable {
    var version: String
    var url: String
    var sha256: String
}

/// The steps a device reports (`agent.update.progress`), in order.
enum LabUpdateStep: String, Equatable, CaseIterable {
    case downloading, checking, installing, restarting

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var order: Int { Self.allCases.firstIndex(of: self)! }
    /// How long the host waits in this step before it says the update stopped answering (the download has its own 10 minute limit).
    var patience: TimeInterval {
        switch self { case .downloading: return 11 * 60; case .checking, .installing: return 180; case .restarting: return 90 }
    }
}

/// Where one device's update is. No entry: none was asked for.
enum LabUpdatePhase: Equatable {
    case updating(LabUpdateStep, target: String)
    case done(String)
    case failed(String)
}

enum LabUpdateEvent: Equatable {
    case progress(LabUpdateStep)
    case failed(String)
    /// The device said hello with this agent version.
    case hello(String)
    case timedOut
}

/// What a tile shows about its agent.
enum LabUpdateDisplay: Equatable {
    case none
    /// `blockReason` non-nil: the button is faded and says why.
    case available(words: String, version: String, blockReason: String?)
    case updating(String)
    case updated(String)
    case failed(reason: String, blockReason: String?)
}

enum LabUpdateRules {
    static let tagPrefix = "lab-agent-v"
    static let releasesAPI = URL(string: "https://api.github.com/repos/Sibhimanyu/greenroom/releases?per_page=100")!
    /// The site's one-line "newest version" file, the same one the installer reads. Asked first: GitHub's API limits
    /// unauthenticated callers per address, and a lab shares one address.
    static let siteLatest = URL(string: "https://sibhimanyu.github.io/greenroom/lab/latest")!
    /// `siteLatest` with a query string that changes every check, so neither URLSession nor the CDN serves an old copy.
    static func freshSiteLatest(now: Double) -> URL {
        URL(string: siteLatest.absoluteString + "?t=\(Int(now))")!
    }
    /// How often the newest version is asked for, at most.
    static let checkInterval: Double = 600

    /// The version in the site's `lab/latest` file, nil when it is not one.
    static func version(fromSiteLatest data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 20, LabAgentVersion(text) != nil, text.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return text
    }

    static func shouldCheck(lastChecked: Double?, now: Double) -> Bool {
        guard let lastChecked else { return true }
        return now - lastChecked >= checkInterval || now < lastChecked
    }

    /// The only address the agent accepts for a version.
    static func downloadURL(version: String) -> String {
        "https://github.com/Sibhimanyu/greenroom/releases/download/\(tagPrefix)\(version)/grlab-macos-\(version).tar.gz"
    }

    /// The newest non-draft `lab-agent-v*` release that has both the archive and its `.sha256` (pre-releases count).
    static func newest(releasesJSON: Data) -> (version: String, url: String, sumURL: URL)? {
        guard let list = (try? JSONSerialization.jsonObject(with: releasesJSON)) as? [[String: Any]] else { return nil }
        let found = list.compactMap { release -> (LabAgentVersion, String, String, URL)? in
            guard release["draft"] as? Bool != true, let tag = release["tag_name"] as? String, tag.hasPrefix(tagPrefix),
                  let version = LabAgentVersion(String(tag.dropFirst(tagPrefix.count))) else { return nil }
            let text = String(tag.dropFirst(tagPrefix.count))
            let names = (release["assets"] as? [[String: Any]] ?? []).compactMap { $0["browser_download_url"] as? String }
            let url = downloadURL(version: text)
            guard names.contains(url), names.contains(url + ".sha256"), let sum = URL(string: url + ".sha256") else { return nil }
            return (version, text, url, sum)
        }
        return found.max { $0.0 < $1.0 }.map { (version: $0.1, url: $0.2, sumURL: $0.3) }
    }

    /// The hash in a `shasum -a 256` file.
    static func sha256(fromAsset data: Data) -> String? {
        guard let first = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).first,
              first.count == 64, first.allSatisfy(\.isHexDigit) else { return nil }
        return first.lowercased()
    }

    static func isOlder(_ installed: String, than latest: String) -> Bool {
        guard let a = LabAgentVersion(installed), let b = LabAgentVersion(latest) else { return false }
        return a < b
    }

    static func availableWords(from installed: String, to latest: String) -> String { "Update available (\(installed) \u{2192} \(latest))" }
    static func buttonTitle(version: String) -> String { "Update to \(version)" }
    static func updatingWords(_ step: LabUpdateStep) -> String { "Updating\u{2026} \(step.title)" }
    static func updatedWords(_ version: String) -> String { "Updated to \(version)" }

    /// Why Update cannot run for a device now, nil when it can.
    static func blockReason(name: String, link: WifiLink, inSession: Bool) -> String? {
        if inSession { return "\(name) is being recorded or controlled. Stop that, then update it." }
        if link == .notConnected { return "\(name) is not on the network. Switch it on and join the same Wi-Fi." }
        return nil
    }

    static func advance(_ phase: LabUpdatePhase?, _ event: LabUpdateEvent) -> LabUpdatePhase? {
        switch (phase, event) {
        case let (.updating(step, target), .progress(next)):
            return .updating(next.order > step.order ? next : step, target: target)
        case let (.updating(step, target), .hello(version)):
            if LabAgentVersion(version) != nil, !isOlder(version, than: target) { return .done(version) }
            // Back before the restart was due: the link merely dropped. After it: the old version is what came up.
            return step == .restarting ? .failed("It came back still on \(version).") : phase
        case let (.updating(step, _), .timedOut):
            return .failed(step == .restarting ? "It did not come back after restarting. Check the laptop." : "The update stopped answering.")
        case let (.updating, .failed(reason)), let (.failed, .failed(reason)):
            return .failed(reason)
        // A rollback heard on a later connection, after this app was restarted.
        case let (nil, .failed(reason)):
            return .failed(reason)
        default:
            return phase
        }
    }

    static func display(installed: String?, latest: String?, phase: LabUpdatePhase?, blockReason: String?) -> LabUpdateDisplay {
        let older = installed.flatMap { i in latest.flatMap { isOlder(i, than: $0) ? (i, $0) : nil } }
        switch phase {
        case .updating(let step, _): return .updating(updatingWords(step))
        case .failed(let reason): return older == nil ? .none : .failed(reason: reason, blockReason: blockReason)
        case .done(let version) where older == nil: return .updated(updatedWords(version))
        default:
            guard let (from, to) = older else { return .none }
            return .available(words: availableWords(from: from, to: to), version: to, blockReason: blockReason)
        }
    }
}
