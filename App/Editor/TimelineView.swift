// Ported from Recorditor (ZRecorditor @7210322, native/MacRecorder/Editor/TimelineView.swift).
// Reworked twice: no modes (the edge handles trim, dragging picks a stretch, a click seeks), and
// now lanes (docs/specs/editor-redesign.md P1). This file is only the glue: it fills
// `LaneTimelineData` from the editor and hands `LaneActions` that call the editor's own edit
// methods, so every drag lands in the undo history. The drawing and gestures are in
// TimelineLanesView.swift, the rules in TimelineLaneRules.swift.
import AVFoundation
import SwiftUI

struct EditorTimelineView: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var voices: EditorVoices
    @ObservedObject var compose: EditorTakeCompose
    @StateObject private var thumbs = TimelineThumbnails()
    @StateObject private var clipThumbs = MergeClipThumbnails()

    @State private var musicBase: (start: Double, clipStart: Double, clipEnd: Double, end: Double)?

    private let tileHeight: CGFloat = LanePlan.videoHeight

    var body: some View {
        LaneTimeline(data: data, actions: actions)
            .background(GeometryReader { geo in
                Color.clear.preference(key: LaneWidthKey.self, value: geo.size.width)
            })
            .onPreferenceChange(LaneWidthKey.self) { laneWidth = $0 }
            .task(id: thumbKey) {
                await thumbs.prepare(url: vm.sourceURL, duration: vm.duration, count: thumbCount)
            }
            .task(id: clipThumbKey) {
                clipThumbs.sync(clips: vm.mergeClips.map {
                    (id: $0.id, url: $0.url, duration: $0.duration, count: clipThumbCount(for: $0))
                })
            }
    }

    @State private var laneWidth: CGFloat = 800

    // MARK: data

    private var data: LaneTimelineData {
        var d = LaneTimelineData()
        d.duration = vm.timelineDuration
        d.mainDuration = vm.duration
        d.trimStart = vm.trimStart
        d.trimEnd = vm.trimEnd
        d.playhead = vm.playhead
        d.selection = vm.selection
        d.zoom = vm.timelineZoom
        d.cuts = vm.cuts.map { .init(id: $0.id, start: $0.start, end: $0.end, selected: vm.selectedCutID == $0.id) }
        d.speeds = vm.speedSegments.map {
            .init(id: $0.id, start: $0.start, end: $0.end, factor: $0.factor, selected: vm.selectedSpeedID == $0.id)
        }
        d.notes = vm.annotations.map { item in
            .init(id: item.id, start: item.start, end: item.end,
                  icon: item.kind == .blur ? VisibilitySymbol.blur.name : item.kind == .text ? "textformat" : "arrow.up.right",
                  label: item.kind == .blur ? "Blur" : item.kind == .text ? (item.text.isEmpty ? "Text" : item.text) : "Arrow",
                  selected: vm.selectedAnnotationID == item.id)
        }
        d.joins = vm.mergeClips.enumerated().map { index, clip in
            let strip = clipThumbs.strips[clip.id]
            return .init(id: clip.id, index: index, offset: vm.mergeOffset(upTo: index), duration: clip.duration,
                         trimStart: clip.trimStart, trimEnd: clip.trimEnd, current: vm.playingMergeIndex == index,
                         tiles: LaneTiles(images: strip?.images ?? [:], count: strip?.count ?? 0))
        }
        d.splits = vm.splits
        d.layersShown = vm.layerAccess.lanesShown
        d.layerBlocks = vm.layerBlocks
        d.recordedChanges = vm.layerRecordedChanges
        d.cameraMarks = vm.cameraMarks
        d.meeting = vm.isMeetingTake
        d.selectedLayerEdit = vm.selectedLayerEditID
        d.mainTiles = LaneTiles(images: thumbs.images, count: thumbs.count)
        // P6: every take's marks on the one Clips row, and a chip at each join (R81, R85).
        d.marks = vm.placedMarks.map {
            .init(id: $0.id, start: $0.start, end: $0.end, label: $0.label, selected: vm.selectedMarkID == $0.id)
        }
        let selectedJoin = vm.mergeClips.firstIndex { $0.id == vm.selectedMergeID }
        d.chips = vm.joinChips.map {
            .init(index: $0.index, label: $0.label, offset: $0.offset, selected: selectedJoin == $0.index,
                  canMoveEarlier: $0.canMoveEarlier, canMoveLater: $0.canMoveLater)
        }
        d.stretches = vm.joinStretches
        d.questions = vm.placedQuestions
        d.sections = vm.placedSections
        if let span = vm.overlayTimelineSpan {
            d.music = .init(start: span.start, end: span.end,
                            name: vm.overlayAudioURL?.deletingPathExtension().lastPathComponent ?? "",
                            loops: vm.overlayAudioLoops)
        }
        if voices.availability.isUsable {
            d.voices = .init(people: voices.entries.map { LaneVoice(file: $0.file, name: $0.name) },
                             peaks: voices.waveforms, settings: voices.settings, open: voices.lanesOpen)
        }
        return d
    }

    // MARK: actions (each edit goes through the editor, so undo sees it)

    private var actions: LaneActions {
        var a = LaneActions()
        a.seek = { vm.seek(to: $0) }
        a.pause = { vm.player.pause() }
        a.pushUndo = { vm.pushUndo() }
        a.setTrim = { lead, t in
            if lead {
                vm.trimStart = min(max(0, t), vm.trimEnd - 0.1)
                vm.seek(to: vm.trimStart)
            } else {
                vm.trimEnd = max(min(vm.duration, t), vm.trimStart + 0.1)
                vm.seek(to: max(vm.trimStart, vm.trimEnd - 0.04))
            }
        }
        a.setJoinTrim = { index, lead, t in
            guard vm.mergeClips.indices.contains(index) else { return }
            let base = vm.mergeOffset(upTo: index)
            if lead {
                vm.setMergeTrimStart(index: index, to: t - base)
                if vm.mergeClips.indices.contains(index) {
                    // A hair past the boundary, or seek lands on the clip before.
                    vm.seek(to: base + vm.mergeClips[index].trimStart + 0.01)
                }
            } else {
                vm.setMergeTrimEnd(index: index, to: t - base)
                if vm.mergeClips.indices.contains(index) {
                    let clip = vm.mergeClips[index]
                    vm.seek(to: base + max(clip.trimStart + 0.01, clip.trimEnd - 0.04))
                }
            }
        }
        a.setCut = { id, lead, t in
            guard let cut = vm.cuts.first(where: { $0.id == id }) else { return }
            let clamped = min(max(t, 0), vm.timelineDuration)
            if lead {
                let start = min(clamped, cut.end - 0.15)
                vm.setCutRange(id: id, start: start, end: cut.end)
                vm.seek(to: start)
            } else {
                let end = max(clamped, cut.start + 0.15)
                vm.setCutRange(id: id, start: cut.start, end: end)
                vm.seek(to: end)
            }
        }
        a.setSelection = { range in
            vm.selection = range
            if range != nil { vm.clearObjectSelections() }
        }
        a.click = { anchor in
            // A click: pick the removed stretch under it, else seek.
            if let cut = vm.cuts.first(where: { anchor >= $0.start && anchor <= $0.end }) {
                vm.selectCut(id: cut.id)
            } else {
                vm.selection = nil
                vm.clearObjectSelections()
                vm.seek(to: anchor)
            }
        }
        a.selectCut = { id in vm.selectCut(id: id) }
        a.selectSpeed = { id in vm.selectSpeed(id: id) }
        a.setSpeed = { id, s, e in vm.setSpeedRange(id: id, start: s, end: e) }
        a.selectNote = { id in vm.selectAnnotation(id: id) }
        a.selectMusic = { vm.selectMusic() }
        a.selectVoice = { vm.selectVoice(file: $0) }
        a.selectMark = { vm.selectMarkedClip(id: $0) }
        a.selectQuestion = { vm.selectQuestion(start: $0, end: $1) }
        a.selectSection = { vm.selectSection(id: $0) }
        a.moveSectionEdge = { vm.moveSectionEdge(id: $0, isLead: $1, to: $2) }
        a.selectJoin = { index in
            vm.selectJoin(index: index)
            vm.seek(to: vm.mergeOffset(upTo: index) + (vm.mergeClips.indices.contains(index) ? vm.mergeClips[index].trimStart : 0) + 0.01)
        }
        a.moveJoin = { vm.moveJoin(index: $0, earlier: $1) }
        a.takeOutJoin = { vm.takeOutJoin(index: $0) }
        a.setNote = { id, s, e in vm.setAnnotationRange(id: id, start: s, end: e) }
        a.selectLayerEdit = { vm.selectLayerEdit(id: $0) }
        a.setLayerEdit = { id, s, e in vm.setLayerEditRange(id: id, start: s, end: e) }
        a.musicBegin = {
            musicBase = (vm.overlayAudioStart, vm.overlayAudioClipStart, vm.overlayAudioClipEnd,
                         vm.editedTime(forTimeline: vm.overlayTimelineSpan?.end ?? 0))
        }
        a.musicEnd = { musicBase = nil }
        a.musicMove = { delta in
            let base = musicBase ?? (vm.overlayAudioStart, vm.overlayAudioClipStart, vm.overlayAudioClipEnd, 0)
            let maxStart = max(0, vm.totalEditedDuration - 0.5)
            vm.overlayAudioStart = min(max(0, base.start + delta), maxStart)
        }
        a.musicTrim = { lead, delta in
            guard let base = musicBase else { return }
            // The drag is in timeline seconds; the file's seconds are the saved video's (PV2).
            let time = vm.timeline
            if lead {
                let baseFinal = time.finalTime(fromEdited: base.start)
                let shift = MusicPlacement.leadTrim(
                    wanted: time.finalTime(fromEdited: max(0, base.start + delta)) - baseFinal,
                    baseStart: baseFinal, clipStart: base.clipStart, clipEnd: base.clipEnd)
                vm.overlayAudioStart = time.editedTime(fromFinal: baseFinal + shift)
                vm.overlayAudioClipStart = base.clipStart + shift
            } else {
                let wanted = base.clipEnd + time.finalTime(fromEdited: max(0, base.end + delta))
                    - time.finalTime(fromEdited: base.end)
                vm.overlayAudioClipEnd = min(max(wanted, base.clipStart + 0.5), max(vm.overlayAudioDuration, 0.5))
            }
        }
        a.addMusic = { vm.addAudioPanel() }
        a.setVoices = { voices.settings = $0 }
        a.setVoicesOpen = { voices.setLanesOpen($0) }
        a.announce = { text in
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        return a
    }

    // MARK: thumbnails

    private var mainWidth: CGFloat {
        let time = max(laneWidth - 200, 100)
        let zoomed = time * CGFloat(vm.timelineZoom)
        return vm.timelineDuration > 0 ? zoomed * CGFloat(vm.duration / vm.timelineDuration) : zoomed
    }

    private var thumbCount: Int {
        TimelineClipMap.tileCount(width: Double(mainWidth), tileWidth: Double(tileHeight * 16 / 9))
    }

    private func clipThumbCount(for clip: MergeClip) -> Int {
        let time = max(laneWidth - 200, 100) * CGFloat(vm.timelineZoom)
        let clipWidth = vm.timelineDuration > 0 ? time * CGFloat(clip.duration / vm.timelineDuration) : time
        return TimelineClipMap.tileCount(width: Double(clipWidth), tileWidth: Double(tileHeight * 16 / 9))
    }

    private var clipThumbKey: String {
        vm.mergeClips.map { "\($0.id)|\($0.url.path)|\(clipThumbCount(for: $0))" }.joined(separator: ";")
    }

    private var thumbKey: String { "\(vm.sourceURL?.path ?? "")|\(thumbCount)" }
}

