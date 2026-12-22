//
//  PictureLayerWriter.swift
//  Greenroom
//
//  One other person's file, or the shared screen's (docs/specs/studio-recording.md R148.1 to R148.3, R148.5), on a
//  queue of its own. A picture is written when a new one came and the last one again once a second; the first is
//  written at the take's first frame time, so every layer starts there. A writer that fails stops alone.
//
//  Zoom's planar picture is turned into BGRA with the very conversion the program draws it with (`I420Conversion`) and
//  scaled with vImage into the file's own buffer, then let go: nothing from the people feed's pool is kept past the
//  two pictures that may be waiting. The values go to the encoder untouched, as the screen layer's do, so a composed
//  picture has the recorded one's colour.
//
//  Spec: studio-recording R148
//

import Accelerate
import CoreMedia
import CoreVideo
import Foundation

final class PictureLayerWriter {
    private let fileName: String
    private let folder: URL
    private let profile: LayerEncoderProfile
    private let frameRate: Int
    private let label: String
    private let log: (String) -> Void
    private let queue: DispatchQueue
    /// The writer failed (not stopped on purpose): said once by the owner.
    var onFailure: () -> Void = {}

    // Under `lock`.
    private let lock = NSLock()
    private var _stats = TakeLayers.LayerStats()
    private var _size: CGSize?
    private var offered: CMTime?
    private var queuedAt: Double?
    private var first: CMTime?

    // Queue only.
    private var encoder: StageEncoder?
    private var pool: StageBufferPool?
    private var last: CVPixelBuffer?
    private var closes: [Task<Bool, Never>] = []
    private var closed: [StageEncoder] = []

    /// `size` nil: the file takes the shape of its first picture (the share).
    init(label: String, folder: URL, profile: LayerEncoderProfile, size: CGSize?, frameRate: Int,
         log: @escaping (String) -> Void) {
        self.label = label; self.folder = folder; self.profile = profile; self.frameRate = frameRate; self.log = log
        fileName = profile.fileName
        _size = size
        // The other layers' priority: below it, a busy Mac starved these queues and dropped pictures while the MP4 lost none.
        // What makes people go first is `PeopleShedding` (R148.6), not the scheduler.
        queue = DispatchQueue(label: "greenroom.layers.\(profile.fileName)", qos: .userInitiated)
    }

    var stats: TakeLayers.LayerStats { lock.lock(); defer { lock.unlock() }; return _stats }
    /// Nil until a share's first picture.
    var size: CGSize? { lock.lock(); defer { lock.unlock() }; return _size }

    func noteDrop() { lock.lock(); _stats.dropped += 1; lock.unlock() }

    /// Takes the shape of the first picture, when it has none yet.
    func adoptSize(of frame: PeopleFrame) -> CGSize {
        lock.lock(); defer { lock.unlock() }
        if let _size { return _size }
        let size = TakeLayerRules.screenFileSize(source: CGSize(width: frame.width, height: frame.height))
        _size = size
        return size
    }

