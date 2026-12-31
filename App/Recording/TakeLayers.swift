//
//  TakeLayers.swift
//  Greenroom
//
//  A take's layers (docs/specs/recording-layers.md): the screen as a plate, the camera with the person
//  in its alpha, and the layout timeline, all lined up with the MP4.
//
//  A meeting take also saves each other person and the screen someone else shares (studio-recording R148):
//  `MeetingTakeLayers`, made here at the first tick of a meeting.
//
//  Two serial queues, one per layer, and never the render queue or the recorder's writer queue. The
//  recorder calls `offer` from its own queue for every composed tick; `offer` only decides (drop, repeat
//  or encode, `LayerFrameGate`) and hands the work to a layer queue, with at most two pictures waiting on
//  each (R10.3). A layer that is behind drops the picture and counts it.
//
//  Alignment (R7): a layer file starts at the MP4's first frame time and ticks before it are dropped, so a
//  frame has the same timestamp in every file. The caller maps each tick through the take's pauses and
//  passes the result; a tick inside a pause arrives as nil and is dropped.
//
//  A layer that fails stops alone (R10.1); the other layer, the MP4, the audio, voices and chat go on.
//

import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

final class TakeLayers {

    struct LayerStats {
        var frames = 0
        var repeated = 0
        var dropped = 0
        var failure: String?
        /// Stopped on purpose part way (low disk): the file was finished and is good up to `seconds`.
        var cutShort = false
        /// How far into the take the file goes.
        var seconds = 0.0
        /// Seconds from `offer` to the picture being appended, for the cost line and the harness.
        var latencies: [Double] = []
        /// How many of the oldest latencies were let go (the list is trimmed so a long take stays small).
        var latencyBase = 0
        var latencyCount: Int { latencyBase + latencies.count }
        mutating func add(latency: Double) {
            latencies.append(latency)
            if latencies.count > TakeLayers.maxLatencies { latencies.removeFirst(TakeLayers.maxLatencies / 2); latencyBase += TakeLayers.maxLatencies / 2 }
        }
        var inFlight = 0
        var haveLast = false
    }

    struct Summary {
        var screen: LayerStats
        var camera: LayerStats
        /// Nil when the take never had a second camera picture.
        var camera2: LayerStats?
        /// R148: a meeting take's other people and the screen someone else shared.
        var people: [PersonLayerTrack] = []
        var share: LayerTrackInfo?
        var format: LayerCameraFormat?
        /// False when nothing was written and the folder was removed.
        var kept: Bool
        /// Bytes of layer files at the end (R64.4's cost line).
        var bytes: Int64 = 0
    }

    private struct ScreenKey: Equatable { var seq: UInt64; var marks: ObjectIdentifier? }

    let folder: URL
    private let takeName: String
    private let canvas: CGSize
    private let frameRate: Int
    private let freeBytes: () -> Int64?
    private let log: (String) -> Void
    private let screenQueue = DispatchQueue(label: "greenroom.layers.screen", qos: .userInitiated)
    private let camera1: CameraLayerWriter
    private let camera2: CameraLayerWriter
    /// R148: made at the first tick of a meeting; under `lock`.
    private var meeting: MeetingTakeLayers?
    private let mp4Drops: () -> Int

    // Under `lock`.
    private let lock = NSLock()
    private var firstFrame: CMTime?
    private var timeline = LayerTimeline()
    private var stopped = false
    private var screenStats = LayerStats()
    private var screenLastKey: ScreenKey?
    private var diskCheck = SteadyInterval()
    private var lowDiskLogged = false
    private var observePending = 0
    private var told = false
    private let notify: (String) -> Void
    private static let maxObservePending = 120
    fileprivate static let maxLatencies = 100_000

