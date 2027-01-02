//
//  LabRecorder.swift
//
//  Records a take as SEPARATE tracks, not one picture (docs/specs/lab.md R26). It composes Greenroom's own writers:
//
//    per device   one `TakeLayers` (screen.mp4 HEVC, camera.mov, layers.json, crash-safe fragments) in
//                 `Take N layers/<Device>/`, fed by building a `StageLayerFrame` from each decoded picture (R24: the
//                 shared TakeLayers is not edited; its `offer(_:mapped:)` is the entry point)
//    voices       one `TakeVoices` in `Take N voices/`: a file per tester microphone ("<Device> mic") and one for
//                 the control room's talk-back ("Control room"), padded and aligned on the take clock. `TakeVoices.Speaker`
//                 is a closed enum Lab does not edit, so Lab uses its existing `.phoneMic(id:name:)` case, which already
//                 means "a named microphone that joins the take from outside Zoom" and names the file after `name`.
//                 (Its entry in voices.json says `beside: true`; Lab's player does not care.)
//    sound        what each tester's Mac played, stereo, "<Device> sound" beside the voices (`LabSoundWriter`, which
//                 keeps `TakeVoices`' clock and padding rules) and listed in the same voices.json
//    events       `T.lab.jsonl` -> `T.lab.json` (`LabEventStore`), `T.<Device>.events.json` (`RecordingEvents`: clicks and
//                 keys from the device), `T.<Device>.pointer.json` (pointer positions at 10 Hz and clicks with their button,
//                 live in `.pointer.jsonl`, R42) and `take-in-progress.json` (`TakeMarker`) while the take runs
//
//  Every track is stamped on the host's take clock (`LabTakeClock`, which wraps Greenroom's `PauseClock`): a pause
//  drops samples everywhere at once. The disk watchdog looks every 5 s (`LabStorageRules.watchdog`).
//
//  Threading: `picture`, `audio`, `input` and `event` may be called from any queue. TakeVoices runs on `writerQueue`
//  (its rule: one writer queue), TakeLayers on its own queues; a timer feeds each device's layers at the frame rate.
//
import AVFoundation
import CoreImage
import CoreMedia
import Foundation

struct LabRecordedDevice: Equatable {
    var id: String
    var name: String
    /// Safe, unique name in file names (`LabTakeFiles.folderNames`).
    var folderName: String
}

/// When a take may begin (t = 0): after Record, the machines switch from the small grid preview to the full picture,
/// which takes seconds, so the take waits until every recorded machine has sent a full-size screen picture (and a camera
/// picture when the camera is recorded and the machine has one to send), and no longer than `timeout`.
enum LabStartGate {
    static let timeout = 6.0

    struct Machine: Equatable {
        var name: String
        var hasScreen: Bool
        var hasCamera: Bool
        /// False: the machine said it has no camera to send (none, off, or not allowed). Never waited for.
        var cameraExpected = true
    }

    enum Decision: Equatable {
        case wait
        /// `late`: one plain sentence per machine that was not there when the time ran out (empty: all were).
        case start(late: [String])
    }

    static func decide(_ machines: [Machine], cameraWanted: Bool, elapsed: Double, timeout: Double = timeout) -> Decision {
        let late = machines.compactMap { m -> String? in
            let missing = [m.hasScreen ? nil : "screen", !cameraWanted || !m.cameraExpected || m.hasCamera ? nil : "camera"].compactMap { $0 }
            return missing.isEmpty ? nil : "\(m.name) had sent no \(missing.joined(separator: " or ")) picture"
        }
        if late.isEmpty { return .start(late: []) }
        return elapsed >= timeout ? .start(late: late) : .wait
    }
}

struct LabTakeResult {
    var takeName: String
    var seconds: Double
    var layerFolders: [String]
    var voices: [VoiceEntry]
    var eventCount: Int
    /// Plain sentences for the log and the take's summary (a layer that failed, the disk).
    var notes: [String]
}

final class LabRecorder {
    static let frameRate = 30

