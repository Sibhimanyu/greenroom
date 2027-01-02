//
//  LabSessionRules.swift
//
//  Session setup: the draft a person fills in, the checks before it can be
//  created, and the files a session folder starts with (docs/specs/lab.md R12 to R19).
//  Pure: Foundation only, plus the shared folder-naming helpers in SessionFolders.
//
import Foundation

/// One device in a session.
struct LabSessionDevice: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// What the observer calls this tester ("Tester 1" by default): on the tile and in the recording. nil in a session
    /// made before labels existed.
    var label: String? = nil
    /// What it ran when the session was made ("macOS", "Windows"), for the player's words. nil: an older session, a Mac.
    var os: String? = nil
}

/// The recording options (`lab-session.json`).
struct LabSessionOptions: Codable, Equatable {
    var recordCamera = true
    var recordMic = true

    init(recordCamera: Bool = true, recordMic: Bool = true) { self.recordCamera = recordCamera; self.recordMic = recordMic }

    /// A session made before the microphone could be left out has no `recordMic`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recordCamera = try c.decodeIfPresent(Bool.self, forKey: .recordCamera) ?? true
        recordMic = try c.decodeIfPresent(Bool.self, forKey: .recordMic) ?? true
    }
}

/// The layers the watcher turned off in one take: left out of playback and the zip, never deleted.
struct LabTakeView: Codable, Equatable {
    var hideCamera = false
    /// Device folder names (only offered when a take has several machines).
    var hideScreen: [String] = []
    var isDefault: Bool { !hideCamera && hideScreen.isEmpty }
}

/// `lab-session.json`: what a session was set up with. (The shared `session.json` holds only
/// SessionMetadata with kind "lab": shared code rewrites that file and would drop Lab's fields.)
struct LabSessionFile: Codable, Equatable {
    var version = 1
    var name: String
    var createdAt: Date
    var devices: [LabSessionDevice]
    /// nil in a session made before the options existed (camera on, gaze off).
    var options: LabSessionOptions? = nil
    /// Per take name ("Take 1"); nil when everything is shown.
    var takeViews: [String: LabTakeView]? = nil
    /// The salt of a website test's hashed query values (PROTOCOL.md 6.23); nil when none was opened.
    var webSalt: String? = nil

    func view(take: String) -> LabTakeView { takeViews?[take] ?? LabTakeView() }

    mutating func setView(_ view: LabTakeView, take: String) {
        var all = takeViews ?? [:]
        all[take] = view.isDefault ? nil : view
        takeViews = all.isEmpty ? nil : all
    }

    /// `zip -x` patterns for the video files of hidden layers, inside a session folder of any name.
    var hiddenFilePatterns: [String] {
        // `zip` has no working escape for its wildcard characters: each becomes "any one character".
        func escaped(_ s: String) -> String { String(s.map { "*?[]\\".contains($0) ? "?" : $0 }) }
        return (takeViews ?? [:]).sorted { $0.key < $1.key }.flatMap { take, view -> [String] in
            let layers = "*/\(escaped(take)) layers"
            return (view.hideCamera ? ["\(layers)/*/camera*", "\(layers)/*/mask*"] : [])
                + view.hideScreen.map { "\(layers)/\(escaped($0))/screen.mp4" }
        }
    }

    /// The label of device `index`: what was typed, else "Tester N".
    func testerLabel(at index: Int) -> String {
        LabDeviceViewRules.testerLabel(typed: devices.indices.contains(index) ? devices[index].label : nil, index: index)
    }

    var testerLabels: [String] { devices.indices.map(testerLabel(at:)) }
    var recordCamera: Bool { options?.recordCamera ?? true }
    var recordMic: Bool { options?.recordMic ?? true }
}

/// What the Sessions list shows for one folder.
struct LabSessionSummary: Equatable, Identifiable {
    var id: String { folderName }
    var folderName: String
    var title: String
    var createdAt: Date
    var deviceCount: Int
    /// The testers' labels, for the browse tile and for search.
    var testerLabels: [String] = []
    /// Recorded length, summed over the takes; nil when nothing was recorded.
    var lengthSeconds: Int? = nil
    /// Names and notes in one string, for the search field.
    var notesText: String = ""
    /// What the recorded machines are called.
    var deviceNames: [String] = []
}

struct LabSessionDraft: Equatable {
    var name = ""
    /// Device ids in the order they were ticked.
    var deviceIDs: [String] = []
    /// What each picked device's tester is called, by device id (blank: "Tester N").
    var testerLabels: [String: String] = [:]
    var recordCamera = true
    var recordMic = true
}

enum LabSessionRules {
    static let sessionFileName = "lab-session.json"
    static let kind = "lab"
    static let maxNameLength = 60

    /// The reason Start Session is dimmed, or nil when the draft is complete.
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
        var picked: [LabSessionDevice] = []
        for id in draft.deviceIDs {
            guard let d = byID[id] else { continue }
            picked.append(LabSessionDevice(id: id, name: d.name,
                                           label: LabDeviceViewRules.testerLabel(typed: draft.testerLabels[id], index: picked.count),
                                           os: d.os))
        }
        return LabSessionFile(name: SessionFolders.sanitizedClassName(draft.name), createdAt: created,
                              devices: picked,
                              options: LabSessionOptions(recordCamera: draft.recordCamera, recordMic: draft.recordMic))
    }

    /// Newest first.
    static func sorted(_ sessions: [LabSessionSummary]) -> [LabSessionSummary] {
        sessions.sorted { $0.createdAt > $1.createdAt }
    }
}