private struct LaneWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 800
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Frame thumbnails for the main bar, generated off the main thread and
/// cached per file and tile count.
@MainActor
final class TimelineThumbnails: ObservableObject {
    @Published private(set) var images: [Int: CGImage] = [:]
    /// The tile count `images` was generated for (0 = none yet).
    @Published private(set) var count = 0

    private static var cache: [String: [Int: CGImage]] = [:]
    private var loadedKey = ""

    func prepare(url: URL?, duration: Double, count wanted: Int) async {
        guard let url, duration > 0 else {
            images = [:]
            count = 0
            return
        }
        let key = "\(url.path)|\(wanted)"
        guard key != loadedKey else { return }
        if let cached = Self.cache[key] {
            loadedKey = key
            images = cached
            count = wanted
            return
        }
        // Wait out a burst of changes (window drags, zoom steps).
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled { return }

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 180)
        let slack = CMTime(seconds: max(0.05, duration / Double(wanted) / 2), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = slack
        generator.requestedTimeToleranceAfter = slack

        var times: [CMTime] = []
        var indexByValue: [Int64: Int] = [:]
        for index in 0..<wanted {
            let time = CMTime(seconds: duration * (Double(index) + 0.5) / Double(wanted), preferredTimescale: 600)
            times.append(time)
            indexByValue[time.value] = index
        }

        var result: [Int: CGImage] = [:]
        var firstBatch = true
        for await item in generator.images(for: times) {
            if Task.isCancelled { generator.cancelAllCGImageGeneration(); return }
            if case .success(let requested, let image, _) = item, let index = indexByValue[requested.value] {
                result[index] = image
                // Swap in the new set as soon as a few tiles exist.
                if firstBatch, result.count >= 3 {
                    firstBatch = false
                    images = result
                    count = wanted
                } else if !firstBatch, result.count % 4 == 0 {
                    images = result
                }
            }
        }
        if Task.isCancelled { return }
        images = result
        count = wanted
        loadedKey = key
        if Self.cache.count > 6 { Self.cache.removeAll() }
        Self.cache[key] = result
    }
}


