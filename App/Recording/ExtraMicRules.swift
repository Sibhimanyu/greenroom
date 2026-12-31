//
//  ExtraMicRules.swift
//  Greenroom
//
//  Several microphones at once (docs/specs/multiple-mics.md): the pure decisions. The person turns on any number of
//  inputs and one is Main (the existing single choice, `micDeviceUID`). Main goes into the recording's mix and the meeting
//  as it always did; every other enabled microphone is recorded as its own voice file beside the recording's sound, the
//  same way the Wi-Fi phone's microphone is (studio-recording R122). Foundation only; the tests compile this file as is.
//
//  Alignment in one paragraph. Every local microphone is read against the same host clock as the picture, and
//  `TakeVoices` places each block by that clock, so every track's file starts at the take's first frame (silence before
//  the first sound) and the editor lines them up by file time. There is no drift correction in v1: two USB devices on
//  different clocks can slide apart by a few milliseconds an hour.
//
import Foundation

enum ExtraMicRules {
    /// One enabled microphone that a take will read on its own.
    struct Pick: Equatable {
        var uid: String
        var name: String
    }

    /// A microphone Greenroom can see right now.
    struct Device: Equatable {
        var uid: String
        var name: String
    }

    /// Most extra microphones in a take: each is a live capture session and a file, so the list stays short.
    static let maxExtra = 6

    /// Interleaved stereo as the one channel the take's mix takes from a room's extra microphone.
    static func mono(_ stereo: [Float]) -> [Float] {
        (0..<stereo.count / 2).map { (stereo[$0 * 2] + stereo[$0 * 2 + 1]) / 2 }
    }

    /// The file / track name: "MacBook Pro Microphone mic" would read badly, so a name that already ends in "mic" or
    /// "microphone" stays as it is.
    static func voiceName(deviceName: String) -> String {
        let name = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Microphone" }
        let lower = name.lowercased()
        if lower.hasSuffix(" mic") || lower.hasSuffix("microphone") { return name }
        return name + " mic"
    }

    /// The devices a take reads besides Main, in the order the person enabled them. Left out: the Main device (an empty
    /// `main` is the system's input, `systemDefaultUID`), a device that is not connected, repeats, and anything past the cap.
    static func picks(enabled: [String], main: String, systemDefaultUID: String?, available: [Device]) -> [Pick] {
        let mainUID = main.isEmpty ? (systemDefaultUID ?? "") : main
        var seen = Set<String>()
        var out: [Pick] = []
        for uid in enabled where !uid.isEmpty && uid != mainUID && seen.insert(uid).inserted {
            guard let device = available.first(where: { $0.uid == uid }) else { continue }
            out.append(Pick(uid: uid, name: voiceName(deviceName: device.name)))
            if out.count == maxExtra { break }
        }
        return out
    }

    /// The list after the person flips one microphone. Order of enabling is kept; no repeats.
    static func toggled(_ enabled: [String], uid: String, on: Bool) -> [String] {
        var list = enabled.filter { $0 != uid }
        if on, !uid.isEmpty { list.append(uid) }
        return list
    }

    /// Whether a row is shown as switched on: it is in the list and is not the Main device itself.
    static func isOn(_ uid: String, enabled: [String]) -> Bool { enabled.contains(uid) }

    /// Whether a device is the Main microphone (an empty choice is the system's input).
    static func isMain(_ uid: String, main: String, systemDefaultUID: String?) -> Bool {
        let mainUID = main.isEmpty ? (systemDefaultUID ?? "") : main
        return !mainUID.isEmpty && uid == mainUID
    }

    /// Making a device Main: it leaves the extras (it is not recorded twice), and the old Main joins them when it was
    /// really a device (not "System default" with nothing known).
    static func makingMain(_ uid: String, oldMain: String, systemDefaultUID: String?, enabled: [String]) -> [String] {
        var list = enabled.filter { $0 != uid }
        let old = oldMain.isEmpty ? (systemDefaultUID ?? "") : oldMain
        if !old.isEmpty, old != uid, !list.contains(old) { list.append(old) }
        return list
    }

    /// The line a take logs about the extras it opened.
    static func startLine(_ picks: [Pick]) -> String? {
        guard !picks.isEmpty else { return nil }
        return "Recording \(picks.count) more microphone\(picks.count == 1 ? "" : "s") on their own track\(picks.count == 1 ? "" : "s"): "
            + picks.map(\.name).joined(separator: ", ") + "."
    }

    /// What a take logs when an extra microphone goes away mid-take: the take goes on, the track is silent until it is back.
    static func lostLine(name: String) -> String {
        "The extra microphone \u{201C}\(name)\u{201D} was disconnected. The recording goes on; its track is silent until it is back."
    }

    /// What a take logs when an extra microphone will not open (permission, busy, gone): the take is not stopped.
    static func failedLine(name: String, why: String) -> String {
        "The extra microphone \u{201C}\(name)\u{201D} would not open (\(why)); Greenroom keeps trying while the take runs."
    }

    static func backLine(name: String) -> String { "The extra microphone \u{201C}\(name)\u{201D} is recording again." }
}

