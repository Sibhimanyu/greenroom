// Ported from Recorditor (ZRecorditor @7210322, native/MacRecorder/Editor/EditorViewModel.swift).
import AVFoundation
import AppKit
import Combine
import CoreImage
import SwiftUI

struct CutRegion: Identifiable, Equatable {
    let id: UUID
    var start: Double
    var end: Double

    var duration: Double { end - start }
}

struct MergeClip: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let duration: Double
    /// Per-clip trim — only [trimStart, trimEnd] plays and exports.
    var trimStart: Double = 0
    var trimEnd: Double

    /// The clip's picture size once its own orientation is applied (zero
    /// until known; only the effects mapping needs it).
    var size: CGSize = .zero
    /// Clicks and keys recorded with this clip (its own sidecar), if any.
    var events: RecordingEvents?

    var trimmedDuration: Double { max(0, trimEnd - trimStart) }
    var isTrimmed: Bool { trimStart > 0.05 || trimEnd < duration - 0.05 }
}

@MainActor
final class EditorViewModel: ObservableObject {

    // MARK: source
    @Published private(set) var sourceURL: URL? {
        didSet { rebuildTimeline() }
    }
    @Published private(set) var duration: Double = 0 {
        didSet { rebuildTimeline() }
    }
    @Published private(set) var videoSize: CGSize = .zero
    /// What the player is actually SHOWING: the cropped frame while the
    /// crop preview is live, the full frame otherwise. Overlays position
    /// against this so annotations land on the visible pixels.
    var displayVideoSize: CGSize {
        guard cropPreviewActive, let crop = cropRect else { return videoSize }
        return Self.croppedRenderSize(crop, of: videoSize)
    }

    /// iPhone-Photos behavior: once cropping is confirmed, the preview
    /// plays the cropped frame (while adjusting, the full frame shows
    /// under the crop rectangle). The one crop covers every clip.
    var cropPreviewActive: Bool {
        cropRect != nil && !isCropping && previewEdits
    }
    @Published private(set) var fileSizeText = "—"

    // MARK: edit state
    /// The stretch dragged across the timeline bar, in timeline seconds.
    /// Remove, Speed and Blur act on it; nil means "at the playhead".
    @Published var selection: ClosedRange<Double>?
    @Published var selectedSpeedID: UUID?
    /// What else the inspector can be about (R34): the music clip, a voice (by file name), a joined video.
    @Published var selectedMusic = false
    @Published var selectedVoiceFile: String?
    @Published var selectedMergeID: UUID?
    /// P6: a marked clip on the Clips row was clicked (the stretch is picked too); its page offers Save as its own
    /// video and Remove this stretch.
    @Published var selectedMarkID: UUID?
    /// Sections (docs/specs/sections.md): the open take's session, and the block clicked on the Sections lane.
    @Published var sections: [SectionRules.Section] = []
    @Published var selectedSectionID: String?
    /// P6: this session's takes and clips, in the Watch list's order and with its names (EditorTakes.swift).
    @Published var sessionSources: [JoinSource] = []
    /// P6: other recordings that can be joined, newest first.
    @Published var otherSources: [JoinSource] = []
    /// P6: each piece's marked clips (`<take>.clips.json`), by file.
    @Published var marksByURL: [URL: [SessionClip]] = [:]
    /// Each piece's question log (`<take>.questions.json`), by file (stage-questions Q3.1).
    @Published var questionEventsByURL: [URL: [QuestionLogEvent]] = [:]
    /// P6: a take picked in the switcher while there are edits: the page asks to save or discard first.
    @Published var pendingTakeSwitch: URL?
    /// P6: the "Add a take..." list is open (the transport's button, or the joined take's page).
    @Published var joinListOpen = false
    /// P6: Save as its own video, per marked clip.
    @Published var clipSaves: [UUID: ClipSaveState] = [:]
    /// P6: what opens another take for editing (the session page sets it: it also moves Watch to that take).
    var onSwitchTake: ((URL, TakeLeaving) -> Void)?
    /// The picked-stretch page of the inspector has its speed dial open (the transport's Speed button asks for it).
    @Published var speedPanelOpen = false
    /// 1 = the whole bar fits the window; more zooms the bar in.
    @Published var timelineZoom: Double = 1
    /// ContentView's Back button asks; EditorView answers (it knows about edits).
    @Published var backRequests = 0
    @Published var cuts: [CutRegion] = [] {
        didSet { timelineInputsChanged() }
    }
    /// The ORIGINAL's trim (each joined clip carries its own).
    @Published var trimStart: Double = 0 {
        didSet { timelineInputsChanged() }
    }
    @Published var trimEnd: Double = 0 {
        didSet { timelineInputsChanged() }
    }
    @Published var cropRect: CGRect? {  // normalized 0…1, origin top-left of the video
        didSet { applyCropPreview() }
    }
    @Published var mergeClips: [MergeClip] = [] {
        didSet {
            timelineInputsChanged()
            if playhead > timelineDuration { playhead = timelineDuration }
            rebuildPreviewItemIfNeeded()
            loadMissingMarks()
        }
    }
    @Published var selectedCutID: UUID?
    /// Split marks on the Video lane, in timeline time (B). They divide the video into pieces X can pick; they do
    /// not change what is saved, so they are not "unsaved edits", but they are in undo.
    @Published var splits: [Double] = []
    /// The J / K / L shuttle: a signed multiple of the normal rate (0 = not shuttling, 1 = normal play).
    @Published private(set) var shuttleSpeed = 0
    /// The shortcut sheet (?) is showing.
    @Published var showShortcuts = false
    @Published var isCropping = false {
        didSet { applyCropPreview() }
    }
    @Published var previewEdits = true {
        didSet { applyCropPreview() }
    }

    // MARK: playback
    let player = AVPlayer()
    @Published var playhead: Double = 0
    @Published var isPlaying = false
    /// nil = the playhead is on the original; otherwise the index of the
    /// joined clip it is in. One player item holds everything: the timeline
    /// is the item's own time.
    var playingMergeIndex: Int? {
        guard !mergeClips.isEmpty, let located = sequence.locate(timeline: playhead),
              located.index > 0 else { return nil }
        return located.index - 1
    }

    // MARK: separate voices
    /// The take's separate voices: files, saved Mute / Solo / volume, waveforms
    /// (Spec: editor-voice-tracks). The preview and the export both read their
    /// voices and volumes from here.
    let voices = EditorVoices()

    /// A voice setting changed: a new mode builds the one preview composition
    /// again; a new balance only replaces the audio mix on the playing item (R3.4, R3.5).
    private func voicesChanged() {
        objectWillChange.send()   // the voice mix is in the take's edit document
        rebuildPreviewItemIfNeeded()
        applyVoiceMix()
    }

    /// The preview's audio mix: the voices' balance, from the same function the export uses.
    private func applyVoiceMix() {
        guard let item = player.currentItem, let built = previewBuilt else { return }
        let volumes = voices.activeVolumes
        guard volumes.count == built.voiceTracks.count else { return }
        item.audioMix = EditComposition.audioMix(for: built, volumes: volumes, recordingVolume: voices.activeRecordingVolume)
    }

    // MARK: edit from layers
    /// The take's layers, the "Edit from layers" switch and the take's edits (Spec: editor-layers "One engine"): ONE engine
    /// composes every take that has layers, new or old (an old one through `LegacyLayerAdapter`). The preview and the export
    /// both read what they draw from here.
    let takeCompose = EditorTakeCompose()
    /// Follow person (editor-layers R20 to R27): the switch, the people to click, the analysis.
    lazy var follow = EditorFollow(vm: self)

    /// The switch changed: the one preview item is built again, with or without the layer tracks (R2.4).
    private func layersChanged() {
        objectWillChange.send()
        rebuildPreviewItemIfNeeded()
    }

    // MARK: the one timeline
    private static let mainSegmentID = UUID()
    /// The original plus every joined clip, with their trims.
    private(set) var sequence = EditSequence(segments: [])
    /// The sequence after cuts and speed: every time map goes through this.
    private(set) var timeline = EditTimeline(sequence: EditSequence(segments: []),
                                             pieces: [], speed: [])

    private func rebuildTimeline() {
        var segments: [EditSegment] = []
        if let sourceURL {
            segments.append(EditSegment(id: Self.mainSegmentID, url: sourceURL, fileDuration: duration,
                                        srcStart: trimStart, srcEnd: max(trimStart, trimEnd)))
        }
        for clip in mergeClips {
            segments.append(EditSegment(id: clip.id, url: clip.url, fileDuration: clip.duration,
                                        srcStart: clip.trimStart, srcEnd: max(clip.trimStart, clip.trimEnd)))
        }
        sequence = EditSequence(segments: segments)
        timeline = sequence.timeline(
            cuts: cuts.map { (start: $0.start, end: $0.end) },
            speed: speedSegments.map { EditSpeedSpan(start: $0.start, end: $0.end, factor: $0.factor) })
    }

    private func timelineInputsChanged() {
        rebuildTimeline()
        schedulePreviewComposition()
    }

    /// Full timeline length: main video + all merge clips.
    var timelineDuration: Double {
        duration + mergeClips.reduce(0) { $0 + $1.duration }
    }

    /// Timeline offset where merge clip `index` begins.
    func mergeOffset(upTo index: Int) -> Double {
        duration + mergeClips.prefix(index).reduce(0) { $0 + $1.duration }
    }

    // MARK: export
    @Published var isExporting = false {
        didSet { saveAwake.update(editorSaving: isExporting) }
    }
    /// The take being saved (the original, as the recipe renders from it).
    /// It outlives the editor's open video: a save keeps running when the owner leaves (editor-redesign R91).
    @Published private(set) var exportingSource: URL?
    /// Holds the Mac awake while a save runs (StayAwakeRules, editor-redesign R94).
    private lazy var saveAwake = StayAwake(
        hold: .editorSave, log: { CoordinatorController.sessionLog($0) },
        beginLine: "Keeping the Mac awake while saving an edit.",
        endLine: "The Mac may sleep again (the save ended).")
    private var exportOutput: URL?
    /// The one editor of the app (set when it is made): the app delegate asks it before quitting.
    static weak var current: EditorViewModel?

    init() { Self.current = self }

