//
//  TakeLayers.swift
//  Greenroom
//
//  A take's layers (docs/specs/recording-layers.md): the screen as a plate, the camera with the person
//  in its alpha, and the layout timeline, all lined up with the MP4.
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
        /// Seconds from `offer` to the picture being appended, for the cost line and the harness.
        var latencies: [Double] = []
        /// How many of the oldest latencies were let go (the list is trimmed so a long take stays small).
        var latencyBase = 0
        var latencyCount: Int { latencyBase + latencies.count }
        fileprivate mutating func add(latency: Double) {
            latencies.append(latency)
            if latencies.count > TakeLayers.maxLatencies { latencies.removeFirst(TakeLayers.maxLatencies / 2); latencyBase += TakeLayers.maxLatencies / 2 }
        }
        fileprivate var inFlight = 0
        fileprivate var haveLast = false
    }

    struct Summary {
        var screen: LayerStats
        var camera: LayerStats
        var format: LayerCameraFormat?
        /// False when nothing was written and the folder was removed.
        var kept: Bool
    }

    private struct ScreenKey: Equatable { var seq: UInt64; var marks: ObjectIdentifier? }
    private struct CameraKey: Equatable { var pts: CMTime?; var alpha: LayerFrameGate.CameraAlpha }

    /// The plate's fixed scene: the screen whole, no camera, no panel shape, margin 0 (R4.1).
    private static let plateScene: StageScene = {
        var s = StageScene()
        s.layout.showsContent = true
        s.layout.showsCamera = false
        s.layout.mirrorsCamera = false
        s.contentIsWholeDisplay = true
        s.liveSlot = 0
        return s
    }()

    let folder: URL
    private let takeName: String
    private let canvas: CGSize
    private let frameRate: Int
    private let freeBytes: () -> Int64?
    private let log: (String) -> Void
    private let screenQueue = DispatchQueue(label: "greenroom.layers.screen", qos: .userInitiated)
    private let cameraQueue = DispatchQueue(label: "greenroom.layers.camera", qos: .userInitiated)

    // Under `lock`.
    private let lock = NSLock()
    private var firstFrame: CMTime?
    private var timeline = LayerTimeline()
    private var stopped = false
    private var screenStats = LayerStats()
    private var cameraStats = LayerStats()
    private var screenLastKey: ScreenKey?
    private var cameraLastKey: CameraKey?
    private var lastDiskCheck = Date.distantPast
    private var lowDiskLogged = false
    private var observePending = 0
    private static let maxObservePending = 120
    fileprivate static let maxLatencies = 100_000

    // Screen queue only.
    private var screenRenderer: StageRenderer?
    private var screenPool: StageBufferPool?
    private var screenEncoder: StageEncoder?
    private var lastPlate: CVPixelBuffer?

    // Camera queue only.
    private var cameraEncoder: StageEncoder?
    private var maskEncoder: StageEncoder?
    private var cameraPool: StageBufferPool?
    private var maskPool: StageBufferPool?
    private var cameraSize: CGSize?
    private var blank: CVPixelBuffer?
    private var blankMask: CVPixelBuffer?
    private var lastCamera: CVPixelBuffer?
    private var lastMaskPicture: CVPixelBuffer?
    private var scratch = LayerCameraPixels.Scratch()
    private var format: LayerCameraFormat?
    private var cameraFileName = LayerStore.cameraAlphaName

    init(folder: URL, takeName: String, canvas: CGSize, frameRate: Int,
         freeBytes: @escaping () -> Int64?, log: @escaping (String) -> Void) {
        self.folder = folder
        self.takeName = takeName
        self.canvas = canvas
        self.frameRate = frameRate
        self.freeBytes = freeBytes
        self.log = log
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Crash safety (crash-safe-recording R3): the live file opens with what `layers.json` needs besides the events.
        LayerStore.appendLine(LayerStore.headerEvent(canvas: LayerSize(canvas), frameRate: frameRate),
                              to: folder.appendingPathComponent(LayerStore.liveName))
        // Chosen at the start of the take: the probe takes a third of a second, so it runs now, on the camera
        // layer's queue, and the first camera picture finds the answer ready.
        cameraQueue.async { [self] in format = LayerAlphaProbe.result().format }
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
        lock.lock(); screenStats.dropped += 1; cameraStats.dropped += 1; lock.unlock()
    }

    /// One composed tick. Any queue; cheap. `mapped` is the tick's time moved back by the pauses, nil inside a pause.
    func offer(_ f: StageLayerFrame, mapped: CMTime?) {
        let now = Date()
        lock.lock()
        if stopped { lock.unlock(); return }
        let first = firstFrame
        let checkDisk = now.timeIntervalSince(lastDiskCheck) > LayerRules.diskCheckSeconds
        if checkDisk { lastDiskCheck = now }
        lock.unlock()
        if checkDisk, LayerRules.isLowDisk(freeBytes: freeBytes()) { stopForLowDisk() }

        let alpha = LayerFrameGate.cameraAlpha(showsCamera: f.scene.showsCamera, hasPixels: f.camera != nil,
                                               alphaMode: f.scene.alpha, hasMask: f.mask != nil)
        let sKey = ScreenKey(seq: f.screenSeq, marks: f.marks.map(ObjectIdentifier.init))
        let cKey = CameraKey(pts: f.cameraPTS, alpha: alpha)

        lock.lock()
        let screenOn = screenStats.failure == nil, cameraOn = cameraStats.failure == nil
        let sDecision: LayerFrameGate.Decision? = screenOn
            ? LayerFrameGate.decide(mapped: mapped?.seconds, first: first?.seconds, inFlight: screenStats.inFlight,
                                    unchanged: sKey == screenLastKey, haveLast: screenStats.haveLast) : nil
        let cameraUnchanged = cKey == cameraLastKey && (alpha == .transparent || f.cameraPTS != nil)
        let cDecision: LayerFrameGate.Decision? = cameraOn
            ? LayerFrameGate.decide(mapped: mapped?.seconds, first: first?.seconds, inFlight: cameraStats.inFlight,
                                    unchanged: cameraUnchanged, haveLast: cameraStats.haveLast) : nil
        if sDecision == .drop(.busy) { screenStats.dropped += 1 }
        if cDecision == .drop(.busy) { cameraStats.dropped += 1 }
        let sWork = sDecision == .encode || sDecision == .reuse
        let cWork = cDecision == .encode || cDecision == .reuse
        if sWork { screenStats.inFlight += 1 }
        if cWork { cameraStats.inFlight += 1 }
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
        if cWork, let mapped {
            cameraQueue.async { [self] in runCamera(f, mapped: mapped, key: cKey, alpha: alpha, reuse: cDecision == .reuse, enqueued: enqueued) }
        }
    }

    // MARK: The timeline (screen queue)

    private func observe(_ scene: LayerScene, at t: Double) {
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
            let renderer = screenRenderer ?? StageRenderer(canvas: canvas)
            guard let pool = screenPool ?? StageBufferPool(size: canvas, minimumBuffers: 4) else {
                failScreen("the plate could not be set up"); return
            }
            screenRenderer = renderer; screenPool = pool
            do {
                let encoder = try StageEncoder(output: .file(folder.appendingPathComponent(LayerStore.screenName)),
                                               size: canvas, frameRate: frameRate, withAudio: false,
                                               layer: LayerEncoderRules.screen)
                encoder.start(at: first)
                screenEncoder = encoder
            } catch { failScreen(error.localizedDescription); return }
        }
        guard let encoder = screenEncoder, let renderer = screenRenderer, let pool = screenPool else { return }

        var buffer: CVPixelBuffer
        var repeating = false
        if reuse, let last = lastPlate {
            buffer = last; repeating = true
        } else {
            guard let made = pool.make() else { lock.lock(); screenStats.dropped += 1; lock.unlock(); return }
            let image = renderer.compose(scene: Self.plateScene, screen: f.screen, marks: f.marks, cameras: [:])
            renderer.render(image, to: made)
            buffer = made
            lastPlate = made
            lock.lock(); screenLastKey = key; screenStats.haveLast = true; lock.unlock()
        }
        guard encoder.isReady, encoder.appendVideo(buffer, at: mapped) else {
            lock.lock(); screenStats.dropped += 1; lock.unlock()
            if let why = encoder.failure { failScreen(why) }
            return
        }
        let took = ProcessInfo.processInfo.systemUptime - enqueued
        lock.lock()
        screenStats.frames += 1
        if repeating { screenStats.repeated += 1 }
        screenStats.add(latency: took)
        lock.unlock()
        if let why = encoder.failure { failScreen(why) }
    }

    private func failScreen(_ reason: String) {
        lock.lock()
        guard screenStats.failure == nil else { lock.unlock(); return }
        screenStats.failure = reason
        lock.unlock()
        log(LayerRules.failureSentence(layer: "screen", reason: reason))
        screenEncoder?.cancel(label: "screen layer", log: log)
        screenEncoder = nil
    }

    // MARK: The camera layer (camera queue)

    private func runCamera(_ f: StageLayerFrame, mapped: CMTime, key: CameraKey, alpha: LayerFrameGate.CameraAlpha,
                           reuse: Bool, enqueued: Double) {
        defer { lock.lock(); cameraStats.inFlight -= 1; lock.unlock() }
        lock.lock(); let failed = cameraStats.failure != nil; let first = firstFrame; lock.unlock()
        guard !failed, let first else { return }
        if cameraEncoder == nil {
            // Size is fixed at the first camera picture; a take that starts with none uses the canvas size.
            let size = f.camera.map { CGSize(width: CVPixelBufferGetWidth($0), height: CVPixelBufferGetHeight($0)) } ?? canvas
            guard setUpCamera(size: size, first: first) else { return }
        }
        guard let encoder = cameraEncoder, let pool = cameraPool, let size = cameraSize else { return }
        let split = format == .splitMovies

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
                guard let raw = f.camera, let made = pool.make() else { picture = nil; break }
                LayerCameraPixels.fill(made, from: raw, mask: alpha == .mask ? f.mask : nil, scratch: &scratch)
                picture = made
                if split, let m = maskPool?.make() {
                    LayerCameraPixels.fillMaskPicture(m, sourceSize: (CVPixelBufferGetWidth(raw), CVPixelBufferGetHeight(raw)),
                                                      mask: alpha == .mask ? f.mask : nil, opaque: alpha == .opaque,
                                                      scratch: &scratch)
                    maskPicture = m
                }
            }
            if split, alpha != .transparent, maskPicture == nil { picture = nil }
            if let picture {
                lastCamera = picture; lastMaskPicture = maskPicture
                lock.lock(); cameraLastKey = key; cameraStats.haveLast = true; lock.unlock()
            }
        }
        guard let picture, encoder.isReady else { lock.lock(); cameraStats.dropped += 1; lock.unlock(); return }
        var wrote = encoder.appendVideo(picture, at: mapped)
        if split, let maskEncoder, let maskPicture {
            wrote = maskEncoder.isReady && maskEncoder.appendVideo(maskPicture, at: mapped) && wrote
        }
        guard wrote else {
            lock.lock(); cameraStats.dropped += 1; lock.unlock()
            if let why = encoder.failure ?? maskEncoder?.failure { failCamera(why) }
            return
        }
        let took = ProcessInfo.processInfo.systemUptime - enqueued
        lock.lock()
        cameraStats.frames += 1
        if repeating { cameraStats.repeated += 1 }
        cameraStats.add(latency: took)
        lock.unlock()
        if let why = encoder.failure ?? maskEncoder?.failure { failCamera(why) }
    }

    private func setUpCamera(size: CGSize, first: CMTime) -> Bool {
        // The probe was started at init on this queue, so its answer is already here.
        let chosen = format ?? LayerAlphaProbe.result().format
        format = chosen
        guard let pool = StageBufferPool(size: size, minimumBuffers: 4) else { failCamera("the camera layer could not be set up"); return false }
        do {
            switch chosen {
            case .alphaMovie:
                cameraFileName = LayerStore.cameraAlphaName
                cameraEncoder = try StageEncoder(output: .file(folder.appendingPathComponent(LayerStore.cameraAlphaName)),
                                                 size: size, frameRate: frameRate, withAudio: false,
                                                 layer: LayerEncoderRules.camera)
            case .splitMovies:
                cameraFileName = LayerStore.cameraName
                cameraEncoder = try StageEncoder(output: .file(folder.appendingPathComponent(LayerStore.cameraName)),
                                                 size: size, frameRate: frameRate, withAudio: false,
                                                 layer: LayerEncoderRules.cameraPlain)
                maskEncoder = try StageEncoder(output: .file(folder.appendingPathComponent(LayerStore.maskName)),
                                               size: size, frameRate: frameRate, withAudio: false,
                                               layer: LayerEncoderRules.mask)
                maskPool = StageBufferPool(size: size, minimumBuffers: 4)
            }
        } catch { failCamera(error.localizedDescription); return false }
        cameraEncoder?.start(at: first)
        maskEncoder?.start(at: first)
        cameraPool = pool
        cameraSize = size
        return true
    }

    private func failCamera(_ reason: String) {
        lock.lock()
        guard cameraStats.failure == nil else { lock.unlock(); return }
        cameraStats.failure = reason
        lock.unlock()
        log(LayerRules.failureSentence(layer: "camera", reason: reason))
        cameraEncoder?.cancel(label: "camera layer", log: log)
        maskEncoder?.cancel(label: "camera mask layer", log: log)
        cameraEncoder = nil; maskEncoder = nil
    }

    // MARK: Disk (R10.2)

    private func stopForLowDisk() {
        lock.lock()
        guard !lowDiskLogged else { lock.unlock(); return }
        lowDiskLogged = true
        if screenStats.failure == nil { screenStats.failure = "under 2 GB of disk is left" }
        if cameraStats.failure == nil { cameraStats.failure = "under 2 GB of disk is left" }
        lock.unlock()
        log(LayerRules.lowDiskSentence)
        screenQueue.async { [self] in screenEncoder?.cancel(label: "screen layer", log: log); screenEncoder = nil }
        cameraQueue.async { [self] in
            cameraEncoder?.cancel(label: "camera layer", log: log); cameraEncoder = nil
            maskEncoder?.cancel(label: "camera mask layer", log: log); maskEncoder = nil
        }
    }

    // MARK: Numbers for the cost line and the harness

    func stats() -> (screen: LayerStats, camera: LayerStats) {
        lock.lock(); defer { lock.unlock() }
        return (screenStats, cameraStats)
    }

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
        await drain(screenQueue)
        await drain(cameraQueue)
        let encoders = [screenEncoder, cameraEncoder, maskEncoder].compactMap { $0 }
        await withTaskGroup(of: Void.self) { group in
            for e in encoders { group.addTask { _ = await e.finish() } }
        }
        for e in encoders { if let why = e.failure { if e === screenEncoder { failScreen(why) } else { failCamera(why) } } }

        lock.lock()
        let screen = screenStats, camera = cameraStats
        let first = firstFrame
        let events = timeline.events
        lock.unlock()

        let wrote = screen.frames + camera.frames
        guard wrote > 0 else {
            try? FileManager.default.removeItem(at: folder)
            return Summary(screen: screen, camera: camera, format: format, kept: false)
        }
        let size = LayerSize(canvas)
        var doc = LayerDocument(take: takeName, canvas: size, frameRate: frameRate, firstFramePTS: first?.seconds ?? 0)
        doc.tracks.screen = LayerTrackInfo(
            file: LayerStore.screenName, codec: LayerEncoderRules.screen.codec.rawValue, size: size,
            frames: screen.frames, repeated: screen.repeated, dropped: screen.dropped,
            status: screen.failure != nil ? "failed" : (screen.frames > 0 ? "ok" : "off"), reason: screen.failure)
        let split = format == .splitMovies
        doc.tracks.camera = LayerTrackInfo(
            file: cameraFileName,
            codec: (split ? LayerEncoderRules.cameraPlain : LayerEncoderRules.camera).codec.rawValue,
            alpha: !split, size: cameraSize.map(LayerSize.init) ?? size,
            frames: camera.frames, repeated: camera.repeated, dropped: camera.dropped,
            status: camera.failure != nil ? "failed" : (camera.frames > 0 ? "ok" : "off"), reason: camera.failure,
            maskFile: split ? LayerStore.maskName : nil)
        doc.events = events
        if !LayerStore.writeFinal(doc, in: folder) { log("The layers' layout file could not be saved; the picture files are kept.") }
        if screen.frames == 0 { try? FileManager.default.removeItem(at: folder.appendingPathComponent(LayerStore.screenName)) }
        if camera.frames == 0 {
            for name in [LayerStore.cameraAlphaName, LayerStore.cameraName, LayerStore.maskName] {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        return Summary(screen: screen, camera: camera, format: format, kept: true)
    }

    /// Stops everything and deletes the folder (a take that saved nothing).
    func discard() {
        lock.lock(); stopped = true; lock.unlock()
        screenQueue.async { [self] in screenEncoder?.cancel(label: "screen layer", log: log); screenEncoder = nil }
        cameraQueue.async { [self] in
            cameraEncoder?.cancel(label: "camera layer", log: log); cameraEncoder = nil
            maskEncoder?.cancel(label: "camera mask layer", log: log); maskEncoder = nil
        }
        try? FileManager.default.removeItem(at: folder)
    }

    private func drain(_ queue: DispatchQueue) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in queue.async { c.resume() } }
    }
}