/// One extra microphone during a take: open or not, and when to try again (the Main microphone's rule, `MicRules`).
struct ExtraMicLink: Equatable {
    private(set) var running = false
    private(set) var opening = false
    private(set) var state: MicState = .off
    private(set) var failures = 0
    private var lastAttempt: TimeInterval = 0
    private var everRan = false
    private var saidFailure = false

    mutating func attempting(now: TimeInterval) { opening = true; lastAttempt = now }

    func due(auth: MicAuth, now: TimeInterval) -> Bool {
        !running && !opening && MicRules.retryDue(state: state, auth: auth, failures: failures, sinceLastAttempt: now - lastAttempt)
    }

    enum Answer: Equatable { case none, sayFailed, sayBack }

    /// The tap answered. A failure is said once, a return after a failure or a loss once.
    mutating func answered(_ result: MicStartOutcome) -> Answer {
        opening = false
        let outcome = MicRules.outcome(result)
        running = outcome.isRunning
        state = outcome.state
        if case .failed = state { failures += 1 } else { failures = 0 }
        if running {
            let back = everRan || saidFailure
            everRan = true; saidFailure = false
            return back ? .sayBack : .none
        }
        if saidFailure || everRan { return .none }
        saidFailure = true
        return .sayFailed
    }

    /// The device went away. True when it was running (one notification for this loss).
    mutating func lost() -> Bool {
        let was = running
        running = false; opening = false; state = .noDevice
        return was
    }
}

// MARK: - What the editor does with a Main choice

/// One choice in the editor's "Main microphone" menu.
struct MainMicChoice: Equatable, Identifiable {
    /// The voice file, or nil for the recording's own sound (the Main microphone as recorded in the mix).
    var file: String?
    var name: String
    var id: String { file ?? "" }
}

/// The editor's Main switch for a take with extra microphones (docs/specs/multiple-mics.md E1 to E6). Pure.
enum MainMicRules {
    /// The voice entries that are extra microphones (and the Wi-Fi phone's). They sit beside the recording's own sound.
    static func extras(_ entries: [VoiceEntry]) -> [VoiceEntry] { entries.filter { $0.beside == true } }

    /// True when every voice is a microphone beside the recording's sound (a Record take): the recording's own sound IS
    /// the Main microphone. Otherwise (a meeting with people's voices) the owner's voice file is the Main microphone.
    static func recordingSoundIsMain(_ entries: [VoiceEntry]) -> Bool { VoiceLaneOrder.besideRecordingSound(entries) }

    /// The default Main: the recording's own sound (nil) or the owner's file.
    static func defaultMain(_ entries: [VoiceEntry]) -> String? {
        recordingSoundIsMain(entries) ? nil : entries.first { $0.name.hasSuffix(" (you)") }?.file
    }

    /// Choices for the menu: the default Main first, then each extra. Empty when the take has no extra microphone.
    static func choices(_ entries: [VoiceEntry]) -> [MainMicChoice] {
        // A room's microphone that is already in the recording's sound can't be made Main over it.
        let beside = extras(entries).filter { !VoiceLaneOrder.isDoubled($0, among: entries) }
        guard !beside.isEmpty else { return [] }
        var out: [MainMicChoice] = []
        if recordingSoundIsMain(entries) {
            out.append(MainMicChoice(file: nil, name: "Recorded mix"))
        } else if let owner = entries.first(where: { $0.name.hasSuffix(" (you)") }) {
            out.append(MainMicChoice(file: owner.file, name: owner.name))
        }
        out += beside.map { MainMicChoice(file: $0.file, name: $0.name) }
        return out
    }

    /// The file that is Main now (nil: the recording's own sound).
    static func current(_ settings: VoiceMixSettings, entries: [VoiceEntry]) -> String? {
        if let file = settings.mainFile, entries.contains(where: { $0.file == file }) { return file }
        return defaultMain(entries)
    }

    /// Switches Main for the whole take (E3). The chosen track is turned on at its volume; the old Main is turned off
    /// (the recording's own sound through `recordingVolume`, a voice file through Mute); other tracks keep their setting.
    static func choosing(_ file: String?, in settings: VoiceMixSettings, entries: [VoiceEntry]) -> VoiceMixSettings {
        guard choices(entries).contains(where: { $0.file == file }) else { return settings }
        var next = settings
        let old = current(settings, entries: entries)
        guard old != file else { return settings }
        let standard = defaultMain(entries)
        next.mainFile = (file == standard) ? nil : file
        if let file {
            next.setMute(false, for: file)
            var lane = next.lane(file)
            lane.solo = false
            next.lanes[file] = lane
        }
        if let old { next.setMute(true, for: old) }
        return next
    }

    /// The recording's own sound as a volume: 1, or 0 when another track is Main (a Record take), or when a solo hides it.
    static func recordingVolume(_ settings: VoiceMixSettings, entries: [VoiceEntry]) -> Float {
        guard recordingSoundIsMain(entries) else { return 1 }
        if current(settings, entries: entries) != nil { return 0 }
        if entries.contains(where: { !VoiceLaneOrder.isDoubled($0, among: entries) && settings.lane($0.file).solo }) { return 0 }
        return 1
    }
}
