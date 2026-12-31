//
//  EditorVoices.swift
//  Greenroom
//
//  The editor's view of a take's separate voices (docs/specs/editor-voice-tracks.md):
//  which files exist and can be read, the saved Mute / Solo / volume settings,
//  and each voice's waveform. The rules are in VoiceTracksRules.swift; this
//  object only gathers facts (off the main thread) and holds the result.
//
import AVFoundation
import Foundation

@MainActor
final class EditorVoices: ObservableObject {
    /// R1.1 / R7: no section, usable, or one line saying why the recording's own sound is used.
    @Published private(set) var availability: VoiceAvailability = .none
    /// The take's voices, owner first, that have a file (R1.3).
    @Published private(set) var entries: [VoiceEntry] = []
    /// R1.4: normalised peaks per file name, once computed.
    @Published private(set) var waveforms: [String: [Float]] = [:]
    /// R1.2, R2, R5: what the person chose. It is part of the take's edit document (`TakeEditDocument.voices`), which the editor
    /// saves; nothing is written from here.
    @Published var settings = VoiceMixSettings() {
        didSet {
            guard settings != oldValue else { return }
            onSettingsChanging?(oldValue)
            onChange?()
        }
    }

    /// R15: whether the Voices lane is opened into one lane per person. A view choice kept per take
    /// (`editor-view.json` beside the mix); not an edit, so not in undo.
    @Published private(set) var lanesOpen = false

    /// Called after `settings` changes, and after a take opens or closes.
    var onChange: (() -> Void)?
    /// Called with the settings as they were, just after a change (the editor's undo remembers them).
    /// Not called when a take opens or closes.
    var onSettingsChanging: ((VoiceMixSettings) -> Void)?

    private(set) var folder: URL?
    private var waveformTask: Task<Void, Never>?
    static let waveformBuckets = 240

    /// R3: separate voices are used when they are all there and the switch is on.
    var isActive: Bool { availability.isUsable && settings.useSeparate }

    func setLanesOpen(_ open: Bool) {
        guard open != lanesOpen else { return }
        lanesOpen = open
        if let folder { LaneViewState.save(LaneViewState(voicesOpen: open), in: folder) }
    }

    /// The files to put under the video, in lane order (empty unless active).
    var activeURLs: [URL] {
        guard isActive, let folder else { return [] }
        return entries.map { folder.appendingPathComponent($0.file) }
    }

    /// R122: every voice is the phone's microphone (none is in the recording's mix), so they play beside the recording's own
    /// sound and the recording's sound is kept. When people's voices are there too, they carry the whole meeting as before.
    var besideRecordingSound: Bool { VoiceLaneOrder.besideRecordingSound(entries) }

    /// Several microphones (docs/specs/multiple-mics.md E2): the Main choices, empty when the take has no extra microphone.
    var mainChoices: [MainMicChoice] { MainMicRules.choices(entries) }
    /// The file that is Main now (nil: the recording's own sound).
    var mainFile: String? { MainMicRules.current(settings, entries: entries) }
    /// E4: the recording's own sound as a volume in the audio mix (1 unless another track is Main).
    var activeRecordingVolume: Float { isActive ? MainMicRules.recordingVolume(settings, entries: entries) : 1 }
    /// E3: makes one track Main for the whole take.
    func makeMain(_ file: String?) { settings = MainMicRules.choosing(file, in: settings, entries: entries) }

    /// One volume per active file (R2, R3.3).
    var activeVolumes: [Float] {
        isActive ? VoiceLaneOrder.playing(settings.volumes(for: entries.map(\.file)), of: entries) : []
    }

    /// A take's voices as read from disk, before anything of the editor is changed.
    struct Loaded {
        var folder: URL?
        var entries: [VoiceEntry] = []
        var lanesOpen = false
        var settings = VoiceMixSettings()
        var availability = VoiceAvailability.none
        /// Listed voices whose files are not there (their settings stay in the draft, R153).
        var missingFiles: [String] = []
    }

