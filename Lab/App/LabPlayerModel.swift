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

/// The two writes of a WorkDrive recording's notes. `add`: at, words, id; back comes the line as written.
struct LabNotesServer {
    var owner: Bool
    var add: (Int, String, UUID) async throws -> Data
    var remove: (UUID) async throws -> Void
}

@MainActor
final class LabPlayerModel: ObservableObject {
    let session: LabSessionSummary
    let takeName: String
    /// The take of a recording in WorkDrive, streamed; nil for one on this Mac. Nothing of it is on disk.
    let remote: LabCloudTake?
    /// What the tester did on the pages and in the apps, for the Activity tab. Empty for a person who may only view.
    @Published private(set) var activity = LabRecordingActivity()
    var canEdit: Bool { remote?.canEdit ?? true }
    private let folder: URL
    private let deviceIDs: [String: String]   // folderName -> device id
    private let deviceNames: [String: String] // device id -> name
    private var deviceFamilies: [String: LabOSFamily] = [:] // folderName -> what it ran
    /// folderName -> what the observer calls that tester ("Tester 1" or the label typed in New Session).
    let testerLabels: [String: String]

    @Published private(set) var contents: LabTakeContents
    @Published var selected: String
    @Published private(set) var items: [LabTimelineItem] = []
    /// What may be trouble for this tester (R51). Suggestions, read from the take and never part of its log.
    @Published var troubleItems: [LabTimelineItem] = []
    /// The watched laptop's sections in this take (LW9).
    @Published private(set) var sectionRun: LabSectionRun?
    @Published private(set) var currentMs = 0
    /// The moment last jumped to, until the playhead is moved some other way.
    @Published private var anchor: LabMomentAnchor?
    /// Types the Moments list and lane leave out.
    @Published var hiddenCategories = Set<LabEventCategory>()
    /// The one group the list and timeline are narrowed to (nil: all), and the search text.
    @Published var focus: LabMomentGroup? { didSet { if focus != .tag { tagFocus = nil } } }
    /// One tag under the Tags chip.
    @Published var tagFocus: LabTag?
    @Published var search = ""
    /// When the tester clicked, for the timeline: a burst of them is where they struggled.
    @Published private(set) var testerClicks: [Int] = []
    @Published private(set) var clipBusy = false
    @Published var clipError: String?
    @Published private(set) var totalMs = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var screenAspect: CGFloat = 16.0 / 9
    /// The camera's box over the screen (0 to 1), nil when there is none to move.
    @Published private(set) var cameraBox: CGRect?
    /// Where the watcher dragged it (its top left, 0 to 1); kept while the recording is open.
    private var cameraSpot: CGPoint?
    private var moveCameraIn: ((CGPoint) -> (video: AVVideoComposition, camera: CGRect))?
    /// When the screen file's first picture is (it can be seconds after the take began).
    @Published private(set) var screenStartMs = 0
    /// What the watcher turned off in this take.
    @Published private(set) var view = LabTakeView()
    @Published private(set) var viewError: String?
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
    /// The maps over the video (R43, R44; LW12): any mix of the three, none until one is chosen.
    @Published var heatOn: Set<LabHeatmapMode> = []
    /// Builds up with the playhead, or the whole take.
    @Published var heatLive = true
    /// The one the screen cards and a single map are of.
    private var heatPreferred: LabHeatmapMode = .clicks
    var heatModes: [LabHeatmapMode] { LabHeatWords.order.filter(heatOn.contains) }
    var heatSource: LabHeatmapMode {
        get { heatModes.contains(heatPreferred) ? heatPreferred : heatModes.first ?? heatPreferred }
        set { heatPreferred = newValue; if !heatOn.isEmpty { heatOn = [newValue] } }
    }
    var heatMode: LabPlayerHeatMode {
        get { heatOn.isEmpty ? .off : heatLive ? .live : .whole }
        set {
            guard newValue != .off else { heatOn = []; return }
            heatLive = newValue == .live
            if heatOn.isEmpty { heatOn = [heatPreferred]; pickHeatSource() }
        }
    }
    /// In Live: everything up to the playhead, or only the last seconds.
    @Published var heatRange: LabHeatRange = .soFar
    @Published private(set) var heatData: LabHeatmapData?
    @Published private(set) var heatmapError: String?
    /// The map of the screen under the playhead, or of all of them (R51).
    @Published var heatScope = LabHeatScope.thisScreen
    /// The screens of the tester being watched.
    let screens: LabScreensModel
    private var screensBag: AnyCancellable?
    var heatTimelines: [LabHeatKey: LabHeatTimeline] = [:]
    var cardPointCache: [LabHeatKey: [LabHeatPoint]] = [:]
    var cachedCards: [LabScreenCard]?
    private(set) var keysMs: [Int] = []
    /// Playback speed (0.5, 1, 1.5, 2).
    @Published var rate = 1.0 { didSet { if isPlaying { player.rate = Float(rate) } } }
    /// A picture to show instead of the video (off-screen renders only).
    @Published var stillImage: CGImage?

