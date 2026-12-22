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
    /// An optional one-line instruction under the title (what the tester is asked to do).
    var instruction: String? = nil
}

/// One device in a session.
struct LabSessionDevice: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// What the observer calls this tester ("Tester 1" by default): on the tile and in the recording. nil in a session
    /// made before labels existed.
    var label: String? = nil
}

/// The two switches of the New Session sheet's Options group (`lab-session.json`).
struct LabSessionOptions: Codable, Equatable {
    var recordCamera = true
    var calibrateGaze = false
}

/// `lab-session.json`: what a session was set up with. (The shared `session.json` holds only
/// SessionMetadata with kind "lab": shared code rewrites that file and would drop Lab's fields.)
struct LabSessionFile: Codable, Equatable {
    var version = 1
    var name: String
    var createdAt: Date
    var devices: [LabSessionDevice]
    var tasks: [LabTask]
    /// nil in a session made before the options existed (camera on, gaze off).
    var options: LabSessionOptions? = nil

    /// The label of device `index`: what was typed, else "Tester N".
    func testerLabel(at index: Int) -> String {
        LabDeviceViewRules.testerLabel(typed: devices.indices.contains(index) ? devices[index].label : nil, index: index)
    }

    var testerLabels: [String] { devices.indices.map(testerLabel(at:)) }
    var recordCamera: Bool { options?.recordCamera ?? true }
    var calibrateGaze: Bool { options?.calibrateGaze ?? false }
}

/// What the Sessions list shows for one folder.
struct LabSessionSummary: Equatable, Identifiable {
    var id: String { folderName }
    var folderName: String
    var title: String
    var createdAt: Date
    var deviceCount: Int
    var taskCount: Int
    /// The testers' labels, for the browse tile and for search.
    var testerLabels: [String] = []
    /// Recorded length, summed over the takes; nil when nothing was recorded.
    var lengthSeconds: Int? = nil
    /// Names and notes in one string, for the search field.
    var notesText: String = ""
}

struct LabSessionDraft: Equatable {
    var name = ""
    /// Device ids in the order they were ticked.
    var deviceIDs: [String] = []
    /// One typed line per task; blank lines are dropped.
    var taskLines: [String] = [""]
    /// The optional one-line instruction of each task, in step with `taskLines` (missing ones are blank).
    var taskInstructions: [String] = []
    /// What each picked device's tester is called, by device id (blank: "Tester N").
    var testerLabels: [String: String] = [:]
    var recordCamera = true
    var calibrateGaze = false
}

enum LabSessionRules {
    static let sessionFileName = "lab-session.json"
    static let kind = "lab"
    static let maxNameLength = 60

    /// Trimmed, non-empty task titles, in order, without exact repeats.
    static func tasks(from lines: [String], instructions: [String] = []) -> [LabTask] {
        var seen = Set<String>()
        var out: [LabTask] = []
        for (i, line) in lines.enumerated() {
            let title = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, seen.insert(title.lowercased()).inserted else { continue }
            let note = (instructions.indices.contains(i) ? instructions[i] : "").trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(LabTask(id: "t\(out.count + 1)", title: title, instruction: note.isEmpty ? nil : note))
        }
        return out
    }

    /// Why "Calibrate gaze" cannot be on: the estimate is read from the recorded camera.
    static func gazeBlockReason(recordCamera: Bool) -> String? {
        recordCamera ? nil : "Gaze is estimated from the recorded camera. Turn on Record camera first."
    }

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
                                           label: LabDeviceViewRules.testerLabel(typed: draft.testerLabels[id], index: picked.count)))
        }
        return LabSessionFile(name: SessionFolders.sanitizedClassName(draft.name), createdAt: created,
                              devices: picked, tasks: tasks(from: draft.taskLines, instructions: draft.taskInstructions),
                              options: LabSessionOptions(recordCamera: draft.recordCamera,
                                                         calibrateGaze: draft.recordCamera && draft.calibrateGaze))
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
