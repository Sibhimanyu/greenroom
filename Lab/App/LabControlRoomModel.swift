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
    private var _recordCamera = true
    let monitor = LabMonitorMix()
    /// Called on the main queue.
    var onSignal: ((LabDeviceSignal, String) -> Void)?
    /// A click on a tester's screen (0 to 1), on the main queue: the live feed's recent clicks.
    var onClick: ((Double, Double, String) -> Void)?

    /// The session's "Record camera" option: off, the camera is shown but not written to the take.
    var recordCamera: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _recordCamera }
        set { lock.lock(); _recordCamera = newValue; lock.unlock() }
    }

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
        let keep = track == .screen || _recordCamera
        lock.unlock()
        port?.show(picture.buffer)
        if track == .screen { LabThumbnailStore.shared.offer(picture.buffer, device: device) }
        if keep { recorder?.picture(picture, track: track, device: device) }
    }

    func labAudio(_ block: LabAudioBlock, device: String) {
        let db = PhoneMicRules.levelDB(block.samples)
        lock.lock(); levels[device] = (db, LabTakeClock.hostNow()); let recorder = _recorder; lock.unlock()
        monitor.play(block.samples, device: device)
        recorder?.audio(block, device: device)
    }

    func labInput(_ event: LabInputEvent, device: String) {
        recorder?.input(event, device: device)
        if case let .click(x, y) = event.kind {
            DispatchQueue.main.async { [weak self] in self?.onClick?(x, y, device) }
        }
    }

    func labSignal(_ signal: LabDeviceSignal, device: String) {
        DispatchQueue.main.async { [weak self] in self?.onSignal?(signal, device) }
    }
}

struct LabClickDot: Equatable, Identifiable {
    var id = UUID()
    var ms: Int
    var x: Double
    var y: Double
}

/// One task of the running take, for the focused tile's live feed.
struct LabTaskRecord: Equatable, Identifiable {
    var id: String
    var title: String
    var startMs: Int
    var endMs: Int?
    var outcome: LabTaskOutcome?
}

@MainActor
final class LabTile: ObservableObject, Identifiable {
    let device: LabSessionDevice
    /// What the observer calls this tester ("Tester 1", or what was typed in New Session).
    let label: String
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
    @Published var gaze: LabGazeTileState = .none
    var gazeStartedAt: Date?
    /// The tester's mic is above the speech threshold.
    @Published var speaking = false
    /// The camera inset: which corner, and whether the observer hid it for this tile.
    @Published var cameraCorner: LabCameraCorner = .bottomRight
    @Published var cameraHidden = false
    /// A picture to show instead of the live port (off-screen renders only).
    @Published var stillImage: CGImage?
    @Published var stillCamera: CGImage?
    /// The tester's last clicks (0 to 1) with the take-clock time, newest last: the focused tile's live feed.
    @Published var recentClicks: [LabClickDot] = []
    /// Seen connected during this room's life: a device that goes quiet is "Lost connection", not "never found".
    var wasConnected = false