/// Filmstrips for the joined clips: one per clip, each from that clip's own
/// file, generated off the main thread, cached per URL plus tile count, and
/// cancelled when the clip leaves the list.
@MainActor
final class MergeClipThumbnails: ObservableObject {
    struct Strip {
        var images: [Int: CGImage] = [:]
        var count = 0
    }

    @Published private(set) var strips: [UUID: Strip] = [:]

    private static var cache: [String: [Int: CGImage]] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var keys: [UUID: String] = [:]

    func sync(clips: [(id: UUID, url: URL, duration: Double, count: Int)]) {
        let live = Set(clips.map(\.id))
        for id in tasks.keys where !live.contains(id) {
            tasks[id]?.cancel()
            tasks[id] = nil
        }
        for id in strips.keys where !live.contains(id) {
            strips[id] = nil
            keys[id] = nil
        }
        for clip in clips {
            let key = "\(clip.url.path)|\(clip.count)"
            guard keys[clip.id] != key else { continue }
            keys[clip.id] = key
            tasks[clip.id]?.cancel()
            if let cached = Self.cache[key] {
                strips[clip.id] = Strip(images: cached, count: clip.count)
                continue
            }
            // Keep the previous tiles on screen while a resize regenerates.
            tasks[clip.id] = Task { [weak self] in
                await self?.generate(id: clip.id, url: clip.url, duration: clip.duration,
                                     wanted: clip.count, key: key)
            }
        }
    }

