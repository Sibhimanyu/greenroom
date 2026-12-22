//
//  LabControlRoomModel.swift
//
//  The control room's state and actions (docs/specs/lab.md R24 to R27): one `LabTile` per session device, the take
//  lifecycle (Record, Pause, Stop), tasks, notes, talk-back, marks and the event log. The decisions are in the
//  `*Rules` files (`LabConsoleRules`, `LabMarkRules`, `LabNoteRules`, ...); this file wires them to the connections
//  (`LabAgentConnection`), the recorder (`LabRecorder`) and the screens.
//
import AppKit
import Combine
import Foundation
import SwiftUI

/// Where decoded pictures and sound arrive, from any queue (`LabMediaSink`). It feeds the tile pictures, the meters, the
/// monitor mix and, while a take runs, the recorder; the model reads what it needs on a timer.
final class LabMediaRouter: LabMediaSink, @unchecked Sendable {
    private let lock = NSLock()
    private var ports: [String: (screen: LabPicturePort, camera: LabPicturePort)] = [:]
    private var levels: [String: (db: Double, at: Double)] = [:]
    private var sizes: [String: [LabVideoTrack: CGSize]] = [:]
    private var _recorder: LabRecorder?
    let monitor = LabMonitorMix()
    /// Called on the main queue.
    var onSignal: ((LabDeviceSignal, String) -> Void)?

    var recorder: LabRecorder? {
        get { lock.lock(); defer { lock.unlock() }; return _recorder }
        set { lock.lock(); _recorder = newValue; lock.unlock() }
    }

    func register(device: String, screen: LabPicturePort, camera: LabPicturePort) {
        lock.lock(); ports[device] = (screen, camera); lock.unlock()
    }

    /// The meter's reading, nil when nothing came in the last half second.
    func level(of device: String, now: Double = LabTakeClock.hostNow()) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let l = levels[device], now - l.at < 0.5 else { return nil }
        return l.db
    }

    func size(of device: String, track: LabVideoTrack) -> CGSize? {
        lock.lock(); defer { lock.unlock() }
        return sizes[device]?[track]
    }

    func labPicture(_ picture: LabPicture, track: LabVideoTrack, device: String) {
        lock.lock()
        let port = ports[device].map { track == .screen ? $0.screen : $0.camera }
        let size = CGSize(width: CVPixelBufferGetWidth(picture.buffer), height: CVPixelBufferGetHeight(picture.buffer))
        if sizes[device]?[track] != size { sizes[device, default: [:]][track] = size }
        let recorder = _recorder
        lock.unlock()
        port?.show(picture.buffer)
        recorder?.picture(picture, track: track, device: device)
    }

    func labAudio(_ block: LabAudioBlock, device: String) {
        let db = PhoneMicRules.levelDB(block.samples)
        lock.lock(); levels[device] = (db, LabTakeClock.hostNow()); let recorder = _recorder; lock.unlock()
        monitor.play(block.samples, device: device)
        recorder?.audio(block, device: device)
    }

    func labInput(_ event: LabInputEvent, device: String) { recorder?.input(event, device: device) }

    func labSignal(_ signal: LabDeviceSignal, device: String) {
        DispatchQueue.main.async { [weak self] in self?.onSignal?(signal, device) }
    }
}

@MainActor
final class LabTile: ObservableObject, Identifiable {
    let device: LabSessionDevice
    /// The device's name in file names.
    let folderName: String
    let screenPort = LabPicturePort()
    let cameraPort = LabPicturePort()
    /// Greenroom's own drawing model, here pointed at a tile (marks in `LabMarkRules`' reference space).
    let annotation = ScreenAnnotationModel()
    weak var canvas: AnnotationCanvasView?
    var markState = LabMarkRules.State()
    var observation: AnyCancellable?

    var id: String { device.id }

    @Published var link: WifiLink = .notConnected
    @Published var screenAspect: CGFloat = 16.0 / 9
    @Published var cameraAspect: CGFloat = 4.0 / 3
    @Published var hasScreen = false
    @Published var hasCamera = false
    /// 0 to 1.
    @Published var level = 0.0
    @Published var muted: Bool
    @Published var talking = false
    /// Take control: asked for and waiting for the device (R39), then granted.
    @Published var controlPending = false
    @Published var inControl = false
    @Published var problem: String?
    /// The pen toolbar is showing and a tool is picked.
    @Published var drawing = false
    /// A gaze calibration (experimental) is on this device's screen right now.
    @Published var calibratingGaze = false

