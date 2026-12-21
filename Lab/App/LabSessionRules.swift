//
//  LabSessionRules.swift
//
//  Session setup: the draft a person fills in, the checks before it can be
//  created, and the files a session folder starts with (docs/specs/lab.md R12 to R19).
//  Pure: Foundation only, plus the shared folder-naming helpers in SessionFolders.
//
import Foundation

struct LabTask: Codable, Equatable, Identifiable {
    var id: String
    var title: String
}

/// One device in a session, with the network it starts on.
struct LabSessionDevice: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var profile: LabNetworkPreset
}

/// `lab-session.json`: what a session was set up with. (The shared `session.json` holds only
/// SessionMetadata with kind "lab": shared code rewrites that file and would drop Lab's fields.)
struct LabSessionFile: Codable, Equatable {
    var version = 1
    var name: String
    var createdAt: Date
    var devices: [LabSessionDevice]
    var tasks: [LabTask]
}

/// What the Sessions list shows for one folder.
struct LabSessionSummary: Equatable, Identifiable {
    var id: String { folderName }
    var folderName: String
    var title: String
    var createdAt: Date
    var deviceCount: Int
    var taskCount: Int
}

struct LabSessionDraft: Equatable {
    var name = ""
    /// Device ids in the order they were ticked.
    var deviceIDs: [String] = []
    /// One typed line per task; blank lines are dropped.
    var taskLines: [String] = [""]
    var profiles: [String: LabNetworkPreset] = [:]

    func profile(for id: String) -> LabNetworkPreset { profiles[id] ?? .default }
}

enum LabSessionRules {
    static let sessionFileName = "lab-session.json"
    static let kind = "lab"
    static let maxNameLength = 60

    /// Trimmed, non-empty task titles, in order, without exact repeats.
    static func tasks(from lines: [String]) -> [LabTask] {
        var seen = Set<String>()
        var out: [LabTask] = []
        for line in lines {
            let title = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, seen.insert(title.lowercased()).inserted else { continue }
            out.append(LabTask(id: "t\(out.count + 1)", title: title))
        }
        return out
    }

    /// The reason Create is dimmed, or nil when the draft is complete.
    static func createBlockReason(_ draft: LabSessionDraft, knownDeviceIDs: Set<String>) -> String? {
        if SessionFolders.sanitizedClassName(draft.name).isEmpty { return "Give the session a name." }
        if draft.deviceIDs.isEmpty { return "Pick at least one device." }
        if draft.deviceIDs.count > LabDeviceRules.maxDevicesPerSession {
            return "A session uses at most \(LabDeviceRules.maxDevicesPerSession) devices."
        }
        if !Set(draft.deviceIDs).isSubset(of: knownDeviceIDs) { return "A picked device is no longer paired." }
        return nil
    }

    /// "Checkout test - 2026-12-21 14-30" (date always present, so the same name twice does not collide).
    static func folderName(for draft: LabSessionDraft, started: Date) -> String {
        SessionFolders.sessionFolderName(className: draft.name, started: started, fallback: "Lab")
    }

    static func file(for draft: LabSessionDraft, devices: [LabPairedDevice], created: Date) -> LabSessionFile {
        let byID = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
        let picked = draft.deviceIDs.compactMap { id -> LabSessionDevice? in
            guard let d = byID[id] else { return nil }
            return LabSessionDevice(id: id, name: d.name, profile: draft.profile(for: id))
        }
        return LabSessionFile(name: SessionFolders.sanitizedClassName(draft.name), createdAt: created,
                              devices: picked, tasks: tasks(from: draft.taskLines))
    }

    /// The list line under a session's name: "2 devices · 3 tasks".
    static func detail(_ s: LabSessionSummary) -> String {
        func n(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }
        return "\(n(s.deviceCount, "device")) \u{00B7} \(n(s.taskCount, "task"))"
    }

    /// Newest first.
    static func sorted(_ sessions: [LabSessionSummary]) -> [LabSessionSummary] {
        sessions.sorted { $0.createdAt > $1.createdAt }
    }
}