    // Screen queue only.
    private var screenPool: StageBufferPool?
    private var screenFileSize: CGSize?
    private let screenSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private lazy var screenContext: CIContext = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: screenSpace,
                                                                  .outputColorSpace: screenSpace])
    private var screenEncoder: StageEncoder?
    private var lastPlate: CVPixelBuffer?
    /// Encoders finished before the take's end (screen queue only).
    private var screenCloses: [Task<Bool, Never>] = []

    /// `notify` is called once, when a layer stops before the take does.
    init(folder: URL, takeName: String, canvas: CGSize, frameRate: Int,
         freeBytes: @escaping () -> Int64?, log: @escaping (String) -> Void,
         notify: @escaping (String) -> Void = { _ in },
         mp4Drops: @escaping () -> Int = { 0 }) {
        self.notify = notify
        self.mp4Drops = mp4Drops
        self.folder = folder
        self.takeName = takeName
        self.canvas = canvas
        self.frameRate = frameRate
        self.freeBytes = freeBytes
        self.log = log
        camera1 = CameraLayerWriter(label: "camera", folder: folder, canvas: canvas, frameRate: frameRate, startsBlank: true,
                                    alphaName: LayerStore.cameraAlphaName, plainName: LayerStore.cameraName,
                                    maskName: LayerStore.maskName, log: log)
        camera2 = CameraLayerWriter(label: "camera 2", folder: folder, canvas: canvas, frameRate: frameRate, startsBlank: false,
                                    alphaName: LayerStore.camera2AlphaName, plainName: LayerStore.camera2Name,
                                    maskName: LayerStore.mask2Name, log: log)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Crash safety (crash-safe-recording R3): the live file opens with what `layers.json` needs besides the events.
        LayerStore.appendLine(LayerStore.headerEvent(canvas: LayerSize(canvas), frameRate: frameRate),
                              to: folder.appendingPathComponent(LayerStore.liveName))
        // Chosen at the start of the take: the probe takes a third of a second, so it runs now, on the camera
        // layer's queue, and the first camera picture finds the answer ready (the result is cached for both cameras).
        camera1.onFailure = { [weak self] in self?.tell(LayerRules.failedNotice) }
        camera2.onFailure = { [weak self] in self?.tell(LayerRules.failedNotice) }
        camera1.warmUp()
    }

    private func tell(_ message: String) {
        lock.lock(); let first = !told; told = true; lock.unlock()
        if first { notify(message) }
    }

    // MARK: From the recorder

    /// The MP4's first frame, on the take's paused-adjusted clock. Layer files start here.
    func setFirstFrame(_ time: CMTime) {
        lock.lock()
        let isFirst = firstFrame == nil
        if isFirst { firstFrame = time }
        lock.unlock()
        if isFirst {
            LayerStore.appendLine(LayerStore.firstFrameEvent(seconds: time.seconds),
                                  to: folder.appendingPathComponent(LayerStore.liveName))
        }
    }

    /// A moment from the coordinator, at `t` seconds into the take (R8.3).
    func note(_ type: String, fields: [String: LayerValue], at t: Double) {
        lock.lock()
        let event = timeline.add(type: type, fields: fields, at: t)
        lock.unlock()
        LayerStore.appendLine(event, to: folder.appendingPathComponent(LayerStore.liveName))
    }

    /// The recorder had to drop a tick before it reached the layers (its own queue was behind).
    func noteHandOffDrop() {
        lock.lock(); screenStats.dropped += 1; lock.unlock()
        camera1.noteDrop(); camera2.noteDrop()
        meetingLayers?.noteHandOffDrop()
    }

    private var meetingLayers: MeetingTakeLayers? { lock.lock(); defer { lock.unlock() }; return meeting }

    /// R148: the other people and the share. Nothing outside a meeting.
    private func offerMeeting(_ pictures: MeetingLayerPictures?, mapped: CMTime?, first: CMTime?) {
        var writers = meetingLayers
        if writers == nil, pictures != nil {
            let made = MeetingTakeLayers(folder: folder, frameRate: frameRate, mp4Drops: mp4Drops,
                                         note: { [weak self] type, fields, t in self?.note(type, fields: fields, at: t) },
                                         log: log)
            made.onFailure = { [weak self] in self?.tell(LayerRules.failedNotice) }
            made.onShed = { [weak self] in self?.notify(LayerRules.peopleShedNotice) }
            lock.lock()
            meeting = made
            let lowDisk = lowDiskLogged
            lock.unlock()
            if lowDisk { made.stopShort(reason: "under 2 GB of disk is left") }
            writers = made
        }
        writers?.offer(pictures, mapped: mapped, first: first)
    }

    /// One composed tick. Any queue; cheap. `mapped` is the tick's time moved back by the pauses, nil inside a pause.
    func offer(_ f: StageLayerFrame, mapped: CMTime?) {
        lock.lock()
        if stopped { lock.unlock(); return }
        let first = firstFrame
        let checkDisk = diskCheck.due(after: LayerRules.diskCheckSeconds)
        lock.unlock()
        if checkDisk, LayerRules.isLowDisk(freeBytes: freeBytes()) { stopForLowDisk() }

        let sKey = ScreenKey(seq: f.screenSeq, marks: f.marks.map(ObjectIdentifier.init))
        // R64.1: Camera 1 raw with the person finding's mask (else the look's); Camera 2 the same from the program.
        let mask1 = f.personMask ?? f.mask
        camera1.offer(.init(camera: f.camera?.forEditorRawLayer(), stamp: f.cameraPTS, identity: nil, mask: mask1,
                            showsCamera: f.scene.showsCamera, alphaMode: f.personMask != nil ? "cutout" : f.scene.alpha),
                      mapped: mapped, first: first)
        camera2.offer(.init(camera: f.camera2, stamp: nil, identity: f.camera2.map { ObjectIdentifier($0) }, mask: f.camera2Mask,
                            showsCamera: f.camera2 != nil, alphaMode: f.camera2Mask != nil ? "cutout" : "none"),
                      mapped: mapped, first: first)
        offerMeeting(f.meeting, mapped: mapped, first: first)

        lock.lock()
        let screenOn = screenStats.failure == nil
        let sDecision: LayerFrameGate.Decision? = screenOn
            ? LayerFrameGate.decide(mapped: mapped?.seconds, first: first?.seconds, inFlight: screenStats.inFlight,
                                    unchanged: sKey == screenLastKey, haveLast: screenStats.haveLast) : nil
        if sDecision == .drop(.busy) { screenStats.dropped += 1 }
        let sWork = sDecision == .encode || sDecision == .reuse
        if sWork { screenStats.inFlight += 1 }
        // The timeline watches every tick that is inside the take, even one the plate had no room for.
        var observeAt: Double?
        if let mapped, let first, mapped >= first, observePending < Self.maxObservePending {
            observeAt = LayerTimeline.time(mapped: mapped, first: first)
            observePending += 1
        }
        lock.unlock()

        let enqueued = ProcessInfo.processInfo.systemUptime
        if observeAt != nil || sWork {
            let scene = f.scene
            let frame: StageLayerFrame? = sWork ? f : nil
            screenQueue.async { [self] in
                if let t = observeAt { observe(scene, at: t) }
                if let frame, let mapped { runScreen(frame, mapped: mapped, key: sKey, reuse: sDecision == .reuse, enqueued: enqueued) }
            }
        }
    }

    /// The background pictures already copied into the take. Screen queue.
    private var looksKept: Set<String> = []

    // MARK: The timeline (screen queue)

    private func observe(_ scene: LayerScene, at t: Double) {
        if scene.background == CameraBackground.image.rawValue, looksKept.insert(scene.backgroundImage).inserted {
            TakeLookCopy.keep(scene.backgroundImage, from: CameraBackgroundLibrary.url(for: scene.backgroundImage), in: folder)
        }
        // The screen file is at the screen's own shape, so where the screen sits in it is the file's fit, not the 16:9 plate.
        var scene = scene
        if let source = scene.screenSourceSize {
            let size = screenFileSize ?? TakeLayerRules.screenFileSize(source: CGSize(width: source.width, height: source.height))
            let r = TakeLayerRules.fit(source: CGSize(width: source.width, height: source.height), into: size)
            scene.plateRect = LayerRect(r)
        }
        lock.lock()
        observePending -= 1
        let event = timeline.observe(scene, at: t)
        lock.unlock()
        if let event { LayerStore.appendLine(event, to: folder.appendingPathComponent(LayerStore.liveName)) }
    }

    // MARK: The screen layer (screen queue)

    private func runScreen(_ f: StageLayerFrame, mapped: CMTime, key: ScreenKey, reuse: Bool, enqueued: Double) {
        defer { lock.lock(); screenStats.inFlight -= 1; lock.unlock() }
        lock.lock(); let failed = screenStats.failure != nil; let first = firstFrame; lock.unlock()
        guard !failed, let first else { return }
        if screenEncoder == nil {
            // R64.1: the screen at its own shape, fixed at its first picture (a take with nothing shared yet waits).
            guard let image = f.screen else { return }
            let source = image.extent.size
            let size = TakeLayerRules.screenFileSize(source: source)
            guard let pool = StageBufferPool(size: size, minimumBuffers: 4) else {
                failScreen("the screen file could not be set up"); return
            }
            screenPool = pool; screenFileSize = size
            do {
                let encoder = try StageEncoder(output: .file(folder.appendingPathComponent(LayerStore.screenName)),
                                               size: size, frameRate: frameRate, withAudio: false,
                                               layer: LayerEncoderRules.screen)
                encoder.start(at: first)
                screenEncoder = encoder
            } catch { failScreen(error.localizedDescription); return }
        }
        guard let encoder = screenEncoder, let pool = screenPool, let size = screenFileSize else { return }

        var buffer: CVPixelBuffer
        var repeating = false
        if reuse, let last = lastPlate {
            buffer = last; repeating = true
        } else {
            guard let made = pool.make() else { lock.lock(); screenStats.dropped += 1; lock.unlock(); return }
            renderScreen(f, size: size, into: made)
            buffer = made
            lastPlate = made
            lock.lock(); screenLastKey = key; screenStats.haveLast = true; lock.unlock()
        }
        guard encoder.isReady, encoder.appendVideo(buffer, at: mapped) else {
            lock.lock(); screenStats.dropped += 1; lock.unlock()
            if let why = encoder.failure { failScreen(why); closeScreen() }
            return
        }
        let took = ProcessInfo.processInfo.systemUptime - enqueued
        lock.lock()
        screenStats.frames += 1
        screenStats.seconds = max(screenStats.seconds, (mapped - first).seconds + 1 / Double(max(frameRate, 1)))
        if repeating { screenStats.repeated += 1 }
        screenStats.add(latency: took)
        lock.unlock()
        if let why = encoder.failure { failScreen(why); closeScreen() }
    }

    /// The screen (and its marks) at its own shape, in the whole file; a picture of another shape (a window that was
    /// resized) is fitted and centred on the ink backdrop. No camera, no panel shape.
    private func renderScreen(_ f: StageLayerFrame, size: CGSize, into buffer: CVPixelBuffer) {
        let bounds = CGRect(origin: .zero, size: size)
        var out = CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue))
            .cropped(to: bounds)
        if let screen = f.screen {
            func place(_ image: CIImage, in rect: CGRect) -> CIImage {
                let e = image.extent
                guard e.width > 0, e.height > 0 else { return image }
                return image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                    .transformed(by: CGAffineTransform(scaleX: rect.width / e.width, y: rect.height / e.height))
                    .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
            }
            let rect = TakeLayerRules.fit(source: screen.extent.size, into: size)
            out = place(screen, in: rect).composited(over: out)
            if let marks = f.marks { out = place(marks, in: rect).composited(over: out) }
        }
        screenContext.render(out, to: buffer, bounds: bounds, colorSpace: screenSpace)
    }

    private func failScreen(_ reason: String) {
        lock.lock()
        guard screenStats.failure == nil else { lock.unlock(); return }
        screenStats.failure = reason
        lock.unlock()
        log(LayerRules.failureSentence(layer: "screen", reason: reason))
        tell(LayerRules.failedNotice)
    }

    /// On the screen queue: ends the screen file properly (never cancelled: what is in it is kept).
    private func closeScreen() {
        guard let encoder = screenEncoder else { return }
        screenEncoder = nil
        screenCloses.append(Task { await encoder.finish(timeout: StageEncoder.sideTimeout) })
    }

    // MARK: Disk (R10.2)

    func stopForLowDisk() {
        lock.lock()
        guard !lowDiskLogged else { lock.unlock(); return }
        lowDiskLogged = true
        if screenStats.failure == nil { screenStats.failure = "under 2 GB of disk is left"; screenStats.cutShort = true }
        lock.unlock()
        log(LayerRules.lowDiskSentence)
        tell(LayerRules.lowDiskNotice)
        screenQueue.async { [self] in closeScreen() }
        camera1.stopShort(reason: "under 2 GB of disk is left"); camera2.stopShort(reason: "under 2 GB of disk is left")
        meetingLayers?.stopShort(reason: "under 2 GB of disk is left")
    }

    // MARK: Numbers for the cost line and the harness

    func stats() -> (screen: LayerStats, camera: LayerStats) {
        lock.lock(); defer { lock.unlock() }
        return (screenStats, camera1.stats)
    }

    func camera2Stats() -> LayerStats { camera2.stats }

    /// R148: the people files and the share's, one set of numbers each. Empty outside a meeting.
    func meetingStats() -> [LayerStats] { meetingLayers?.stats ?? [] }

    /// Bytes on disk so far in the layers folder.
    var bytesOnDisk: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    // MARK: The end

    /// Finishes both files (with `StageEncoder.finishTimeout`, like the MP4), writes `layers.json`, and removes the
    /// folder when nothing was written (R3.3, R10.4).
    func finish() async -> Summary {
        lock.lock(); stopped = true; lock.unlock()
        // Each file has its own limit and all close beside each other: one that does not answer is given up alone.
        // R148: the people and the share end at the take's own end, beside the others.
        async let meetingResult = meetingLayers?.finish()
        async let screenDone: Void = finishScreen()
        async let one: Void = camera1.finishFiles()
        async let two_: Void = camera2.finishFiles()
        _ = await (screenDone, one, two_)
        let others = await meetingResult

        lock.lock()
        let screen = screenStats
        let first = firstFrame
        let events = timeline.events
        lock.unlock()
        let camera = camera1.stats
        let two: LayerStats? = camera2.stats.frames > 0 || camera2.stats.failure != nil ? camera2.stats : nil

        let wrote = screen.frames + camera.frames + (two?.frames ?? 0) + (others?.frames ?? 0)
        // A take whose layers all failed still says so in `layers.json` (R64.4); only an empty, unfailed one goes.
        let anyFailure = screen.failure != nil || camera.failure != nil || two?.failure != nil
            || others?.failed == true   // short ones have a reason too
        guard wrote > 0 || anyFailure else {
            try? FileManager.default.removeItem(at: folder)
            return Summary(screen: screen, camera: camera, camera2: two, format: camera1.chosenFormat, kept: false)
        }
        let size = LayerSize(canvas)
        var doc = LayerDocument(take: takeName, canvas: size, frameRate: frameRate, firstFramePTS: first?.seconds ?? 0)
        doc.tracks.screen = LayerTrackInfo(
            file: LayerStore.screenName, codec: LayerEncoderRules.screen.codec.rawValue,
            size: screenFileSize.map(LayerSize.init) ?? size,
            frames: screen.frames, repeated: screen.repeated, dropped: screen.dropped,
            status: screen.status, reason: screen.failure,
            startOffset: 0, seconds: screen.seconds)
        doc.tracks.camera = camera1.track(fallbackSize: size)
        if two != nil { doc.tracks.camera2 = camera2.track(fallbackSize: size) }
        if let others, !others.people.isEmpty { doc.tracks.people = others.people }
        doc.tracks.share = others?.share
        doc.events = events
        if !LayerStore.writeFinal(doc, in: folder) { log("The layers' layout file could not be saved; the picture files are kept.") }
        if screen.frames == 0 { try? FileManager.default.removeItem(at: folder.appendingPathComponent(LayerStore.screenName)) }
        camera1.removeFilesIfEmpty(); camera2.removeFilesIfEmpty()
        return Summary(screen: screen, camera: camera, camera2: two, people: others?.people ?? [], share: others?.share,
                       format: camera1.chosenFormat, kept: true, bytes: bytesOnDisk)
    }

    private func finishScreen() async {
        let done = await StageEncoder.within(StageEncoder.sideTimeout + 1) { [self] in
            let (encoder, early) = await withCheckedContinuation { c in
                screenQueue.async { [self] in c.resume(returning: (screenEncoder, screenCloses)) }
            }
            for close in early { _ = await close.value }
            guard let encoder else { return }
            _ = await encoder.finish(timeout: StageEncoder.sideTimeout)
            if let why = encoder.failure { failScreen(why) }
        }
        if !done { failScreen(StageEncoder.notClosed) }
    }

    /// Stops everything and deletes the folder (a take that saved nothing).
    func discard() {
        lock.lock(); stopped = true; lock.unlock()
        screenQueue.async { [self] in screenEncoder?.cancel(label: "screen layer", log: log); screenEncoder = nil }
        camera1.discard(); camera2.discard()
        meetingLayers?.discard()
        try? FileManager.default.removeItem(at: folder)
    }

    private func drain(_ queue: DispatchQueue) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in queue.async { c.resume() } }
    }
}


