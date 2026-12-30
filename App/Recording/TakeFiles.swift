//
//  TakeFiles.swift
//  Greenroom
//
//  The one place that knows the NAMES of a take's files (part of `TakeFolder`, the owner of a take's files). A take is its MP4
//  plus sidecars beside it, two companion folders and two files in the session folder; every store (`ChatLogStore`,
//  `ReactionLogStore`, `QuestionLogStore`, `ProgramLayoutStore`, `TakeArrangementStore`, `TimelineEditsStore`, `SessionClipStore`, `RecordingEvents`,
//  `LayerStore`, `VoiceStore`) asks this file for its path. Names inside the layers folder stay with `LayerStore`, inside the
//  voices folder with `VoiceStore`. Foundation only and no other dependency, so the stand-alone tool builds can compile it.
//
//  Spec: studio-recording R64
//

import Foundation

enum TakeFiles {
    /// A file that sits BESIDE the take's MP4 with the take's own name and a different extension.
    enum Sidecar: CaseIterable {
        case chatText, chatJSON, chatLines
        case reactionsJSON, reactionsLines
        /// The question log (stage-questions Q2): live `.jsonl` and the final `.json`.
        case questionsJSON, questionsLines
        case layoutJSON, layoutLines
        /// The ONE edit document of the take (`TakeEditDocument`): everything a person decides.
        case edit
        /// OLDER edit files, read into the edit document when a take is read and removed when it is next saved
        /// (`TakeFolder`): the arrangement (`TakeArrangement`) and the Timeline removals (`TimelineEdits`). The voice mix of the
        /// same age is `editor-mix.json` in the voices folder (`VoiceMixStore`).
        case arrangement
        case removals
        case clips
        /// Clicks and keys (`RecordingEvents`).
        case events
        /// The edit made in rooms (`RoomEditDocument`) and the words it was made from.
        case roomsEdit, roomsWords

        var fileExtension: String {
            switch self {
            case .chatText: return "chat.txt"
            case .chatJSON: return "chat.json"
            case .chatLines: return "chat.jsonl"
            case .reactionsJSON: return "reactions.json"
            case .reactionsLines: return "reactions.jsonl"
            case .questionsJSON: return "questions.json"
            case .questionsLines: return "questions.jsonl"
            case .layoutJSON: return "layout.json"
            case .layoutLines: return "layout.jsonl"
            case .edit: return "edit.json"
            case .arrangement: return "arrange.json"
            case .removals: return "timeline-edits.json"
            case .clips: return "clips.json"
            case .events: return "events.json"
            case .roomsEdit: return "rooms-edit.json"
            case .roomsWords: return "rooms-words.json"
            }
        }
    }

    /// Folders beside the take: the layers (`Take layers/`) and the voices (`Take voices/`).
    static let layersFolderSuffix = " layers"
    static let voicesFolderSuffix = " voices"
    /// The pictures the chat shows (`Take chat/`, studio-recording R149.8). Not with the layers: removing the editing files
    /// keeps the chat.
    static let chatFolderSuffix = " chat"
    /// The saved versions of the edit: `<take>.versions/` (`TakeVersionStore`).
    static let versionsFolderSuffix = ".versions"

    /// Files that live in the SESSION folder, not beside one take.
    static let markerName = "take-in-progress.json"
    static let pendingClipsName = "pending-clips.json"

    static func url(_ sidecar: Sidecar, for take: URL) -> URL {
        take.deletingPathExtension().appendingPathExtension(sidecar.fileExtension)
    }

    static func layersFolder(for take: URL) -> URL { companionFolder(take, suffix: layersFolderSuffix) }
    static func voicesFolder(for take: URL) -> URL { companionFolder(take, suffix: voicesFolderSuffix) }
    static func versionsFolder(for take: URL) -> URL { companionFolder(take, suffix: versionsFolderSuffix) }
    static func chatFolder(for take: URL) -> URL { companionFolder(take, suffix: chatFolderSuffix) }
    static func isLayersFolder(name: String) -> Bool { name.hasSuffix(layersFolderSuffix) }

    private static func companionFolder(_ take: URL, suffix: String) -> URL {
        let base = take.deletingPathExtension().lastPathComponent
        return take.deletingLastPathComponent().appendingPathComponent("\(base)\(suffix)", isDirectory: true)
    }

    /// What a take that never got a picture leaves behind while recording (the MP4 is removed by the recorder itself).
    static let writtenWhileRecording: [Sidecar] = [.chatText, .chatJSON, .chatLines, .reactionsJSON, .reactionsLines,
                                                   .questionsJSON, .questionsLines, .layoutJSON, .layoutLines]

    static func recordingLeftovers(of take: URL) -> [URL] {
        [voicesFolder(for: take), layersFolder(for: take), chatFolder(for: take)] + writtenWhileRecording.map { url($0, for: take) }
    }

    /// Everything that belongs to the take apart from its MP4: the folders, then every sidecar.
    static func owned(by take: URL) -> [URL] {
        [voicesFolder(for: take), layersFolder(for: take), versionsFolder(for: take), chatFolder(for: take)] + Sidecar.allCases.map { url($0, for: take) }
    }
}

extension TakeFiles {
    /// A take's live `.jsonl` goes only once `write` has put its final file in place; otherwise it stays, readers fall
    /// back to it and the next launch's recovery tries again (crash-safe-recording R15).
    static func finishLog(lines: URL, write: () -> Bool) {
        if write() { try? FileManager.default.removeItem(at: lines) }
    }
}