    /// Looks at the take's voices folder: the list, whether each file is there
    /// and can be read, the saved settings. Never throws; trouble is a line.
    nonisolated static func read(take: URL, saved: VoiceMixSettings?) async -> Loaded {
        let dir = VoiceStore.folder(for: take)
        var loaded = Loaded()
        guard let data = try? Data(contentsOf: VoiceStore.listURL(in: dir)),
              let listed = VoiceStore.decode(data), !listed.isEmpty else { return loaded }
        let ordered = VoiceLaneOrder.sorted(listed)
        let present = ordered.filter { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.file).path) }
        let missing = ordered.count - present.count
        var unreadable = 0
        for entry in present where !(await Self.canRead(dir.appendingPathComponent(entry.file))) { unreadable += 1 }

        loaded.folder = dir
        loaded.entries = present
        loaded.missingFiles = ordered.map(\.file).filter { file in !present.contains { $0.file == file } }
        loaded.lanesOpen = LaneViewState.load(in: dir).voicesOpen
        var settings = saved ?? VoiceMixSettings()
        settings.prune(to: present.map(\.file))
        // R122: the phone's microphone starts muted in the edit: it hears the room the main microphone already hears.
        for entry in present where VoiceLaneOrder.startsMuted(entry) && settings.lanes[entry.file] == nil {
            settings.setMute(true, for: entry.file)
        }
        loaded.settings = settings
        loaded.availability = VoiceAvailability.decide(listed: ordered.count, missing: missing, unreadable: unreadable)
        return loaded
    }

    func open(take: URL, saved: VoiceMixSettings? = nil) async {
        apply(await Self.read(take: take, saved: saved))
    }

    func apply(_ loaded: Loaded) {
        close()
        folder = loaded.folder
        entries = loaded.entries
        lanesOpen = loaded.lanesOpen
        // Set quietly: opening is not a change to save.
        let previous = onChange, previousChanging = onSettingsChanging
        onChange = nil
        onSettingsChanging = nil
        settings = loaded.settings
        onChange = previous
        onSettingsChanging = previousChanging
        availability = loaded.availability
        if let folder, availability.isUsable { startWaveforms(in: folder, files: entries.map(\.file)) }
    }

    func close() {
        waveformTask?.cancel()
        waveformTask = nil
        folder = nil
        entries = []
        lanesOpen = false
        waveforms = [:]
        availability = .none
        let previous = onChange, previousChanging = onSettingsChanging
        onChange = nil
        onSettingsChanging = nil
        settings = VoiceMixSettings()
        onChange = previous
        onSettingsChanging = previousChanging
    }

    // MARK: facts from the files

    /// R7.1: a file is readable when it has an audio track with a length.
    nonisolated static func canRead(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              let length = try? await asset.load(.duration).seconds, length.isFinite, length > 0 else { return false }
        return true
    }

    /// R1.4: one pass per file, off the main thread, kept in memory only.
    private func startWaveforms(in dir: URL, files: [String]) {
        waveformTask = Task { [weak self] in
            for file in files {
                if Task.isCancelled { return }
                let peaks = await Self.peaks(of: dir.appendingPathComponent(file), buckets: Self.waveformBuckets)
                if Task.isCancelled { return }
                guard let peaks else { continue }
                self?.waveforms[file] = WaveformBuckets.normalised(peaks)
            }
        }
    }

    nonisolated static func peaks(of url: URL, buckets: Int) async -> [Float]? {
        await Task.detached(priority: .utility) { () -> [Float]? in
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let seconds = try? await asset.load(.duration).seconds, seconds > 0,
                  let reader = try? AVAssetReader(asset: asset) else { return nil }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: VoiceRules.sampleRate,
                AVNumberOfChannelsKey: 1,
            ])
            reader.add(output)
            guard reader.startReading() else { return nil }
            var buckets = WaveformBuckets(totalFrames: Int(seconds * Double(VoiceRules.sampleRate)), buckets: buckets)
            while !Task.isCancelled, let sample = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let length = CMBlockBufferGetDataLength(block)
                var floats = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
                let status = floats.withUnsafeMutableBytes {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
                }
                if status == kCMBlockBufferNoErr { buckets.add(floats) }
            }
            return Task.isCancelled ? nil : buckets.peaks
        }.value
    }
}