extension TakeLayers.LayerStats {
    /// The layer's word in `layers.json`.
    var status: String {
        if cutShort, frames > 0 { return "short" }
        return failure != nil ? "failed" : (frames > 0 ? "ok" : "off")
    }
}

// MARK: One camera's layer (R64.1)

/// A camera layer: Camera 1 and Camera 2 are one of these each, with a queue of their own, so neither waits for the
/// other, the screen layer, the render queue or the MP4. Raw pictures with the person mask in the alpha (or in a
/// second plain movie when a hardware alpha session is not available, R5.2).
final class CameraLayerWriter {

    struct Input {
        var camera: CVPixelBuffer?
        /// The capture time (Camera 1) or the buffer's identity (Camera 2): the same one again is the same picture.
        var stamp: CMTime?
        var identity: ObjectIdentifier?
        var mask: CVPixelBuffer?
        var showsCamera: Bool
        var alphaMode: String
        var hasStamp: Bool { stamp != nil || identity != nil }
    }
    private struct Key: Equatable { var stamp: CMTime?; var identity: ObjectIdentifier?; var alpha: LayerFrameGate.CameraAlpha }

    private let label: String
    private let folder: URL
    private let canvas: CGSize
    private let frameRate: Int
    private let startsBlank: Bool
    private let alphaName: String, plainName: String, maskName: String
    private let log: (String) -> Void
    private let queue: DispatchQueue