    let takeName: String
    let takeURL: URL
    private let session: URL
    private let devices: [LabRecordedDevice]
    private let clock: LabTakeClock
    private let freeBytes: () -> Int64?
    private let log: (String) -> Void
    /// Called on a background queue: the disk is low (a warning) or nearly full (the console stops the take).
    var onStorage: ((LabStorageRules.Watchdog) -> Void)?

    private let writerQueue = DispatchQueue(label: "greenroom.lab.recorder.writer", qos: .userInitiated)
    private let timerQueue = DispatchQueue(label: "greenroom.lab.recorder.timer", qos: .userInitiated)
    private let lock = NSLock()
    private let eventLock = NSLock()

    private struct DeviceState {
        var layers: TakeLayers
        var screen: CVPixelBuffer?
        var screenSeq: UInt64 = 0
        var camera: CVPixelBuffer?
        var cameraPTS: CMTime?
        var screenSize: CGSize?
        var inputs = RecordingEvents()
        var savedInputCount = 0
        /// The pointer: 10 positions a second and every click with its button (`LabPointerRules`), plus the lines not yet
        /// appended to `.pointer.jsonl`.
        var pointer = LabPointerSampler()
    }
    private var states: [String: DeviceState] = [:]
    /// Devices that left the take (M8): their layers are closed, or closing; nothing more of theirs is taken.
    private var departed = Set<String>()
    private var leaving: [String: Task<Bool, Never>] = [:]
    private var events: [LabEvent] = []
    private var voices: TakeVoices?
    /// Device id to its sound file; touched only on `writerQueue` (and by `stop` after it has drained).
    private var sounds: [String: LabSoundWriter] = [:]
    /// The take is closing: nothing more goes into a sound file (also only on `writerQueue`).
    private var soundsClosed = false
    private var tickTimer: DispatchSourceTimer?
    private var slowTimer: DispatchSourceTimer?
    private var running = false
    private var lowWarned = false
    private var notes: [String] = []

    init(session: URL, takeName: String, devices: [LabRecordedDevice], clock: LabTakeClock,
         freeBytes: @escaping () -> Int64? = { LabRecorder.freeBytes(at: LabIdentity.recordingsDirectory()) },
         log: @escaping (String) -> Void = { _ in }) {
        self.session = session
        self.takeName = takeName
        self.takeURL = LabTakeFiles.takeURL(name: takeName, in: session)
        self.devices = devices
        self.clock = clock
        self.freeBytes = freeBytes
        self.log = log
    }

    /// Free space on the volume of `folder`, as `SessionFolders.recordingsFreeBytes` reads it (that one is fixed to
    /// Greenroom's folder, so Lab asks for its own).
    static func freeBytes(at folder: URL) -> Int64? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    // MARK: Start