    init(device: LabSessionDevice, folderName: String) {
        self.device = device
        self.folderName = folderName
        self.muted = false
    }

    var isConnected: Bool { link == .connected }
}

@MainActor
final class LabControlRoomModel: ObservableObject {
    let session: LabSessionSummary
    let folder: URL
    let file: LabSessionFile
    private let hub: LabDeviceHub

    @Published private(set) var tiles: [LabTile]
    /// The tile shown full size, nil for the grid.
    @Published var focused: String?
    @Published private(set) var state: LabTakeState = .idle
    @Published private(set) var clockMs = 0
    @Published private(set) var takeName: String?
    @Published private(set) var takes: [String] = []
    @Published private(set) var runningTask: LabTask?
    @Published private(set) var storageLine: StorageEstimateRules.Line?
    /// One calm line under the top bar (a problem, the disk, a take saved).
    @Published private(set) var notice: String?
    @Published private(set) var takeNotes: [ScreenroomNote] = []
    @Published private(set) var talkTarget: String?
    @Published var draft = "" { didSet { draftChanged(from: oldValue) } }
    /// Experimental (R44): run the gaze calibration on every device with a camera as each take starts.
    @Published var autoCalibrateGaze = UserDefaults.standard.bool(forKey: "lab.gaze.autoCalibrate") {
        didSet { UserDefaults.standard.set(autoCalibrateGaze, forKey: "lab.gaze.autoCalibrate") }
    }