    // Under `lock`.
    private let lock = NSLock()
    private var _stats = TakeLayers.LayerStats()
    private var lastKey: Key?
    private var started = false
    private var _size: CGSize?
    private var _format: LayerCameraFormat?
    private var fileName = ""

    // Queue only.
    private var encoder: StageEncoder?
    private var maskEncoder: StageEncoder?
    private var pool: StageBufferPool?
    private var maskPool: StageBufferPool?
    private var blank: CVPixelBuffer?
    private var blankMask: CVPixelBuffer?
    private var lastCamera: CVPixelBuffer?
    private var lastMaskPicture: CVPixelBuffer?
    private var scratch = LayerCameraPixels.Scratch()
    private var closes: [Task<Bool, Never>] = []
    /// The writer failed (not the disk rule): said once by the owner.
    var onFailure: () -> Void = {}

    init(label: String, folder: URL, canvas: CGSize, frameRate: Int, startsBlank: Bool,
         alphaName: String, plainName: String, maskName: String, log: @escaping (String) -> Void) {
        self.label = label; self.folder = folder; self.canvas = canvas; self.frameRate = frameRate
        self.startsBlank = startsBlank; self.alphaName = alphaName; self.plainName = plainName; self.maskName = maskName
        self.log = log
        queue = DispatchQueue(label: "greenroom.layers.\(label.replacingOccurrences(of: " ", with: ""))", qos: .userInitiated)
    }