    /// Opens every writer. The clock must have begun (`LabTakeClock.begin`) so `start` is the take's first frame.
    /// `seed` runs once the writers accept pictures and before the first tick: the caller hands over the pictures it
    /// already has, so the take's first frame is not empty.
    func start(seed: () -> Void = {}) {
        guard let start = clock.start else { return }
        // Before any media: the marker crash recovery looks for (`TakeMarker`, `take-in-progress.json`).
        TakeMarkerStore.write(TakeMarker(file: LabConsoleRules.markerFileName(takeName: takeName), startedAt: Date(), pid: getpid()),
                              in: session)
        let first = CMTime(seconds: start, preferredTimescale: 1_000_000)
        let voiceFolder = LabTakeFiles.voicesFolder(for: takeURL)
        let v = TakeVoices(folder: voiceFolder, ownerName: LabTakeFiles.controlRoomVoiceName, ownerUserID: 0, queue: writerQueue,
                           lookup: { _, done in done(nil) }, log: log)
        writerQueue.sync { v.setFirstFrame(start) }
        lock.lock()
        voices = v
        for d in devices {
            let folder = LabTakeFiles.layersFolder(device: d.folderName, for: takeURL)
            // No disk check in the layers: at the limit they cancel their writers, which deletes the video. `checkDisk` asks
            // for a normal stop at the same limit, and that closes the files.
            let layers = TakeLayers(folder: folder, takeName: "\(takeName) \u{00B7} \(d.name)", canvas: CGSize(width: 1920, height: 1080),
                                    frameRate: Self.frameRate, freeBytes: { nil }, log: { [weak self] in self?.note($0) })
            layers.setFirstFrame(first)
            states[d.id] = DeviceState(layers: layers)
        }
        running = true
        lock.unlock()
        seed()

        let tick = DispatchSource.makeTimerSource(queue: timerQueue)
        tick.schedule(deadline: .now(), repeating: .milliseconds(1000 / Self.frameRate), leeway: .milliseconds(2))
        tick.setEventHandler { [weak self] in self?.tick() }
        tickTimer = tick
        tick.resume()

        let slow = DispatchSource.makeTimerSource(queue: timerQueue)
        slow.schedule(deadline: .now() + 0.5, repeating: .milliseconds(500), leeway: .milliseconds(50))
        var beats = 0
        slow.setEventHandler { [weak self] in
            beats += 1
            self?.padVoices()
            // The disk and the clicks-and-keys sidecars every 5 s (`LayerRules.diskCheckSeconds`, `CrashRecoveryRules.eventsFlushSeconds`).
            if beats % 10 == 0 { self?.checkDisk(); self?.flushInputs() }
        }
        slowTimer = slow
        slow.resume()
    }

    private func note(_ text: String) {
        lock.lock(); notes.append(text); lock.unlock()
        log(text)
    }

    // MARK: Feeds (any queue)

    func picture(_ p: LabPicture, track: LabVideoTrack, device id: String) {
        lock.lock(); defer { lock.unlock() }
        guard running, var s = states[id] else { return }
        switch track {
        case .screen:
            s.screen = p.buffer; s.screenSeq &+= 1
            s.screenSize = CGSize(width: CVPixelBufferGetWidth(p.buffer), height: CVPixelBufferGetHeight(p.buffer))
        case .camera:
            s.camera = p.buffer
            s.cameraPTS = CMTime(seconds: p.hostTime, preferredTimescale: 1_000_000)
        }
        states[id] = s
    }

    /// A tester's microphone block.
    func audio(_ block: LabAudioBlock, device id: String) {
        guard let device = devices.first(where: { $0.id == id }), !hasLeft(id) else { return }
        send(block.samples, at: block.hostStart,
             as: .phoneMic(id: device.id, name: LabTakeFiles.micVoiceName(device: device.folderName)))
    }

    /// A block of what a tester's Mac played.
    func sound(_ block: LabSoundBlock, device id: String) {
        guard let device = devices.first(where: { $0.id == id }), !hasLeft(id), let start = clock.start,
              let mapped = clock.mapped(block.hostStart) else { return }     // inside a pause, or before the take
        writerQueue.async { [weak self] in
            guard let self, !self.soundsClosed else { return }
            let writer = self.sounds[id] ?? LabSoundWriter(folder: LabTakeFiles.voicesFolder(for: self.takeURL),
                                                           name: LabTakeFiles.soundVoiceName(device: device.folderName),
                                                           log: { [weak self] in self?.note($0) })
            self.sounds[id] = writer
            writer.write(block.samples, at: mapped - start)
        }
    }

    /// The control room's voice (the talk button).
    func controlRoomAudio(_ samples: [Float], hostStart: Double) {
        send(samples, at: hostStart, as: .phoneMic(id: "control-room", name: LabTakeFiles.controlRoomVoiceName))
    }