    private func generate(id: UUID, url: URL, duration: Double, wanted: Int, key: String) async {
        try? await Task.sleep(nanoseconds: 150_000_000)
        if Task.isCancelled { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 180)
        let slack = CMTime(seconds: max(0.05, duration / Double(wanted) / 2), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = slack
        generator.requestedTimeToleranceAfter = slack

        var times: [CMTime] = []
        var indexByValue: [Int64: Int] = [:]
        for (index, seconds) in TimelineClipMap.sampleTimes(duration: duration, count: wanted).enumerated() {
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            times.append(time)
            indexByValue[time.value] = index
        }

        var result: [Int: CGImage] = [:]
        var firstBatch = true
        for await item in generator.images(for: times) {
            if Task.isCancelled { generator.cancelAllCGImageGeneration(); return }
            if case .success(let requested, let image, _) = item, let index = indexByValue[requested.value] {
                result[index] = image
                if firstBatch, result.count >= 3 {
                    firstBatch = false
                    strips[id] = Strip(images: result, count: wanted)
                } else if !firstBatch, result.count % 4 == 0 {
                    strips[id] = Strip(images: result, count: wanted)
                }
            }
        }
        if Task.isCancelled { return }
        strips[id] = Strip(images: result, count: wanted)
        if Self.cache.count > 12 { Self.cache.removeAll() }
        Self.cache[key] = result
    }
}