    var stats: TakeLayers.LayerStats { lock.lock(); defer { lock.unlock() }; return _stats }
    var chosenFormat: LayerCameraFormat? { lock.lock(); defer { lock.unlock() }; return _format }
    var encoders: [StageEncoder] { [encoder, maskEncoder].compactMap { $0 } }

    /// The alpha probe takes a third of a second; the first picture should find its answer ready.
    func warmUp() { queue.async { _ = LayerAlphaProbe.result() } }

    func noteDrop() { lock.lock(); _stats.dropped += 1; lock.unlock() }

    /// The take's end: the queue, any file finished early, then the files still open. All within one limit; a
    /// camera that does not answer is a failed layer and what is on disk is kept.
    func finishFiles() async {
        let done = await StageEncoder.within(StageEncoder.sideTimeout + 1) { [self] in
            let (open, early) = await withCheckedContinuation { c in queue.async { [self] in c.resume(returning: (encoders, closes)) } }
            for close in early { _ = await close.value }
            await withTaskGroup(of: Void.self) { group in
                for e in open { group.addTask { _ = await e.finish(timeout: StageEncoder.sideTimeout) } }
            }
            for e in open { if let why = e.failure { fail(why, closes: false) } }
        }
        if !done { fail(StageEncoder.notClosed, closes: false) }
    }

