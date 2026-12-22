//
//  LabPlayerModel.swift
//
//  The multi-track player behind Sessions (docs/specs/lab.md R30): one device's screen layer and camera layer in sync with
//  its microphone voice, what its Mac played and the control room's voice, with the take's notes and event timeline beside it, and the marks
//  that were on the tester's screen drawn back over the picture.
//
//  Playback is ONE `AVPlayer` over an `AVMutableComposition`: the screen and camera files and the two voices all start at
//  the take's first frame (that is how `LabRecorder` writes them), so putting them at time zero lines them up, and the
//  player's own clock keeps them in step. The camera is composed into the corner the tile shows it in
//  (`LabGeometryRules.cameraRect`). Greenroom's editor playback (`TakeComposer`, `LayerCompositor`) is built for one take's
//  single `layers.json` plus a layout timeline; a Lab take has neither, so it is not used here. What is reused: the
//  manifest (`TakeLayerManifest`), the voice list (`VoiceStore`), the painter (`AnnotationPainter`), the clock words.
//
import AVFoundation
import AppKit
import Combine
import Foundation

@MainActor
final class LabPlayerModel: ObservableObject {
    let session: LabSessionSummary
    let takeName: String
    private let folder: URL
    private let deviceIDs: [String: String]   // folderName -> device id
    private let deviceNames: [String: String] // device id -> name
    /// folderName -> what the observer calls that tester ("Tester 1" or the label typed in New Session).
    let testerLabels: [String: String]

    @Published private(set) var contents: LabTakeContents
    @Published var selected: String
    @Published private(set) var items: [LabTimelineItem] = []
    @Published private(set) var currentMs = 0
    @Published private(set) var totalMs = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var screenAspect: CGFloat = 16.0 / 9
    @Published private(set) var marks: [LabMarkRecord] = []
    /// The observer's laser pointer on this tester's screen (positions and clicks), and when the tool went off.
    @Published private(set) var observerPointer = LabPointerTrack()
    @Published private(set) var pointerOffs: [Int] = []
    @Published var showObserverPointer = true
    @Published private(set) var speech: [ClosedRange<Double>] = []
    @Published var hearTester = true { didSet { applyMix() } }
    @Published var hearControlRoom = true { didSet { applyMix() } }
    @Published var hearMacSound = true { didSet { applyMix() } }
    /// Where this tester's Mac was playing something (the sound lane).
    @Published private(set) var soundSpans: [(start: Int, end: Int)] = []
    @Published private(set) var message: String?
    /// The heatmap control (R43, R44): Off, Clicks, Pointer or Gaze (experimental), over the whole take.
    @Published var heatMode: LabHeatmapMode = .off { didSet { if heatMode != oldValue { refreshHeatmap() } } }
    @Published private(set) var heatmap: LabHeatmapPicture?
    @Published private(set) var heatmapBusy = false
    @Published private(set) var heatmapError: String?
    /// Playback speed (0.5, 1, 1.5, 2).
    @Published var rate = 1.0 { didSet { if isPlaying { player.rate = Float(rate) } } }
    /// A picture to show instead of the video (off-screen renders only).
    @Published var stillImage: CGImage?
    private var heatData: LabHeatmapData?
    private var heatTask: Task<Void, Never>?

    let player = AVPlayer()
    private var events: [LabEvent] = []
    private var observer: Any?
    private var mix: [AVMutableAudioMixInputParameters] = []
    private var micTrackID: CMPersistentTrackID?
    private var controlTrackID: CMPersistentTrackID?
    private var soundTrackID: CMPersistentTrackID?
    private var cameraRect = CGRect.zero

