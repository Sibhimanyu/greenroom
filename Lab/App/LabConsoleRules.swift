//
//  LabConsoleRules.swift
//
//  The recording console's decisions (docs/specs/lab.md R24, R26): which of Record / Pause / Stop can be
//  pressed and why not, the take clock, notes, the space left and the tile's meter.
//  Pure: Foundation and CoreMedia only (`PauseClock` is Greenroom's own); tested in Lab/Tests.
//
import Foundation

enum LabTakeState: Equatable {
    case idle, recording, paused
    /// Record was pressed; the take begins when the machines' full pictures have arrived (`LabStartGate`).
    case starting
    /// Stop was pressed and the files are closing.
    case saving

    var isRunning: Bool { self == .recording || self == .paused }
    /// Stop does something: it ends the take, or calls off one that has not begun.
    var canStop: Bool { isRunning || self == .starting }
}

struct LabConsoleControls: Equatable {
    var canRecord: Bool
    /// Why Record is dimmed (nil when it can be pressed).
    var recordReason: String?
    var canPause: Bool
    var pauseWord: String
    var canStop: Bool
}

enum LabConsoleRules {
    static func controls(state: LabTakeState, readyDevices: Int, totalDevices: Int) -> LabConsoleControls {
        LabConsoleControls(canRecord: recordBlockReason(state: state, readyDevices: readyDevices, totalDevices: totalDevices) == nil,
                           recordReason: recordBlockReason(state: state, readyDevices: readyDevices, totalDevices: totalDevices),
                           canPause: state.isRunning, pauseWord: state == .paused ? "Resume" : "Pause",
                           canStop: state.canStop)
    }

    /// Record needs at least one session device with a live link. A device without one is left out of the take
    /// (the button's help says how many will record).
    static func recordBlockReason(state: LabTakeState, readyDevices: Int, totalDevices: Int) -> String? {
        switch state {
        case .recording, .paused: return "A take is already recording."
        case .saving: return "The last take is still being saved."
        case .starting: return "A take is starting."
        case .idle:
            if totalDevices == 0 { return "This session has no devices." }
            if readyDevices == 0 { return "No device in this session is connected." }
            return nil
        }
    }

    /// "2 of 3 devices will record", or nil when every device will.
    static func recordingNote(readyDevices: Int, totalDevices: Int) -> String? {
        guard totalDevices > 0, readyDevices < totalDevices else { return nil }
        return "\(readyDevices) of \(totalDevices) devices will record"
    }

    /// m:ss, or h:mm:ss from one hour (Greenroom's chat clock, `ChatLogRules.clock`).
    static func clock(ms: Int) -> String { ChatLogRules.clock(ms: ms) }

    /// The take's own marker, in the session folder while it runs (`TakeMarkerStore`, `take-in-progress.json`).
    static func markerFileName(takeName: String) -> String { "\(takeName).mp4" }
}

/// A mark just made: what the pill says, and what Undo and the words typed after need.
struct LabMarkReceipt: Equatable, Identifiable {
    let id = UUID()
    var mark: LabNoteMark
    var text: String
    var ms: Int
    var markedAt: Date
    var noteIDs = Set<UUID>()
    var eventIDs = Set<String>()
}

enum LabNoteRules {
    static let startRecordingReason = "Notes are stamped on the take clock. Start recording first."

    static func blockReason(state: LabTakeState) -> String? { state.isRunning ? nil : startRecordingReason }

    /// A note, stamped where its FIRST keystroke fell (the rule `SessionNotesBar` keeps: the moment worth marking is
    /// when it was noticed). `timedFrom` names the take the number is measured in, since a session holds several.
    static func note(text: String, firstKeystrokeMs: Int, takeName: String, now: Date = Date(), id: UUID = UUID()) -> ScreenroomNote? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var note = ScreenroomNote(id: id, atMs: max(0, firstKeystrokeMs), text: clean, markedAt: now)
        note.timedFrom = takeName
        return note
    }

    /// Notes that belong to one take.
    static func notes(_ all: [ScreenroomNote], take: String) -> [ScreenroomNote] {
        all.filter { $0.timedFrom == take }.sorted { $0.atMs < $1.atMs }
    }
}

enum LabStorageRules {
    /// What one device costs a second: its screen layer and camera layer (HEVC), and its mic voice.
    static func bytesPerSecond(devices: Int) -> Double {
        let bitsPerDevice = LayerEncoderRules.screen.averageBitrate + LayerEncoderRules.camera.averageBitrate + 64_000
        // plus the control room's voice
        return Double(max(0, devices) * bitsPerDevice + 64_000) / 8
    }

    enum Watchdog: Equatable { case ok, low, stop }

    /// Under 4 GB is worth a warning (about one take; `SessionFolders.spaceLevel`), under 2 GB the take is stopped
    /// by the console, which closes its files (`LabRecorder` keeps the layers' own check out of it: that one deletes them).
    static func watchdog(freeBytes: Int64?) -> Watchdog {
        guard let freeBytes else { return .ok }
        if LayerRules.isLowDisk(freeBytes: freeBytes) { return .stop }
        return SessionFolders.spaceLevel(freeBytes: freeBytes) == .ok ? .ok : .low
    }

    /// "About 1 hour 30 minutes of recording left" for `devices` recording, in Greenroom's own words
    /// (`StorageEstimateRules.line`).
    static func line(freeBytes: Int64, devices: Int) -> StorageEstimateRules.Line {
        let rate = StorageEstimateRules.Rate(bytesPerSecond: bytesPerSecond(devices: devices), basis: .configured)
        return StorageEstimateRules.line(freeBytes: freeBytes, current: .record, rates: [.record: rate], volumeName: "this Mac")
    }

    /// Said while a take runs: whose disk it is (this Mac's, where the take is saved), with whole GB when known.
    static func lowSentence(freeBytes: Int64?) -> String {
        let left = freeBytes.map { ": \(max(0, $0) / 1_000_000_000) GB left" } ?? ""
        return "This Mac is low on space\(left). The recording is saved here."
    }

    static let noSpaceToRecordSentence = "Recording did not start because this Mac has under 2 GB left. Free up some space on this Mac, then press Record."
    static let stoppedForDiskSentence = "The take was stopped because this Mac has under 2 GB left. Everything recorded so far is saved."
}

enum LabAudioRules {
    /// Where the meter reads for a level in dBFS: nothing at -60 or below, full at 0.
    static func meter(db: Double?) -> Double {
        guard let db, db.isFinite else { return 0 }
        return min(1, max(0, (db + 60) / 60))
    }

    /// The monitor mix plays a device only when it is not muted.
    static func monitorGain(muted: Bool) -> Float { muted ? 0 : 1 }

    /// A player whose queue is full is stalled, not just behind, when the engine or the player has stopped, or when it
    /// has finished nothing for `limit` seconds (a playing player finishes a 20 ms block every 20 ms).
    static func isStalled(engineRunning: Bool, playerPlaying: Bool, sinceDrain: Double, limit: Double) -> Bool {
        !engineRunning || !playerPlaying || sinceDrain > limit
    }
}
