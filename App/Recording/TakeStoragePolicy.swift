//
//  TakeStoragePolicy.swift
//  Greenroom
//
//  What a take spends disk and CPU on, decided in one place from plain facts: which layers it saves, whether the clip
//  buffer encodes while it rolls, and the words the session page uses for "Editing files". Foundation only; the tests
//  compile this file as it is.
//
//  Spec: studio-recording R64.1 (layers only where they can be used), R64.6 (clip buffer sleeps during a take),
//  R64.7 (editing files size and Remove)
//

import Foundation

/// R64.1: which layers a take saves.
enum TakeLayerPolicy {
    enum Layers: Equatable {
        /// No layers: the take is its flat MP4 and the small data files.
        case none
        /// The owner's own screen and cameras, each as its own file.
        case own
    }

    /// `mode` is what the session is for (the take's kind). `layerSource` is whether the picture can hand out layers.
    /// `othersSavedAsLayers` is whether other people's video and Zoom's share are saved as layers of their own: they are
    /// not yet, so a meeting take could never be composed from its layers (another person or Zoom's share in the picture
    /// exists only in the flat copy) and its 2 to 4 GB an hour would be wasted. When people tracks exist, flip the one
    /// fact the caller passes; nothing else changes.
    static func layers(mode: SessionMode, layerSource: Bool, othersSavedAsLayers: Bool = false) -> Layers {
        guard layerSource else { return .none }
        switch mode {
        case .record, .stage: return .own
        case .meeting: return othersSavedAsLayers ? .own : .none
        }
    }

    static func wantsLayers(mode: SessionMode, layerSource: Bool, othersSavedAsLayers: Bool = false) -> Bool {
        layers(mode: mode, layerSource: layerSource, othersSavedAsLayers: othersSavedAsLayers) == .own
    }
}

/// R64.6: the clip buffer ("save the last N minutes") encodes a second copy of the picture; while a take records nobody
/// uses it (a clip key marks the take instead), so it sleeps and starts over, empty, when the take ends.
enum ClipBufferRules {
    /// Whether a frame is encoded into the buffer: armed, and no take recording (a paused take still counts as recording).
    static func encodesFrames(armed: Bool, takeRecording: Bool) -> Bool { armed && !takeRecording }

    /// A take starting drops what the buffer holds: its pictures end at the take's start, and a later buffer joined to them
    /// would play across a gap.
    static func dropsBufferWhenTakeStarts(armed: Bool) -> Bool { armed }
}

/// R64.7: the session page's "Editing files" line.
enum EditingFilesRules {
    /// "Editing files: 3.2 GB", nil when the take has none to show.
    static func line(bytes: Int64) -> String? {
        guard bytes > 0 else { return nil }
        return "Editing files: " + sizeText(bytes)
    }

    static func sizeText(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useKB, .useMB, .useGB]
        f.zeroPadsFractionDigits = false
        return f.string(fromByteCount: bytes)
    }

    static let removeButton = "Remove"
    static let confirmTitle = "Remove the editing files?"
    static let confirmMessage = "The video stays. You won't be able to move cameras or change the background afterwards."
    /// Camera moves made in Edit mode depend on the layers and go with them.
    static let confirmMessageWithArrangement = confirmMessage + " Camera moves you made are dropped too."

    /// What removing the files breaks is said first (EX5): the saved versions that need them, and the draft's blurs.
    static func message(hasArrangement: Bool, stoppingVersions: [Int] = [], blurredVersions: [Int] = [],
                        draftHasBlur: Bool = false) -> String {
        var text = hasArrangement ? confirmMessageWithArrangement : confirmMessage
        if draftHasBlur { text += " The blur in your draft is dropped too." }
        if !stoppingVersions.isEmpty {
            text += " \(named(stoppingVersions)) will stop working."
        }
        if !blurredVersions.isEmpty {
            text += " \(named(blurredVersions)) \(blurredVersions.count == 1 ? "has a blur that needs" : "have blurs that need") these files."
        }
        return text
    }

    /// "Version 2", "Versions 2 and 3", "Versions 1, 2 and 3".
    static func named(_ numbers: [Int]) -> String {
        let words = numbers.sorted().map(String.init)
        guard words.count > 1 else { return "Version " + words.joined() }
        return "Versions " + words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
    }

    /// Shown only on a take that has editing files and is not the one recording right now.
    static func shows(bytes: Int64, isRecordingNow: Bool) -> Bool { bytes > 0 && !isRecordingNow }
}