    /// Throws this layer away (a take that saved nothing).
    func discard() {
        queue.async { [self] in
            encoder?.cancel(label: "\(label) layer", log: log); encoder = nil
            maskEncoder?.cancel(label: "\(label) mask layer", log: log); maskEncoder = nil
        }
    }

    /// Stops this layer part way (low disk) and finishes its files: the other layers and the MP4 carry on.
    func stopShort(reason: String) {
        lock.lock()
        if _stats.failure == nil { _stats.failure = reason; _stats.cutShort = true }
        lock.unlock()
        queue.async { [self] in close() }
    }

    /// On the queue: ends both files properly. `cancelWriting` on a writing file would delete it, so both halves of a
    /// camera and mask pair are finished.
    private func close() {
        for e in encoders { closes.append(Task { await e.finish(timeout: StageEncoder.sideTimeout) }) }
        encoder = nil; maskEncoder = nil
    }

    /// The file's entry in `layers.json`.
    func track(fallbackSize: LayerSize) -> LayerTrackInfo {
        lock.lock(); defer { lock.unlock() }
        let split = _format == .splitMovies
        return LayerTrackInfo(
            file: fileName.isEmpty ? alphaName : fileName,
            codec: (split ? LayerEncoderRules.cameraPlain : LayerEncoderRules.camera).codec.rawValue,
            alpha: !split, size: _size.map(LayerSize.init) ?? fallbackSize,
            frames: _stats.frames, repeated: _stats.repeated, dropped: _stats.dropped,
            status: _stats.status, reason: _stats.failure,
            maskFile: split ? maskName : nil, startOffset: 0, seconds: _stats.seconds)
    }

