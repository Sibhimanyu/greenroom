//
//  LabTakeFiles.swift
//
//  The one place that knows the NAMES of a Lab take's files, as `TakeFiles` (App/Recording/TakeFiles.swift)
//  is for Greenroom's. `TakeFiles` has no cases for the Lab event log or a per-device events sidecar, and it is
//  shared and not edited, so Lab keeps its own names here and builds them the same way: from a "take URL"
//  (`<session>/Take 1.mp4`, which Lab never writes; it only gives the stem), with `TakeFiles.layersFolder` and
//  `TakeFiles.voicesFolder` for the two companion folders. Every store and the player ask this file for a path.
//
//  Session folder (docs/specs/lab.md R26):
//    Take 1 layers/<Device>/screen.mp4, camera.mov, layers.json   one TakeLayers per device (see below)
//    Take 1 voices/<Device> mic.m4a, <Device> sound.m4a, Control room.m4a, voices.json
//    Take 1.lab.jsonl -> Take 1.lab.json                           the event log
//    Take 1.transcript.json                                        what was said, with times (LabTranscriptQueue)
//    Take 1.<Device>.events.json                                   clicks and keys (RecordingEvents)
//    Take 1.<Device>.pointer.jsonl -> .pointer.json                pointer positions at 10 Hz and clicks with their button (R42)
//    Take 1.<Device>.web.jsonl -> .web.json                        the website under test (R52)
//    Take 1.<Device>.activity.jsonl -> .activity.json              the app in front and native clicks (R52)
//    Take 1.<Device>.gaze.json                                     estimated gaze, found after the take (R44, experimental)
//    Take 1.<Device>.newbie.json                                  an AI tester's steps (R53), rewritten whole at each one
//    Take 1.<Device>.screens.json                                  which screen was up when, found after the take (R51)
//    Take 1.<Device>.tasks.json                                    the sections (LW9), rewritten whole at each change
//    notes.jsonl, take-in-progress.json                            session level
//
//  Why a folder per device under "Take 1 layers": `TakeLayers` writes fixed file names (`screen.mp4`, `camera.mov`,
//  `layers.json`) and one instance can hold one screen and one camera, so each device gets its own instance and
//  its own subfolder. Pure (Foundation, TakeFiles, VoiceRules); tested.
//
import Foundation

enum LabTakeFiles {
    enum Sidecar {
        case eventsLines, eventsJSON
        var fileExtension: String { self == .eventsLines ? "lab.jsonl" : "lab.json" }
    }

    /// The virtual take file: `Take 1.mp4` in the session folder. Never created; only its stem and folder are used.
    static func takeURL(name: String, in session: URL) -> URL {
        session.appendingPathComponent("\(name).mp4")
    }

    static func url(_ sidecar: Sidecar, for take: URL) -> URL {
        take.deletingPathExtension().appendingPathExtension(sidecar.fileExtension)
    }

    /// `Take 1.<Device>.<suffix>`, the one way every per-device file is named. Built as a string:
    /// `appendingPathExtension` drops a name with a space in it without a word on some runtimes (the test runner's), and
    /// every machine would then share one file.
    private static func deviceURL(_ suffix: String, device folderName: String, for take: URL) -> URL {
        let stem = take.deletingPathExtension().lastPathComponent
        return take.deletingLastPathComponent().appendingPathComponent("\(stem).\(folderName).\(suffix)", isDirectory: false)
    }

    /// `Take 1.<Device>.events.json`: one device's clicks and keys (`RecordingEvents`).
    static func eventsURL(device folderName: String, for take: URL) -> URL {
        deviceURL("events.json", device: folderName, for: take)
    }

    /// `Take 1.<Device>.pointer.json`: where the pointer was (parallel arrays) and the clicks with their button. While the
    /// take runs the same data is appended to `.pointer.jsonl`; stop (or crash recovery) turns it into the final file.
    static func pointerURL(device folderName: String, for take: URL, live: Bool = false) -> URL {
        deviceURL(live ? "pointer.jsonl" : "pointer.json", device: folderName, for: take)
    }

    /// `Take 1.<Device>.web.json`: the website test (`LabWebFile`, R52). Live as `.web.jsonl`, like the pointer log.
    static func webURL(device folderName: String, for take: URL, live: Bool = false) -> URL {
        deviceURL(live ? "web.jsonl" : "web.json", device: folderName, for: take)
    }

    /// `Take 1.<Device>.activity.json`: the app in front and native clicks (`LabActivityFile`).
    static func activityURL(device folderName: String, for take: URL, live: Bool = false) -> URL {
        deviceURL(live ? "activity.jsonl" : "activity.json", device: folderName, for: take)
    }

    /// `Take 1.<Device>.gaze.json`: the estimated gaze (experimental) and how well the calibration fit.
    static func gazeURL(device folderName: String, for take: URL) -> URL {
        deviceURL("gaze.json", device: folderName, for: take)
    }

    /// `Take 1.<Device>.screens.json`: which screen was up when (`LabScreenFile`).
    static func screensURL(device folderName: String, for take: URL) -> URL {
        deviceURL("screens.json", device: folderName, for: take)
    }

