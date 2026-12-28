//
//  LabSpeechRules.swift
//
//  `tester.speech` events (docs/specs/lab.md R27): after the take, the tester's voice file is read and the
//  stretches where they were talking become spans. The measuring is Greenroom's own `SpeechActivity`
//  (App/Audio/SpeechActivity.swift: 20 ms frames, a threshold 15 dB over the room's quietest tenth, close
//  stretches joined, clicks dropped); this file only turns its answer into events. Pure; tested.
//
import Foundation

enum LabSpeechRules {
    /// Voiced stretches (ms from the file's start) found in mono samples at `sampleRate`.
    static func spans(samples: [Float], sampleRate: Double = 48_000) -> [ClosedRange<Int>] {
        let levels = SpeechActivity.levels(samples, sampleRate: sampleRate)
        guard !levels.isEmpty else { return [] }
        return SpeechActivity.voiced(levels, threshold: SpeechActivity.threshold(floorFrom: levels))
    }

    /// One event per span, on the tester's device.
    static func events(device: String, spans: [ClosedRange<Int>]) -> [LabEvent] {
        spans.map { LabEventRules.speech(device: device, startMs: $0.lowerBound, endMs: $0.upperBound) }
    }

    /// Speech events are derived, so a re-run replaces the old ones for that device.
    static func replacing(_ existing: [LabEvent], device: String, with new: [LabEvent]) -> [LabEvent] {
        existing.filter { !($0.kind == .testerSpeech && $0.device == device) } + new
    }
}

/// What crash recovery has to do for a Lab take (docs/specs/lab.md R26; the Lab counterpart of `TakeRecoveryPlan`).
struct LabRecoveryFacts: Equatable {
    var hasMarker = false
    var markerOwnerRuns = false
    var eventsLines = false
    var eventsFinal = false
    /// Device folders under `Take N layers/` that have a `layers.jsonl` but no `layers.json`.
    var deviceLayersToRebuild: [String] = []
    var voiceFiles = false
    var voicesList = false
    /// Devices (names in file names) with a `.pointer.jsonl` and no final `.pointer.json`.
    var pointerToFinish: [String] = []
    var webToFinish: [String] = []
    var activityToFinish: [String] = []
}

enum LabRecoveryStep: Equatable {
    case finishEvents
    case rebuildLayers(device: String)
    case rebuildVoices
    case finishPointer(device: String)
    case finishWeb(device: String)
    case finishActivity(device: String)
}

enum LabRecoveryRules {
    static func needsRecovery(_ f: LabRecoveryFacts) -> Bool {
        if f.hasMarker && f.markerOwnerRuns { return false }
        return f.hasMarker
            || (f.eventsLines && !f.eventsFinal)
            || !f.deviceLayersToRebuild.isEmpty
            || (f.voiceFiles && !f.voicesList)
            || !f.pointerToFinish.isEmpty || !f.webToFinish.isEmpty || !f.activityToFinish.isEmpty
    }

    static func steps(_ f: LabRecoveryFacts) -> [LabRecoveryStep] {
        guard needsRecovery(f) else { return [] }
        var out: [LabRecoveryStep] = []
        if f.eventsLines { out.append(.finishEvents) }
        for d in f.deviceLayersToRebuild { out.append(.rebuildLayers(device: d)) }
        if f.voiceFiles, !f.voicesList { out.append(.rebuildVoices) }
        for d in f.pointerToFinish { out.append(.finishPointer(device: d)) }
        for d in f.webToFinish { out.append(.finishWeb(device: d)) }
        for d in f.activityToFinish { out.append(.finishActivity(device: d)) }
        return out
    }
}