    private func send(_ mono: [Float], at host: Double, as speaker: TakeVoices.Speaker) {
        guard let mapped = clock.mapped(host) else { return }     // inside a pause, or before the take
        writerQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock(); let v = self.voices; self.lock.unlock()
            v?.add(speaker, stereo: mono, at: mapped, downmixed: true)
        }
    }

    /// True for a recorded device's event inside a pause.
    func leavesOut(hostTime: Double, device id: String) -> Bool {
        guard devices.contains(where: { $0.id == id }), let start = clock.start, hostTime >= start else { return false }
        return clock.seconds(at: hostTime) == nil
    }

    func input(_ e: LabInputEvent, device id: String) {
        guard let t = clock.seconds(at: e.hostTime) else { return }
        lock.lock(); defer { lock.unlock() }
        guard running, var s = states[id] else { return }
        switch e.kind {
        case .click(let x, let y):
            s.inputs.clicks.append(.init(t: t, x: x, y: y))
            s.pointer.click(atMs: Int((t * 1000).rounded()), x: x, y: y, button: e.button)
        case .key(let text): s.inputs.keys.append(.init(t: t, text: text))
        case .move(let x, let y): s.pointer.move(atMs: Int((t * 1000).rounded()), x: x, y: y)
        }
        states[id] = s
    }

    /// One line of the event log, written now (live) and kept for the final file.
    func event(_ e: LabEvent) {
        eventLock.lock(); defer { eventLock.unlock() }
        events.append(e)
        LabEventStore.append(e, for: takeURL)
    }

    /// Takes events back out of the running take's log (Undo on a mark).
    func remove(events ids: Set<String>) {
        eventLock.lock(); defer { eventLock.unlock() }
        events.removeAll { ids.contains($0.id) }
        LabEventStore.rewrite(events, for: takeURL)
    }

    // MARK: Ticks

    private func tick() {
        let host = LabTakeClock.hostNow()
        guard let mapped = clock.mapped(host) else {
            // Paused: nothing is offered, so every layer drops the tick (`LayerFrameGate`, reason `.paused`).
            offerAll(host: host, mapped: nil)
            return
        }
        offerAll(host: host, mapped: CMTime(seconds: mapped, preferredTimescale: 1_000_000))
    }

    private func offerAll(host: Double, mapped: CMTime?) {
        lock.lock()
        guard running else { lock.unlock(); return }
        let snapshot = states
        lock.unlock()
        let now = CMTime(seconds: host, preferredTimescale: 1_000_000)
        for (_, s) in snapshot {
            let image = s.screen.map { CIImage(cvPixelBuffer: $0) }
            let frame = StageLayerFrame(time: now, screen: image, screenSeq: s.screenSeq, marks: nil, camera: s.camera,
                                        cameraPTS: s.cameraPTS, mask: nil, scene: Self.scene(screen: s.screenSize, hasCamera: s.camera != nil))
            s.layers.offer(frame, mapped: mapped)
        }
    }

    /// What a device's tick looks like to the layer timeline: the screen whole, the camera raw with no mask. The
    /// layout words are the timeline's own (docs/specs/recording-layers.md R8); Lab never changes them.
    static func scene(screen: CGSize?, hasCamera: Bool) -> LayerScene {
        LayerScene(shape: "lab", cameraShape: "rectangle",
                   presenceBox: LayerPresenceBox(widthFraction: 0.24, rightInset: 0.02, bottomInset: 0.02,
                                                 cutoutHeightFraction: 0, cutoutRightInset: 0),
                   showsContent: true, showsCamera: hasCamera, mirrorsCamera: false, contentIsWholeDisplay: true,
                   removal: "off", background: "normal", backgroundImage: "", liveSlot: 0, fade: nil,
                   contentRect: nil, cameraRect: nil, plateRect: nil,
                   screenSourceSize: screen.map(LayerSize.init), cameraSourceSize: nil, cameraSourceRect: nil,
                   whiteboardMode: false, marksPresent: false, alpha: "none")
    }

    private func padVoices() {
        let position = clock.position(at: LabTakeClock.hostNow())
        writerQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock(); let v = self.voices; self.lock.unlock()
            v?.tick(position: position)
            if !self.soundsClosed { for sound in self.sounds.values { sound.tick(position: position) } }
        }
    }

    private func checkDisk() {
        switch LabStorageRules.watchdog(freeBytes: freeBytes()) {
        case .ok: break
        case .low:
            lock.lock(); let first = !lowWarned; lowWarned = true; lock.unlock()
            if first { onStorage?(.low) }
        case .stop: onStorage?(.stop)
        }
    }

    private func flushInputs() {
        lock.lock()
        var jobs: [(URL, RecordingEvents)] = []
        var pointerJobs: [(String, Data)] = []
        for d in devices {
            guard var s = states[d.id] else { continue }
            let lines = s.pointer.takePending()
            if !lines.isEmpty { pointerJobs.append((d.folderName, lines)); states[d.id] = s }
            let count = s.inputs.clicks.count + s.inputs.keys.count
            if count != s.savedInputCount, !s.inputs.isEmpty {
                jobs.append((LabTakeFiles.eventsURL(device: d.folderName, for: takeURL), s.inputs))
                s.savedInputCount = count
                states[d.id] = s
            }
        }
        lock.unlock()
        for (url, events) in jobs { Self.save(events, to: url) }
        for (device, lines) in pointerJobs { LabPointerStore.append(lines, device: device, for: takeURL) }
    }

    /// `RecordingEvents.save(for:)` writes to `TakeFiles.url(.events, ...)`, a name with no device in it, so the same
    /// JSON (the same type) goes to Lab's per-device name.
    static func save(_ events: RecordingEvents, to url: URL) {
        guard !events.isEmpty, let data = try? JSONEncoder().encode(events) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: One device leaves

    private func hasLeft(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return departed.contains(id)
    }

    /// Closes this device's files now, while the take goes on. Its voice and sound are closed with the take's.
    func leave(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        guard running, let device = devices.first(where: { $0.id == id }), let s = states.removeValue(forKey: id) else { return }
        departed.insert(id)
        leaving[id] = Task { await self.close(s, of: device) }
    }

    /// True when the video was kept.
    private func close(_ s: DeviceState, of d: LabRecordedDevice) async -> Bool {
        let summary = await s.layers.finish()
        if let why = summary.screen.failure { note("\(d.name): the screen layer stopped (\(why)).") }
        if let why = summary.camera.failure { note("\(d.name): the camera layer stopped (\(why)).") }
        Self.save(s.inputs, to: LabTakeFiles.eventsURL(device: d.folderName, for: takeURL))
        LabPointerStore.finish(s.pointer.track, device: d.folderName, for: takeURL)
        return summary.kept
    }

    // MARK: Stop

    /// Closes every file. `at` is the host time Stop was pressed.
    func stop(at host: Double) async -> LabTakeResult {
        lock.lock(); running = false; lock.unlock()
        tickTimer?.cancel(); slowTimer?.cancel()
        tickTimer = nil; slowTimer = nil
        let seconds = clock.position(at: host)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in writerQueue.async { self.soundsClosed = true; c.resume() } }

        lock.lock()
        let all = states
        let gone = leaving
        let v = voices
        lock.unlock()

        var kept: [String] = []
        for d in devices {
            let videoKept: Bool
            if let s = all[d.id] { videoKept = await close(s, of: d) }
            else if let task = gone[d.id] { videoKept = await task.value }
            else { continue }
            if videoKept { kept.append(d.folderName) }
        }
        var entries = await v?.finish(totalSeconds: seconds) ?? []
        var soundEntries: [VoiceEntry] = []
        for d in devices {
            if let entry = await sounds[d.id]?.finish(totalSeconds: seconds) { soundEntries.append(entry) }
        }
        if !soundEntries.isEmpty {
            entries += soundEntries
            VoiceStore.save(entries, in: LabTakeFiles.voicesFolder(for: takeURL))
        }

        eventLock.lock()
        let written = LabEventStore.finish(events, for: takeURL)
        eventLock.unlock()
        TakeMarkerStore.remove(in: session)
        lock.lock(); let sentences = notes; lock.unlock()
        return LabTakeResult(takeName: takeName, seconds: seconds, layerFolders: kept, voices: entries,
                             eventCount: written.count, notes: sentences)
    }
}