    /// `Take 1.<Device>.newbie.json`: what an AI tester did (`LabNewbieFile`).
    static func newbieURL(device folderName: String, for take: URL) -> URL {
        deviceURL("newbie.json", device: folderName, for: take)
    }

    /// `Take 1.<Device>.tasks.json`: this laptop's sections (`LabSectionRun`, LW9; the stored name is older).
    static func sectionsURL(device folderName: String, for take: URL) -> URL {
        deviceURL("tasks.json", device: folderName, for: take)
    }

    /// `Take 1.transcript.json`: what was said, written down on this Mac after the take.
    static func transcriptURL(for take: URL) -> URL {
        take.deletingPathExtension().appendingPathExtension("transcript.json")
    }

    static func layersFolder(for take: URL) -> URL { TakeFiles.layersFolder(for: take) }
    static func voicesFolder(for take: URL) -> URL { TakeFiles.voicesFolder(for: take) }

    /// `Take 1 layers/<Device>/`.
    static func layersFolder(device folderName: String, for take: URL) -> URL {
        layersFolder(for: take).appendingPathComponent(folderName, isDirectory: true)
    }

    // MARK: Device names on disk

    /// The name a device has in file and folder names: safe for a path, 40 characters at most (`VoiceRules.safeName`),
    /// and unique among the session's devices ("Lab Mac", "Lab Mac (2)").
    static func folderNames(for deviceNames: [String]) -> [String] {
        var used = Set<String>()
        return deviceNames.map { raw in
            let base = VoiceRules.safeName(raw, fallback: "Device")
            var candidate = base
            var n = 2
            while !used.insert(candidate.lowercased()).inserted { candidate = "\(base) (\(n))"; n += 1 }
            return candidate
        }
    }

    // MARK: Voices

    static let controlRoomVoiceName = "Control room"

    /// The voice shown for a tester's microphone: "<Device> mic".
    static func micVoiceName(device folderName: String) -> String { "\(folderName) mic" }

    /// The file `TakeVoices` makes for a voice called `name` (its `VoiceNamer`: safe name, ".m4a"; a repeat gets "(2)").
    static func voiceFile(named name: String) -> String { "\(VoiceRules.safeName(name)).m4a" }

    static func micVoiceFile(device folderName: String) -> String { voiceFile(named: micVoiceName(device: folderName)) }
    static var controlRoomVoiceFile: String { voiceFile(named: controlRoomVoiceName) }

    /// What the tester's Mac played: "<Device> sound". A long device name keeps its end ("(2)"), so that the 40
    /// characters of `safeName` never cut the word that tells it from the microphone's file.
    static func soundVoiceName(device folderName: String) -> String {
        let device = folderName.count > 34 ? "\(folderName.prefix(28))\(folderName.suffix(6))" : folderName
        return "\(device) sound"
    }

    static func soundVoiceFile(device folderName: String) -> String { voiceFile(named: soundVoiceName(device: folderName)) }
}

enum LabTakeRules {
    /// "Take 1", "Take 2", ...: one more than the highest number in use.
    static func nextTakeName(existing: [String]) -> String {
        let highest = existing.compactMap(number(of:)).max() ?? 0
        return "Take \(highest + 1)"
    }

    static func number(of takeName: String) -> Int? {
        guard takeName.hasPrefix("Take ") else { return nil }
        return Int(takeName.dropFirst(5))
    }

    /// The takes a session folder holds, from the names inside it: an event log (live or final), or a layers or
    /// voices folder. Oldest first ("Take 2" before "Take 10").
    static func takeNames(inFolderNames names: [String]) -> [String] {
        var found = Set<String>()
        for name in names {
            for suffix in [".lab.json", ".lab.jsonl", TakeFiles.layersFolderSuffix, TakeFiles.voicesFolderSuffix]
            where name.hasSuffix(suffix) {
                let stem = String(name.dropLast(suffix.count))
                if number(of: stem) != nil { found.insert(stem) }
            }
        }
        return found.sorted { (number(of: $0) ?? 0) < (number(of: $1) ?? 0) }
    }

    /// Devices whose pointer file was left as `Take N.<Device>.pointer.jsonl` with no final `.pointer.json` beside it (a take that
    /// never closed): the names to finish. `names` are the session folder's file names.
    static func pointerDevicesToFinish(takeName: String, inFolderNames names: [String]) -> [String] {
        devicesToFinish("pointer", takeName: takeName, inFolderNames: names)
    }

    /// The same for any `<kind>.jsonl` (`web`, `activity`).
    static func devicesToFinish(_ kind: String, takeName: String, inFolderNames names: [String]) -> [String] {
        let prefix = "\(takeName).", live = ".\(kind).jsonl"
        var out: [String] = []
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(live) {
            let device = String(name.dropFirst(prefix.count).dropLast(live.count))
            if !device.isEmpty, !names.contains("\(prefix)\(device).\(kind).json") { out.append(device) }
        }
        return out.sorted()
    }

    /// Device sub-folders of a take's layers folder.
    static func isDeviceFolder(_ name: String) -> Bool { !name.hasPrefix(".") }
}