    let player = AVPlayer()
    private(set) var events: [LabEvent] = []
    private var takeNotes: [ScreenroomNote] = []
    private var takeMarks: [UUID: LabNoteMark] = [:]
    private var speakerNames: [String: String] = [:]
    /// Writes a note of a WorkDrive recording, and takes one out; set by its page for the owner and people who can edit.
    var notesServer: LabNotesServer?
    private var mine: Set<UUID> = []
    @Published private(set) var noteProblem: String?
    private var observer: Any?
    private var mix: [AVMutableAudioMixInputParameters] = []
    private var micTrackID: CMPersistentTrackID?
    private var controlTrackID: CMPersistentTrackID?
    private var soundTrackID: CMPersistentTrackID?
    private var cameraRect = CGRect.zero

    /// The take's stem in its session folder (`LabTakeFiles.takeURL`).
    var takeURL: URL { LabTakeFiles.takeURL(name: takeName, in: folder) }

    init(session: LabSessionSummary, file: LabSessionFile, folder: URL, takeName: String, screens: LabScreensModel? = nil) {
        self.screens = screens ?? LabScreensModel()
        self.remote = nil
        self.session = session
        self.takeName = takeName
        self.folder = folder
        let folderNames = LabTakeFiles.folderNames(for: file.devices.map(\.name))
        self.deviceIDs = Dictionary(uniqueKeysWithValues: zip(folderNames, file.devices.map(\.id)))
        self.deviceNames = Dictionary(uniqueKeysWithValues: file.devices.map { ($0.id, $0.name) })
        self.deviceFamilies = Dictionary(uniqueKeysWithValues: zip(folderNames, file.devices.map { Self.family(of: $0) }))
        self.testerLabels = Dictionary(uniqueKeysWithValues: zip(folderNames, file.devices.indices.map { file.testerLabel(at: $0) }))
        let contents = LabTakeLoader.load(takeName: takeName, in: folder, deviceFolders: folderNames)
        self.contents = contents
        self.view = file.view(take: takeName)
        self.selected = contents.devices.first(where: LabPlayerRules.isPlayable)?.folderName ?? contents.devices.first?.folderName ?? ""
        let take = LabTakeFiles.takeURL(name: takeName, in: folder)
        events = LabEventStore.load(for: take)
        takeNotes = LabNoteRules.notes(ScreenroomNotesFile.load(in: folder), take: takeName)
        takeMarks = LabNotesFile.marks(in: folder)
        speakerNames = Dictionary(uniqueKeysWithValues: zip(file.devices.map(\.id), file.testerLabels))
        rebuildItems()
        start()
    }