    /// The save's progress belongs in the editor only while it shows the take being saved.
    var isExportingHere: Bool {
        EditorSaveRules.showsProgressHere(saving: isExporting, savingSource: exportingSource, openSource: sourceURL)
    }
    @Published var exportProgress: Double = 0
    @Published var exportMessage: String?
    @Published var errorMessage: String?
    /// Set when an export completes — drives the post-export banner.
    @Published var lastExportURL: URL?
    /// The just-saved file, shown as a popup over the editor's start page.
    @Published var savedExportURL: URL?
    // Export options dialog state.
    @Published var showExportOptions = false
    /// The history of saved versions (`VersionHistorySheet`).
    @Published var showVersionHistory = false
    @Published var exportFormat: ExportFormat = .mp4
    @Published var exportQuality: ExportQuality = .fullHD
    /// File name for the export (no extension) — shown as "Save as" in the
    /// export sheet, prefilled from the source video.
    @Published var exportName = ""
    /// "Send the render to the session" on the Export sheet (W169). Off each time the sheet opens; read when the export starts.
    @Published var sendRenderToSession = false
    private var exportTask: Task<Void, Never>?

    /// The Save sheet's "For" choice as the format and size amount to (nil when they were set by hand).
    var saveFor: SaveFor? {
        get {
            SaveFor.matching(hevc: exportFormat.isHEVC, mov: exportFormat == .mov, maxHeight: exportQuality.maxHeight)
        }
        set {
            guard let choice = newValue else { return }
            exportFormat = choice.hevc ? .mp4HEVC : .mp4
            exportQuality = .matching(maxHeight: choice.maxHeight)
        }
    }

    /// "1.1 GB": what Save will make, from the encoder's own bitrate over the saved length (R54). nil with no video.
    var estimatedSizeWord: String? {
        guard hasVideo else { return nil }
        let picture = cropRect.map { Self.croppedRenderSize($0, of: videoSize) } ?? videoSize
        return SaveWords.size(bytes: SaveSizing.estimatedBytes(
            width: picture.width, height: picture.height, hevc: exportFormat.isHEVC, seconds: editedDuration,
            hasAudio: true, maxHeight: exportQuality.maxHeight))
    }

    /// Any edit state worth warning about before closing the video.
    /// "Unsaved changes": the working draft is not what the latest saved version holds (`VersionRules`).
    var hasUnsavedEdits: Bool {
        guard hasVideo, documentReady else { return false }
        return VersionRules.hasUnsavedChanges(draft: versionDraft(), latest: versions.latestEdit)
    }

    /// The saved versions of the open take (`<take>.versions/`), kept current as files arrive.
    let versions = VersionList()
    /// The Timeline panel's removals as the draft holds them (they are part of a version, not Edit mode's to change).
    var draftRemovals = TimelineEdits()
    /// A version the history asked Watch to show; the Watch page picks it up.
    @Published var watchVersionRequest: String?

    /// Everything a version keeps: Edit mode's state and the removals.
    func versionDraft() -> TakeEditDocument {
        var d = currentEditDocument()
        d.removals = draftRemovals
        return d
    }

    // MARK: the take's edit document (EditorEditDocument.swift)
    /// False while a take loads and after it closes: nothing is written then, so a half-loaded editor can never replace a take's edit.
    var documentReady = false
    /// One owner for the open take (R149, R150): load ordering and "is this still the same take".
    let gate = LoadGate()
    /// R154: the draft could not be written. Stays until a write works.
    @Published var draftFailure: String?
    /// R151: what the draft holds that cannot be shown; written back with every save.
    @Published var unshown = UnshownEdits()
    var missingVoiceNames: [String] = []
    /// R152: a take that needs a joined video located or taken out before its edit can be applied.
    @Published var blocked: BlockedTake?
    /// R155: the version this draft was started from (`TakeEditDocument.baseVersion`).
    var draftBase: String?
    /// R155: asked before saving over someone else's version.
    @Published var newerAsk: NewerAsk?
    /// What the disk holds for this take's Edit mode (the document without the Timeline removals).
    var savedDocument = TakeEditDocument()
    var autosave: AnyCancellable?

    /// Background audio mixed over the export (nil = none). Every one of these
    /// is in undo (docs/specs/editor-redesign.md R2): the willSet remembers
    /// the music as it was, one step per drag.
    @Published var overlayAudioURL: URL? = nil {
        willSet { musicWillChange() }
        didSet { syncOverlayPlayerItem() }
    }
    @Published var overlayAudioVolume: Double = 0.8 { willSet { musicWillChange() } }
    /// Start position on the edited (exported) timeline, seconds.
    @Published var overlayAudioStart: Double = 0 { willSet { musicWillChange() } }
    @Published var overlayAudioDuration: Double = 0 { willSet { musicWillChange() } }
    /// The part of the audio file to use.
    @Published var overlayAudioClipStart: Double = 0 { willSet { musicWillChange() } }
    @Published var overlayAudioClipEnd: Double = 0 { willSet { musicWillChange() } }
    /// Repeat the clip until the video ends.
    @Published var overlayAudioLoops = false { willSet { musicWillChange() } }
    /// Fade the placed audio in and out at its edges.
    @Published var overlayAudioFades = true { willSet { musicWillChange() } }

    /// The music as one value (for undo).
    var music: EditorMusic {
        get {
            EditorMusic(url: overlayAudioURL, volume: overlayAudioVolume, start: overlayAudioStart,
                        duration: overlayAudioDuration, clipStart: overlayAudioClipStart,
                        clipEnd: overlayAudioClipEnd, loops: overlayAudioLoops, fades: overlayAudioFades)
        }
        set {
            overlayAudioURL = newValue.url
            overlayAudioVolume = newValue.volume
            overlayAudioStart = newValue.start
            overlayAudioDuration = newValue.duration
            overlayAudioClipStart = newValue.clipStart
            overlayAudioClipEnd = newValue.clipEnd
            overlayAudioLoops = newValue.loops
            overlayAudioFades = newValue.fades
        }
    }

    /// True while undo, redo, loading or a probe sets values that are not edits.
    private var undoSuspended = false

    private func musicWillChange() {
        guard !undoSuspended, hasVideo else { return }
        history.pushCoalesced(snapshot(), at: Date())
    }

    /// R158: click ripples, keystrokes and auto zoom are undo steps like any other switch.
    private func effectWillChange(from old: Bool, to new: Bool) {
        guard old != new, !undoSuspended, hasVideo else { return }
        history.push(snapshot())
    }

    private func voicesWillChange(from old: VoiceMixSettings) {
        guard !undoSuspended, hasVideo else { return }
        var before = snapshot()
        before.voices = old
        history.pushCoalesced(before, at: Date())
    }

    private var overlayLoadedURL: URL?

    /// The preview player follows `overlayAudioURL`, however it changed
    /// (picked, removed, undone).
    private func syncOverlayPlayerItem() {
        guard overlayAudioURL != overlayLoadedURL else { return }
        overlayLoadedURL = overlayAudioURL
        if let url = overlayAudioURL {
            overlayPlayer.replaceCurrentItem(with: AVPlayerItem(url: url))
        } else {
            overlayPlayer.pause()
            overlayPlayer.replaceCurrentItem(with: nil)
        }
    }

    var overlayClipLength: Double { max(0, overlayAudioClipEnd - overlayAudioClipStart) }
    /// How long the audio occupies on the edited timeline.
    var overlayEffectiveLength: Double {
        guard overlayClipLength > 0 else { return 0 }
        return overlayAudioLoops
            ? max(0, totalEditedDuration - overlayAudioStart)
            : min(overlayClipLength, max(0, totalEditedDuration - overlayAudioStart))
    }
    /// Live preview player for the background audio, kept in sync with the
    /// main player so edits are heard while editing, not just after export.
    private let overlayPlayer = AVPlayer()

    // MARK: enhancements (applied on Save; times below live on the SOURCE
    // timeline like cuts, and are mapped through cuts + speed at export)

    /// Clicks/keystrokes captured with the recording (nil = no sidecar).
    @Published private(set) var recordingEvents: RecordingEvents? {
        didSet { schedulePreviewComposition() }
    }
    @Published var showClickRipples = false {
        willSet { effectWillChange(from: showClickRipples, to: newValue) }
        didSet { schedulePreviewComposition() }
    }
    @Published var showKeystrokes = false {
        willSet { effectWillChange(from: showKeystrokes, to: newValue) }
        didSet { schedulePreviewComposition() }
    }
    @Published var autoZoom = false {
        willSet { effectWillChange(from: autoZoom, to: newValue) }
        didSet { schedulePreviewComposition() }
    }

    struct EditorAnnotation: Identifiable, Equatable {
        let id: UUID
        var kind: EditedEffects.Annotation.Kind
        var rect: CGRect      // normalized, top-left origin
        var start: Double
        var end: Double
        var text: String
        var color: AnnotationColor = .yellow
    }
    @Published var annotations: [EditorAnnotation] = []
    /// Non-nil while the user is drawing a box on the player for this kind.
    @Published var pendingAnnotationKind: EditedEffects.Annotation.Kind?
    /// The annotation currently selected on the player (move/reshape/edit).
    @Published var selectedAnnotationID: UUID?
    /// P4: the layer edit (a block on the Screen or Camera lane) the inspector shows.
    @Published var selectedLayerEditID: UUID?
    /// P4: the box being drawn is for a blur of the SCREEN layer (a new one, or a new box for `redrawLayerBlurID`).
    @Published var pendingLayerBlur = false
    var redrawLayerBlurID: UUID?
    /// P5: the camera bubble is selected in the viewer (ring and handles; its camera change, if one is in force, is the
    /// inspector's page).
    @Published var selectedLayer: ComposePiece?
    /// Some layer (the screen or a camera) is selected in the viewer.
    var cameraBoxSelected: Bool {
        get { selectedLayer != nil }
        set { if !newValue { selectedLayer = nil } else if selectedLayer == nil { selectedLayer = .camera1 } }
    }
    /// P5: the viewer has the keyboard: the arrows move the selected camera or blur box instead of the playhead.
    @Published var viewerHasFocus = false
    /// P5: the viewer's picture frame (the nudge is 1 viewer point), set by the viewer layer; not published.
    var viewerContainerSize = CGSize.zero
    /// P5: the next camera change a drag makes is a Glide (the last choice on a change's page).
    var lastChangeGlide = false

    struct SpeedSegment: Identifiable, Equatable {
        let id: UUID
        var start: Double
        var end: Double
        var factor: Double
    }
    @Published var speedSegments: [SpeedSegment] = [] {
        didSet { timelineInputsChanged() }
    }
    /// What the preview is ACTUALLY playing at right now (drives the badge).
    @Published var activePreviewRate: Double = 1