    init(session: LabSessionSummary, file: LabSessionFile, folder: URL, takeName: String) {
        self.session = session
        self.takeName = takeName
        self.folder = folder
        let folderNames = LabTakeFiles.folderNames(for: file.devices.map(\.name))
        self.deviceIDs = Dictionary(uniqueKeysWithValues: zip(folderNames, file.devices.map(\.id)))
        self.deviceNames = Dictionary(uniqueKeysWithValues: file.devices.map { ($0.id, $0.name) })
        self.testerLabels = Dictionary(uniqueKeysWithValues: zip(folderNames, file.devices.indices.map { file.testerLabel(at: $0) }))
        let contents = LabTakeLoader.load(takeName: takeName, in: folder, deviceFolders: folderNames)
        self.contents = contents
        self.selected = contents.devices.first(where: LabPlayerRules.isPlayable)?.folderName ?? contents.devices.first?.folderName ?? ""
        let take = LabTakeFiles.takeURL(name: takeName, in: folder)
        events = LabEventStore.load(for: take)
        let notes = LabNoteRules.notes(ScreenroomNotesFile.load(in: folder), take: takeName)
        items = LabTimelineRules.items(events: events, notes: notes, deviceNames: deviceNames)
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.timeChanged(time) }
        }
        NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
        Task { await select(selected) }
    }

    /// Off-screen renders: a player that holds what it is given and opens nothing.
    init(preview session: LabSessionSummary, takeName: String, devices: [LabSessionDevice], labels: [String], events: [LabEvent], notes: [ScreenroomNote],
         totalMs: Int, currentMs: Int, aspect: CGFloat = 16.0 / 9) {
        self.session = session
        self.takeName = takeName
        self.folder = URL(fileURLWithPath: "/dev/null")
        let folderNames = LabTakeFiles.folderNames(for: devices.map(\.name))
        self.deviceIDs = Dictionary(uniqueKeysWithValues: zip(folderNames, devices.map(\.id)))
        self.deviceNames = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0.name) })
        self.testerLabels = Dictionary(uniqueKeysWithValues: zip(folderNames, labels))
        self.contents = LabTakeContents(name: takeName, devices: folderNames.map { .init(folderName: $0, screenFile: nil, cameraFile: nil, micFile: nil) }, controlRoomVoice: nil)
        self.selected = folderNames.first ?? ""
        self.events = events
        self.items = LabTimelineRules.items(events: events, notes: LabNoteRules.notes(notes, take: takeName), deviceNames: deviceNames)
        self.totalMs = totalMs
        self.currentMs = currentMs
        self.screenAspect = aspect
        self.speech = []
    }

    /// Off-screen renders: the heatmap picture, set by hand.
    func applyPreview(heatMode: LabHeatmapMode, heatmap: LabHeatmapPicture?, still: CGImage?) {
        self.heatMode = heatMode
        self.heatmap = heatmap
        self.stillImage = still
        self.speech = LabPlayerRules.laneFractions(spans: events.filter { $0.kind == .testerSpeech }.map { (start: $0.t, end: $0.payload.endMs ?? $0.t) }, totalMs: totalMs)
    }

    // MARK: Lanes (the watch page's timeline)

    var speechBars: [LabLaneBar] { LabLaneRules.speech(events: events, device: selectedDeviceID, totalMs: totalMs) }
    var moments: [LabMoment] { LabLaneRules.moments(items: items, events: events, device: selectedDeviceID) }

    deinit { if let observer { player.removeTimeObserver(observer) } }

    var deviceChoices: [LabTakeContents.DeviceTracks] { contents.devices }

    var selectedDeviceID: String? { deviceIDs[selected] }

    /// The timeline beside the video: this device's lines plus the ones for everybody.
    var visibleItems: [LabTimelineItem] { LabTimelineRules.filtered(items, device: selectedDeviceID) }

    var currentIndex: Int? { LabTimelineRules.currentIndex(in: visibleItems, atMs: currentMs) }

    // MARK: Choosing a device

    func select(_ folderName: String) async {
        selected = folderName
        player.pause(); isPlaying = false
        heatTask?.cancel(); heatData = nil; heatmap = nil; heatmapError = nil
        guard let device = contents.devices.first(where: { $0.folderName == folderName }) else { player.replaceCurrentItem(with: nil); return }
        guard LabPlayerRules.isPlayable(device) || device.micFile != nil || device.soundFile != nil else {
            message = "\(folderName) has nothing to play in this take."; player.replaceCurrentItem(with: nil); return
        }
        message = nil
        let built = await Self.compose(device: device, control: contents.controlRoomVoice)
        guard let built else { message = "This take could not be opened."; return }
        mix = []
        micTrackID = built.micID; controlTrackID = built.controlID; soundTrackID = built.soundID
        screenAspect = built.screenSize.map { $0.width / max(1, $0.height) } ?? 16.0 / 9
        totalMs = Int((built.duration * 1000).rounded())
        let item = AVPlayerItem(asset: built.composition)
        item.videoComposition = built.video
        player.replaceCurrentItem(with: item)
        applyMix()
        currentMs = 0; marks = []
        loadObserverPointer(device: folderName)
        await loadSpeech(device: device)
        soundSpans = []
        if let url = device.soundFile {
            let spans = LabSoundRules.audibleSpans(mono: await LabSpeechAnalyzer.samples(of: url))
            if selected == folderName { soundSpans = spans }
        }
        heatData = LabHeatmapData.load(take: LabTakeFiles.takeURL(name: takeName, in: folder), device: folderName, screenFile: device.screenFile,
                                       aspect: Double(screenAspect), totalMs: totalMs)
        refreshHeatmap()
    }

    private func loadObserverPointer(device folderName: String) {
        let take = LabTakeFiles.takeURL(name: takeName, in: folder)
        observerPointer = LabPointerStore.load(device: LabObserverPointerRules.storeName(device: folderName), for: take) ?? LabPointerTrack()
        pointerOffs = events.filter { $0.kind == .pointerOff && $0.device == deviceIDs[folderName] }.map(\.t)
    }

    var observerPointerSpans: [(start: Int, end: Int)] { LabObserverPointerRules.spans(observerPointer, offs: pointerOffs) }

    /// The playhead now, finer than `currentMs` (10 a second) so the pointer glides.
    var playheadMs: Int {
        let time = player.currentTime()
        return isPlaying && time.isNumeric ? Int((time.seconds * 1000).rounded()) : currentMs
    }

    // MARK: Heatmaps

    /// Builds the picture for the focused device and mode (a still read from the screen file, so off the main thread's way).
    func refreshHeatmap() {
        heatTask?.cancel()
        guard heatMode != .off, let data = heatData else { heatmap = nil; heatmapBusy = false; return }
        let mode = heatMode
        heatmapBusy = true
        heatTask = Task { [weak self] in
            let picture = await data.picture(mode: mode)
            guard !Task.isCancelled, let self else { return }
            self.heatmap = picture
            self.heatmapBusy = false
        }
    }

    /// Asks where to save, then writes the picture with its caption (for gaze, "Experimental" is in the file name and on it).
    func exportHeatmap() {
        guard let picture = heatmap, let data = heatData else { return }
        let name = LabHeatmapRules.exportName(take: takeName, device: selected, mode: picture.mode)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let takeLabel = takeName, device = selected
        Task { [weak self] in
            guard let image = await data.exportImage(picture, take: takeLabel, device: device), let png = LabHeatmapRender.png(image) else {
                self?.heatmapError = "The heatmap could not be saved."; return
            }
            do { try png.write(to: url, options: .atomic) } catch { self?.heatmapError = "The heatmap could not be saved: \(error.localizedDescription)" }
        }
    }

    private struct Built {
        var composition: AVMutableComposition
        var video: AVVideoComposition?
        var screenSize: CGSize?
        var duration: Double
        var micID: CMPersistentTrackID?
        var controlID: CMPersistentTrackID?
        var soundID: CMPersistentTrackID?
    }

    private static func compose(device: LabTakeContents.DeviceTracks, control: URL?) async -> Built? {
        let comp = AVMutableComposition()
        var duration = 0.0
        var screenSize: CGSize?
        var screenTrack: AVMutableCompositionTrack?
        var cameraTrack: AVMutableCompositionTrack?
        var cameraSize: CGSize?

        func addVideo(_ url: URL) async -> (AVMutableCompositionTrack, CGSize)? {
            let asset = AVURLAsset(url: url)
            guard let source = try? await asset.loadTracks(withMediaType: .video).first,
                  let range = try? await source.load(.timeRange), let size = try? await source.load(.naturalSize),
                  let track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            try? track.insertTimeRange(range, of: source, at: .zero)
            duration = max(duration, range.end.seconds)
            return (track, size)
        }
        func addAudio(_ url: URL) async -> CMPersistentTrackID? {
            let asset = AVURLAsset(url: url)
            guard let source = try? await asset.loadTracks(withMediaType: .audio).first,
                  let range = try? await source.load(.timeRange),
                  let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            try? track.insertTimeRange(range, of: source, at: .zero)
            duration = max(duration, range.end.seconds)
            return track.trackID
        }
        if let url = device.screenFile, let (track, size) = await addVideo(url) { screenTrack = track; screenSize = size }
        if let url = device.cameraFile, let (track, size) = await addVideo(url) { cameraTrack = track; cameraSize = size }
        let micID = await device.micFile.asyncFlatMap(addAudio)
        let controlID = await control.asyncFlatMap(addAudio)
        let soundID = await device.soundFile.asyncFlatMap(addAudio)
        guard screenTrack != nil || cameraTrack != nil || micID != nil || soundID != nil else { return nil }

        var video: AVVideoComposition?
        if let screenTrack, let screenSize {
            let render = screenSize
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: comp.duration)
            var layers: [AVMutableVideoCompositionLayerInstruction] = []
            if let cameraTrack, let cameraSize {
                let rect = LabGeometryRules.cameraRect(in: CGRect(origin: .zero, size: render), cameraAspect: cameraSize.width / max(1, cameraSize.height))
                let li = AVMutableVideoCompositionLayerInstruction(assetTrack: cameraTrack)
                let scale = rect.width / max(1, cameraSize.width)
                li.setTransform(CGAffineTransform(scaleX: scale, y: scale).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)), at: .zero)
                layers.append(li)
            }
            layers.append(AVMutableVideoCompositionLayerInstruction(assetTrack: screenTrack))
            instruction.layerInstructions = layers
            let vc = AVMutableVideoComposition()
            vc.renderSize = render
            vc.frameDuration = CMTime(value: 1, timescale: 30)
            vc.instructions = [instruction]
            video = vc
        }
        return Built(composition: comp, video: video, screenSize: screenSize, duration: duration, micID: micID, controlID: controlID, soundID: soundID)
    }

    private func applyMix() {
        guard let item = player.currentItem else { return }
        let audio = AVMutableAudioMix()
        var params: [AVMutableAudioMixInputParameters] = []
        for (id, on) in [(micTrackID, hearTester), (controlTrackID, hearControlRoom), (soundTrackID, hearMacSound)] {
            guard let id, let track = item.asset.track(withTrackID: id) else { continue }
            let p = AVMutableAudioMixInputParameters(track: track)
            p.setVolume(on ? 1 : 0, at: .zero)
            params.append(p)
        }
        audio.inputParameters = params
        item.audioMix = audio
    }

    private func loadSpeech(device: LabTakeContents.DeviceTracks) async {
        guard let id = deviceIDs[device.folderName] else { speech = []; return }
        let spans = events.filter { $0.kind == .testerSpeech && $0.device == id }.map { (start: $0.t, end: $0.payload.endMs ?? $0.t) }
        speech = LabPlayerRules.laneFractions(spans: spans, totalMs: totalMs)
    }

    // MARK: Transport

    func togglePlay() {
        if isPlaying { player.pause(); isPlaying = false }
        else {
            if totalMs > 0, currentMs >= totalMs - 100 { seek(toMs: 0) }
            player.play(); player.rate = Float(rate); isPlaying = true
        }
    }

    func seek(toMs ms: Int) {
        let clamped = min(max(0, ms), max(totalMs, 0))
        player.seek(to: CMTime(value: Int64(clamped), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
        currentMs = clamped
        updateMarks()
    }

    private func timeChanged(_ time: CMTime) {
        guard time.isNumeric else { return }
        currentMs = Int((time.seconds * 1000).rounded())
        updateMarks()
    }

    private func updateMarks() {
        guard let id = selectedDeviceID else { marks = []; return }
        marks = LabMarkRules.replay(events, device: id, atMs: currentMs)
    }

    var timeLabel: String { LabPlayerRules.timeLabel(currentMs: currentMs, totalMs: totalMs) }
}

private extension Optional {
    func asyncFlatMap<T>(_ transform: (Wrapped) async -> T?) async -> T? {
        guard let value = self else { return nil }
        return await transform(value)
    }
}