    /// A recording in WorkDrive. The screens are those that came with it; nothing is analysed or written here.
    init(cloud take: LabCloudTake, session: LabSessionSummary, screens: LabScreensModel? = nil) {
        let loader = take.stream, known = take.screens
        self.screens = screens ?? LabScreensModel(
            analyze: { _, _, _ in throw CancellationError() }, load: { device, _ in known[device] }, save: { _, _, _ in false },
            still: { await LabHeatmapRender.still(of: loader.asset($0), atMs: $1, maxWidth: 320) })
        self.remote = take
        self.session = session
        self.takeName = take.contents.name
        // Nothing is there: every read of the disk finds nothing, and no write can succeed.
        self.folder = URL(fileURLWithPath: "/dev/null/cloud-" + session.folderName)
        let folders = take.contents.devices.map(\.folderName)
        self.deviceIDs = take.deviceIDs
        self.deviceNames = Dictionary(take.deviceIDs.map { ($0.value, $0.key) }) { a, _ in a }
        self.testerLabels = Dictionary(uniqueKeysWithValues: folders.map { ($0, $0) })
        self.contents = take.contents
        self.selected = take.contents.devices.first(where: LabPlayerRules.isPlayable)?.folderName ?? folders.first ?? ""
        self.events = take.events
        takeNotes = take.notes
        takeMarks = take.marks
        speakerNames = [:]
        rebuildItems()
        self.totalMs = Int((take.seconds * 1000).rounded())
        start()
    }