    var hasAnyEnhancement: Bool {
        showClickRipples || showKeystrokes || autoZoom
            || !annotations.isEmpty || !speedSegments.isEmpty
    }

    func beginAnnotationPlacement(_ kind: EditedEffects.Annotation.Kind) {
        isCropping = false
        pendingLayerBlur = false
        redrawLayerBlurID = nil
        pendingAnnotationKind = kind
    }

    func placeAnnotation(rect: CGRect) {
        guard let kind = pendingAnnotationKind else { return }
        if pendingLayerBlur { placeLayerBlur(rect: rect); return }
        pendingAnnotationKind = nil
        // Blur/text boxes lose the drag direction; arrows keep it (tail→tip).
        let shaped = kind == .arrow ? rect : rect.standardized
        let start: Double
        let end: Double
        if let selection {
            // The selected stretch is the span (anywhere on the timeline).
            start = sequence.clampTimeline(selection.lowerBound)
            end = sequence.clampTimeline(selection.upperBound)
        } else {
            start = min(max(playhead, 0), max(timelineDuration - 0.5, 0))
            end = min(start + 4, timelineDuration)
        }
        pushUndo()
        let annotation = EditorAnnotation(
            id: UUID(), kind: kind, rect: shaped, start: start, end: max(end, start + 0.5),
            text: "")
        annotations.append(annotation)
        // Fresh annotations come up selected — text opens straight into
        // its inline field, arrows/boxes show their handles.
        selectedAnnotationID = annotation.id
        selection = nil
    }

    func removeAnnotation(id: UUID) {
        guard annotations.contains(where: { $0.id == id }) else { return }
        pushUndo()
        annotations.removeAll { $0.id == id }
        if selectedAnnotationID == id { selectedAnnotationID = nil }
    }