    func removeFilesIfEmpty() {
        guard stats.frames == 0 else { return }
        for name in [alphaName, plainName, maskName] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }

    // MARK: From the tick (any queue; cheap)

    func offer(_ input: Input, mapped: CMTime?, first: CMTime?) {
        lock.lock()
        if !startsBlank, !started, input.camera == nil { lock.unlock(); return }
        guard _stats.failure == nil else { lock.unlock(); return }
        let alpha = LayerFrameGate.cameraAlpha(showsCamera: input.showsCamera, hasPixels: input.camera != nil,
                                               alphaMode: input.alphaMode, hasMask: input.mask != nil)
        let key = Key(stamp: input.stamp, identity: input.identity, alpha: alpha)
        let unchanged = key == lastKey && (alpha == .transparent || input.hasStamp)
        let decision = LayerFrameGate.decide(mapped: mapped?.seconds, first: first?.seconds, inFlight: _stats.inFlight,
                                             unchanged: unchanged, haveLast: _stats.haveLast)
        if decision == .drop(.busy) { _stats.dropped += 1 }
        guard decision == .encode || decision == .reuse, let mapped, let first else { lock.unlock(); return }
        _stats.inFlight += 1
        lock.unlock()
        let enqueued = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            run(input, mapped: mapped, first: first, key: key, alpha: alpha, reuse: decision == .reuse, enqueued: enqueued)
        }
    }

    // MARK: On the queue

    private func run(_ input: Input, mapped: CMTime, first: CMTime, key: Key, alpha: LayerFrameGate.CameraAlpha,
                     reuse: Bool, enqueued: Double) {
        defer { lock.lock(); _stats.inFlight -= 1; lock.unlock() }
        lock.lock(); let failed = _stats.failure != nil; lock.unlock()
        guard !failed else { return }
        if encoder == nil {
            // Size is fixed at the first camera picture; Camera 1 with none yet uses the canvas size.
            let size = input.camera.map { CGSize(width: CVPixelBufferGetWidth($0), height: CVPixelBufferGetHeight($0)) } ?? canvas
            guard setUp(size: size, first: first) else { return }
        }
        guard let encoder, let pool, let size = lockedSize() else { return }
        let split = lockedFormat() == .splitMovies

        var picture: CVPixelBuffer?
        var maskPicture: CVPixelBuffer?
        var repeating = false
        if reuse, let last = lastCamera, !split || lastMaskPicture != nil {
            picture = last; maskPicture = lastMaskPicture; repeating = true
        } else {
            switch alpha {
            case .transparent:
                if blank == nil, let b = pool.make() { LayerCameraPixels.clear(b); blank = b }
                picture = blank
                if split {
                    if blankMask == nil, let b = maskPool?.make() {
                        LayerCameraPixels.fillMaskPicture(b, sourceSize: (Int(size.width), Int(size.height)), mask: nil,
                                                          opaque: false, scratch: &scratch)
                        blankMask = b
                    }
                    maskPicture = blankMask
                }
            case .opaque, .mask:
                guard let raw = input.camera, let made = pool.make() else { picture = nil; break }
                LayerCameraPixels.fill(made, from: raw, mask: alpha == .mask ? input.mask : nil, scratch: &scratch)
                picture = made
                if split, let m = maskPool?.make() {
                    LayerCameraPixels.fillMaskPicture(m, sourceSize: (CVPixelBufferGetWidth(raw), CVPixelBufferGetHeight(raw)),
                                                      mask: alpha == .mask ? input.mask : nil, opaque: alpha == .opaque,
                                                      scratch: &scratch)
                    maskPicture = m
                }
            }
            if split, alpha != .transparent, maskPicture == nil { picture = nil }
            if let picture {
                lastCamera = picture; lastMaskPicture = maskPicture
                lock.lock(); lastKey = key; _stats.haveLast = true; lock.unlock()
            }
        }
        guard let picture, encoder.isReady else { lock.lock(); _stats.dropped += 1; lock.unlock(); return }
        var wrote = encoder.appendVideo(picture, at: mapped)
        if split, let maskEncoder, let maskPicture {
            wrote = maskEncoder.isReady && maskEncoder.appendVideo(maskPicture, at: mapped) && wrote
        }
        guard wrote else {
            lock.lock(); _stats.dropped += 1; lock.unlock()
            if let why = encoder.failure ?? maskEncoder?.failure { fail(why) }
            return
        }
        let took = ProcessInfo.processInfo.systemUptime - enqueued
        lock.lock()
        _stats.frames += 1
        _stats.seconds = max(_stats.seconds, (mapped - first).seconds + 1 / Double(max(frameRate, 1)))
        if repeating { _stats.repeated += 1 }
        _stats.add(latency: took)
        lock.unlock()
        if let why = encoder.failure ?? maskEncoder?.failure { fail(why) }
    }

    private func lockedSize() -> CGSize? { lock.lock(); defer { lock.unlock() }; return _size }
    private func lockedFormat() -> LayerCameraFormat? { lock.lock(); defer { lock.unlock() }; return _format }

    private func setUp(size: CGSize, first: CMTime) -> Bool {
        let chosen = LayerAlphaProbe.result().format
        guard let made = StageBufferPool(size: size, minimumBuffers: 4) else { fail("the \(label) layer could not be set up"); return false }
        do {
            switch chosen {
            case .alphaMovie:
                fileName = alphaName
                encoder = try StageEncoder(output: .file(folder.appendingPathComponent(alphaName)), size: size,
                                           frameRate: frameRate, withAudio: false, layer: LayerEncoderRules.camera)
            case .splitMovies:
                fileName = plainName
                encoder = try StageEncoder(output: .file(folder.appendingPathComponent(plainName)), size: size,
                                           frameRate: frameRate, withAudio: false, layer: LayerEncoderRules.cameraPlain)
                maskEncoder = try StageEncoder(output: .file(folder.appendingPathComponent(maskName)), size: size,
                                               frameRate: frameRate, withAudio: false, layer: LayerEncoderRules.mask)
                maskPool = StageBufferPool(size: size, minimumBuffers: 4)
            }
        } catch { fail(error.localizedDescription); return false }
        encoder?.start(at: first)
        maskEncoder?.start(at: first)
        pool = made
        lock.lock(); _size = size; _format = chosen; started = true; lock.unlock()
        return true
    }

    /// `closes`: false off the queue, when the files are already finished.
    private func fail(_ reason: String, closes: Bool = true) {
        lock.lock()
        guard _stats.failure == nil else { lock.unlock(); return }
        _stats.failure = reason
        lock.unlock()
        log(LayerRules.failureSentence(layer: label, reason: reason))
        onFailure()
        if closes { close() }
    }
}