    private let router = LabMediaRouter()
    private let talkMic = LabTalkMic()
    private let talkEncoder: LabTalkEncoder = LabOpusTalkEncoder()
    /// Greenroom's own power hold (App/Recording/StayAwake.swift) with Lab's reason: the Mac stays awake while a take runs.
    private let stayAwake = StayAwake(hold: StayAwake.Hold(
        begin: { ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled],
                                                       reason: "Greenroom Lab is recording") },
        end: { ProcessInfo.processInfo.endActivity($0) }), log: { _ in })
    private var clock: LabTakeClock?
    private var recorder: LabRecorder?
    private var tasks = LabTaskTracker()
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()
    private var draftStartMs: Int?
    private var connected = Set<String>()
    private var recordedIDs = Set<String>()
    private var opened = false
    private var gazeCounter = 0
    private var gazeRuns: [String: String] = [:]      // device id -> calibration id in flight

    init(session: LabSessionSummary, file: LabSessionFile, folder: URL, hub: LabDeviceHub) {
        self.session = session
        self.file = file
        self.folder = folder
        self.hub = hub
        let names = LabTakeFiles.folderNames(for: file.devices.map(\.name))
        self.tiles = zip(file.devices, names).map { device, folderName in
            LabTile(device: device, folderName: folderName)
        }
        router.onSignal = { [weak self] signal, device in self?.handle(signal, device: device) }
        for tile in tiles {
            router.register(device: tile.id, screen: tile.screenPort, camera: tile.cameraPort)
            router.monitor.setMuted(tile.muted, device: tile.id)
            tile.annotation.onMarksChanged = { [weak self, weak tile] in
                guard let self, let tile else { return }
                tile.canvas?.needsDisplay = true
                self.marksChanged(tile)
            }
            tile.observation = tile.annotation.objectWillChange.sink { [weak tile] _ in
                DispatchQueue.main.async { tile?.canvas?.needsDisplay = true; if let c = tile?.canvas { c.window?.invalidateCursorRects(for: c) } }
            }
        }
        talkMic.onBlock = { [weak self] samples, start in self?.talkBlock(samples, start: start) }
        talkMic.onProblem = { [weak self] text in DispatchQueue.main.async { self?.notice = text } }
        reloadTakes()
    }

    // MARK: Opening and closing

    func open() {
        guard !opened else { return }
        opened = true
        hub.$statuses.receive(on: RunLoop.main).sink { [weak self] _ in self?.syncLinks() }.store(in: &bag)
        syncLinks()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func close() {
        guard opened else { return }
        opened = false
        timer?.invalidate(); timer = nil
        bag.removeAll()
        for tile in tiles { connection(of: tile)?.send(.sessionStop); connection(of: tile)?.disconnect() }
        connected = []
        router.monitor.stop()
        talkMic.end()
    }

    private func connection(of tile: LabTile) -> LabAgentConnection? { hub.connection(for: tile.id) }

    /// Opens a link to each device that is linked and drops one that is not; a link that appears or goes during a take
    /// is logged (`device.connected`, `device.lost`).
    private func syncLinks() {
        for tile in tiles {
            let status = hub.statuses[tile.id]
            let word = LabDeviceRules.link(for: status)
            // An agent is linked by us: found on the network (Ready) is enough to open the link.
            let wants = word == .connected || word == .ready
            if wants, !connected.contains(tile.id), let conn = connection(of: tile) {
                connected.insert(tile.id)
                conn.connect(sink: router)
                conn.send(.sessionStart(name: file.name))
                if state.isRunning { log(LabEventRules.device(connected: true, reason: "link opened", at: nowMs(), device: tile.id)) }
            } else if !wants, connected.contains(tile.id) {
                connected.remove(tile.id)
                connection(of: tile)?.disconnect()
                tile.hasScreen = false; tile.hasCamera = false; tile.level = 0
                if state.isRunning {
                    log(LabEventRules.device(connected: false, reason: word == .ready ? "link closed" : "not found on the network",
                                             at: nowMs(), device: tile.id))
                }
            }
            // The word is the link's: a real agent is `.connected` once its control link answered, so `wants` above does not set it.
            tile.link = word
        }
        objectWillChange.send()
    }

    private func handle(_ signal: LabDeviceSignal, device: String) {
        guard let tile = tiles.first(where: { $0.id == device }) else { return }
        switch signal {
        case .connected: tile.problem = nil
        case .lost(let reason):
            tile.problem = reason
            endControl(on: tile, sendToDevice: false)
            if state.isRunning { log(LabEventRules.device(connected: false, reason: reason, at: nowMs(), device: device)) }
        case .problem(let text): tile.problem = text
        case .source(let name, let connected, let detail):
            if connected {
                if tile.problem != nil, name == "screen" || name == "helper" { tile.problem = nil }
            } else if name == "screen" || name == "helper" {
                tile.problem = detail
            } else if let detail {
                notice = detail
            }
            if state.isRunning, name != "speaker" || !connected {
                log(LabEventRules.device(connected: connected, reason: connected ? (detail.map { "\(name): \($0)" } ?? name) : "\(name) lost", at: nowMs(), device: device))
            }
        case .controlStarted:
            guard tile.controlPending else { return }
            tile.controlPending = false; tile.inControl = true
            log(LabEventRules.control(.controlStart, at: nowMs(), device: tile.id))
        case .controlDenied(let why):
            tile.controlPending = false
            notice = why
        case let .gazeCalibrated(id, dots, completed):
            guard gazeRuns[device] == id else { return }
            gazeRuns[device] = nil
            tile.calibratingGaze = false
            guard state.isRunning, let clock else { return }
            for e in LabGazeRules.events(device: device, shown: dots, ms: { clock.seconds(at: $0).map { Int(($0 * 1000).rounded()) } }) { log(e) }
            notice = completed ? "Gaze calibration done on \(tile.device.name) (experimental)."
                               : "Gaze calibration on \(tile.device.name) was cut short, so the gaze estimate may not be possible (experimental)."
        }
    }

    // MARK: The 10 Hz tick

    private func tick() {
        let host = LabTakeClock.hostNow()
        if let clock, state.isRunning { clockMs = Int((clock.position(at: host) * 1000).rounded()) }
        for tile in tiles {
            tile.level = LabAudioRules.meter(db: router.level(of: tile.id, now: host))
            if let s = router.size(of: tile.id, track: .screen) {
                if !tile.hasScreen { tile.hasScreen = true }
                let aspect = s.width / max(1, s.height)
                if abs(aspect - tile.screenAspect) > 0.01 { tile.screenAspect = aspect }
            }
            if let s = router.size(of: tile.id, track: .camera) {
                if !tile.hasCamera { tile.hasCamera = true }
                let aspect = s.width / max(1, s.height)
                if abs(aspect - tile.cameraAspect) > 0.01 { tile.cameraAspect = aspect }
            }
        }
        refreshStorage()
    }

    private var lastStorageCheck = Date.distantPast
    private func refreshStorage() {
        guard Date().timeIntervalSince(lastStorageCheck) > 5 else { return }
        lastStorageCheck = Date()
        guard let free = LabRecorder.freeBytes(at: LabIdentity.recordingsDirectory()) else { return }
        let devices = state.isRunning ? recordedIDs.count : max(1, readyCount)
        storageLine = LabStorageRules.line(freeBytes: free, devices: devices)
    }

    // MARK: Console

    var readyCount: Int { tiles.filter(\.isConnected).count }

    var controls: LabConsoleControls {
        LabConsoleRules.controls(state: state, readyDevices: readyCount, totalDevices: tiles.count)
    }

    var recordingNote: String? { LabConsoleRules.recordingNote(readyDevices: readyCount, totalDevices: tiles.count) }

    private func nowMs() -> Int { clock?.ms(at: LabTakeClock.hostNow()) ?? 0 }

    private func log(_ event: LabEvent) {
        guard state.isRunning else { return }
        recorder?.event(event)
    }

    func reloadTakes() {
        takes = LabTakeRules.takeNames(inFolderNames: (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    func record() {
        guard controls.canRecord else { return }
        let name = LabTakeRules.nextTakeName(existing: takes)
        let clock = LabTakeClock()
        clock.begin(at: LabTakeClock.hostNow())
        let recording = tiles.filter(\.isConnected)
        let recorder = LabRecorder(session: folder, takeName: name,
                                   devices: recording.map { LabRecordedDevice(id: $0.id, name: $0.device.name, folderName: $0.folderName) },
                                   clock: clock, log: { _ in })
        recorder.onStorage = { [weak self] level in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.storage(level) } }
        }
        self.clock = clock; self.recorder = recorder
        recordedIDs = Set(recording.map(\.id))
        takeName = name; clockMs = 0; tasks = LabTaskTracker(); runningTask = nil; takeNotes = []; notice = nil
        recorder.start()
        router.recorder = recorder
        stayAwake.begin()
        state = .recording
        // What is true at the start, so a reader of the log never has to look back: who is there, the marks on screen.
        for tile in recording {
            log(LabEventRules.device(connected: true, reason: "start of take", at: 0, device: tile.id))
            if !tile.markState.marks.isEmpty { log(LabEventRules.markErase(at: 0, device: tile.id, remaining: tile.markState.marks)) }
        }
        reloadTakes()
        if autoCalibrateGaze { for tile in recording where tile.hasCamera { calibrateGaze(on: tile) } }
    }

    // MARK: Gaze calibration (experimental, R44)

    /// Why a device cannot be calibrated now, nil when it can. The dots are logged on the take clock and the estimate is made from
    /// the take's camera layer, so a take must be running and the device must be sending its camera.
    func gazeBlockReason(for tile: LabTile) -> String? {
        if !tile.isConnected { return "\(tile.device.name) is not connected." }
        if !state.isRunning { return "Calibration is made during a take. Press Record first." }
        if !tile.hasCamera { return "\(tile.device.name) is not sending its camera. Gaze is estimated from it." }
        if tile.calibratingGaze { return "The calibration is on \(tile.device.name)\u{2019}s screen now." }
        return nil
    }

    func calibrateGaze(on tile: LabTile) {
        guard gazeBlockReason(for: tile) == nil else { return }
        gazeCounter += 1
        let id = "g\(gazeCounter)"
        gazeRuns[tile.id] = id
        tile.calibratingGaze = true
        connection(of: tile)?.send(.gazeCalibrate(id: id, points: LabGazeRules.calibrationPoints, dwellMs: LabGazeRules.calibrationDwellMs))
        // If the device never answers, the button comes back.
        DispatchQueue.main.asyncAfter(deadline: .now() + LabGazeRules.calibrationTimeoutSeconds()) { [weak self, weak tile] in
            MainActor.assumeIsolated {
                guard let self, let tile, self.gazeRuns[tile.id] == id else { return }
                self.gazeRuns[tile.id] = nil; tile.calibratingGaze = false
            }
        }
    }

    func pauseOrResume() {
        guard let clock, state.isRunning else { return }
        let host = LabTakeClock.hostNow()
        if state == .paused { clock.resume(at: host); state = .recording }
        else { clock.pause(at: host); state = .paused }
    }

    func stop() {
        guard state.isRunning, let recorder, let clock else { return }
        let host = LabTakeClock.hostNow()
        // A running task, a held talk button and an open take control end with the take.
        if talkTarget != nil { endTalk() }
        for step in tasks.stopTake() { apply(step) }
        for tile in tiles where tile.inControl || tile.controlPending { setControl(false, on: tile) }
        state = .saving
        let taken = takeName ?? ""
        let recordedTiles = tiles.filter { recordedIDs.contains($0.id) }
        let aspects = Dictionary(uniqueKeysWithValues: recordedTiles.map { ($0.id, Double($0.screenAspect)) })
        let folderNames = Dictionary(uniqueKeysWithValues: recordedTiles.map { ($0.id, $0.folderName) })
        let sessionFolder = folder
        let micFiles = Dictionary(uniqueKeysWithValues: tiles.filter { recordedIDs.contains($0.id) }
            .map { ($0.id, LabTakeFiles.micVoiceFile(device: $0.folderName)) })
        Task { [weak self] in
            // The take's pauses stop counting here: later samples belong to no take.
            self?.router.recorder = nil
            let result = await recorder.stop(at: host)
            clock.end()
            await LabSpeechAnalyzer.analyse(take: recorder.takeURL, micFiles: micFiles)
            // Experimental: the gaze estimate, only for a device that was calibrated during this take (R44).
            let contents = LabTakeLoader.load(takeName: taken, in: sessionFolder, deviceFolders: Array(folderNames.values))
            var cameras: [String: (folderName: String, url: URL)] = [:]
            for (id, name) in folderNames { if let url = contents.devices.first(where: { $0.folderName == name })?.cameraFile { cameras[id] = (name, url) } }
            await LabGazeAnalyzer.analyse(take: recorder.takeURL, cameraFiles: cameras, aspects: aspects)
            await MainActor.run {
                guard let self else { return }
                self.state = .idle
                self.stayAwake.end()
                self.clock = nil; self.recorder = nil; self.recordedIDs = []
                self.reloadTakes()
                var line = "\(taken) saved: \(LabConsoleRules.clock(ms: Int(result.seconds * 1000)))"
                if let first = result.notes.first { line += ". \(first)" }
                self.notice = line
            }
        }
    }

    private func storage(_ level: LabStorageRules.Watchdog) {
        switch level {
        case .ok: break
        case .low: notice = "Disk space is getting low. A take of this size needs a few GB."
        case .stop:
            guard state.isRunning else { return }
            stop()
            notice = LabStorageRules.stoppedForDiskSentence
        }
    }

    // MARK: Tasks

    func startTask(_ task: LabTask) {
        guard state.isRunning else { return }
        for step in tasks.start(task) { apply(step) }
    }

    func endTask() {
        guard state.isRunning else { return }
        for step in tasks.end() { apply(step) }
    }

    private func apply(_ step: LabTaskTracker.Step) {
        switch step {
        case .start(let t): runningTask = t; log(LabEventRules.task(true, task: t, at: nowMs()))
        case .end(let t): if runningTask?.id == t.id { runningTask = nil }; log(LabEventRules.task(false, task: t, at: nowMs()))
        }
    }

    var taskBlockReason: String? { state.isRunning ? nil : "Start recording to time a task." }

    // MARK: Notes

    var noteBlockReason: String? { LabNoteRules.blockReason(state: state) }

    private func draftChanged(from old: String) {
        // Stamped at the FIRST keystroke (the rule `SessionNotesBar` keeps).
        if old.isEmpty, !draft.isEmpty { draftStartMs = state.isRunning ? nowMs() : nil }
        if draft.isEmpty { draftStartMs = nil }
    }

    func submitNote() {
        guard noteBlockReason == nil, let takeName else { return }
        let ms = draftStartMs ?? nowMs()
        guard let note = LabNoteRules.note(text: draft, firstKeystrokeMs: ms, takeName: takeName) else { return }
        ScreenroomNotesFile.append(note, in: folder)
        log(LabEventRules.note(id: note.id.uuidString, at: ms))
        takeNotes.append(note)
        draft = ""
    }

    // MARK: Talk-back

    func beginTalk(to target: String) {
        guard talkTarget == nil else { return }
        talkTarget = target
        talkEncoder.reset()
        for tile in tiles where target == LabEventRules.allTarget || tile.id == target {
            if tile.isConnected { tile.talking = true; connection(of: tile)?.send(.talk(on: true)) }
        }
        log(LabEventRules.talk(true, target: target, at: nowMs()))
        talkMic.begin()
    }

    func endTalk() {
        guard let target = talkTarget else { return }
        talkTarget = nil
        for tile in tiles where tile.talking { tile.talking = false; connection(of: tile)?.send(.talk(on: false)) }
        log(LabEventRules.talk(false, target: target, at: nowMs()))
        talkMic.end()
    }

    /// The talk microphone's block, on its own queue: Opus packets (20 ms each) go to every device being talked to.
    private nonisolated func talkBlock(_ samples: [Float], start: Double) {
        let packets = talkEncoder.encode(samples, hostStart: start)
        if !packets.isEmpty {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.talkTarget != nil else { return }
                    for tile in self.tiles where tile.talking {
                        for packet in packets { self.connection(of: tile)?.send(.talkAudio(packet)) }
                    }
                }
            }
        }
        router.recorder?.controlRoomAudio(samples, hostStart: start)
    }

    // MARK: Per tile

    func setMuted(_ muted: Bool, on tile: LabTile) {
        tile.muted = muted
        router.monitor.setMuted(muted, device: tile.id)
    }

    /// R39: asks the device for control; it answers `.controlStarted` (then `inControl`) or `.controlDenied`.
    func setControl(_ on: Bool, on tile: LabTile) {
        if on {
            guard !tile.inControl, !tile.controlPending, tile.isConnected else { return }
            tile.controlPending = true
            connection(of: tile)?.send(.control(on: true))
        } else {
            endControl(on: tile, sendToDevice: true)
        }
    }

    private func endControl(on tile: LabTile, sendToDevice: Bool) {
        let was = tile.inControl
        guard was || tile.controlPending else { return }
        tile.inControl = false; tile.controlPending = false
        if sendToDevice { connection(of: tile)?.send(.control(on: false)) }
        if was { log(LabEventRules.control(.controlEnd, at: nowMs(), device: tile.id)) }
    }

    /// The mouse or keyboard over a tile in control. A press (and a click) is logged as `control.click` where it fell.
    func controlInput(_ input: LabControlInput, on tile: LabTile) {
        guard tile.inControl else { return }
        connection(of: tile)?.send(.controlInput(input))
        if case let .button(x, y, button, action) = input, action != .up {
            log(LabEventRules.control(.controlClick, at: nowMs(), device: tile.id, x: x, y: y, button: button.rawValue))
        }
    }

    func setDrawing(_ on: Bool, on tile: LabTile) {
        tile.drawing = on
        if on { tile.annotation.tool = .arrow }
        else { tile.annotation.tool = .pointer }
    }

    /// Done on the toolbar: the tools close and the marks go (it clears the device's overlay too).
    func finishDrawing(on tile: LabTile) {
        tile.annotation.clear()
        tile.drawing = false
        tile.annotation.tool = .pointer
    }

    private func marksChanged(_ tile: LabTile) {
        let reference = LabMarkRules.referenceSize(aspect: tile.screenAspect)
        let new = LabMarkRules.State(marks: tile.annotation.marks.map { Self.record($0, reference: reference) },
                                     inProgress: tile.annotation.inProgress.map { Self.record($0, reference: reference) })
        let old = tile.markState
        tile.markState = new
        if state.isRunning, tile.isConnected {
            let ms = nowMs()
            for e in LabMarkRules.events(from: old, to: new, eraserActive: tile.annotation.tool == .eraser, at: ms, device: tile.id) {
                log(e)
            }
        }
        if new != old { connection(of: tile)?.send(.marks(new)) }
    }

    static func record(_ mark: ScreenAnnotationModel.Mark, reference: CGSize) -> LabMarkRecord {
        let c = mark.color.usingColorSpace(.sRGB) ?? mark.color
        return LabMarkRecord(tool: mark.tool.rawValue,
                             color: LabMarkRules.hex(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent)),
                             points: LabMarkRules.normalised(mark.points, reference: reference))
    }
}