    /// Moves or resizes an annotation's span. The timeline pushes undo once
    /// at the start of the drag.
    func setAnnotationRange(id: UUID, start: Double, end: Double) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        let span = sequence.clampTimeline(start: start, end: end, minLength: 0.5)
        annotations[index].start = span.start
        annotations[index].end = span.end
    }

    // MARK: selection

    /// Whether Esc has anything to put away before it means Back.
    var hasSomethingToDismiss: Bool {
        selection != nil || selectedCutID != nil || selectedAnnotationID != nil
            || selectedSpeedID != nil || pendingAnnotationKind != nil || isCropping
            || selectedMusic || selectedVoiceFile != nil || selectedMergeID != nil || selectedLayerEditID != nil
            || cameraBoxSelected
    }

    /// The editor's selection as plain values, for the inspector (InspectorRules).
    var inspectorFacts: InspectorFacts {
        var facts = InspectorFacts()
        facts.pick = selection
        facts.cutSelected = selectedCutID != nil
        facts.speedSelected = selectedSpeedID != nil
        if let id = selectedAnnotationID, let item = annotations.first(where: { $0.id == id }) {
            facts.mark = item.kind == .blur ? .blur : item.kind == .text ? .text : .arrow
        }
        facts.musicSelected = selectedMusic && overlayAudioURL != nil
        facts.voiceSelected = selectedVoiceFile != nil
        facts.clipSelected = selectedMergeID != nil && mergeClips.contains { $0.id == selectedMergeID }
        facts.markedClip = selectedMarkID != nil && selection != nil
        facts.sectionSelected = selectedSectionID != nil && sections.contains { $0.id == selectedSectionID }
        facts.layerEdit = selectedLayerEditID.flatMap { takeCompose.edits.edit(id: $0)?.kind }
        return facts
    }

    /// Put away what a click on an object selected (not the picked stretch).
    func clearObjectSelections() {
        speedPanelOpen = false
        selectedCutID = nil
        selectedAnnotationID = nil
        selectedSpeedID = nil
        selectedMusic = false
        selectedVoiceFile = nil
        selectedMergeID = nil
        selectedMarkID = nil
        selectedSectionID = nil
        selectedLayerEditID = nil
        cameraBoxSelected = false
        viewerHasFocus = false
    }

    func selectMusic() { selection = nil; clearObjectSelections(); selectedMusic = true }
    func selectVoice(file: String) { selection = nil; clearObjectSelections(); selectedVoiceFile = file }
    func selectMerge(id: UUID) { selection = nil; clearObjectSelections(); selectedMergeID = id }
    func selectCut(id: UUID) { selection = nil; clearObjectSelections(); selectedCutID = id }
    func selectSpeed(id: UUID) { selection = nil; clearObjectSelections(); selectedSpeedID = id }
    func selectAnnotation(id: UUID) { selection = nil; clearObjectSelections(); selectedAnnotationID = id }

    func dismissSelections() {
        selection = nil
        clearObjectSelections()
        pendingAnnotationKind = nil
        pendingLayerBlur = false
        redrawLayerBlurID = nil
        isCropping = false
    }

    /// I and O: set one end of the selection to the playhead.
    func setSelectionStart(to t: Double) {
        let limit = timelineDuration
        let lo = min(max(t, 0), limit)
        let hi = selection?.upperBound ?? limit
        selection = lo...max(hi, min(lo + 0.5, limit))
    }

    func setSelectionEnd(to t: Double) {
        let hi = min(max(t, 0), timelineDuration)
        let lo = selection?.lowerBound ?? 0
        selection = min(lo, max(hi - 0.5, 0))...hi
    }

    /// [ and ]: trim the start or the end of the clip under the playhead
    /// (the original, or a joined clip) to the playhead.
    func setTrimStartToPlayhead() {
        guard let located = sequence.locate(timeline: playhead) else { return }
        if located.index == 0 {
            guard located.source < trimEnd - 0.2 else { return }
            pushUndo()
            trimStart = max(0, located.source)
        } else if mergeClips.indices.contains(located.index - 1) {
            let clip = mergeClips[located.index - 1]
            guard located.source < clip.trimEnd - 0.2 else { return }
            pushUndo()
            setMergeTrimStart(index: located.index - 1, to: located.source)
        }
    }

    func setTrimEndToPlayhead() {
        guard let located = sequence.locate(timeline: playhead) else { return }
        if located.index == 0 {
            guard located.source > trimStart + 0.2 else { return }
            pushUndo()
            trimEnd = min(duration, located.source)
        } else if mergeClips.indices.contains(located.index - 1) {
            let clip = mergeClips[located.index - 1]
            guard located.source > clip.trimStart + 0.2 else { return }
            pushUndo()
            setMergeTrimEnd(index: located.index - 1, to: located.source)
        }
    }

    /// Takes the selected stretch out of the video (a removed stretch).
    func removeSelection() {
        guard let selection else { return }
        addCut(start: selection.lowerBound, end: selection.upperBound)
        self.selection = nil
    }

    /// The span a tool acts on: the selection, else from the playhead.
    func toolSpan(defaultLength: Double) -> (Double, Double) {
        if let selection { return (selection.lowerBound, selection.upperBound) }
        let start = sequence.clampTimeline(playhead)
        return (start, min(start + defaultLength, timelineDuration))
    }

    func applySpeedToSelection(factor: Double) {
        let span = toolSpan(defaultLength: 10)
        applySpeed(factor: factor, from: span.0, to: span.1)
        selection = nil
    }

    /// The inspector's dial for a speed change that already exists.
    func setSpeedFactor(id: UUID, factor: Double) {
        guard let index = speedSegments.firstIndex(where: { $0.id == id }) else { return }
        let clamped = min(max(factor, 0.25), 8)
        guard abs(speedSegments[index].factor - clamped) > 0.001 else { return }
        pushUndoCoalesced()
        speedSegments[index].factor = clamped
    }

    /// The inspector's fields for a blur, text or arrow (text, colour): one undo step per burst.
    func editAnnotation(id: UUID, _ change: (inout EditorAnnotation) -> Void) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        pushUndoCoalesced()
        change(&annotations[index])
    }

    /// Moves or resizes a speed segment (undo pushed once at drag start).
    func setSpeedRange(id: UUID, start: Double, end: Double) {
        guard let index = speedSegments.firstIndex(where: { $0.id == id }) else { return }
        let span = sequence.clampTimeline(start: start, end: end, minLength: 0.3)
        speedSegments[index].start = span.start
        speedSegments[index].end = span.end
    }

    /// Moves or resizes a removed stretch (undo pushed once at drag start).
    func setCutRange(id: UUID, start: Double, end: Double) {
        guard let index = cuts.firstIndex(where: { $0.id == id }) else { return }
        let span = sequence.clampTimeline(start: start, end: end, minLength: 0.15)
        cuts[index].start = span.start
        cuts[index].end = span.end
    }

    /// Any segment, the original or a joined clip, has recorded clicks or keys.
    var hasRecordedEvents: Bool {
        (recordingEvents.map { !$0.isEmpty } ?? false)
            || mergeClips.contains { $0.events.map { !$0.isEmpty } ?? false }
    }

    var trimIsSet: Bool { trimStart > 0.05 || trimEnd < duration - 0.05 }

    /// Both ends back, one undo step.
    func resetTrim() {
        pushUndo()
        trimStart = 0
        trimEnd = duration
    }

    func resetTrimStart() {
        pushUndo()
        trimStart = 0
    }

    func resetTrimEnd() {
        pushUndo()
        trimEnd = duration
    }

    /// Applies a speed to [from, to], REPLACING whatever overlaps — a second
    /// apply always wins over stale segments instead of silently no-opping.
    /// Works anywhere on the timeline, across joined clips too.
    func applySpeed(factor: Double, from rawFrom: Double, to rawTo: Double) {
        let factor = min(max(factor, 0.25), 8)
        let from = sequence.clampTimeline(rawFrom)
        let to = sequence.clampTimeline(rawTo)
        guard to - from > 0.3 else {
            errorMessage = "That stretch is too short for a speed change. Select a longer one."
            return
        }
        pushUndo()
        // Carve the new range out of existing segments.
        var carved: [SpeedSegment] = []
        for segment in speedSegments {
            if segment.end <= from || segment.start >= to {
                carved.append(segment)
                continue
            }
            if segment.start < from - 0.2 {
                carved.append(SpeedSegment(id: UUID(), start: segment.start, end: from, factor: segment.factor))
            }
            if segment.end > to + 0.2 {
                carved.append(SpeedSegment(id: UUID(), start: to, end: segment.end, factor: segment.factor))
            }
        }
        if abs(factor - 1) > 0.01 {
            carved.append(SpeedSegment(id: UUID(), start: from, end: to, factor: factor))
        }
        speedSegments = carved.sorted { $0.start < $1.start }
        if abs(factor - 1) > 0.01 {
            exportMessage = String(format: "%g× from %@ to %@ — press Play to preview; Save bakes it in.",
                                   factor, TimeFormatting.clock(from), TimeFormatting.clock(to))
        } else {
            exportMessage = "Speed reset to 1× for that range."
        }
    }

    func applySpeedToWholeVideo(factor: Double) {
        applySpeed(factor: factor, from: 0, to: timelineDuration)
    }

    func removeSpeedSegment(id: UUID) {
        guard speedSegments.contains(where: { $0.id == id }) else { return }
        pushUndo()
        speedSegments.removeAll { $0.id == id }
        if selectedSpeedID == id { selectedSpeedID = nil }
    }

    // MARK: timeline → edited → final time mapping

    /// Speed ranges on the EDITED domain, for the exporter.
    private func editedSpeedRanges() -> [ExportRecipe.SpeedRange] { timeline.speedRanges }

    /// Timeline time -> final exported time, from a snapshot of the cuts and
    /// speed (nil when the instant is cut or trimmed away). Safe to call from
    /// the preview's render thread. `identity` is the preview with "preview
    /// edits" off: the player shows everything at 1x, so times pass through.
    private func timelineToFinalMap(identity: Bool = false) -> @Sendable (Double) -> Double? {
        if identity { return { $0 } }
        let timeline = self.timeline
        return { timeline.finalTime(forTimeline: $0) }
    }

    /// Everything the effects pass draws, mapped to the final timeline.
    private func builtEffects() -> EditedEffects? {
        builtEffects(map: timelineToFinalMap(), crop: cropRect, includeAnnotations: true)
    }

    /// The recorded-input effects of EVERY segment (annotations stay with the
    /// preview overlay unless asked for), mapped to the final timeline via
    /// `map`. Each segment's events sit at its place on the timeline, and
    /// their positions follow its picture onto the render (fit, then crop).
    private func builtEffects(map: (Double) -> Double?, crop: CGRect?,
                              includeAnnotations: Bool) -> EditedEffects? {
        var effects = EditedEffects()

        let geometry = EditComposition.geometry(canvas: videoSize, crop: crop)
        var ripplePoints: [(t: Double, x: Double, y: Double)] = []
        var keyChips: [EditedEffects.KeyChip] = []
        for (index, segment) in sequence.segments.enumerated() {
            let events = index == 0 ? recordingEvents : mergeClips[index - 1].events
            guard let events else { continue }
            let offset = sequence.timelineOffset(of: index)
            let size = index == 0 ? videoSize : mergeClips[index - 1].size
            func place(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
                guard geometry.isValid, size.width > 0, size.height > 0 else { return (x, y) }
                return EditSequence.renderPoint(x: x, y: y, source: size, canvas: geometry.canvas,
                                                cropOrigin: geometry.cropOrigin,
                                                renderSize: geometry.renderSize)
            }
            if showClickRipples || autoZoom {
                for click in events.clicks {
                    guard let t = map(offset + click.t) else { continue }
                    let spot = place(click.x, click.y)
                    ripplePoints.append((t, spot.x, spot.y))
                }
            }
            if showKeystrokes {
                for key in events.keys {
                    guard let t = map(offset + key.t) else { continue }
                    keyChips.append(EditedEffects.KeyChip(t: t, text: key.text))
                }
            }
            _ = segment
        }
        ripplePoints.sort { $0.t < $1.t }
        if showClickRipples {
            effects.ripples = ripplePoints.map { EditedEffects.Ripple(t: $0.t, x: $0.x, y: $0.y) }
        }
        if showKeystrokes {
            effects.keyChips = keyChips.sorted { $0.t < $1.t }
        }
        if autoZoom {
            effects.zoomKeyframes = Self.zoomKeyframes(fromFinalClicks: ripplePoints)
        }
        if includeAnnotations {
            effects.annotations = annotations.compactMap { annotation in
                guard let span = timeline.finalSpan(timelineStart: annotation.start,
                                                    timelineEnd: annotation.end) else { return nil }
                return EditedEffects.Annotation(
                    kind: annotation.kind, rect: annotation.rect,
                    start: span.start, end: span.end,
                    text: annotation.text,
                    color: annotation.color)
            }
        }
        return effects.isEmpty ? nil : effects
    }

    /// Clusters clicks (gaps > 3s split), zooms to 1.8× around their running
    /// center, follows, then eases back out.
    static func zoomKeyframes(
        fromFinalClicks clicks: [(t: Double, x: Double, y: Double)]) -> [EditedEffects.ZoomKeyframe] {
        guard !clicks.isEmpty else { return [] }
        let zoom = 1.8
        var frames: [EditedEffects.ZoomKeyframe] = []

        var cluster: [(t: Double, x: Double, y: Double)] = []
        func flush() {
            guard let first = cluster.first, let last = cluster.last else { return }
            var center = CGPoint(x: first.x, y: first.y)
            frames.append(.init(t: first.t - 0.8, center: center, scale: 1))
            frames.append(.init(t: first.t - 0.05, center: center, scale: zoom))
            for click in cluster.dropFirst() {
                center = CGPoint(x: center.x * 0.55 + click.x * 0.45,
                                 y: center.y * 0.55 + click.y * 0.45)
                frames.append(.init(t: click.t, center: center, scale: zoom))
            }
            frames.append(.init(t: last.t + 0.9, center: center, scale: zoom))
            frames.append(.init(t: last.t + 1.8, center: center, scale: 1))
            cluster = []
        }
        for click in clicks {
            if let lastT = cluster.last?.t, click.t - lastT > 3.0 { flush() }
            cluster.append(click)
        }
        flush()

        // Overlapping ease-out/ease-in between close clusters: keep times
        // strictly increasing, dropping the frames that run backwards.
        var cleaned: [EditedEffects.ZoomKeyframe] = []
        for frame in frames.sorted(by: { $0.t < $1.t }) {
            if let previous = cleaned.last, frame.t <= previous.t + 0.01 { continue }
            cleaned.append(frame)
        }
        return cleaned
    }

    func setOverlayAudio(url: URL?) {
        // The first change below pushes the one undo step.
        music = EditorMusic(url: url)
        // A new piece replaces a kept one that was not found (the step before still has it).
        if url != nil { unshown.music = nil }
        if let url {
            let take = gate.openSerial
            Task { @MainActor in
                let seconds = (try? await AVURLAsset(url: url).load(.duration))?.seconds ?? 0
                // Only if it is still this file (an undo may have moved on).
                guard gate.isSameTake(take), overlayAudioURL == url else { return }
                let wasSuspended = undoSuspended
                undoSuspended = true
                overlayAudioDuration = seconds
                overlayAudioClipEnd = seconds
                undoSuspended = wasSuspended
            }
        }
    }

    /// What is kept, before any speed change: trims and cuts applied, across
    /// the original and every joined clip.
    var totalEditedDuration: Double { timeline.editedDuration }

    /// Timeline time -> edited time (flat across a cut or a trimmed-away stretch).
    func editedTime(forTimeline t: Double) -> Double {
        timeline.editedTime(forTimeline: t)
    }

    /// Inverse: edited time -> timeline time (for drawing on the timeline).
    func timelineTime(forEdited editedTarget: Double) -> Double {
        timeline.timelineTime(forEdited: editedTarget)
    }

    /// Called from the periodic observer: keeps the audio preview at the
    /// right offset/volume, playing only inside its window (silent through
    /// cut regions, exactly like the export).
    func syncOverlayPreview() {
        guard overlayAudioURL != nil, overlayClipLength > 0.05 else { return }
        var target = editedTime(forTimeline: playhead) - overlayAudioStart
        // Live fade envelope, mirroring the exported ramps.
        var volume = Float(overlayAudioVolume)
        if overlayAudioFades {
            let length = overlayEffectiveLength
            let fade = min(1.5, max(0.2, length / 3))
            let envelope = min(1, max(0, target / fade)) * min(1, max(0, (length - target) / fade))
            volume *= Float(min(1, max(0, envelope)))
        }
        overlayPlayer.volume = volume
        let inWindow = target >= 0 && target < overlayEffectiveLength
        // Loop + clip-window mapping into the audio FILE's own timeline.
        if inWindow {
            target = overlayAudioClipStart + target.truncatingRemainder(dividingBy: overlayClipLength)
        }
        if isPlaying && inWindow {
            let current = overlayPlayer.currentTime().seconds
            if abs(current - target) > 0.25 {
                overlayPlayer.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                   toleranceBefore: .zero, toleranceAfter: .zero)
            }
            if overlayPlayer.timeControlStatus != .playing { overlayPlayer.play() }
        } else if overlayPlayer.timeControlStatus == .playing {
            overlayPlayer.pause()
        }
    }

    func addAudioPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an audio file to mix over the video (applied on export)"
        if panel.runModal() == .OK, let url = panel.url {
            setOverlayAudio(url: url)
        }
    }

    private var timeObserver: Any?
    private var history = UndoHistory<Snapshot>()

    /// Runs `body` with undo off: values set while a take's saved edit is put back are not edits.
    func withoutUndo(_ body: () -> Void) {
        let was = undoSuspended
        undoSuspended = true
        body()
        undoSuspended = was
    }

    func clearUndoHistory() { history.clear() }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    var hasVideo: Bool { sourceURL != nil && duration > 0 }

    /// Duration of the final exported video: kept pieces of every clip, speed applied.
    var editedDuration: Double { timeline.finalDuration }

    private struct Snapshot {
        var cuts: [CutRegion]
        var trimStart: Double
        var trimEnd: Double
        var cropRect: CGRect?
        var mergeClips: [MergeClip]
        var annotations: [EditorAnnotation]
        var speedSegments: [SpeedSegment]
        /// R2: the background music and the voice mix are in the same step.
        var music: EditorMusic
        var voices: VoiceMixSettings
        var splits: [Double]
        /// R64.3: the take's arrangement with its timed edits (P4: a value type, in the same undo step).
        var arrangement: TakeArrangement
        var effects: TakeEditDocument.Effects
        var unshown: UnshownEdits
    }

    private func snapshot() -> Snapshot {
        Snapshot(cuts: cuts, trimStart: trimStart, trimEnd: trimEnd, cropRect: cropRect,
                 mergeClips: mergeClips, annotations: annotations, speedSegments: speedSegments,
                 music: music, voices: voices.settings, splits: splits,
                 arrangement: takeCompose.arrangement,
                 effects: .init(clickRipples: showClickRipples, keystrokes: showKeystrokes, autoZoom: autoZoom),
                 unshown: unshown)
    }

    // MARK: loading

    /// Everything about a take, read before anything of the open one is changed (R149).
    private struct OpenTake {
        var url: URL
        var mediaURL: URL
        var duration: Double
        var videoSize: CGSize
        var document: TakeEditDocument
        var problem: DraftProblem?
        var joined: [MergeClip] = []
        var missing: [Int] = []
        var durations: [Double] = []
        var voices: EditorVoices.Loaded?
        var compose: EditorTakeCompose.Loaded?
    }

    private struct NoVideoTrack: LocalizedError {
        let name: String
        var errorDescription: String? { "\(name) has no video track." }
    }

    private func read(url: URL, leaving: TakeLeaving) async throws -> OpenTake {
        // A saved edit is a video made from its original, so what is opened is the original (no edit of an edit).
        let mediaURL = EditOrigin.original(of: url, source: Self.savedFrom)
        let asset = AVURLAsset(url: mediaURL)
        let durationTime = try await asset.load(.duration)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = videoTracks.first else { throw NoVideoTrack(name: url.lastPathComponent) }
        let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
        let oriented = naturalSize.applying(transform)

        let disk = TakeFolder.readState(of: mediaURL)
        var document = disk.document
        var problem = disk.problem
        if case .replaceDraft(let replacement) = leaving { document = replacement; problem = nil }
        var open = OpenTake(url: url, mediaURL: mediaURL, duration: durationTime.seconds,
                            videoSize: CGSize(width: abs(oriented.width), height: abs(oriented.height)),
                            document: document, problem: problem)

        for (index, join) in document.joins.enumerated() {
            let joinURL = URL(fileURLWithPath: join.path)
            if FileManager.default.fileExists(atPath: join.path), var clip = await makeMergeClip(url: joinURL, id: join.id) {
                clip.trimStart = min(max(0, join.trimStart), clip.duration)
                clip.trimEnd = min(max(join.trimEnd, clip.trimStart), clip.duration)
                open.joined.append(clip)
                open.durations.append(clip.duration)
            } else {
                open.missing.append(index)
                open.durations.append(JoinRemoval.length(join))
            }
        }
        guard open.missing.isEmpty else { return open }
        open.voices = await EditorVoices.read(take: mediaURL, saved: document.voices)
        open.compose = await EditorTakeCompose.read(take: mediaURL, edit: document)
        return open
    }

    /// Opens a take. Nothing of the open one changes until the new one has been read, and then in one step (R149); false when
    /// it could not be opened, the open take could not be saved, or a newer load came after.
    @discardableResult
    func load(url: URL, leaving: TakeLeaving = .keepDraft) async -> Bool {
        blocked = nil
        // Already open: what the editor holds is newer than what a read would find, so it stays.
        if leaving == .keepDraft, documentReady, sourceURL == EditOrigin.original(of: url, source: Self.savedFrom) {
            gate.cancel()
            return true
        }
        let outcome = await gate.run(read: { try await self.read(url: url, leaving: leaving) },
                                     apply: { self.apply($0, leaving: leaving) })
        switch outcome {
        case .applied:
            guard blocked == nil else { return true }
            let serial = gate.openSerial
            previewSignature = []
            previewBuildTask?.cancel()
            await buildPreviewItem()
            attachTimeObserverIfNeeded()
            return gate.isSameTake(serial)
        case .failed(let why):
            errorMessage = "Could not load video: \(why)"
            return false
        case .refused, .stale:
            return false
        }
    }

    /// The one step: no `await` in here. False when the open take's draft could not be written (R154).
    private func apply(_ open: OpenTake, leaving: TakeLeaving) -> Bool {
        let document = open.document
        if !open.missing.isEmpty {
            // The open take, if any, stays as it is; the card asks what to do about the other one.
            errorMessage = nil
            blocked = BlockedTake(url: open.mediaURL, document: document, missing: open.missing[0],
                                  originalDuration: open.duration, durations: open.durations)
            return true
        }
        let sameTake = sourceURL == open.mediaURL
        switch leaving {
        case .keepDraft:
            guard saveEditDocument() else { return false }
        case .discardDraft:
            guard discardDraft() else { return false }
        case .replaceDraft(let replacement):
            if !sameTake, !saveEditDocument() { return false }
            guard TakeFolder.saveEdit(replacement, for: open.mediaURL) else {
                errorMessage = Self.cannotWriteLine
                return false
            }
        }
        documentReady = false
        gate.takeChanged()
        follow.reset()
        player.pause()
        previewBuildTask?.cancel()
        previewBuilt = nil
        previewOverlays = nil
        player.replaceCurrentItem(with: nil)

        let mediaURL = open.mediaURL
        sourceURL = mediaURL
        duration = open.duration
        videoSize = open.videoSize
        fileSizeText = Self.fileSizeText(for: open.url)

        cuts = []
        trimStart = 0
        trimEnd = duration
        cropRect = nil
        mergeClips = []
        clearObjectSelections()
        selection = nil
        timelineZoom = 1
        history.clear()
        playhead = 0
        errorMessage = nil
        exportMessage = nil
        draftFailure = nil
        newerAsk = nil
        lastExportURL = nil
        exportName = defaultExportName()
        pendingTakeSwitch = nil
        sections = []
        refreshTakes()
        recordingEvents = RecordingEvents.load(for: open.url)
        showClickRipples = false
        showKeystrokes = false
        autoZoom = false
        annotations = []
        pendingAnnotationKind = nil
        pendingLayerBlur = false
        redrawLayerBlurID = nil
        selectedAnnotationID = nil
        selectedLayerEditID = nil
        speedSegments = []
        splits = []
        shuttleSpeed = 0

        voices.onChange = { [weak self] in self?.voicesChanged() }
        voices.onSettingsChanging = { [weak self] old in self?.voicesWillChange(from: old) }
        if let loaded = open.voices { voices.apply(loaded) }
        missingVoiceNames = open.voices?.missingNames ?? []
        takeCompose.onChange = { [weak self] in self?.layersChanged() }
        takeCompose.onArrangementChange = { [weak self] in self?.objectWillChange.send(); self?.applyCropPreview() }
        if let loaded = open.compose { takeCompose.apply(loaded) }
        draftRemovals = document.removals
        versions.watch(take: mediaURL)
        draftBase = VersionRules.baseOnOpen(document, latest: versions.latest)
        restoreEditDocument(document, joined: open.joined)
        if let problem = open.problem { errorMessage = problem.notice }
        return true
    }

    private static func fileSizeText(for url: URL) -> String {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int64 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    // MARK: the preview item

    /// What the current preview composition was built from (file list and
    /// lengths); trims, cuts and speed do not change it.
    private var previewSignature: [String] = []
    private var previewBuilt: EditComposition.Built?
    /// R63.6: each clip's own chat and reactions for the flat preview, from `FinishedVideo`, the function the save uses. Nil: none.
    private var previewOverlays: FinishedVideo.EditOverlays?
    private var previewBuildTask: Task<Void, Never>?

    private func currentPreviewSignature() -> [String] {
        sequence.segments.map { "\($0.url.path)|\($0.fileDuration)" }
            + voices.activeURLs.map { "voice|\($0.path)" }
            + (takeCompose.activeSource.map { ["program|\($0.folder.path)"] } ?? [])
    }

    /// The file list changed (a clip joined, removed or moved): build the one
    /// composition again, off the main flow.
    private func rebuildPreviewItemIfNeeded() {
        guard hasVideo, currentPreviewSignature() != previewSignature else { return }
        previewBuildTask?.cancel()
        previewBuildTask = Task { @MainActor [weak self] in
            await self?.buildPreviewItem()
        }
    }

    /// ONE AVPlayerItem for the original and every clip, each whole, end to
    /// end. Its time is the timeline's time, so a clip boundary is invisible
    /// to the player; cuts are skipped and speed is applied by the observer.
    private func buildPreviewItem() async {
        let signature = currentPreviewSignature()
        previewSignature = signature
        let segments = sequence.segments
        do {
            let built = try await EditComposition.build(
                urls: segments.map(\.url),
                pieces: EditComposition.wholeFilePieces(fileDurations: segments.map(\.fileDuration)),
                voices: voices.activeURLs, voicesBesideRecordingSound: voices.besideRecordingSound,
                program: takeCompose.activeSource)
            guard !Task.isCancelled, signature == currentPreviewSignature() else { return }
            previewBuilt = built
            previewOverlays = built.programTracks == nil
                ? FinishedVideo.overlays(forEditOf: segments.map(\.url),
                                         pieces: EditComposition.wholeFilePieces(fileDurations: segments.map(\.fileDuration)), speed: [])
                : nil
            let wasPlaying = player.timeControlStatus == .playing
            let item = AVPlayerItem(asset: built.composition)
            item.audioTimePitchAlgorithm = .spectral
            item.audioMix = EditComposition.audioMix(for: built, volumes: voices.activeVolumes, recordingVolume: voices.activeRecordingVolume)
            player.replaceCurrentItem(with: item)
            applyCropPreview()
            playhead = min(max(playhead, 0), timelineDuration)
            player.seek(to: CMTime(seconds: playhead, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in })
            if wasPlaying { player.play() }
        } catch {
            if signature == currentPreviewSignature() {
                previewSignature = []
                errorMessage = "Could not show the video: \(error.localizedDescription)"
            }
        }
    }

    private var lastSkip: (target: Double, at: Date)?

    private func attachTimeObserverIfNeeded() {
        guard timeObserver == nil else { return }
        let interval = CMTime(value: 1, timescale: 30)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = self.player.timeControlStatus == .playing
                defer { self.syncOverlayPreview() }
                guard self.previewBuilt != nil else { return }

                // The item's time IS the timeline's time.
                self.playhead = min(max(time.seconds, 0), self.timelineDuration)
                guard self.isPlaying else {
                    self.activePreviewRate = 1
                    // Paused, not just waiting to start: the shuttle is over.
                    if self.player.timeControlStatus == .paused { self.shuttleSpeed = 0 }
                    return
                }
                // J: playing backwards. The preview does not skip cuts or follow speed here; it stops at the start.
                if self.shuttleSpeed < 0 {
                    self.activePreviewRate = 1
                    if self.playhead <= 0.05 {
                        self.player.pause()
                        self.shuttleSpeed = 0
                    }
                    return
                }
                let shuttle = Double(max(self.shuttleSpeed, 1))
                guard self.previewEdits else {
                    if abs(Double(self.player.rate) - shuttle) > 0.01 {
                        self.player.defaultRate = Float(shuttle)
                        self.player.rate = Float(shuttle)
                    }
                    self.activePreviewRate = shuttle
                    return
                }

                // Live speed preview: the player runs faster inside a speed
                // span (pitch preserved via the item's algorithm).
                let playhead = self.playhead
                let baseFactor = self.speedSegments.first(where: {
                    playhead >= $0.start && playhead < $0.end
                })?.factor ?? 1
                // A speed change and a held L multiply.
                let factor = baseFactor * shuttle
                self.activePreviewRate = factor
                if abs(Double(self.player.rate) - factor) > 0.01 {
                    // defaultRate too, so play()/resume keeps the speed
                    // instead of snapping back to 1x.
                    self.player.defaultRate = Float(factor)
                    self.player.rate = Float(factor)
                }

                // Past the last kept frame: stop. In a cut or a trimmed-away
                // stretch: jump to where the video picks up again.
                let timeline = self.timeline
                guard let end = timeline.lastKeptEnd else {
                    self.player.pause()
                    return
                }
                if playhead >= end - 0.03 {
                    self.player.pause()
                    self.playhead = end
                    return
                }
                if let target = timeline.nextKeptStart(from: playhead), target > playhead + 0.02 {
                    if let last = self.lastSkip, last.target == target, Date().timeIntervalSince(last.at) < 0.4 {
                        return
                    }
                    self.lastSkip = (target, Date())
                    self.seek(to: target)
                }
            }
        }
    }

    // MARK: playback controls

    func togglePlay() {
        guard hasVideo else { return }
        if player.timeControlStatus == .playing {
            player.pause()
            shuttleSpeed = 0
            return
        }
        // Back to the normal rate after a J or L (a reverse default rate would play backwards).
        shuttleSpeed = 0
        player.defaultRate = 1
        if isAtEffectiveEnd {
            // Finished everything: restart from the beginning.
            seek(to: previewEdits ? (timeline.firstKeptStart ?? 0) : 0)
        } else if previewEdits, let first = timeline.firstKeptStart, playhead < first {
            seek(to: first)
        }
        player.play()
    }

    /// True when playback stopped at the end of the last thing that would
    /// play (the last kept frame, whichever clip it is in). Restart from the
    /// top instead of resuming into a trimmed-away or cut stretch.
    private var isAtEffectiveEnd: Bool {
        let end = previewEdits ? (timeline.lastKeptEnd ?? timelineDuration) : timelineDuration
        return playhead >= end - 0.1
    }

    /// Seeks in timeline coordinates: the original first, joined clips after.
    func seek(to seconds: Double) {
        let clamped = min(max(seconds, 0), timelineDuration)
        playhead = clamped
        // Drop any still-running earlier seek first: queued precise seeks on
        // long-GOP files each decode seconds of video, compounding the lag.
        player.currentItem?.cancelPendingSeeks()
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func step(by seconds: Double) {
        seek(to: playhead + seconds)
    }

    // MARK: keys (R43 to R50)

    /// J, K and L: shuttle. A video that cannot play in reverse steps back instead (`Shuttle`).
    func shuttle(_ key: ShuttleKey) {
        guard hasVideo else { return }
        let playing = player.timeControlStatus != .paused
        let result = Shuttle.press(key, speed: playing ? (shuttleSpeed != 0 ? shuttleSpeed : 1) : 0,
                                   canPlayReverse: player.currentItem?.canPlayReverse ?? false)
        switch result.action {
        case .pause:
            player.pause()
            shuttleSpeed = 0
        case .stepBack(let seconds):
            player.pause()
            shuttleSpeed = 0
            step(by: -seconds)
        case .play(let multiple):
            shuttleSpeed = multiple
            if multiple < 0 {
                player.defaultRate = Float(multiple)
                player.rate = Float(multiple)
            } else {
                if !playing {
                    // Same start as Space: from the top after the end, past a trimmed-away start.
                    if isAtEffectiveEnd {
                        seek(to: previewEdits ? (timeline.firstKeptStart ?? 0) : 0)
                    } else if previewEdits, let first = timeline.firstKeptStart, playhead < first {
                        seek(to: first)
                    }
                }
                player.defaultRate = Float(multiple)
                player.rate = Float(multiple)
            }
        }
    }

    /// The stretches that are not trimmed away: the original's, then each joined clip's, in timeline time.
    var keptSpans: [ClosedRange<Double>] {
        var spans = [trimStart...max(trimStart, trimEnd)]
        for (index, clip) in mergeClips.enumerated() {
            let base = mergeOffset(upTo: index)
            spans.append((base + clip.trimStart)...(base + max(clip.trimStart, clip.trimEnd)))
        }
        return spans
    }

    /// B: a split mark at the playhead. One undo step.
    @discardableResult
    func splitAtPlayhead() -> Bool {
        guard hasVideo, let marked = SplitRules.add(at: playhead, to: splits, keptSpans: keptSpans) else { return false }
        pushUndo()
        splits = marked
        return true
    }

    /// X: pick the piece of the video under the playhead (between splits, joins and the trimmed ends).
    func pickPieceAtPlayhead() {
        guard hasVideo, let piece = SplitRules.piece(at: playhead, splits: splits, keptSpans: keptSpans) else { return }
        clearObjectSelections()
        selection = piece
    }

    /// Every place an edit starts or ends: splits, removed stretches, speed changes, marks on the picture, joins,
    /// trimmed ends and marked clips.
    private var editPoints: [Double] {
        var points = splits
        for cut in cuts { points += [cut.start, cut.end] }
        for segment in speedSegments { points += [segment.start, segment.end] }
        for note in annotations { points += [note.start, note.end] }
        for index in mergeClips.indices { points.append(mergeOffset(upTo: index)) }
        if trimStart > 0.05 { points.append(trimStart) }
        if trimEnd < duration - 0.05 { points.append(trimEnd) }
        if let url = sourceURL {
            for clip in SessionClipStore.load(for: url) where clip.endSeconds > clip.startSeconds {
                points += [clip.startSeconds, min(clip.endSeconds, duration)]
            }
        }
        return points.filter { $0 >= 0 && $0 <= timelineDuration }
    }

    /// Up and down: the playhead goes to the previous or next of those.
    func jumpToEdit(forward: Bool) {
        guard hasVideo else { return }
        let points = EditPoints.sorted(editPoints)
        let target = forward ? EditPoints.next(after: playhead, in: points) : EditPoints.previous(before: playhead, in: points)
        if let target { seek(to: target) }
    }

    // MARK: edits

    func pushUndo() {
        history.push(snapshot())
    }

    /// For inspector controls that change a value many times in a row (a slider, typing): one undo step
    /// per burst, as the music and the voice mix do.
    func pushUndoCoalesced() {
        guard !undoSuspended, hasVideo else { return }
        history.pushCoalesced(snapshot(), at: Date())
    }

    func undo() {
        guard let previous = history.undo(current: snapshot()) else { return }
        apply(previous)
    }

    func redo() {
        guard let next = history.redo(current: snapshot()) else { return }
        apply(next)
    }

    private func apply(_ snapshot: Snapshot) {
        undoSuspended = true
        defer { undoSuspended = false }
        music = snapshot.music
        voices.settings = snapshot.voices
        cuts = snapshot.cuts
        trimStart = snapshot.trimStart
        trimEnd = snapshot.trimEnd
        cropRect = snapshot.cropRect
        mergeClips = snapshot.mergeClips
        annotations = snapshot.annotations
        speedSegments = snapshot.speedSegments
        splits = snapshot.splits
        takeCompose.setArrangement(snapshot.arrangement)
        showClickRipples = snapshot.effects.clickRipples
        showKeystrokes = snapshot.effects.keystrokes
        autoZoom = snapshot.effects.autoZoom
        unshown = snapshot.unshown
        selection = nil
        if let selected = selectedCutID, !cuts.contains(where: { $0.id == selected }) {
            selectedCutID = nil
        }
        if let selected = selectedAnnotationID, !annotations.contains(where: { $0.id == selected }) {
            selectedAnnotationID = nil
        }
        if let selected = selectedSpeedID, !speedSegments.contains(where: { $0.id == selected }) {
            selectedSpeedID = nil
        }
        if let selected = selectedLayerEditID, takeCompose.edits.edit(id: selected) == nil {
            selectedLayerEditID = nil
        }
    }

    func addCut(start: Double, end: Double) {
        let s = sequence.clampTimeline(start)
        let e = sequence.clampTimeline(end)
        guard e - s >= 0.15 else { return }
        pushUndo()
        let cut = CutRegion(id: UUID(), start: s, end: e)
        cuts.append(cut)
        cuts.sort { $0.start < $1.start }
        selectedCutID = cut.id
    }

    func deleteCut(id: UUID) {
        guard cuts.contains(where: { $0.id == id }) else { return }
        pushUndo()
        cuts.removeAll { $0.id == id }
        if selectedCutID == id { selectedCutID = nil }
    }

    func deleteSelectedCut() {
        if let id = selectedCutID { deleteCut(id: id) }
    }

    func setCrop(_ rect: CGRect?) {
        pushUndo()
        cropRect = rect
    }

    private static func croppedRenderSize(_ crop: CGRect, of videoSize: CGSize) -> CGSize {
        var size = CGSize(width: (crop.width * videoSize.width).rounded(),
                          height: (crop.height * videoSize.height).rounded())
        size.width -= size.width.truncatingRemainder(dividingBy: 2)
        size.height -= size.height.truncatingRemainder(dividingBy: 2)
        return size
    }

    private var previewCompositionTask: Task<Void, Never>?

    /// Rebuilds the preview composition ~150 ms after the last change to
    /// anything it depends on (toggles, events, cuts, trim, speed, merge).
    private func schedulePreviewComposition() {
        previewCompositionTask?.cancel()
        previewCompositionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            self?.applyCropPreview()
        }
    }

    /// Applies (or clears) the video composition on the player item: the
    /// scale-to-fit of every clip after the first plus the live crop (the same
    /// transform the exporter bakes in, over the whole sequence) and, when a
    /// recorded-input toggle is on, the click ripples / key chips / auto-zoom
    /// drawn by the export's own compositor. Swapping a composition on the
    /// item keeps the playhead and play state. Annotations are NOT drawn here:
    /// `AnnotationPreviewOverlay` already shows them.
    private func applyCropPreview() {
        guard let item = player.currentItem, let built = previewBuilt else { return }
        let crop = cropPreviewActive ? cropRect : nil
        let geometry = EditComposition.geometry(canvas: videoSize, crop: crop)
        let validCrop = crop != nil && geometry.isValid

        // Edit from layers: the one composed picture, the export's own function (`FinishedVideo.composedEdit`), with the effects
        // as its last step (Spec: editor-layers R3.3, R6.6). Annotations stay with the overlay, as below.
        if let tracks = built.programTracks {
            var post: (@Sendable (CIImage, Double) -> CIImage)?
            if hasRecordedEvents, !isCropping, geometry.isValid {
                let map = timelineToFinalMap(identity: !previewEdits)
                if let effects = builtEffects(map: map, crop: crop, includeAnnotations: false) {
                    let step = EffectsRenderer.postStep(effects: effects, size: geometry.renderSize)
                    post = { image, t in map(t).map { step(image, $0) } ?? image }
                }
            }
            item.videoComposition = FinishedVideo.composedEdit(for: built, composer: TakeComposer(source: tracks.source, arrangement: takeCompose.shown),
                                                               crop: validCrop ? crop : nil, post: post)
            return
        }

        // R63.6: chat and reactions are not in the take's picture; they are drawn here by the function the save uses, over each
        // clip's own frame, then the crop and the recorded-input effects, so what is seen is what is saved.
        if let overlays = previewOverlays, let first = built.infos.first {
            let shown = EditComposition.geometry(canvas: first.size, crop: validCrop ? crop : nil)
            guard shown.isValid else { return }
            var post: (@Sendable (CIImage, Double) -> CIImage)?
            if hasRecordedEvents, !isCropping {
                let map = timelineToFinalMap(identity: !previewEdits)
                if let effects = builtEffects(map: map, crop: crop, includeAnnotations: false) {
                    let step = EffectsRenderer.postStep(effects: effects, size: shown.renderSize)
                    post = { image, t in map(t).map { step(image, $0) } ?? image }
                }
            }
            item.videoComposition = FinishedVideo.editComposition(for: item.asset, geometry: shown, infos: built.infos,
                                                                  placements: built.placements, overlays: overlays, post: post)
            return
        }

        // Recorded-input effects (never while cropping).
        if hasRecordedEvents, !isCropping, videoSize != .zero, geometry.isValid {
            let map = timelineToFinalMap(identity: !previewEdits)
            if let effects = builtEffects(map: map, crop: crop, includeAnnotations: false) {
                item.videoComposition = EffectsRenderer.previewComposition(
                    for: item.asset, effects: effects, geometry: geometry,
                    infos: built.infos, placements: built.placements, timeMap: map)
                return
            }
        }

        guard validCrop || built.infos.count > 1 else {
            if item.videoComposition != nil { item.videoComposition = nil }
            return
        }
        item.videoComposition = EditComposition.videoComposition(for: built, crop: validCrop ? crop : nil)
    }

    func addMergeClipPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        addMergeClips(urls: panel.urls)
    }

    /// A clip to join, read from its file: nil when it cannot be read.
    func makeMergeClip(url: URL, id: UUID = UUID()) async -> MergeClip? {
        let asset = AVURLAsset(url: url)
        guard let time = try? await asset.load(.duration),
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform)
        else { return nil }
        let oriented = natural.applying(transform)
        var clip = MergeClip(id: id, url: url, duration: time.seconds, trimEnd: time.seconds)
        clip.size = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        clip.events = RecordingEvents.load(for: url)
        return clip
    }

    /// Appends clips directly (used by the Library picker in the merge menu).
    func addMergeClips(urls: [URL]) {
        let take = gate.openSerial
        Task {
            var clips: [MergeClip] = []
            for url in urls {
                if let clip = await makeMergeClip(url: url) { clips.append(clip) }
            }
            guard gate.isSameTake(take), !clips.isEmpty else { return }
            pushUndo()
            mergeClips.append(contentsOf: clips)
        }
    }

    func removeMergeClip(id: UUID) {
        guard mergeClips.contains(where: { $0.id == id }) else { return }
        pushUndo()
        mergeClips.removeAll { $0.id == id }
    }

    /// Reorder a merge clip one position up or down — clips are appended
    /// to the exported video in this list's order.
    func moveMergeClip(id: UUID, up: Bool) {
        guard let index = mergeClips.firstIndex(where: { $0.id == id }) else { return }
        let target = up ? index - 1 : index + 1
        guard mergeClips.indices.contains(target) else { return }
        pushUndo()
        mergeClips.swapAt(index, target)
    }

    // Per-clip trim adjustments (undo is pushed once at drag start by the timeline).
    func setMergeTrimStart(index: Int, to value: Double) {
        guard mergeClips.indices.contains(index) else { return }
        mergeClips[index].trimStart = min(max(0, value), mergeClips[index].trimEnd - 0.1)
    }

    func setMergeTrimEnd(index: Int, to value: Double) {
        guard mergeClips.indices.contains(index) else { return }
        mergeClips[index].trimEnd = max(min(mergeClips[index].duration, value), mergeClips[index].trimStart + 0.1)
    }
    // MARK: export

    private func currentRecipe() -> ExportRecipe? {
        guard sourceURL != nil else { return nil }
        return ExportRecipe(
            segmentURLs: sequence.segments.map(\.url),
            pieces: timeline.pieces,
            cropRectNormalized: cropRect,
            overlayAudio: overlayAudioURL.map {
                // Placed where its picture is in the exported (sped-up) video.
                ExportRecipe.OverlayAudio(url: $0, volume: Float(overlayAudioVolume),
                                          start: timeline.finalTime(fromEdited: overlayAudioStart),
                                          clipStart: overlayAudioClipStart,
                                          clipEnd: overlayAudioClipEnd,
                                          loops: overlayAudioLoops,
                                          fades: overlayAudioFades)
            },
            speedRanges: editedSpeedRanges(),
            voiceURLs: voices.activeURLs,
            voicesBesideRecordingSound: voices.besideRecordingSound,
            voiceVolumes: voices.activeVolumes, recordingVolume: voices.activeRecordingVolume,
            effects: builtEffects(),
            program: takeCompose.activeSource,
            arrangement: takeCompose.arrangement)
    }

    /// "Export video": the working draft, as the editor shows it now, rendered to a file. A video file is for sharing; saving
    /// the edit is `saveVersion()`, which renders nothing. One render runs at a time: a second waits in the Activity centre.
    func exportDraft(to outputURL: URL) {
        guard let take = sourceURL, let recipe = currentRecipe() else { return }
        // The draft is written first, so what is exported is what opens again.
        saveEditDocument()
        submitExport(take: take, output: outputURL) { [weak self] in
            // The saved version this video is the picture of: only when nothing in the draft is newer than it (time-maps.md TM9).
            let version = self.flatMap { vm in VersionRules.hasUnsavedChanges(draft: vm.versionDraft(), latest: vm.versions.latestEdit) ? nil : vm.versions.latest?.id }
            self?.runExport(recipe: recipe, take: take, to: outputURL, lengthSeconds: self?.editedDuration, versionId: version)
        }
    }

    /// The session the Export sheet may send the render to (nil: the switch is not offered): the person owns it or may edit it with
    /// an active WorkDrive grant, and it has a ready cloud copy.
    var renderOfferTitle: String? {
        guard let take = sourceURL else { return nil }
        return ShareController.shared.renderOffer(forFolder: take.deletingLastPathComponent().path)?.title
    }

    /// "Export video" for a saved version, from Watch or the history: the version's own edit, rendered from the original take.
    func exportVersion(_ entry: VersionEntry, take: URL, to outputURL: URL) {
        guard let edit = TakeVersionStore.resolvedEdit(of: entry, take: take) else {
            errorMessage = VersionRules.cannotOpenLine + "."
            return
        }
        submitExport(take: take, output: outputURL) { [weak self] in
            guard let self else { return }
            // Shown at once (the pill), while the recipe is built.
            exportingSource = take
            isExporting = true
            exportProgress = 0
            Task {
                guard let recipe = await VersionRender.recipe(take: take, edit: edit) else {
                    self.isExporting = false
                    self.errorMessage = "Could not read this version's video to export it."
                    JobCenter.shared.fail(Self.renderJobID(outputURL), reason: "Could not read this version's video to export it.")
                    return
                }
                self.runExport(recipe: recipe, take: take, to: outputURL, lengthSeconds: entry.summary.lengthSeconds, versionId: entry.id)
            }
        }
    }

    static func renderJobID(_ output: URL) -> String { "render:\(output.path)" }

    /// Puts a render in the Activity centre; it starts when no other render runs (renders go one at a time).
    private func submitExport(take: URL, output: URL, start: @escaping () -> Void) {
        let id = Self.renderJobID(output)
        guard !JobCenter.shared.isActive(id) else { errorMessage = EditorSaveRules.alreadyRunning; return }
        var item = JobItem(id: id, kind: .render, title: Self.takeName(for: take), state: .queued)
        item.sessionPath = take.deletingLastPathComponent().path
        item.outputPath = output.path
        var controls = JobCenter.Controls()
        controls.cancel = { [weak self] in
            guard let self, isExporting, exportOutput == output else { return }
            cancelExport()
        }
        controls.retry = { [weak self] in self?.submitExport(take: take, output: output, start: start) }
        controls.start = start
        JobCenter.shared.add(item, controls: controls)
    }

    private func runExport(recipe: ExportRecipe, take originalURL: URL, to outputURL: URL, lengthSeconds: Double?, versionId: String? = nil) {
        // The switch is read once, here, and put back off; it only counts where the session may take a render.
        let sendToSession = sendRenderToSession && renderOfferTitle != nil
        sendRenderToSession = false
        let format = exportFormat
        let maxHeight = exportQuality.maxHeight
        let takeName = Self.takeName(for: originalURL)
        let jobID = Self.renderJobID(outputURL)
        exportingSource = originalURL
        exportOutput = outputURL
        isExporting = true
        exportProgress = 0
        exportMessage = nil
        errorMessage = nil

        exportTask = Task {
            do {
                try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await VideoExporter.export(recipe: recipe, to: outputURL,
                                               hevc: format.isHEVC, maxHeight: maxHeight,
                                               fileType: format.fileType) { [weak self] fraction in
                    Task { @MainActor in
                        self?.exportProgress = fraction
                        JobCenter.shared.update(jobID, progress: fraction)
                    }
                }
                // The time map of what was just made, beside it (time-maps.md TM5): the web places every item through it.
                let timeMap = await TimeMapExport.map(for: recipe, take: originalURL)
                TimeMapExport.writeSidecar(timeMap, forVideo: outputURL)
                isExporting = false
                exportOutput = nil
                lastExportURL = outputURL
                exportMessage = EditorSaveRules.savedTitle(outputURL.lastPathComponent)
                JobCenter.shared.finish(jobID, outputPath: outputURL.path)
                // Told to everyone who cares; `ShareController` sends it to the session when asked (W169).
                NotificationCenter.default.post(name: .renderFinished, object: outputURL, userInfo: [
                    "folder": originalURL.deletingLastPathComponent().path, "seconds": lengthSeconds as Any, "send": sendToSession,
                    "versionId": versionId as Any])
            } catch is CancellationError {
                isExporting = false
                exportOutput = nil
                exportMessage = nil
                try? FileManager.default.removeItem(at: outputURL)
                JobCenter.shared.remove(jobID)
            } catch {
                isExporting = false
                exportOutput = nil
                try? FileManager.default.removeItem(at: outputURL)
                errorMessage = "Export failed: \(error.localizedDescription)"
                JobCenter.shared.fail(jobID, reason: error.localizedDescription)
            }
        }
    }

    /// Quit asked to stop the export: cancel it and take its half-made file away now, as the process is ending.
    func abandonSaveForQuit() {
        exportTask?.cancel()
        if let exportOutput { try? FileManager.default.removeItem(at: exportOutput) }
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    /// The prefill for the export's file name (no extension): letters, digits, dot, dash and underscore only.
    func defaultExportName() -> String {
        guard let sourceURL else { return "Recording-edit" }
        return VersionRules.safeName(Self.takeName(for: sourceURL), limit: 40) + "-edit"
    }

    /// Asks where the exported video goes (the Exports folder in Documents to begin with), then exports the working draft there.
    func exportDraftChoosingFile() {
        let name = VersionRules.safeName(exportName, limit: 60)
        DispatchQueue.main.async { [self] in
            if let url = Self.chooseExportURL(name: name, format: exportFormat) { exportDraft(to: url) }
        }
    }

    /// The Save panel for an export. Nil when cancelled.
    static func chooseExportURL(name: String, format: ExportFormat) -> URL? {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Greenroom", isDirectory: true).appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let panel = NSSavePanel()
        panel.directoryURL = folder
        panel.nameFieldStringValue = name + "." + format.fileExtension
        panel.allowedContentTypes = [format == .mov ? .quickTimeMovie : .mpeg4Movie]
        panel.canCreateDirectories = true
        panel.title = "Export video"
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// What Save did.
    enum VersionSaveOutcome: Equatable {
        case saved, nothingNew
        /// Someone else's newer version: the question is up (R155).
        case asking
        case failed
    }

    /// Keeps the working draft as the next version: instant, nothing is rendered (docs/specs/editor-redesign.md R140). `then`
    /// runs once the draft is safely kept (leave, switch): not when a write failed or a question is up.
    @discardableResult
    func saveVersion(anyway: Bool = false, then: (() -> Void)? = nil) -> VersionSaveOutcome {
        closeIfTakeGone()
        guard hasVideo, documentReady, let take = sourceURL else { return .failed }
        // The draft is on disk first, so a version and the draft never disagree after a crash.
        guard saveEditDocument() else { return .failed }
        draftRemovals = TakeFolder.readEdit(of: take).removals
        let draft = versionDraft()
        versions.refresh()
        guard VersionRules.hasUnsavedChanges(draft: draft, latest: versions.latestEdit) else {
            exportMessage = VersionRules.alreadySaved
            then?()
            return .nothingNew
        }
        if !anyway, let message = VersionRules.askBeforeSave(base: draftBase, latest: versions.latest, me: TakeVersionStore.authorName()) {
            // After the dialog that asked for the save has gone, or SwiftUI drops this one.
            DispatchQueue.main.async { [weak self] in self?.newerAsk = NewerAsk(message: message, then: then) }
            return .asking
        }
        do {
            let version = try TakeVersionStore.save(edit: draft, lengthSeconds: editedDuration, take: take,
                                                    parent: VersionRules.parent(base: draftBase, latest: versions.latest),
                                                    timeMap: timeline.isEmpty ? nil : TimeMapExport.cachedMap(timeline: timeline, take: take))
            versions.refresh()
            draftBase = version.id
            saveEditDocument()
            objectWillChange.send()
            // People sharing this session are told (small file only; docs/specs/workdrive-sharing.md W90).
            NotificationCenter.default.post(name: .takeVersionSaved, object: take, userInfo: ["id": version.id])
            errorMessage = nil
            let noteKey = VersionRules.saveUpgradeNoteKey
            if VersionRules.showSaveUpgradeNote(alreadyDismissed: UserDefaults.standard.bool(forKey: noteKey), saveSucceeded: true) {
                let alert = NSAlert()
                alert.messageText = VersionRules.saveUpgradeNote
                alert.addButton(withTitle: "OK")
                alert.runModal()
                UserDefaults.standard.set(true, forKey: noteKey)
            }
            exportMessage = versions.entries.first { $0.id == version.id }.map(VersionRules.savedMessage) ?? "Saved"
            then?()
            return .saved
        } catch {
            errorMessage = "Could not save the version. Check that the folder is writable."
            return .failed
        }
    }

    /// "Restore as draft": the version becomes the working draft and the take opens again on it. The caller has asked about
    /// unsaved changes first (`VersionRules.restoreNeedsAsk`). Said to be done only when it was.
    func restoreVersionAsDraft(_ entry: VersionEntry) async {
        guard let take = sourceURL, var edit = TakeVersionStore.resolvedEdit(of: entry, take: take) else { return }
        edit.baseVersion = entry.id
        if await load(url: take, leaving: .replaceDraft(edit)), blocked == nil {
            exportMessage = "Restored \(VersionRules.title(entry)) as the working draft"
        }
    }

    // MARK: a joined video that is gone (R152)

    /// "Locate\u{2026}": the file picked takes the missing one's place in the draft.
    func locateMissingJoin() {
        guard let blocked, blocked.document.joins.indices.contains(blocked.missing) else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.message = "Choose \(blocked.name)"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        Task {
            let join = blocked.document.joins[blocked.missing]
            guard let clip = await makeMergeClip(url: file, id: join.id), JoinRemoval.fits(join, duration: clip.duration) else {
                errorMessage = JoinRemoval.tooShort
                return
            }
            var document = blocked.document
            document.joins[blocked.missing].path = file.path
            document.joins[blocked.missing].relativePath = nil
            document.joins[blocked.missing].duration = clip.duration
            await load(url: blocked.url, leaving: .replaceDraft(document))
        }
    }

    /// "Remove It": the join goes and what is after it moves back.
    func removeMissingJoin() {
        guard let blocked else { return }
        let document = JoinRemoval.removing(blocked.missing, from: blocked.document,
                                            originalDuration: blocked.originalDuration, durations: blocked.durations)
        Task { await load(url: blocked.url, leaving: .replaceDraft(document)) }
    }

    /// The name someone gave the take, when it has one (editor-redesign R13), else its file name.
    static func takeName(for url: URL) -> String {
        let named = SessionMetadata.load(in: url.deletingLastPathComponent()).name(for: url)
        return named ?? url.deletingPathExtension().lastPathComponent
    }

    /// Closes the editing session entirely — back to the empty "Load a video"
    /// state. Callers confirm first when hasUnsavedEdits. False, and nothing closes, when the draft could not be written
    /// (R154). `saving: false` writes nothing: the draft was discarded, or the take is gone.
    @discardableResult
    func closeVideo(saving: Bool = true) -> Bool {
        if saving, !saveEditDocument() { return false }
        gate.cancel()
        gate.takeChanged()
        blocked = nil
        newerAsk = nil
        draftFailure = nil
        draftBase = nil
        unshown = UnshownEdits()
        missingVoiceNames = []
        follow.reset()
        documentReady = false
        versions.stop()
        draftRemovals = TimelineEdits()
        player.pause()
        player.replaceCurrentItem(with: nil)
        sourceURL = nil
        voices.close()
        takeCompose.close()
        previewBuildTask?.cancel()
        previewBuilt = nil
        previewOverlays = nil
        previewSignature = []
        duration = 0
        videoSize = .zero
        fileSizeText = "—"
        cuts = []
        trimStart = 0
        trimEnd = 0
        cropRect = nil
        mergeClips = []
        clearObjectSelections()
        pendingTakeSwitch = nil
        sessionSources = []
        otherSources = []
        marksByURL = [:]
        questionEventsByURL = [:]
        clipSaves = [:]
        pendingLayerBlur = false
        redrawLayerBlurID = nil
        selection = nil
        annotations = []
        speedSegments = []
        splits = []
        shuttleSpeed = 0
        showShortcuts = false
        history.clear()
        playhead = 0
        isCropping = false
        // A save that runs on keeps its say (a failure or "saved" arrives after the video is closed).
        if !isExporting {
            errorMessage = nil
            exportMessage = nil
        }
        lastExportURL = nil
        savedDocument = TakeEditDocument()
        return true
    }

    /// R159: the take was trashed or moved while open. The editor closes and writes nothing, so nothing is made again.
    func closeIfTakeGone() {
        guard let take = sourceURL, TakeGone.isGone(take) else { return }
        closeVideo(saving: false)
    }
}

/// A take whose edit cannot be applied until the person says what to do about a joined video (R152).
struct BlockedTake: Equatable {
    var url: URL
    var document: TakeEditDocument
    /// The first join that could not be opened.
    var missing: Int
    var originalDuration: Double
    var durations: [Double]

    var name: String { URL(fileURLWithPath: document.joins[missing].path).lastPathComponent }
}

/// The question before saving over someone else's newer version, and what was to happen after the save.
struct NewerAsk: Identifiable {
    let id = UUID()
    var message: String
    var then: (() -> Void)?
}