    init(device: LabSessionDevice, folderName: String, label: String? = nil) {
        self.device = device
        self.label = label ?? device.label ?? device.name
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
    /// Where the take is in the task list (drives the toolbar's task strip).
    @Published private(set) var taskProgress = LabTaskProgress()
    /// The running take's tasks with their times and outcomes (the focused tile's live feed).
    @Published private(set) var taskLog: [LabTaskRecord] = []
    /// Notes written in the running take, with the tester each was tagged to (a device id), in order.
    @Published private(set) var noteTags: [UUID: String] = [:]
    /// Control is confirmed once per session: nil until a tile asks and the observer has not said yes yet.
    @Published var confirmingControl: String?
    private(set) var controlConfirmed = false
    /// Bumped by ⌘L; the notes bar focuses its field when it changes.
    @Published private(set) var noteFocusRequest = 0
    /// What the Session menu needs, republished only when it changes (not on every clock tick).
    @Published private(set) var commandContext = LabCommandContext()
    /// A short line a keyboard shortcut could not act on says (shown briefly over the room).
    @Published var hint: String?
    @Published private(set) var storageLine: StorageEstimateRules.Line?
    /// One calm line under the top bar (a problem, the disk, a take saved).
    @Published private(set) var notice: String?
    @Published private(set) var takeNotes: [ScreenroomNote] = []
    @Published private(set) var talkTarget: String?
    @Published var draft = "" { didSet { draftChanged(from: oldValue) } }
    /// Experimental (R44): run the gaze calibration on every device with a camera as each take starts (the session's option).
    let autoCalibrateGaze: Bool
    /// True in an off-screen render: nothing is connected, no timer runs, and the state is set by hand (`applyPreview`).
    let isPreview: Bool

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

    init(session: LabSessionSummary, file: LabSessionFile, folder: URL, hub: LabDeviceHub, preview: Bool = false) {
        self.session = session
        self.file = file
        self.folder = folder
        self.hub = hub
        self.isPreview = preview
        self.autoCalibrateGaze = file.calibrateGaze
        let names = LabTakeFiles.folderNames(for: file.devices.map(\.name))
        self.tiles = file.devices.indices.map { i in
            LabTile(device: file.devices[i], folderName: names[i], label: file.testerLabel(at: i))
        }
        router.recordCamera = file.recordCamera
        router.onClick = { [weak self] x, y, device in self?.clicked(x, y, device: device) }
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
        updateContext()
    }

    // MARK: Opening and closing

    func open() {
        guard !opened, !isPreview else { return }
        opened = true
        // A status can change what a tile says (a permission taken away) without changing any link.
        hub.$statuses.receive(on: RunLoop.main).sink { [weak self] _ in self?.syncLinks(); self?.objectWillChange.send() }.store(in: &bag)
        // The tiles' agent-update line.
        hub.$updatePhases.map { _ in () }.merge(with: hub.$latestRelease.map { _ in () })
            .receive(on: RunLoop.main).sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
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

    /// What a tile says about its device's agent. In a room the button is always faded: the device is in a session.
    func updateDisplay(for tile: LabTile) -> LabUpdateDisplay { hub.updateDisplay(for: tile.id) }

    func permissionNotice(for tile: LabTile) -> String? { hub.permissionNotice(for: tile.id) }
    func showSetupBlockReason(for tile: LabTile) -> String? { hub.showSetupBlockReason(for: tile.id) }
    func showSetup(on tile: LabTile) { hub.showSetup(id: tile.id) }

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
                (conn as? LabGazeSkipReporting)?.onGazeSkipped = { [weak self, weak tile] id in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard let self, let tile, self.gazeRuns[tile.id] == id else { return }
                            self.gazeRuns[tile.id] = nil; tile.calibratingGaze = false; tile.gaze = .cutShort
                        }
                    }
                }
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
            if word == .connected { tile.wasConnected = true }
        }
        updateContext()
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
            tile.gaze = completed ? .done : .cutShort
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
            let speaking = LabTileSpeechRules.isSpeaking(level: tile.level)
            if tile.speaking != speaking { tile.speaking = speaking }
            if tile.calibratingGaze, let began = tile.gazeStartedAt {
                let step = LabGazeTileRules.step(elapsed: Date().timeIntervalSince(began), dwellMs: LabGazePlan.dwellMs, total: LabGazePlan.points.count)
                if tile.gaze != .calibrating(step: step, total: LabGazePlan.points.count) {
                    tile.gaze = .calibrating(step: step, total: LabGazePlan.points.count)
                }
            }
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
        updateContext()
    }

    /// A click on a tester's screen, for the live feed (the last eight).
    private func clicked(_ x: Double, _ y: Double, device: String) {
        guard let tile = tiles.first(where: { $0.id == device }) else { return }
        tile.recentClicks = Array((tile.recentClicks + [LabClickDot(ms: nowMs(), x: x, y: y)]).suffix(8))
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
        taskProgress = LabTaskProgress(); taskLog = []; noteTags = [:]
        for tile in tiles { tile.gaze = .none; tile.recentClicks = [] }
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
        tile.gazeStartedAt = Date()
        tile.gaze = .calibrating(step: 1, total: LabGazePlan.points.count)
        connection(of: tile)?.send(.gazeCalibrate(id: id, points: LabGazePlan.points, dwellMs: LabGazePlan.dwellMs))
        // If the device never answers, the button comes back.
        DispatchQueue.main.asyncAfter(deadline: .now() + LabGazePlan.timeoutSeconds()) { [weak self, weak tile] in
            MainActor.assumeIsolated {
                guard let self, let tile, self.gazeRuns[tile.id] == id else { return }
                self.gazeRuns[tile.id] = nil; tile.calibratingGaze = false; tile.gaze = .cutShort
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
        taskProgress.runningIndex = nil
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
                // The calibration's measured error is known only now: a rough one says so on the tile.
                for tile in self.tiles where self.recordedIDs.contains(tile.id) && tile.gaze == .done {
                    if let data = try? Data(contentsOf: LabTakeFiles.gazeURL(device: tile.folderName, for: recorder.takeURL)),
                       let file = try? JSONDecoder().decode(LabGazeRules.File.self, from: data),
                       let error = file.calibration?.errorPercent { tile.gaze = .measured(errorPercent: error) }
                }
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

    private var pendingOutcome: LabTaskOutcome?

    var strip: LabTaskStrip { LabTaskStripRules.strip(tasks: file.tasks, progress: taskProgress, takeRunning: state.isRunning) }

    /// Starts `task` (ending the running one, Done).
    func startTask(_ task: LabTask) {
        guard state.isRunning else { return }
        for step in tasks.start(task) { apply(step) }
    }

    func startTask(at index: Int) {
        guard file.tasks.indices.contains(index) else { return }
        startTask(file.tasks[index])
    }

    /// Ends the running task with an outcome (Failed and Skipped come from the strip's menu).
    func endTask(outcome: LabTaskOutcome = .done) {
        guard state.isRunning else { return }
        pendingOutcome = outcome
        for step in tasks.end() { apply(step) }
        pendingOutcome = nil
    }

    /// The strip's button: start Task 1, or end the running task and start the next (the last one only ends).
    func nextTask() {
        let strip = self.strip
        guard strip.actionReason == nil, state.isRunning else { return }
        if let start = strip.start { startTask(at: start) } else if strip.endsRunning { endTask() }
    }

    private func apply(_ step: LabTaskTracker.Step) {
        switch step {
        case .start(let t):
            runningTask = t
            if let i = file.tasks.firstIndex(where: { $0.id == t.id }) { taskProgress.runningIndex = i }
            taskLog.append(LabTaskRecord(id: t.id, title: t.title, startMs: nowMs()))
            log(LabEventRules.task(true, task: t, at: nowMs()))
        case .end(let t):
            let outcome = pendingOutcome ?? .done
            if runningTask?.id == t.id { runningTask = nil }
            if let i = file.tasks.firstIndex(where: { $0.id == t.id }) { taskProgress.lastEndedIndex = i }
            if taskProgress.runningIndex == file.tasks.firstIndex(where: { $0.id == t.id }) { taskProgress.runningIndex = nil }
            if let i = taskLog.lastIndex(where: { $0.id == t.id && $0.endMs == nil }) { taskLog[i].endMs = nowMs(); taskLog[i].outcome = outcome }
            log(LabEventRules.task(false, task: t, at: nowMs(), outcome: outcome))
        }
    }

    var taskBlockReason: String? { LabTaskStripRules.menuReason(takeRunning: state.isRunning, hasTasks: !file.tasks.isEmpty) }

    // MARK: Notes

    var noteBlockReason: String? { LabNoteRules.blockReason(state: state) }

    private func draftChanged(from old: String) {
        // Stamped at the FIRST keystroke (the rule `SessionNotesBar` keeps).
        if old.isEmpty, !draft.isEmpty { draftStartMs = state.isRunning ? nowMs() : nil }
        if draft.isEmpty { draftStartMs = nil }
    }

    /// The index of the focused tile, nil in the grid.
    var focusedIndex: Int? { focused.flatMap { id in tiles.firstIndex { $0.id == id } } }

    /// Who the note being typed is about: `@2` at the start, else the focused tile.
    var draftTag: String? { LabNoteTagRules.chip(draft, labels: tiles.map(\.label), focusedIndex: focusedIndex) }

    func submitNote() {
        guard noteBlockReason == nil, let takeName else { return }
        let ms = draftStartMs ?? nowMs()
        let parsed = LabNoteTagRules.parse(draft, testerCount: tiles.count, focusedIndex: focusedIndex)
        guard let note = LabNoteRules.note(text: parsed.text, firstKeystrokeMs: ms, takeName: takeName) else { return }
        let device = parsed.testerIndex.flatMap { tiles.indices.contains($0) ? tiles[$0].id : nil }
        ScreenroomNotesFile.append(note, in: folder)
        log(LabEventRules.note(id: note.id.uuidString, at: ms, device: device))
        takeNotes.append(note)
        if let device { noteTags[note.id] = device }
        draft = ""
    }

    func requestNoteFocus() { noteFocusRequest += 1 }

    /// The notes about one tester (tagged to it), newest last, for the focused tile's live feed.
    func notes(about tile: LabTile) -> [ScreenroomNote] { takeNotes.filter { noteTags[$0.id] == tile.id } }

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

    // MARK: Commands (the Session menu, the keys and the buttons all come here)

    /// What the Session menu and the shortcuts need to word and gate each command.
    private func makeContext(focusing tile: LabTile? = nil) -> LabCommandContext {
        var c = LabCommandContext()
        c.state = state
        c.readyDevices = readyCount
        c.totalDevices = tiles.count
        c.testerLabels = tiles.map(\.label)
        let index = tile.flatMap { t in tiles.firstIndex { $0.id == t.id } } ?? focusedIndex
        c.focusedIndex = index
        if let i = index {
            let t = tiles[i]
            c.focusedConnected = t.isConnected
            c.focusedHasScreen = t.hasScreen
            c.focusedListening = !t.muted
            c.focusedInControl = t.inControl || t.controlPending
            c.focusedDrawing = t.drawing
        }
        c.strip = strip
        c.roomOpen = true
        return c
    }

    /// Why a button under `tile`'s picture is dimmed: the same answer the menu and the keys give, as if `tile` were focused.
    func reason(_ command: LabCommand, for tile: LabTile) -> String? {
        LabShortcutRules.reason(command, makeContext(focusing: tile))
    }

    func updateContext() {
        let next = makeContext()
        if next != commandContext { commandContext = next }
    }

    /// Runs a command, or says why it cannot (a one-line hint over the room, for a key pressed on something dimmed).
    func perform(_ command: LabCommand) {
        if let why = LabShortcutRules.reason(command, makeContext()) { hint = why; return }
        let focusedTile = focusedIndex.map { tiles[$0] }
        switch command {
        case .record: record()
        case .pause: pauseOrResume()
        case .stop: stop()
        case .nextTask: nextTask()
        case .focus1, .focus2, .focus3, .focus4:
            if let i = command.focusDigit.flatMap({ LabGridRules.focusIndex(forKey: $0, tileCount: tiles.count) }) { focused = tiles[i].id }
        case .backToGrid: focused = nil
        case .listen: if let t = focusedTile { setMuted(!t.muted, on: t) }
        case .draw: if let t = focusedTile { setDrawing(!t.drawing, on: t) }
        case .note: requestNoteFocus()
        case .control: if let t = focusedTile { toggleControl(on: t) }
        case .talkFocused, .talkAll, .newSession, .endSession: break   // held keys and window-level actions live elsewhere
        }
        updateContext()
    }

    /// Esc: control is released by the capture view itself; then the drawing tools close; then focus goes back to the grid.
    @discardableResult
    func escape() -> Bool {
        if let t = tiles.first(where: \.drawing) { closeDrawing(on: t); return true }
        if focused != nil { focused = nil; return true }
        return false
    }

    func toggleCameraHidden(on tile: LabTile) { tile.cameraHidden.toggle() }

    /// Flashes the device's name on its own screen. The call is `LabDeviceHub.identify`.
    func identify(_ tile: LabTile) {
        if !hub.identify(id: tile.id, testerLabel: tile.label) { notice = "Identify is not available yet. Check that \(tile.label)\u{2019}s laptop is the one you mean by its name: \(tile.device.name)." }
    }

    /// Off-screen renders: sets what a live room would have learned from the agents. Not used by the app.
    func applyPreview(state: LabTakeState = .idle, clockMs: Int = 0, takeName: String? = nil, runningTask: Int? = nil,
                      lastEnded: Int? = nil, notes: [ScreenroomNote] = [], storage: StorageEstimateRules.Line? = nil) {
        guard isPreview else { return }
        self.state = state; self.clockMs = clockMs; self.takeName = takeName
        taskProgress = LabTaskProgress(runningIndex: runningTask, lastEndedIndex: lastEnded)
        self.runningTask = runningTask.flatMap { file.tasks.indices.contains($0) ? file.tasks[$0] : nil }
        takeNotes = notes
        storageLine = storage
        updateContext()
    }

    // MARK: Per tile

    func setMuted(_ muted: Bool, on tile: LabTile) {
        tile.muted = muted
        router.monitor.setMuted(muted, device: tile.id)
    }

    /// The Control button: the first time in a session it asks ("Control Ana's MacBook? ..."), then goes ahead.
    func toggleControl(on tile: LabTile) {
        if tile.inControl || tile.controlPending { setControl(false, on: tile); return }
        guard tile.isConnected else { return }
        if controlConfirmed { setControl(true, on: tile) } else { confirmingControl = tile.id }
    }

    func confirmControl() {
        guard let id = confirmingControl, let tile = tiles.first(where: { $0.id == id }) else { confirmingControl = nil; return }
        controlConfirmed = true
        confirmingControl = nil
        setControl(true, on: tile)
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

    /// Done on the toolbar, or Esc: the tools close and the marks STAY on the tester's screen until cleared.
    func closeDrawing(on tile: LabTile) {
        tile.drawing = false
        tile.annotation.tool = .pointer
    }

    /// Clear under the tile: the marks go (it clears the device's overlay too).
    func clearMarks(on tile: LabTile) { tile.annotation.clear() }

    /// Whether any mark is on this tester's screen right now.
    func hasMarks(_ tile: LabTile) -> Bool { !tile.annotation.marks.isEmpty }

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