    /// One tick (any one queue; cheap). `frame` is the fresh picture there is, nil while there is none.
    func offer(_ frame: PeopleFrame?, mapped: CMTime, first takeFirst: CMTime) {
        lock.lock()
        guard _stats.failure == nil else { lock.unlock(); return }
        let isNew = frame != nil && frame?.hostTime != offered
        if isNew { offered = frame?.hostTime }
        let decision = PeopleLayerRules.write(isNew: isNew, sinceLast: queuedAt.map { mapped.seconds - $0 }, frameRate: frameRate)
        if decision == .new, _stats.inFlight >= LayerRules.maxInFlight { _stats.dropped += 1; lock.unlock(); return }
        // A repeat never queues behind a picture: that one is the newer.
        guard decision == .new || (decision == .again && _stats.inFlight == 0) else { lock.unlock(); return }
        // The first picture is the take's first frame's.
        let at = queuedAt == nil ? takeFirst : mapped
        first = takeFirst
        queuedAt = at.seconds
        _stats.inFlight += 1
        lock.unlock()
        let picture = decision == .new ? frame : nil
        let enqueued = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in run(picture, at: at, first: takeFirst, enqueued: enqueued) }
    }

    // MARK: On the queue

    private func run(_ frame: PeopleFrame?, at time: CMTime, first: CMTime, enqueued: Double) {
        defer { lock.lock(); _stats.inFlight -= 1; lock.unlock() }
        lock.lock(); let failed = _stats.failure != nil; let size = _size; lock.unlock()
        guard !failed, let size else { return }
        if encoder == nil, frame != nil, !setUp(size: size, first: first) { return }
        if let frame {
            guard let made = picture(from: frame, size: size) else { noteDrop(); return }
            last = made   // kept even when the encoder is not ready, so the next repeat writes it
        }
        guard let encoder, let last else { return }
        append(last, at: time, to: encoder, repeating: frame == nil, first: first, enqueued: enqueued)
    }

    private func append(_ buffer: CVPixelBuffer, at time: CMTime, to encoder: StageEncoder, repeating: Bool,
                        first: CMTime, enqueued: Double) {
        guard encoder.isReady, encoder.appendVideo(buffer, at: time) else {
            noteDrop()
            if let why = encoder.failure { fail(why) }
            return
        }
        let took = ProcessInfo.processInfo.systemUptime - enqueued
        lock.lock()
        _stats.frames += 1
        _stats.haveLast = true
        _stats.seconds = max(_stats.seconds, (time - first).seconds + 1 / Double(max(frameRate, 1)))
        if repeating { _stats.repeated += 1 }
        _stats.add(latency: took)
        lock.unlock()
        if let why = encoder.failure { fail(why) }
    }

    private func setUp(size: CGSize, first: CMTime) -> Bool {
        guard let made = StageBufferPool(size: size, minimumBuffers: 3) else { fail("its file could not be set up"); return false }
        do {
            let e = try StageEncoder(output: .file(folder.appendingPathComponent(fileName)), size: size,
                                     frameRate: frameRate, withAudio: false, layer: profile)
            e.start(at: first)
            encoder = e; pool = made
        } catch { fail(error.localizedDescription); return false }
        return true
    }

    /// The frame in the file's size: fitted, centred, scaled up if small, on the dark backdrop.
    private func picture(from frame: PeopleFrame, size: CGSize) -> CVPixelBuffer? {
        guard let source = I420Conversion.bgra(from: frame.pixelBuffer) else { return nil }
        let w = CVPixelBufferGetWidth(source), h = CVPixelBufferGetHeight(source)
        if w == Int(size.width), h == Int(size.height) { return source }
        guard let out = pool?.make() else { return nil }
        let rect = PeopleLayerRules.pictureRect(source: CGSize(width: w, height: h), file: size)
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(out, [])
        defer {
            CVPixelBufferUnlockBaseAddress(out, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let from = CVPixelBufferGetBaseAddress(source), let to = CVPixelBufferGetBaseAddress(out) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(out)
        var whole = vImage_Buffer(data: to, height: vImagePixelCount(size.height), width: vImagePixelCount(size.width), rowBytes: rowBytes)
        if rect.size != size {
            var ink: [UInt8] = [Self.byte(StageFrame.ink.blue), Self.byte(StageFrame.ink.green), Self.byte(StageFrame.ink.red), 255]
            vImageBufferFill_ARGB8888(&whole, &ink, vImage_Flags(kvImageNoFlags))
        }
        var input = vImage_Buffer(data: from, height: vImagePixelCount(h), width: vImagePixelCount(w),
                                  rowBytes: CVPixelBufferGetBytesPerRow(source))
        var placed = vImage_Buffer(data: to + Int(rect.minY) * rowBytes + Int(rect.minX) * 4,
                                   height: vImagePixelCount(rect.height), width: vImagePixelCount(rect.width), rowBytes: rowBytes)
        guard vImageScale_ARGB8888(&input, &placed, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return nil }
        return out
    }

    private static func byte(_ v: CGFloat) -> UInt8 { UInt8(max(0, min(255, (v * 255).rounded()))) }

    private func fail(_ reason: String) {
        lock.lock()
        guard _stats.failure == nil else { lock.unlock(); return }
        _stats.failure = reason
        lock.unlock()
        log(LayerRules.failureSentence(layer: label, reason: reason))
        onFailure()
        close(at: nil)
    }

    /// On the queue: ends the file properly, never cancelled. `end` nil: it ends where its last picture does.
    private func close(at end: CMTime?) {
        guard let e = encoder else { return }
        encoder = nil
        e.endTime = end ?? e.lastVideoTime.map { $0 + CMTime(value: 1, timescale: CMTimeScale(max(frameRate, 1))) }
        closed.append(e)
        closes.append(Task { await e.finish() })
    }

    // MARK: The end

    /// Stops this file part way (low disk, a Mac that is behind): finished properly and listed `short`.
    func stopShort(reason: String) {
        lock.lock()
        if _stats.failure == nil { _stats.failure = reason; _stats.cutShort = true }
        lock.unlock()
        queue.async { [self] in close(at: nil) }
    }

    /// Writes the last picture at the take's end, so the file is as long as the take, and finishes it.
    func finish(end: CMTime?) async {
        let waiting = await withCheckedContinuation { c in
            queue.async { [self] in
                if let e = encoder, let buffer = last, let end, let first = lockedFirst(), let at = e.lastVideoTime {
                    if end > at {
                        // A writer fed in real time may want a moment after the last picture.
                        for _ in 0..<50 where !e.isReady { Thread.sleep(forTimeInterval: 0.002) }
                        append(buffer, at: end, to: e, repeating: true, first: first, enqueued: ProcessInfo.processInfo.systemUptime)
                    }
                    close(at: (e.lastVideoTime ?? end) + CMTime(value: 1, timescale: CMTimeScale(max(frameRate, 1))))
                } else {
                    close(at: nil)
                }
                c.resume(returning: closes)
            }
        }
        for close in waiting { _ = await close.value }
        // A close that failed is a failed file.
        let failures = await withCheckedContinuation { c in queue.async { [self] in c.resume(returning: closed.compactMap(\.failure)) } }
        if let why = failures.first { lock.lock(); if _stats.failure == nil { _stats.failure = why }; lock.unlock() }
    }

    private func lockedFirst() -> CMTime? { lock.lock(); defer { lock.unlock() }; return first }

    /// The file's entry in `layers.json`; nil when it was never asked to write anything.
    func track() -> LayerTrackInfo {
        lock.lock(); defer { lock.unlock() }
        return LayerTrackInfo(file: fileName, codec: profile.codec.rawValue, size: _size.map(LayerSize.init),
                              frames: _stats.frames, repeated: _stats.repeated, dropped: _stats.dropped,
                              status: _stats.status, reason: _stats.failure, startOffset: 0, seconds: _stats.seconds)
    }

    func removeFileIfEmpty() {
        guard stats.frames == 0 else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(fileName))
    }

    /// Throws the file away (a take that saved nothing).
    func discard() {
        lock.lock(); _stats.failure = _stats.failure ?? "discarded"; lock.unlock()
        queue.async { [self] in encoder?.cancel(label: "\(label) layer", log: log); encoder = nil }
    }
}