    private func start() {
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.timeChanged(time) }
        }
        NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            let ended = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                if ended == self?.player.currentItem.map(ObjectIdentifier.init) { self?.isPlaying = false }
            }
        }
        watchScreens()
        Task { await select(selected) }
    }

    private func watchScreens() {
        screensBag = screens.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        screens.changed = { [weak self] in
            self?.forgetScreenCaches()
            self?.findTrouble()
        }
    }

    /// Off-screen renders: a player that holds what it is given and opens nothing.
    init(preview session: LabSessionSummary, takeName: String, devices: [LabSessionDevice], labels: [String], events: [LabEvent], notes: [ScreenroomNote],
         totalMs: Int, currentMs: Int, aspect: CGFloat = 16.0 / 9, marks: [UUID: LabNoteMark] = [:]) {
        self.screens = LabScreensModel(still: { _, _ in nil })
        self.remote = nil
        self.session = session
        self.takeName = takeName
        self.folder = URL(fileURLWithPath: "/dev/null")
        let folderNames = LabTakeFiles.folderNames(for: devices.map(\.name))
        self.deviceIDs = Dictionary(uniqueKeysWithValues: zip(folderNames, devices.map(\.id)))
        self.deviceNames = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0.name) })
        self.testerLabels = Dictionary(uniqueKeysWithValues: zip(folderNames, labels))
        self.deviceFamilies = Dictionary(uniqueKeysWithValues: zip(folderNames, devices.map { Self.family(of: $0) }))
        self.contents = LabTakeContents(name: takeName, devices: folderNames.map { .init(folderName: $0, screenFile: nil, cameraFile: nil, micFile: nil) }, controlRoomVoice: nil)
        self.selected = folderNames.first ?? ""
        self.events = events
        self.items = LabTimelineRules.items(events: events, notes: LabNoteRules.notes(notes, take: takeName), deviceNames: deviceNames,
                                            speakerNames: Dictionary(uniqueKeysWithValues: zip(devices.map(\.id), labels)), marks: marks)
        self.totalMs = totalMs
        self.currentMs = currentMs
        self.screenAspect = aspect
        self.speech = []
        watchScreens()
    }

    /// Off-screen renders: the picture, the tester's data and the playhead, set by hand.
    func applyPreview(heat: LabHeatmapData?, mode: LabPlayerHeatMode = .off, source: LabHeatmapMode = .clicks, still: CGImage?,
                      testerClicks: [Int] = [], sound: [(start: Int, end: Int)] = [], sections: LabSectionRun? = nil) {
        self.sectionRun = sections
        self.heatData = heat
        forgetScreenCaches()
        self.heatMode = mode
        self.heatSource = source   // after the mode, which picks one by itself
        self.testerClicks = testerClicks
        self.soundSpans = sound
        self.stillImage = still
        self.speech = LabPlayerRules.laneFractions(spans: events.filter { $0.kind == .testerSpeech }.map { (start: $0.t, end: $0.payload.endMs ?? $0.t) }, totalMs: totalMs)
    }

    // MARK: Notes (LW12): everybody reads; the owner and people who can edit add one at the playhead and delete their own

    private func rebuildItems() {
        items = LabTimelineRules.items(events: events, notes: takeNotes, deviceNames: deviceNames, speakerNames: speakerNames, marks: takeMarks)
    }

    var canAddNotes: Bool { remote == nil ? folder.path != "/dev/null" : canEdit && notesServer != nil }

    /// A session on this Mac is this person's own; in WorkDrive the owner takes out any, somebody who can edit what they added.
    func mayDeleteNote(_ item: LabTimelineItem) -> Bool {
        guard item.isNote, let id = UUID(uuidString: item.id), canAddNotes else { return false }
        guard let remote else { return true }
        if notesServer?.owner == true { return true }
        return remote.you != nil && addedByNow[id] == remote.you
    }

    private var addedByNow: [UUID: String] { (remote?.addedBy ?? [:]).merging(addedHere) { $1 } }
    /// Notes added while this page is open are this person's.
    private var addedHere: [UUID: String] {
        guard let you = remote?.you else { return [:] }
        return Dictionary(uniqueKeysWithValues: mine.map { ($0, you) })
    }

    /// False with `noteProblem` saying why; the words stay in the box.
    func addNote(_ words: String, atMs: Int, id: UUID = UUID()) async -> Bool {
        guard canAddNotes, let note = LabNoteRules.note(text: words, firstKeystrokeMs: atMs, takeName: takeName, id: id) else { return false }
        noteProblem = nil
        if remote == nil {
            guard ScreenroomNotesFile.append(note, in: folder) else { noteProblem = "Couldn\u{2019}t save the note. Your words are still here. Try again."; return false }
            takeNotes.append(note)
        } else {
            guard let server = notesServer else { return false }
            do {
                let line = try await server.add(note.atMs, note.text, id)
                let read = LabCloudTakeRules.notes(line, take: takeName, takeCount: 1).notes.first ?? note
                takeNotes.removeAll { $0.id == read.id }
                takeNotes.append(read)
                mine.insert(read.id)
            } catch {
                noteProblem = (error as? LabRecordingsError)?.words ?? "Couldn\u{2019}t save the note. Your words are still here. Try again."
                return false
            }
        }
        takeNotes.sort { $0.atMs < $1.atMs }
        rebuildItems()
        return true
    }

    func deleteNote(_ item: LabTimelineItem) async {
        guard mayDeleteNote(item), let id = UUID(uuidString: item.id) else { return }
        noteProblem = nil
        if remote == nil {
            LabNotesFile.remove([id], in: folder)
        } else {
            do { try await notesServer?.remove(id) }
            catch { noteProblem = (error as? LabRecordingsError)?.words ?? "Couldn\u{2019}t delete the note. Try again."; return }
        }
        takeNotes.removeAll { $0.id == id }
        rebuildItems()
    }

    /// The section under the playhead, as "Section 2. Checkout".
    var sectionNow: String? {
        let at = Double(currentMs) / 1000
        guard let i = sectionSpans.firstIndex(where: { at >= $0.from && at < $0.to }) else { return nil }
        let name = sectionSpans[i].name
        return name == "Section \(i + 1)" ? name : "Section \(i + 1). \(name)"
    }

    // MARK: Lanes (the watch page's timeline)

    var speechBars: [LabLaneBar] { LabLaneRules.speech(events: events, device: selectedDeviceID, totalMs: totalMs) }

    /// The Voices lane: who spoke when, from the transcript when there is one, else from the take's log.
    var voiceBars: [LabLaneBar] {
        let lines = LabTranscriptRules.lines((remote.map(\.transcript) ?? LabTranscriptQueue.shared.transcript(for: takeURL))?.segments ?? [], tester: selected)
        guard !lines.isEmpty else { return speechBars }
        return lines.enumerated().map { i, l in LabLaneBar(id: "v\(i)", source: .tester, startMs: l.startMs, endMs: l.endMs) }
    }

    deinit { if let observer { player.removeTimeObserver(observer) } }

    var deviceChoices: [LabTakeContents.DeviceTracks] { contents.devices }
    /// The machine being watched ran this; a session that does not say was recorded from a Mac.
    var selectedFamily: LabOSFamily { deviceFamilies[selected] ?? .mac }

    private static func family(of device: LabSessionDevice) -> LabOSFamily {
        let family = LabDeviceLabelRules.family(os: device.os)
        return family == .unknown ? .mac : family
    }

    var selectedDeviceID: String? { deviceIDs[selected] }

    /// Everything logged for this tester and for everybody, with this tester's trouble spots among them.
    var deviceItems: [LabTimelineItem] {
        let logged = LabTimelineRules.filtered(items, device: selectedDeviceID)
        let sections = LabTimelineRules.sectionItems(sectionSpans, device: selectedDeviceID)
        return LabScreenShowRules.merged(LabScreenShowRules.merged(logged, sections), troubleItems)
    }

    /// The finished stretches. A section still open (the app never got to Stop) ends where the take does.
    var sectionSpans: [LabSectionSpan] { remote.map { $0.sections[selected] ?? [] } ?? sectionRun?.spans(takeEnd: Double(totalMs) / 1000) ?? [] }

    /// The list beside the video: the tester's lines, narrowed by the chip, the types menu and the search.
    var visibleItems: [LabTimelineItem] {
        let words = search.lowercased().split(separator: " ")
        return deviceItems.filter { item in
            guard !hiddenCategories.contains(item.category), focus.map(item.matches) ?? true,
                  tagFocus == nil || item.mark?.tag == tagFocus else { return false }
            if words.isEmpty { return true }
            let hay = (item.text + " " + ChatLogRules.clock(ms: item.ms)).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    /// The ticks on the timeline: the same lines, without speech (it has its own lane).
    var timelineItems: [LabTimelineItem] { visibleItems.filter { $0.category != .speech } }

    /// The types this take has for this tester, in the menu's order.
    var categories: [LabEventCategory] {
        let present = Set(deviceItems.map(\.category))
        return LabEventCategory.allCases.filter(present.contains)
    }

    /// The line being watched (a jump lands a little before its moment, which still counts as that line).
    var currentIndex: Int? {
        let items = visibleItems
        guard let anchor, anchor.holds(currentMs: currentMs) else {
            return LabTimelineRules.currentIndex(in: items, atMs: currentMs + LabSeekRules.leadMs)
        }
        return items.firstIndex { $0.id == anchor.itemID } ?? LabTimelineRules.currentIndex(in: items, atMs: anchor.ms)
    }

    var isFiltered: Bool { focus != nil || !hiddenCategories.isEmpty || !search.isEmpty }

    func clearFilters() { focus = nil; tagFocus = nil; hiddenCategories = []; search = "" }

    func jump(to item: LabTimelineItem) { jump(to: LabMomentAnchor(ms: item.ms, itemID: item.id)) }

    private func jump(to moment: LabMomentAnchor) {
        seek(toMs: LabSeekRules.target(forMomentAt: moment.ms))
        anchor = moment
    }

    private func neighbourMoment(forward: Bool) -> Int? {
        LabSeekRules.neighbour(momentsMs: timelineItems.map(\.ms), currentMs: currentMs, anchor: anchor, forward: forward, playing: isPlaying)
    }

    func neighbourTarget(forward: Bool) -> Int? { neighbourMoment(forward: forward).map(LabSeekRules.target(forMomentAt:)) }

    func jumpMoment(forward: Bool) { if let ms = neighbourMoment(forward: forward) { jump(to: LabMomentAnchor(ms: ms)) } }

    func skip(seconds: Int) { seek(toMs: LabLaneRules.skipped(currentMs: currentMs, bySeconds: seconds, totalMs: totalMs)) }

    // MARK: A clip to share

    /// Why no clip can be saved, or nil.
    var clipBlockReason: String? {
        if clipBusy { return "The last clip is still being saved." }
        if player.currentItem == nil || totalMs == 0 { return "There is nothing to cut a clip from." }
        return nil
    }

    /// Asks where, then writes the picture and the sound being played around `ms`. Drawings and the pointer are not part of it.
    func saveClip(aroundMs ms: Int) {
        guard clipBlockReason == nil, let item = player.currentItem, let range = LabSeekRules.clipRange(aroundMs: ms, totalMs: totalMs) else { return }
        let video = LabClipExport.hasPicture(item.asset)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [video ? .mpeg4Movie : .mpeg4Audio]
        let who = testerLabels[selected] ?? selected
        panel.nameFieldStringValue = "\(session.title), \(who) at \(ChatLogRules.clock(ms: ms).replacingOccurrences(of: ":", with: "."))" + (video ? ".mp4" : ".m4a")
        panel.message = "A clip from \(ChatLogRules.clock(ms: range.lowerBound)) to \(ChatLogRules.clock(ms: range.upperBound)). Drawings and your pointer are not in it."
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        clipBusy = true
        let asset = item.asset, composition = item.videoComposition, audio = item.audioMix
        Task { [weak self] in
            let ok = await LabClipExport.export(asset: asset, video: composition, audio: audio, rangeMs: range, to: url)
            self?.clipBusy = false
            if ok { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { self?.clipError = "The clip could not be saved." }
        }
    }

    // MARK: Choosing a device

    func select(_ folderName: String, keepingMs: Int? = nil) async {
        selected = folderName
        player.pause(); isPlaying = false
        if screens.device != folderName { screens.close() }
        heatData = nil; heatmapError = nil; testerClicks = []; troubleItems = []; keysMs = []
        sectionRun = remote == nil ? LabSectionRun.load(from: LabTakeFiles.sectionsURL(device: folderName, for: takeURL)) : nil
        activity = remote.map { $0.activity[folderName] ?? LabRecordingActivity() } ?? Self.activity(take: takeURL, device: folderName)
        forgetScreenCaches()
        guard let device = contents.devices.first(where: { $0.folderName == folderName }) else { player.replaceCurrentItem(with: nil); return }
        guard LabPlayerRules.isPlayable(device) || device.micFile != nil || device.soundFile != nil else {
            message = "\(folderName) has nothing to play in this take."; player.replaceCurrentItem(with: nil); return
        }
        message = nil
        let showScreen = !screenHidden(folderName), showCamera = !cameraHidden
        let loader = remote?.stream
        let built = await LabPlayerComposition.build(device: device, control: contents.controlRoomVoice,
                                                     showScreen: showScreen, showCamera: showCamera,
                                                     asset: { loader?.asset($0) ?? AVURLAsset(url: $0) },
                                                     offsets: remote?.offsets ?? [:], fromZero: remote != nil, cameraAt: cameraSpot)
        guard selected == folderName else { return }
        guard let built else { message = "This take could not be opened."; return }
        mix = []
        cameraBox = built.camera
        moveCameraIn = built.moved
        micTrackID = built.micID; controlTrackID = built.controlID; soundTrackID = built.soundID
        screenAspect = built.screenSize.map { $0.width / max(1, $0.height) } ?? 16.0 / 9
        totalMs = Int((built.duration * 1000).rounded())
        let item = AVPlayerItem(asset: built.composition)
        item.videoComposition = built.video
        player.replaceCurrentItem(with: item)
        applyMix()
        screenStartMs = Int((built.screenStart * 1000).rounded())
        marks = []
        seek(toMs: keepingMs ?? LabPlayerRules.openingMs(screenStartMs: screenStartMs, totalMs: totalMs))
        loadObserverPointer(device: folderName)
        // Before the speech and sound are read, which takes seconds on a long take.
        if let remote {
            heatData = LabHeatmapData(pointer: remote.heat[folderName]?.track, gaze: remote.gaze[folderName], screenFile: device.screenFile,
                                      aspect: Double(screenAspect), totalMs: totalMs)
        } else {
            heatData = LabHeatmapData.load(take: LabTakeFiles.takeURL(name: takeName, in: folder), device: folderName, screenFile: device.screenFile,
                                           aspect: Double(screenAspect), totalMs: totalMs)
        }
        testerClicks = heatData?.pointer?.clicks.map(\.t) ?? []
        keysMs = remote.map { $0.keys[folderName] ?? [] } ?? Self.keyTimes(take: takeURL, device: folderName)
        openScreens(device: device)
        findTrouble()
        await loadSpeech(device: device)
        soundSpans = []
        // Reading a streamed sound to draw it would download all of it.
        if remote == nil, let url = device.soundFile {
            let spans = LabSoundRules.audibleSpans(mono: await LabSpeechAnalyzer.samples(of: url))
            if selected == folderName { soundSpans = spans }
        }
    }

    /// The gaze file was written again (`LabGazeQueue`): read it, and redraw the map.
    func reloadGaze() {
        guard heatData != nil, !selected.isEmpty else { return }
        heatData?.gaze = LabGazeAnalyzer.existing(device: selected, for: takeURL)
        forgetScreenCaches()
        objectWillChange.send()
    }

    // MARK: Hiding a layer (playback and export only; nothing is deleted)

    var cameraHidden: Bool { view.hideCamera }
    func screenHidden(_ folderName: String) -> Bool { view.hideScreen.contains(folderName) }

    func setCameraHidden(_ hidden: Bool) {
        var next = view
        next.hideCamera = hidden
        apply(next)
    }

    func setScreenHidden(_ hidden: Bool) {
        var next = view
        next.hideScreen.removeAll { $0 == selected }
        if hidden { next.hideScreen.append(selected) }
        apply(next)
    }

    private static func activity(take: URL, device folderName: String) -> LabRecordingActivity {
        func data(_ url: URL) -> Data? { try? Data(contentsOf: url) }
        return LabRecordingActivity.read(web: data(LabTakeFiles.webURL(device: folderName, for: take)),
                                         activity: data(LabTakeFiles.activityURL(device: folderName, for: take)),
                                         events: data(LabTakeFiles.eventsURL(device: folderName, for: take)))
    }

    /// Kept in the session's `lab-session.json`, and the picture is built again where it stood.
    /// Told after a camera or screen is hidden or shown and saved.
    var viewChanged: () -> Void = {}

    private func apply(_ next: LabTakeView) {
        guard next != view else { return }
        view = next
        let store = LabSessionStore(root: folder.deletingLastPathComponent())
        if var file = store.file(in: folder.lastPathComponent) {
            file.setView(next, take: takeName)
            if store.save(file, in: folder.lastPathComponent) { viewChanged() }
            else { viewError = "This choice could not be saved with the session." }
        }
        let wasPlaying = isPlaying, at = currentMs
        Task {
            await select(selected, keepingMs: at)
            if wasPlaying { togglePlay() }
        }
    }

    // MARK: The observer's pointer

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

    /// A map that has something to show: the one picked, else clicks, else the pointer.
    private func pickHeatSource() {
        guard let data = heatData, !data.has(heatPreferred) else { return }
        if data.has(.clicks) { heatSource = .clicks } else if data.has(.pointer) { heatSource = .pointer }
    }

    /// The three switches (LW12), each with what it draws or why it cannot.
    var heatChoices: [LabHeatChoice] {
        let data = heatData
        return LabHeatWords.choices(loading: data == nil, clicks: data?.pointer?.clicks.count ?? 0, pointer: data?.has(.pointer) == true,
                                    gaze: data?.has(.gaze) == true, gazeError: data?.gaze?.calibration?.errorPercent,
                                    calibrated: events.contains { $0.kind == .gazeCalibration }, web: remote?.fromWeb == true)
    }

    func switchHeat(_ mode: LabHeatmapMode, on: Bool) {
        if on { heatOn.insert(mode); heatPreferred = mode } else { heatOn.remove(mode) }
    }

    /// Clicks and the pointer were not being read for part of it.
    var inputWasOff: Bool { LabInputRules.wasOff(events, device: selectedDeviceID) }

    /// The camera dragged to `spot` (its top left, 0 to 1 of the picture).
    func moveCamera(to spot: CGPoint) {
        guard let moved = moveCameraIn?(spot), let item = player.currentItem else { return }
        cameraSpot = moved.camera.origin
        cameraBox = moved.camera
        item.videoComposition = moved.video
        // A paused picture is drawn again.
        if !isPlaying { player.seek(to: CMTime(value: Int64(currentMs), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) }
    }

    /// What the map draws of `source`: up to the playhead in Live, everything in Whole take.
    func heatPoints(_ source: LabHeatmapMode) -> [LabHeatPoint] {
        switch heatMode {
        case .off: return []
        case .live: return heatTimeline(source, screen: heatScreen).points(heatRange, nowMs: currentMs)
        case .whole: return heatTimeline(source, screen: heatScreen).points(fromMs: 0, nowMs: Int.max / 2)
        }
    }

    /// Click marks shown with the map (the pointer map carries them too).
    func heatClicks() -> [LabHeatPoint] { !heatOn.isEmpty && !heatOn.contains(.clicks) && !heatOn.contains(.pointer) ? [] : heatPoints(.clicks) }

    /// Why there is no map, said instead of a blank one. Nil while the take is still being read.
    var heatNoData: String? {
        guard let data = heatData, !heatModes.contains(where: data.has) else { return nil }
        return LabHeatWords.noData(source: heatSource, hasSource: data.has(heatSource), hasInput: data.has(.clicks) || data.has(.pointer),
                                   inputWasOff: LabInputRules.wasOff(events, device: selectedDeviceID),
                                   machine: selectedDeviceID.flatMap { deviceNames[$0] } ?? selected, mac: selectedFamily == .mac)
    }

    /// The line over the picture while a map is on.
    var heatBadge: String {
        if heatModes.count > 1 {
            return LabHeatWords.names(heatModes) + (heatLive ? " so far" : " in the whole take")
        }
        let shown = heatPoints(heatSource).count, clicks = heatClicks().count
        // Before the screens are known the map is the whole take's, and says what it always did.
        guard screenFile != nil else {
            return LabHeatWords.badge(source: heatSource, mode: heatMode, shown: shown, clicks: clicks, firstMs: heatData?.firstMs(heatSource))
        }
        return LabScreenShowRules.badge(source: heatSource, mode: heatMode, scope: heatScope, shown: shown, clicks: clicks,
                                        firstMs: heatTimeline(heatSource, screen: heatScreen).firstMs)
    }

    var gazeNote: LabHeatmapRules.Note? {
        guard heatOn.contains(.gaze), let data = heatData else { return nil }
        let gaze = data.gaze
        return LabHeatmapRules.gazeNote(calibrationErrorPercent: gaze?.calibration?.errorPercent, hasGaze: gaze != nil,
                                        honest: gaze?.calibration?.honestErrorPercent != nil,
                                        basic: gaze?.method == LabGazeMethod.vision.rawValue)
    }

    var canExportHeatmap: Bool { heatModes.contains { !heatPoints($0).isEmpty } }

    /// Asks where to save, then writes the maps over the frame on screen, with its caption (for gaze, "Experimental" is in the
    /// file name and on it).
    func exportHeatmap() {
        guard canExportHeatmap, let data = heatData else { return }
        let modes = heatModes, layers = modes.map { (mode: $0, points: heatPoints($0)) }
        let clicks = modes.contains(.clicks) || modes.contains(.pointer) ? heatPoints(.clicks) : []
        let screen = heatScreen
        let stillMs = max(screenStartMs, currentMs)
        let place = screenFile == nil ? nil : LabScreenShowRules.exportPlace(scope: heatScope, screen: screen, cards: screenCards)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = LabHeatmapRules.exportName(take: takeName, device: selected, modes: modes, place: place)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let takeLabel = takeName, device = selected
        let asset = data.screenFile.map { remote?.stream.asset($0) ?? AVURLAsset(url: $0) }
        Task { [weak self] in
            guard let image = await data.exportImage(layers: layers, clicks: clicks, stillMs: stillMs, take: takeLabel, device: device, place: place, asset: asset),
                  let png = LabHeatmapRender.png(image) else {
                self?.heatmapError = "The heatmap could not be saved."; return
            }
            do { try png.write(to: url, options: .atomic) } catch { self?.heatmapError = "The heatmap could not be saved: \(error.localizedDescription)" }
        }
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
        anchor = nil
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
