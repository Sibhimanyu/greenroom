//
//  ProgramConfiguration.swift
//  Greenroom
//
//  Everything the recording's picture depends on, as ONE value (docs/specs/studio-recording.md, R62.3). The coordinator makes
//  it with `ProgramConfigurationRules.make` from its own state and hands it to `ProgramCompositor.apply`, in one place, whenever
//  any input changes and when a program starts. Nothing else calls the program's setters, so Home's Recording preview, the take
//  and the Projector all follow a new setting the moment it is added here. Events (a chat message, a reaction, a frame) are data,
//  not configuration: they reach the program on their own paths.
//
//  Foundation only; the tests compile this file as it is.
//
import Foundation

struct ProgramConfiguration: Equatable {
    /// The live shot. The single way a shot gets in (the Record arrangement, R61, will set it here too).
    var shot: Shot = .myStage
    /// R60: how my camera is drawn where it sits over something.
    var cameraShape: RecordingCameraShape = .rounded
    /// R21, R36.3: the chat and reactions choices as they apply to this recording (already off in Record mode).
    var overlays = OverlaySettings()
    /// R62.4: before a meeting the program itself draws sample chat and reactions, for Home's preview. Never true for a take.
    var demoOverlays = false
    /// R49.1: how two cameras sit in the camera picture; nil is one camera. Non-nil also means the second camera is wanted.
    var arrangement: CameraArrangement?
    /// R13.4: Active speaker's own changes of person fade (true) or cut.
    var speakerFades = true
    /// R36.3: Record mode (no meeting, no other people).
    var recordMode = false
    /// R123: the one Room (who is here, who shares); empty before a meeting.
    var room = Room()
    /// R83.2: the second camera's own name, for its card when it sends no picture.
    var camera2Name: String?
    /// Greenroom Rooms: the second camera is a tile of its own, not part of "My camera" (`RoomSecondTile`).
    var secondTile = false

    /// The owner's name and the others': names, who is on camera, who shares (`SpeakerDwell.owner` for the owner's own share).
    var ownerName: String { room.owner.name }
    var names: [UInt32: String] { Dictionary(room.others.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }) }
    var onCamera: [UInt32] { room.others.filter(\.cameraOn).map(\.id) }
    var sharer: UInt32? { room.share?.sharerID }

    var wantsSecondCamera: Bool { arrangement != nil || secondTile }
}

enum ProgramConfigurationRules {
    /// Plain coordinator values; the coordinator fills this in and nothing else.
    struct Inputs: Equatable {
        var shot: Shot = .myStage
        var cameraShape: RecordingCameraShape = .rounded
        /// The saved choices, before Record mode takes them off.
        var overlaySettings = OverlaySettings()
        var arrangement: CameraArrangement?
        var speakerFades = true
        var mode: SessionMode = .meeting
        /// A meeting is up (starting or live).
        var inMeeting = false
        /// A take is rolling or paused.
        var recording = false
        /// Home's preview is the only viewer (R62.2): the Projector and the panel never show sample chat.
        var onlyHomePreviewWatches = false
        var camera2Name: String?
        var room = Room()
        var secondTile = false
    }

    static func make(_ i: Inputs) -> ProgramConfiguration {
        ProgramConfiguration(
            shot: i.shot,
            cameraShape: i.cameraShape,
            overlays: RecordModeRules.overlays(i.overlaySettings, mode: i.mode),
            demoOverlays: demoOverlays(inMeeting: i.inMeeting, recording: i.recording, mode: i.mode,
                                       onlyHomePreviewWatches: i.onlyHomePreviewWatches),
            arrangement: i.arrangement,
            speakerFades: i.speakerFades,
            recordMode: i.mode.takesTheRecordPath,
            room: i.room,
            camera2Name: i.camera2Name,
            secondTile: i.secondTile)
    }

    /// R62.4: sample chat only where there is no meeting, no take and no Record or Stage session (`mode == .meeting` leaves
    /// both out), and only Home's preview watches.
    static func demoOverlays(inMeeting: Bool, recording: Bool, mode: SessionMode, onlyHomePreviewWatches: Bool) -> Bool {
        onlyHomePreviewWatches && !inMeeting && !recording && mode == .meeting
    }
}

// MARK: Who watches the program (R62.2)

/// Something that shows the program's picture.
enum ProgramViewer: Hashable, CaseIterable {
    /// A take: the recorder (and the meeting's video sender when "Send to the meeting too" is on).
    case take
    /// Home's Recording preview, while it is visible.
    case homePreview
    case projector
    case recordingPanel
    /// The Stage console's program picture while its window is open (stage-mode S10.2).
    case console
    /// A co-host's browser is watching: a small still about once a second (docs/specs/stage-cohost.md C3.3).
    case cohost
    /// R69.4: the meeting's video carries the program (In my video).
    case meetingVideo

    /// For the log: "The recording picture started for Home's preview."
    var phrase: String {
        switch self {
        case .take: return "the take"
        case .homePreview: return "Home\u{2019}s preview"
        case .projector: return "the audience screen"
        case .recordingPanel: return "the Recording panel"
        case .console: return "the Stage console"
        case .cohost: return "a co-host\u{2019}s browser"
        case .meetingVideo: return "the meeting\u{2019}s video"
        }
    }
}

enum ProgramViewerRules {
    enum Change: Equatable {
        case started(first: ProgramViewer)
        case stopped
    }

    /// The program (and the stage it draws from) runs while any viewer exists; none means no program and no cost.
    static func shouldRun(viewers: Set<ProgramViewer>) -> Bool { !viewers.isEmpty }

    /// What going from `old` to `new` means for the program: it starts with the first viewer, stops with the last, and
    /// overlapping viewers change nothing. `first` is the oldest in a fixed order so the log line is steady.
    static func change(from old: Set<ProgramViewer>, to new: Set<ProgramViewer>) -> Change? {
        switch (shouldRun(viewers: old), shouldRun(viewers: new)) {
        case (false, true):
            let first = ProgramViewer.allCases.first(where: new.contains) ?? .take
            return .started(first: first)
        case (true, false): return .stopped
        default: return nil
        }
    }

    static func line(for change: Change) -> String {
        switch change {
        case .started(let first): return "The recording picture started for \(first.phrase)."
        case .stopped: return "The recording picture stopped: nothing shows it now."
        }
    }
}
