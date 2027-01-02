//
//  LabControlRoomModel.swift
//
//  The fleet's state and actions (docs/specs/lab-machines.md; docs/specs/lab.md R24 to R27): one `LabTile` per paired
//  machine, its link and how much it streams (`LabStreamRules`), recording (Record, Pause, Stop: one or several machines
//  make a session), notes, talk-back, marks, take control and the event log. The decisions are in the `*Rules` files; this
//  file wires them to the connections (`LabAgentConnection`), the recorder (`LabRecorder`) and the screens: the Machines
//  grid, the machine windows and the menu bar.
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
    private var _recordMic = true
    /// Laptops this Mac is controlling: what is done there then is the crew's, not the tester's, and is not mapped.
    private var controlled: Set<String> = []
    private var talkLevel: (db: Double, at: Double) = (-120, 0)
    private let audioTally = LabTally("listen received")
    /// The newest full-size picture of each machine's running session: what a take may start from.
    private var latest: [String: [LabVideoTrack: LabPicture]] = [:]
    let monitor = LabMonitorMix()
    /// What happened on each machine's screen lately (the live heatmaps).
    private var heat: [String: LabLiveHeat] = [:]
    /// The camera watchers of the machines whose gaze is on.
    private var gazeTaps: [String: LabLiveGaze] = [:]
    /// Called on the main queue.
    var onSignal: ((LabDeviceSignal, String) -> Void)?
    /// A click on a tester's screen (0 to 1), on the main queue: the live feed's recent clicks.
    var onClick: ((Double, Double, String) -> Void)?
    /// What a website test and the app in front leave (`LabWebLog`), and what the model hears of the test, on the main queue.
    let webLog = LabWebLog()
    var onWeb: ((LabWebMessage, String) -> Void)?

    /// The session's "Record camera" option: off, the camera is shown but not written to the take.
    var recordCamera: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _recordCamera }
        set { lock.lock(); _recordCamera = newValue; lock.unlock() }
    }

    var recordMic: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _recordMic }
        set { lock.lock(); _recordMic = newValue; lock.unlock() }
    }

    func setControlled(_ on: Bool, device: String) {
        lock.lock(); if on { controlled.insert(device) } else { controlled.remove(device) }; lock.unlock()
    }

    var recorder: LabRecorder? {
        get { lock.lock(); defer { lock.unlock() }; return _recorder }
        set { lock.lock(); _recorder = newValue; lock.unlock() }
    }

    /// The machine is about to send another kind of picture: what it sent before no longer counts.
    func forget(_ device: String) {
        lock.lock(); latest[device] = nil; lock.unlock()
    }

    func setGaze(_ tap: LabLiveGaze?, device: String) {
        lock.lock(); gazeTaps[device] = tap; lock.unlock()
    }

    func liveHeat(of device: String) -> LabLiveHeat {
        lock.lock(); defer { lock.unlock() }
        return heat[device] ?? LabLiveHeat()
    }

    func noteGaze(_ sample: LabGazeSample, device: String) {
        lock.lock(); heat[device, default: LabLiveHeat()].gaze(atMs: sample.t, x: sample.x, y: sample.y); lock.unlock()
    }

    func trimHeat(of device: String, nowMs: Int) {
        lock.lock(); heat[device]?.trim(nowMs: nowMs); lock.unlock()
    }

    func has(_ track: LabVideoTrack, device: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return latest[device]?[track] != nil
    }

    /// Gives the recorder the pictures already here (a still screen sends no new one) and every one after.
    func attach(_ recorder: LabRecorder) {
        lock.lock(); defer { lock.unlock() }
        for (device, tracks) in latest {
            for (track, picture) in tracks where track == .screen || _recordCamera { recorder.picture(picture, track: track, device: device) }
        }
        _recorder = recorder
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

    /// The newest full screen picture (Newbie).
    func screenPicture(of device: String) -> LabPicture? {
        lock.lock(); defer { lock.unlock() }
        return latest[device]?[.screen]
    }

    func labPicture(_ picture: LabPicture, track: LabVideoTrack, device: String) {
        lock.lock()
        let port = ports[device].map { track == .screen ? $0.screen : $0.camera }
        let size = CGSize(width: CVPixelBufferGetWidth(picture.buffer), height: CVPixelBufferGetHeight(picture.buffer))
        if sizes[device]?[track] != size { sizes[device, default: [:]][track] = size }
        let recorder = _recorder
        // A grid preview's small picture never goes into a take: the take's writers take their size from the first frame.
        let preview = track == .screen && max(size.width, size.height) <= CGFloat(LabStreamRules.previewCeiling)
        let keep = track == .screen ? !preview : _recordCamera
        if !preview { latest[device, default: [:]][track] = picture }
        let tap = track == .camera ? gazeTaps[device] : nil
        lock.unlock()
        tap?.offer(picture)
        port?.show(picture.buffer)
        if track == .screen { LabThumbnailStore.shared.offer(picture.buffer, device: device) }
        if keep { recorder?.picture(picture, track: track, device: device) }
    }

    func labAudio(_ block: LabAudioBlock, device: String) {
        let db = PhoneMicRules.levelDB(block.samples)
        lock.lock(); levels[device] = (db, LabTakeClock.hostNow()); let recorder = _recordMic ? _recorder : nil; lock.unlock()
        audioTally.add("micBlocks \(device.prefix(8))")
        monitor.play(block.samples, device: device, captured: block.hostStart)
        recorder?.audio(block, device: device)
    }

    /// The control room's own microphone, for the talk pill.
    func noteTalkLevel(_ samples: [Float]) {
        let db = PhoneMicRules.levelDB(samples)
        lock.lock(); talkLevel = (db, LabTakeClock.hostNow()); lock.unlock()
    }

    func talkDB(now: Double = LabTakeClock.hostNow()) -> Double? {
        lock.lock(); defer { lock.unlock() }
        return now - talkLevel.at < 0.5 ? talkLevel.db : nil
    }

    func labSound(_ block: LabSoundBlock, device: String) {
        audioTally.add("soundBlocks \(device.prefix(8))")
        monitor.play(LabSoundRules.mono(block.samples), device: LabMonitorMix.soundKey(device))
        recorder?.sound(block, device: device)
    }

    func labInput(_ event: LabInputEvent, device: String) {
        recorder?.input(event, device: device)
        // Not in a paused take, so the live map shows what the player will.
        if recorder?.leavesOut(hostTime: event.hostTime, device: device) == true { return }
        let ms = Int((event.hostTime * 1000).rounded())
        lock.lock()
        if controlled.contains(device) { lock.unlock(); return }
        switch event.kind {
        case let .click(x, y): heat[device, default: LabLiveHeat()].click(atMs: ms, x: x, y: y)
        case let .move(x, y): heat[device, default: LabLiveHeat()].pointer(atMs: ms, x: x, y: y)
        case .key: break
        }
        lock.unlock()
        if case let .click(x, y) = event.kind {
            DispatchQueue.main.async { [weak self] in self?.onClick?(x, y, device) }
        }
    }

    func labSignal(_ signal: LabDeviceSignal, device: String) {
        DispatchQueue.main.async { [weak self] in self?.onSignal?(signal, device) }
    }

    func labWeb(_ message: LabWebMessage, device: String) {
        switch message {
        case let .event(testID, event, host, answered): webLog.event(testID: testID, event, host: host, answeredHost: answered, device: device)
        case let .activity(event, host): webLog.activity(event, host: host, device: device)
        case .ready(let fresh):
            // Here, in order: the new session's first app event is right behind.
            if fresh { webLog.sessionBegan(device: device) }
            DispatchQueue.main.async { [weak self] in self?.onWeb?(message, device) }
        case .state, .sessionLost: DispatchQueue.main.async { [weak self] in self?.onWeb?(message, device) }
        }
    }
}

struct LabClickDot: Equatable, Identifiable {
    var id = UUID()
    var ms: Int
    var x: Double
    var y: Double
}

@MainActor
final class LabTile: ObservableObject, Identifiable {
    @Published var device: LabSessionDevice
    /// The machine's name: on its card, its window and as its tester's label in a recording.
    var label: String { device.name }
    /// The device's name in file names. Set when a recording's session is made.
    var folderName: String
    let screenPort = LabPicturePort()
    let cameraPort = LabPicturePort()
    /// Greenroom's own drawing model, here pointed at a tile (marks in `LabMarkRules`' reference space).
    let annotation = ScreenAnnotationModel()
    weak var canvas: AnnotationCanvasView?
    var markState = LabMarkRules.State()
    var observation: AnyCancellable?

    /// The machine's id. `device` can be renamed; this never changes.
    nonisolated let id: String

    @Published var link: WifiLink = .notConnected
    /// What the running session sends, nil while none runs.
    @Published var stream: LabStreamLevel?
    /// In the running take.
    @Published var recorded = false
    @Published var roundTripMs: Int?
    /// Seconds since the machine was last heard, nil while it answers (`LabLivenessRules`).
    @Published var silentSeconds: Int?
    /// When the laptop was last heard, from the moment it is lost until it is back.
    var lostAt: Date?
    @Published var facts = LabMachineFacts()
    /// The keyboard and pointer are going to the tester (control mode, clicked into the picture).
    @Published var captured = false
    /// Taking control should fill the screen once the machine grants it.
    var wantsFullScreen = false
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
    /// A one-time line about this machine's keys, while it is up (`LabPlatformCopy.controlHint`).
    @Published var controlHint: String?
    @Published var problem: String?
    /// A permission the machine said it lacks when asked for something: the window offers to ask there.
    @Published var deniedPermission: SetupPermission?
    /// Control was refused for Accessibility: asked again by itself once it is allowed (value: fill the screen).
    var awaitingAccessibility: Bool?
    /// The permissions last heard of, to log what changed.
    var permissions: HelperPermissions?
    var linkIsDown = false
    /// "Input paused" has been said for this silence.
    var inputPauseTold = false
    var lostSources = Set<String>()
    /// Sources the device is starting again, with the stop's code.
    var resuming: [String: String] = [:]
    var observers = Set<AnyCancellable>()
    /// The device's volume, brightness and Bluetooth, nil until it says (an agent older than 0.1.3 never does).
    @Published var levels: LabDeviceLevels?
    /// The pen toolbar is showing and a tool is picked.
    @Published var drawing = false
    /// The Pointer tool is on: the observer's cursor over the picture is a laser pointer on their screen.
    @Published var pointing = false
    var pointerSend = LabPointerCoalescer()
    /// Gaze (experimental): where its calibration is; whether the camera or face has gone since; where they look.
    @Published var gaze: LabGazeTileState = .none
    @Published var gazeLost = false
    @Published var gazePoint: CGPoint?
    var gazeStartedAt: Date?
    /// The live heatmap over this machine's picture (seen only here), and the live gaze dot.
    /// What the live heatmap shows (CR47).
    @Published var heat = LabHeatShow()
    @Published var showGazeDot = false { didSet { if !showGazeDot { gazePoint = nil } } }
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

    init(device: LabSessionDevice, folderName: String) {
        self.id = device.id
        self.device = device
        self.folderName = folderName
        self.muted = true
    }

    var isConnected: Bool { link == .connected }
}

/// Where Stop was pressed: the question is asked there.
enum LabStopPlace: Equatable { case main, session, menu }

@MainActor
final class LabControlRoomModel: ObservableObject {
    let hub: LabDeviceHub
    let store: LabSessionStore
    /// The recording options of Settings, read when a recording starts.
    let options: () -> LabSessionOptions

    /// One per paired machine, in pairing order.
    @Published private(set) var tiles: [LabTile] = []
    /// What VoiceOver is told. Tests listen here.
    var announce: (String) -> Void = { LabAnnounce.post($0) }
    /// Who is testing on each laptop, as typed before the first recording (CR44).
    @Published var testerNames: [String: String] = [:]
    func testerName(_ id: String) -> String { (testerNames[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Intent to control, set by a card or the menu bar and taken by the machine window (value: fill the screen).
    @Published var controlRequests: [String: Bool] = [:]
    @Published private(set) var storageLine: StorageEstimateRules.Line?
    /// One calm line (a problem, the disk, a recording saved): how long each stays is `LabNoticeBoard`'s.
    @Published private(set) var noticeBoard = LabNoticeBoard()
    var notice: String? {
        get { noticeBoard.text }
        set { if let newValue { say(newValue) } else { noticeBoard.clear() } }
    }
    /// The clock notices are timed on. Tests pass their own.
    var noticeNow: () -> Double = { LabTakeClock.hostNow() }

    func say(_ text: String, about device: String? = nil, hold: LabNoticeHold? = nil) {
        let was = noticeBoard.text
        noticeBoard.say(text, device: device, hold: hold, now: noticeNow())
        if was != text, noticeSaid != text { announce(text) }
        noticeSaid = text
    }
    private var noticeSaid: String?

    func closeNotice() { noticeBoard.close() }
    func hoverNotice(_ over: Bool) { noticeBoard.hovered = over }
    func dropNews() { noticeBoard.dropNews() }
    /// A laptop's session is over: nothing about it is told again.
    func forgetNotices(of device: String) { noticeBoard.sessionEnded(device) }

    func tickNotices() {
        guard noticeBoard.text != nil else { return }
        var next = noticeBoard
        next.tick(now: noticeNow(), holds: stillHolds)
        if next != noticeBoard { noticeBoard = next }
        if noticeBoard.text == nil { noticeSaid = nil }
    }

    private func stillHolds(_ hold: LabNoticeHold) -> Bool {
        switch hold {
        case let .resuming(device, source): return tile(device)?.resuming[source] != nil
        case .silent(let device): return tile(device)?.silentSeconds != nil
        case .away(let devices): return state.isRunning && devices.contains { tile($0).map { $0.linkIsDown || !$0.isConnected || $0.silentSeconds != nil } ?? false }
        case .disk: return LabStorageRules.watchdog(freeBytes: freeBytes()) != .ok
        case .laptopDisk(let device): return LabLaptopDisk.words("", freeBytes: hub.info(for: device)?.diskFreeBytes) != nil
        }
    }
    /// A take has been saved: its name, its session folder and the recorded device folder names (the app writes it down).
    var onTakeSaved: ((String, URL, [String]) -> Void)?
    @Published private(set) var talkTarget: String?
    /// The machines being talked to, and the microphone's level (0 to 1) while they are.
    @Published private(set) var talkIDs = Set<String>()
    @Published private(set) var talkLevel = 0.0
    private var press = LabTalkPress()
    /// How long a talk (held or latched) waits for a machine that stopped answering, after the link rules have said so.
    static let talkLinkGrace = 3.0
    private var talkLostAt: [String: Double] = [:]
    /// True in an off-screen render: nothing is connected, no timer runs, and the state is set by hand (`applyPreview`).
    let isPreview: Bool

    /// The Machines grid is on screen.
    private var gridVisible = false
    /// Machines this Mac shut down: away, and not to be woken, until seen again.
    var turnedOff = Set<String>()
    /// The preview quality the running previews were asked with.
    private var previewQuality = LabPreviewQuality.stored()
    /// Machines whose preview is stopped for a moment (update, set-up window), until this time.
    private var suspended: [String: Date] = [:]
    /// What each linked machine was last asked to send.
    private var requested: [String: LabStreamLevel] = [:]
    /// Machines with a window of their own open.
    @Published private(set) var openWindows = Set<String>()
    /// The screen picked per machine. A device goes back to its main one when a session ends, so it is sent again.
    @Published private(set) var chosenDisplays: [String: UInt32] = [:]

    let router = LabMediaRouter()
    private let talkMic: LabTalkMicSource
    /// Tests stand in for the hub's connections.
    private let connectionOverride: ((String) -> LabAgentConnection?)?
    private lazy var talk = LabTalkSender(mic: talkMic, encoder: LabOpusTalkEncoder())
    /// How long Record waits for the full picture before starting without it (tests shorten it).
    var startTimeout = LabStartGate.timeout
    /// Free space where takes are written. Tests pass their own.
    let freeBytes: () -> Int64?
    /// Where the pictures arrive (tests feed it).
    var mediaSink: LabMediaSink { router }
    /// Website tests (`LabWebSession`).
    private(set) lazy var web = LabWebSession(fleet: self, log: router.webLog,
                                              capabilities: { [weak hub] in hub?.capabilities(for: $0) ?? [] })
    /// The observer's pointer in the running take (`LabObserverPointer.swift`).
    var pointerLog: LabObserverPointerLog?
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()
    /// The connection each linked tile holds, so a re-paired device (a new agent) is linked again.
    private var connected: [String: ObjectIdentifier] = [:]
    /// When each laptop last connected, on the notices' clock.
    private var connectedAt: [String: Double] = [:]
    private let fullScreen = LabFullScreenController()
    private var opened = false
    private var gazeCounter = 0
    private var gazeRuns: [String: String] = [:]      // device id -> calibration id in flight
    /// Per calibrated (or calibrating) machine: its camera watcher and what it last saw.
    private var liveGaze: [String: LabLiveGaze] = [:]
    private var gazeSeen: [String: (frame: Int?, face: Int?, readySince: Int)] = [:]
    private(set) var gazeFits: [String: LabGazeCalibration] = [:]
    /// What each calibration saw, for the pass with the larger model after a take.
    private(set) var gazeCaptures: [String: LabGazeCapture] = [:]
    /// Tests replace Vision with this.
    var makeLiveGaze: () -> LabLiveGaze = { LabLiveGaze() }
    /// The after-take gaze pass, and whether there is a model it can improve on the live gaze with.
    var gazeQueue = LabGazeQueue.shared
    var gazeModelAfterTake: () -> Bool = { LabGazeModels.installed(.h14) }

    init(hub: LabDeviceHub, store: LabSessionStore = LabSessionStore(), preview: Bool = false,
         options: @escaping () -> LabSessionOptions = { LabSessionOptions() },
         talkMic: LabTalkMicSource = LabTalkMic(), connections: ((String) -> LabAgentConnection?)? = nil,
         freeBytes: @escaping () -> Int64? = { LabRecorder.freeBytes(at: LabIdentity.recordingsDirectory()) }) {
        self.freeBytes = freeBytes
        self.talkMic = talkMic
        self.connectionOverride = connections
        self.hub = hub
        self.store = store
        self.isPreview = preview
        self.options = options
        router.onClick = { [weak self] x, y, device in self?.clicked(x, y, device: device) }
        router.onSignal = { [weak self] signal, device in self?.handle(signal, device: device) }
        router.onWeb = { [weak self] message, device in self?.web.handle(message, device: device) }
        let router = router
        talk.onVoice = { samples, start in
            router.noteTalkLevel(samples)
            router.recorder?.controlRoomAudio(samples, hostStart: start)
        }
        talkMic.onProblem = { [weak self] text in DispatchQueue.main.async { MainActor.assumeIsolated { self?.talkFailed(text) } } }
        hub.commandLog = { [weak self] command, id in self?.commandSent(command, on: id) ?? { _ in } }
        hub.networkLog = { [weak self] request, id in
            guard let self else { return }
            self.log(LabEventRules.network(request, at: self.nowMs(), device: id))
        }
        hub.stepLog = { [weak self] step, id in
            guard let self else { return }
            self.log(LabActionLog.step(step, at: self.nowMs(), device: id))
        }
        _ = take
        syncTiles(hub.machines)
    }

    /// The recording on this Mac. Its state is read through the room, so a screen watches one object.
    private(set) lazy var take: LabTake = {
        let take = LabTake(room: self)
        take.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        return take
    }()

    func tile(_ id: String) -> LabTile? { tiles.first { $0.id == id } }

    private func wire(_ tile: LabTile) {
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
        tile.$inControl.removeDuplicates().sink { [weak self] on in self?.router.setControlled(on, device: tile.id) }.store(in: &tile.observers)
        // The keyboard and the pen are set from several places (views included), so the log watches the values.
        tile.$captured.removeDuplicates().dropFirst().sink { [weak self, weak tile] on in
            MainActor.assumeIsolated { if let self, let tile { self.log(LabEventRules.simple(on ? .keyboardCaptured : .keyboardReleased, at: self.nowMs(), device: tile.id)) } }
        }.store(in: &tile.observers)
        tile.$drawing.removeDuplicates().dropFirst().sink { [weak self, weak tile] on in
            MainActor.assumeIsolated { if let self, let tile { self.log(LabEventRules.simple(on ? .drawOn : .drawOff, at: self.nowMs(), device: tile.id)) } }
        }.store(in: &tile.observers)
    }

    // MARK: The machines

    /// One tile per paired machine: added when paired, renamed in place, dropped when removed.
    func syncTiles(_ paired: [LabPairedDevice]) {
        let names = LabTakeFiles.folderNames(for: paired.map(\.name))
        var next: [LabTile] = []
        for (i, device) in paired.enumerated() {
            if let old = tile(device.id) {
                if old.device.name != device.name { old.device.name = device.name }
                if !old.recorded { old.folderName = names[i] }
                next.append(old)
            } else {
                let new = LabTile(device: LabSessionDevice(id: device.id, name: device.name), folderName: names[i])
                wire(new)
                next.append(new)
            }
        }
        for gone in tiles where !paired.contains(where: { $0.id == gone.id }) {
            // Said by whoever took it away, with why; this is for one that nobody did.
            laptopLeaving(gone.id, .removed)
            if talkTarget == gone.id { endTalk() }
            setControl(false, on: gone)
            fullScreen.close(tile: gone.id)
            release(gone)
            dropGaze(gone.id)
            web.forget(gone.id)
            connected[gone.id] = nil; requested[gone.id] = nil; openWindows.remove(gone.id)
        }
        if next.map(\.id) != tiles.map(\.id) { tiles = next }
    }

    private func release(_ tile: LabTile) {
        forgetNotices(of: tile.id)
        saidLowDisk.remove(tile.id)
        let conn = connection(of: tile)
        conn?.send(.sessionStop)
        conn?.disconnect()
    }

    // MARK: Who is looking

    func setGridVisible(_ visible: Bool) {
        guard visible != gridVisible else { return }
        gridVisible = visible
        applyStreams()
    }

    /// The laptops in a session window's column: each sends its small picture.
    private(set) var columnIDs: Set<String> = []
    func setColumn(_ ids: Set<String>) {
        guard ids != columnIDs else { return }
        columnIDs = ids
        applyStreams()
    }

    func windowOpened(_ id: String) {
        guard openWindows.insert(id).inserted else { return }
        applyStreams()
    }

    /// Closing a machine's window ends control, drawing and listening there.
    func windowClosed(_ id: String) {
        guard openWindows.remove(id) != nil else { return }
        if let tile = tile(id) {
            if talkTarget == id { endTalk() }
            tile.wantsFullScreen = false
            setControl(false, on: tile)
            closeDrawing(on: tile)
            setPointing(false, on: tile)
            setMuted(true, on: tile)
            fullScreen.close(tile: id)
        }
        applyStreams()
    }

    func isWindowOpen(_ id: String) -> Bool { openWindows.contains(id) }

    /// Stops a machine's preview for long enough for an update or its set-up window.
    private func suspend(_ id: String, seconds: TimeInterval) {
        suspended[id] = Date().addingTimeInterval(seconds)
        applyStreams()
    }

    private func streamLevel(for tile: LabTile) -> LabStreamLevel? {
        var i = LabStreamRules.Input()
        i.windowOpen = openWindows.contains(tile.id) || tile.controlPending || tile.inControl || newbieRunning.contains(tile.id)
        i.recording = tile.recorded
        i.listening = !tile.muted
        i.talking = tile.talking
        i.gridVisible = gridVisible
        i.column = columnIDs.contains(tile.id)
        i.gaze = tile.gaze.isActive
        i.website = web.holds(tile.id)
        i.suspended = hub.isUpdating(tile.id) || (suspended[tile.id].map { $0 > Date() } ?? false)
        return LabStreamRules.level(i)
    }

    /// Asks each linked machine for what it should send now.
    func applyStreams() {
        var busy = Set<String>()
        for tile in tiles {
            let want = streamLevel(for: tile)
            // Only a recording or a take control blocks an update; a preview or Listen is paused by `suspend` instead.
            if tile.recorded || tile.inControl || tile.controlPending || web.holds(tile.id) { busy.insert(tile.id) }
            guard connected[tile.id] != nil, let conn = connection(of: tile), requested[tile.id] != want else { continue }
            requested[tile.id] = want
            forgetResuming(tile)
            LabLog.log("stream \(tile.label) [\(tile.id)]: \(want.map(String.init(describing:)) ?? "none") (window=\(openWindows.contains(tile.id)) listening=\(!tile.muted) talking=\(tile.talking) recording=\(tile.recorded) grid=\(gridVisible))")
            router.forget(tile.id)
            tile.stream = nil
            tile.hasCamera = false
            let quality = LabStreamQuality.stored(machine: tile.id).settings
            if let want {
                conn.send(.sessionStart(name: session?.title ?? "Greenroom Lab", preview: want == .preview,
                                        fps: quality.fps, maxDimension: quality.maxWidth))
            }
            else { conn.send(.sessionStop); tile.level = 0 }
        }
        // A machine being recorded or controlled is not offered an update or its set-up window.
        if hub.sessionDevices != busy { hub.sessionDevices = busy }
        updateThisMacUse()
    }

    // MARK: This Mac

    /// Whether the machine has this at all (`LabDeviceHub.offers`).
    func offers(_ feature: LabMachineFeature, on id: String) -> Bool { hub.offers(feature, on: id) }
    var thisMacState: LabThisMacState? { hub.thisMac?.state }

    /// Its card's Start was pressed: it stays on until Turn off, or until the Machines page is left.
    @Published private(set) var thisMacPreviewing = false

    /// Start on its card, and Try again.
    func startThisMac() {
        thisMacPreviewing = true
        let state = hub.thisMac?.state, up = tile(LabThisMac.id)?.isConnected == true
        updateThisMacUse()
        if case .failed = state { hub.thisMac?.retry() }
        // Running and not reached: only a fresh pair of programs helps.
        else if state == .running, !up {
            tile(LabThisMac.id)?.problem = nil
            hub.thisMac?.restart()
        }
    }

    func stopThisMac() {
        guard thisMacPreviewing else { return }
        thisMacPreviewing = false
        applyStreams()
    }

    /// Its programs run only while something here uses it.
    private func updateThisMacUse() {
        guard let host = hub.thisMac, let tile = tile(LabThisMac.id) else { return }
        var use = LabThisMac.Use()
        use.windowOpen = openWindows.contains(tile.id)
        use.previewing = thisMacPreviewing
        use.recording = tile.recorded
        use.gaze = tile.gaze.isActive
        use.website = web.holds(tile.id)
        use.newbie = newbieRunning.contains(tile.id)
        host.setNeeded(use.needed)
    }

    // MARK: The recording on this Mac (`LabTake`)

    var session: LabSessionSummary? { take.session }
    var folder: URL? { take.folder }
    var file: LabSessionFile { take.file }
    var lastSaved: LabSessionSummary? { take.lastSaved }
    var ended: LabTakeEnd? { get { take.ended } set { take.ended = newValue } }
    var state: LabTakeState { take.state }
    var clockMs: Int { take.clockMs }
    var takeName: String? { take.takeName }
    var takes: [String] { take.takes }
    var noteTags: [UUID: String] { take.noteTags }
    var takeNotes: [ScreenroomNote] { take.takeNotes }
    var takeMarks: [UUID: LabNoteMark] { take.takeMarks }
    var lastMark: LabMarkReceipt? { take.lastMark }
    var sectionRuns: [String: LabSectionRun] { take.sectionRuns }
    var sectionNaming: LabSectionNaming? { take.sectionNaming }
    var stopQuestion: LabStopPlace? { take.stopQuestion }

    func record(_ ids: [String]) { take.record(ids) }
    func pauseOrResume() { take.pauseOrResume() }
    func askToStop(in place: LabStopPlace) { take.askToStop(in: place) }
    func answerStop(_ yes: Bool) { take.answerStop(yes) }
    func stopWithoutAsking() { take.stopWithoutAsking() }
    func laptopLeaving(_ id: String, _ why: LabDeparture) { take.laptopLeaving(id, why) }
    /// A recording on this Mac holds this machine.
    func isTaking(_ id: String) -> Bool { take.state != .idle && take.recordedIDs.contains(id) }
    func reloadTakes() { take.reloadTakes() }
    func nowMs() -> Int { take.nowMs() }
    func log(_ event: LabEvent) { take.log(event) }

    func showsSections(for tile: LabTile) -> Bool { take.showsSections(for: tile) }
    var sectionTiles: [LabTile] { take.sectionTiles }
    func addSectionBlockReason(on tile: LabTile) -> String? { take.addSectionBlockReason(on: tile) }
    func addSection(on tile: LabTile, everywhere: Bool = false, surface: UUID, now: Double = LabTakeClock.hostNow()) {
        take.addSection(on: tile, everywhere: everywhere, surface: surface, now: now)
    }
    func renameSection(_ id: String, on tile: LabTile, surface: UUID) { take.renameSection(id, on: tile, surface: surface) }
    func typeSectionName(_ words: String) { take.typeSectionName(words) }
    func finishSectionNaming(keep: Bool = true) { take.finishSectionNaming(keep: keep) }
    func removeSection(_ id: String, on tile: LabTile) { take.removeSection(id, on: tile) }
    func sectionRows(on tile: LabTile, surface: UUID) -> [LabMenuRow] { take.sectionRows(on: tile, surface: surface) }

    var noteBlockReason: String? { take.noteBlockReason }
    func noteStart() -> Int? { take.noteStart() }
    func submitNote(_ text: String, startedAt: Int?, device: String?) { take.submitNote(text, startedAt: startedAt, device: device) }
    func notes(about tile: LabTile) -> [ScreenroomNote] { take.notes(about: tile) }
    func markWho(_ scope: LabMarkScope) -> String? { take.markWho(scope) }
    @discardableResult
    func mark(_ tag: LabTag, scope: LabMarkScope, text: String = "", startedAt: Int? = nil, now: Date = Date()) -> LabMarkReceipt? {
        take.mark(tag, scope: scope, text: text, startedAt: startedAt, now: now)
    }
    @discardableResult
    func addWords(_ text: String, to receipt: LabMarkReceipt) -> Bool { take.addWords(text, to: receipt) }
    func undoMark(now: Date = Date()) { take.undoMark(now: now) }
    private func cancelStart() { take.cancelStart() }
    private func wallNow() -> Int { Int((Date().timeIntervalSince1970 * 1000).rounded()) }
    func renameTester(_ id: String, to typed: String) {
        let name = LabRenameRules.cleaned(typed) ?? ""
        testerNames[id] = name
        take.renameTester(id, to: name)
    }
    /// The Laptop segment as full screen shows it: the app's views are handed in (`LabModel`).
    var laptopCard: (LabTile, LabFullScreenLaptopState) -> AnyView = { _, _ in AnyView(EmptyView()) }
    /// For a laptop that records itself: its clock and sections in full screen, and whether it records now.
    var bookingEnds: ((String) -> Double?)?
    var labSections: (LabTile) -> (view: AnyView, recording: AnyPublisher<Bool, Never>)? = { _ in nil }
    func dropDiskNotice() { noticeBoard.drop(.disk) }

    // MARK: Website tests

    /// A test was opened or ended: the machines it holds keep their full session.
    func websiteChanged() {
        applyStreams()
        objectWillChange.send()
    }

    /// The salt kept with the recording session (`lab-session.json`), nil outside one.
    var sessionSalt: String? {
        get { session == nil ? nil : take.file.webSalt }
        set {
            guard let session, take.file.webSalt != newValue else { return }
            take.file.webSalt = newValue
            // Read again first: the file may have been written since (a take's view choices).
            var kept = store.file(in: session.folderName) ?? take.file
            kept.webSalt = newValue
            store.save(kept, in: session.folderName)
        }
    }

    // MARK: Opening and closing

    func open() {
        guard !opened, !isPreview else { return }
        opened = true
        hub.$paired.combineLatest(hub.$lab).receive(on: RunLoop.main).sink { [weak self] paired, lab in
            guard let self else { return }
            self.syncTiles(self.hub.machines(paired, lab: lab)); self.syncLinks()
        }.store(in: &bag)
        // A status can change what a card says (a permission taken away) without changing any link.
        hub.$statuses.receive(on: RunLoop.main).sink { [weak self] _ in self?.syncLinks() }.store(in: &bag)
        hub.$updatePhases.map { _ in () }.merge(with: hub.$latestRelease.map { _ in () })
            .receive(on: RunLoop.main).sink { [weak self] in self?.applyStreams(); self?.objectWillChange.send() }.store(in: &bag)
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
        fullScreen.close()
        if state == .starting { cancelStart() }
        for tile in tiles { setControl(false, on: tile) }
        tiles.forEach(release)
        connected = [:]; requested = [:]
        for tile in tiles { stopGaze(on: tile) }
        router.monitor.stop()
        talk.end()
    }

    /// What a tile says about its device's agent. In a room the button is always faded: the device is in a session.
    func updateDisplay(for tile: LabTile) -> LabUpdateDisplay { hub.updateDisplay(for: tile.id) }

    func family(of tile: LabTile) -> LabOSFamily { hub.family(for: tile.id) }
    func permissionNotice(for tile: LabTile) -> String? { hub.permissionNotice(for: tile.id) }
    func showSetupBlockReason(for tile: LabTile) -> String? { hub.showSetupBlockReason(for: tile.id) }
    func showSetup(on tile: LabTile) {
        guard showSetupBlockReason(for: tile) == nil else { return }
        // The set-up window never opens over a session, a preview included.
        suspend(tile.id, seconds: 90)
        logMachine(.machineSetup, on: tile.id)
        hub.showSetup(id: tile.id)
    }
    func update(_ tile: LabTile) {
        suspend(tile.id, seconds: 5)
        logMachine(.agentUpdate, on: tile.id)
        hub.update(id: tile.id)
    }

    func connection(of tile: LabTile) -> LabAgentConnection? { connectionOverride?(tile.id) ?? hub.connection(for: tile.id) }

    /// Opens a link to each machine on the network and drops one that is gone; a link that appears or goes during a take
    /// is logged (`device.connected`, `device.lost`).
    func syncLinks() {
        for tile in tiles {
            let status = hub.statuses[tile.id]
            let word = LabDeviceRules.link(for: status)
            // An agent is linked by us: found on the network (Ready) is enough to open the link.
            let wants = word == .connected || word == .ready
            if wants, let conn = connection(of: tile), connected[tile.id] != ObjectIdentifier(conn) {
                connected[tile.id] = ObjectIdentifier(conn)
                requested[tile.id] = nil
                conn.connect(sink: router)
                // A calibrated machine back on the network gets its grace again before "Recalibrate".
                if var seen = gazeSeen[tile.id] { seen.frame = nil; seen.face = nil; seen.readySince = Int((LabTakeClock.hostNow() * 1000).rounded()); gazeSeen[tile.id] = seen }
                (conn as? LabGazeSkipReporting)?.onGazeSkipped = { [weak self, weak tile] id in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard let self, let tile, self.gazeRuns[tile.id] == id else { return }
                            self.gazeRuns[tile.id] = nil
                            self.feedGaze(.skipped, tile)
                        }
                    }
                }
                if state.isRunning, !tile.linkIsDown { log(LabEventRules.device(connected: true, reason: "link opened", at: nowMs(), device: tile.id)) }
            } else if !wants, connected[tile.id] != nil {
                linkGone(tile)
                web.linkLost(tile.id)
                connected[tile.id] = nil
                requested[tile.id] = nil
                connection(of: tile)?.disconnect()
                gazeRuns[tile.id] = nil
                feedGaze(.disconnected, tile)
                tile.gazePoint = nil
                // The last picture stays: a lost link shows it frozen.
                tile.levels = nil
                tile.stream = nil
                tile.hasCamera = false; tile.level = 0; tile.roundTripMs = nil
                linkDown(tile, reason: word == .ready ? "link closed" : "not found on the network")
            }
            // Nobody to hear: the microphone does not stay open.
            if tile.talking, connected[tile.id] == nil { dropFromTalk(tile) }
            refreshFacts(tile)
            refreshSilence(tile)
            // The word is the link's: a real agent is `.connected` once its control link answered, so `wants` above does not set it.
            if tile.link != word { tile.link = word }
            if word == .connected { tile.wasConnected = true }
            notePermissions(hub.statuses[tile.id]?.permissions, on: tile)
        }
        checkTalkLinks()
        applyStreams()
        tellRecording()
        objectWillChange.send()
    }

    /// The card's and the window's facts, from the last status.
    private func refreshFacts(_ tile: LabTile) {
        let status = hub.statuses[tile.id]
        let reachable = status?.reachable ?? false
        if status?.linked == true { turnedOff.remove(tile.id) }
        let asleep = LabAwayRules.isAsleep(reachable: reachable, canWake: hub.canWake(tile.id), lastSeen: hub.paired.first { $0.id == tile.id }?.lastSeen,
                                           now: Date().timeIntervalSince1970, turnedOff: turnedOff.contains(tile.id))
        let facts = LabMachineInfoRules.facts(LabMachineFacts(model: tile.facts.model, asleep: asleep), info: status?.info, holder: status?.holder)
        if tile.facts != facts { tile.facts = facts }
        sayLowDisk(tile, free: status?.info?.diskFreeBytes)
    }

    /// Said once for each laptop of a session; closed, it stays closed.
    private func sayLowDisk(_ tile: LabTile, free: UInt64?) {
        guard tile.isConnected, tile.id != LabThisMac.id, !saidLowDisk.contains(tile.id),
              let words = LabLaptopDisk.words(tile.label, freeBytes: free) else { return }
        saidLowDisk.insert(tile.id)
        say(words, about: tile.id, hold: .laptopDisk(device: tile.id))
    }

    private var saidLowDisk: Set<String> = []

    /// Settings changed the preview quality: the protocol cannot change a running session, so each preview starts again.
    private func applyPreviewQuality() {
        let now = LabPreviewQuality.stored()
        guard now != previewQuality else { return }
        previewQuality = now
        for tile in tiles where requested[tile.id] == .preview {
            connection(of: tile)?.send(.sessionStop)
            requested[tile.id] = nil
        }
        applyStreams()
    }

    /// Types on a machine. The device types only for a host in control, so control is taken for the moment and given back.
    func typeText(_ text: String, on tile: LabTile) async -> LabCommandResult {
        guard hub.offers(.typeText, on: tile.id) else {
            return .failure(LabCommand.typeText(text).name, code: "this_mac", reason: LabThisMac.why)
        }
        if inputPaused(on: tile) {
            return .failure(LabCommand.typeText(text).name, code: "not_responding", reason: "\(tile.label) isn\u{2019}t responding.")
        }
        let had = tile.inControl
        if !had {
            setControl(true, on: tile)
            applyStreams()
            let end = Date().addingTimeInterval(10)
            while tile.controlPending, !tile.inControl, Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        defer { if !had { setControl(false, on: tile); applyStreams() } }
        guard tile.inControl else {
            return .failure(LabCommand.typeText(text).name, code: "no_control", reason: "Could not take control of \(tile.label).")
        }
        return await hub.run(.typeText(text), on: tile.id)
    }

    // MARK: What happened to a machine

    /// What a lost link ends. The session, Listen, Pointer, Draw and a running take stay as they were and pick up on the
    /// next link; marks are cleared, and control is not taken again by itself (the keyboard would go to them unasked).
    private func linkGone(_ tile: LabTile) {
        inSession.remove(tile.id); sessionStreams[tile.id] = nil; told[tile.id] = nil
        let tool = tile.annotation.tool
        wipeMarks(on: tile, why: "link lost")
        if tile.drawing { tile.annotation.tool = tool }
        tile.awaitingAccessibility = nil
        if tile.inControl || tile.controlPending { say("Control of \(tile.label) ended: the link was lost.", about: tile.id) }
        endControl(on: tile, sendToDevice: false)
        forgetResuming(tile)
    }

    /// Attempts end with the link or the session: a "resuming\u{2026}" line still up is out of date.
    private func forgetResuming(_ tile: LabTile) {
        for source in Array(tile.resuming.keys) { forgetResuming(source, on: tile) }
    }

    private func forgetResuming(_ source: String, on tile: LabTile) {
        guard tile.resuming.removeValue(forKey: source) != nil else { return }
        noticeBoard.drop(.resuming(device: tile.id, source: source))
    }

    /// A machine that stops answering is logged at the moment it was last heard; the take goes on.
    private func refreshSilence(_ tile: LabTile) {
        let status = hub.statuses[tile.id]
        let since = status?.silentSince
        let seconds = since.map { LabLivenessRules.seconds(since: $0, now: LabTakeClock.hostNow()) }
        let was = tile.silentSeconds
        if let since, tile.lostAt == nil { tile.lostAt = Date().addingTimeInterval(since - LabTakeClock.hostNow()) }
        if was != seconds { tile.silentSeconds = seconds }
        if since == nil { tile.inputPauseTold = false }
        if let since {
            if tile.roundTripMs != nil { tile.roundTripMs = nil }
            if was == nil {
                linkDown(tile, reason: "lost contact", at: take.ms(at: since))
                if tile.inControl || tile.pointing { _ = inputPaused(on: tile) }
                announce(LabAnnounce.notResponding(tile.label, inputPaused: tile.inputPauseTold))
            }
        } else if was != nil, status?.linked == true {
            linkUp(tile)
        }
    }

    /// True: `tile` is not answering, so input for it is dropped (`LabInputGate`). Says so once per silence.
    private func inputPaused(on tile: LabTile) -> Bool {
        guard tile.silentSeconds != nil else { return false }
        if !tile.inputPauseTold {
            tile.inputPauseTold = true
            say("\(tile.label) isn\u{2019}t responding; input paused", about: tile.id, hold: .silent(device: tile.id))
        }
        return true
    }

    func linkDown(_ tile: LabTile, reason: String, at ms: Int? = nil) {
        if tile.lostAt == nil { tile.lostAt = Date() }
        guard !tile.linkIsDown else { return }
        tile.linkIsDown = true
        log(LabEventRules.simple(.linkLost, at: ms ?? nowMs(), device: tile.id, reason: reason))
    }

    private func linkUp(_ tile: LabTile) {
        tile.lostAt = nil
        guard tile.linkIsDown else { return }
        tile.linkIsDown = false
        log(LabEventRules.simple(.linkRegained, at: nowMs(), device: tile.id))
    }

    /// Logs what was allowed or taken away, and asks for control again once Accessibility arrives.
    private func notePermissions(_ now: HelperPermissions?, on tile: LabTile) {
        guard let now else { return }
        let before = tile.permissions
        tile.permissions = now
        if let before, before != now {
            for p in SetupPermission.allCases where p.allowed(before) != p.allowed(now) {
                log(LabEventRules.simple(p.allowed(now) ? .permissionGranted : .permissionDenied, at: nowMs(), device: tile.id, detail: p.wireName))
            }
        }
        if let denied = tile.deniedPermission, denied.allowed(now) { tile.deniedPermission = nil }
        if let fullScreen = tile.awaitingAccessibility, now.accessibility, before?.accessibility != true, tile.isConnected {
            tile.awaitingAccessibility = nil
            takeControl(of: tile, fullScreen: fullScreen)
        }
    }

    /// Input Monitoring is a macOS permission; other systems have nothing to ask for.
    func askForInput(_ tiles: [LabTile]) {
        for tile in tiles where LabPlatformCopy.isMacLike(hub.family(for: tile.id)) {
            Task { await askPermission(.inputMonitoring, on: tile) }
        }
    }

    /// Asks the tester's Mac to show its prompt (or card) for `permission`.
    @discardableResult
    func askPermission(_ permission: SetupPermission, on tile: LabTile) async -> LabCommandResult {
        let result = await hub.run(.askPermission(permission), on: tile.id)
        say(LabAskRules.words(result, permission: permission, name: tile.label, family: hub.family(for: tile.id)), about: tile.id)
        return result
    }

    // MARK: The take's log of commands

    /// Called as a command goes out; the closure logs it with its answer, stamped when it was sent.
    private func commandSent(_ command: LabCommand, on id: String) -> (LabCommandResult) -> Void {
        guard !LabActionLog.entry(for: command).automatic, state.isRunning else { return { _ in } }
        let ms = nowMs(), wall = wallNow(), take = takeName
        return { [weak self] result in
            guard let self, self.takeName == take else { return }
            var event = LabActionLog.event(for: command, result: result, at: ms, device: id)
            event.payload.wall = wall
            self.log(event)
        }
    }

    /// A confirmed Restart, Shut down or Log out on a recorded machine stops the take before it is sent: noted first.
    func logBeforeStopping(_ command: LabCommand, on ids: [String]) {
        for id in ids { log(LabActionLog.event(for: command, result: nil, at: nowMs(), device: id)) }
    }

    /// Wake, Identify, Show setup, Update: no command, still something the observer did.
    func logMachine(_ kind: LabEventKind, on id: String, detail: String? = nil) {
        log(LabEventRules.simple(kind, at: nowMs(), device: id, detail: detail))
    }

    func handle(_ signal: LabDeviceSignal, device: String) {
        guard let tile = tiles.first(where: { $0.id == device }) else { return }
        defer { tellRecording() }
        switch signal {
        case .sessionStreams(let streams): sessionStreams[device] = Set(streams)
        case .connected: tile.problem = nil; connectedAt[device] = noticeNow(); linkUp(tile)
        case .streaming(let preview):
            linkUp(tile)
            // A new full session says again whether there is a camera.
            if !preview { tile.lostSources.subtract(["camera", "input"]) }
            tile.stream = preview ? .preview : .full
            // A session new or started again: its agent knows nothing of the recording yet.
            if preview { inSession.remove(device) } else { inSession.insert(device) }
            told[device] = nil
            tile.problem = nil
            if !preview, tile.controlPending { connection(of: tile)?.send(.control(on: true)) }
            if !preview, let display = chosenDisplays[tile.id] { Task { await showChosen(display, on: tile) } }
        case .lost(let words):
            let reason = LabThisMac.failure(words, on: device)
            tile.problem = reason
            tile.stream = nil
            linkGone(tile)
            web.linkLost(tile.id)
            linkDown(tile, reason: reason)
        case .problem(let text): tile.problem = LabThisMac.failure(text, on: device)
        case let .interrupted(name, code):
            // No problem on the tile: the last picture stays while it starts again.
            if name == "screen" { tile.problem = nil }
            tile.resuming[name] = code ?? ""
            say(LabResumeRules.interrupted(machine: tile.label, source: name, code: code), about: device, hold: .resuming(device: device, source: name))
            log(LabEventRules.captureStopped(source: name, code: code, at: nowMs(), device: device))
        case .resumed(let name):
            // Also how a source comes back after a refused permission was allowed again.
            if name == "screen" { tile.problem = nil }
            tile.lostSources.remove(name)
            noticeBoard.drop(.resuming(device: device, source: name))
            say(LabResumeRules.resumed(machine: tile.label, source: name, stoppedCode: tile.resuming.removeValue(forKey: name)), about: device)
            log(LabEventRules.captureResumed(source: name, at: nowMs(), device: device))
        case let .networkRestored(detail, offSeconds, age):
            if LabLateNotice.shows(age: age, sinceConnect: connectedAt[device].map { noticeNow() - $0 }) {
                say(LabResumeRules.networkRestored(machine: tile.label, detail: detail, offSeconds: offSeconds), about: device)
            }
            if let at = LabLateNotice.logMs(age: age, nowMs: nowMs()) {
                log(LabEventRules.networkRestored(detail: detail, offSeconds: offSeconds, at: at, device: device))
            }
        case .source(let name, let connected, let detail):
            forgetResuming(name, on: tile)
            if connected {
                if tile.problem != nil, name == "screen" || name == "helper" { tile.problem = nil }
            } else if name == "screen" || name == "helper" {
                tile.problem = detail
            } else if let detail {
                say(detail, about: device)
            }
            let returned = connected && tile.lostSources.remove(name) != nil
            if !connected { tile.lostSources.insert(name) }
            if returned {
                log(LabEventRules.simple(name == "helper" ? .helperRestarted : .deviceReconnected, at: nowMs(), device: device, detail: name))
            } else if name != "speaker" || !connected {
                log(LabEventRules.device(connected: connected, reason: connected ? (detail.map { "\(name): \($0)" } ?? name) : "\(name) lost", at: nowMs(), device: device))
            }
        case .controlStarted:
            guard tile.controlPending else { return }
            sayControlHint(on: tile)   // before `inControl`: full screen reads it as it takes the keyboard
            tile.controlPending = false; tile.inControl = true
            tile.deniedPermission = nil; tile.awaitingAccessibility = nil
            log(LabEventRules.control(.controlStart, at: nowMs(), device: tile.id))
        case let .controlDenied(why, missing):
            let fullScreen = tile.wantsFullScreen
            tile.controlPending = false
            tile.wantsFullScreen = false
            say(why, about: device)
            if let missing {
                tile.deniedPermission = missing
                if missing == .accessibility { tile.awaitingAccessibility = fullScreen }
            }
            log(LabEventRules.simple(.controlDenied, at: nowMs(), device: tile.id, detail: missing?.wireName, reason: why))
        case .levels(let levels):
            tile.levels = levels.isEmpty || !hub.offers(.sound, on: device) ? nil : levels
        case let .gazeCalibrated(id, dots, completed):
            guard gazeRuns[device] == id else { return }
            gazeRuns[device] = nil
            take.logCalibration(dots, device: device)
            feedGaze(.dots(completed: completed), tile)
            guard completed, let tap = liveGaze[device] else { return }
            let shown = dots.map { LabGazeDot(x: $0.x, y: $0.y, startMs: Int(($0.startHost * 1000).rounded()), endMs: Int(($0.endHost * 1000).rounded())) }
            tap.finishCalibration(dots: shown, aspect: Double(tile.screenAspect)) { [weak self, weak tile, weak tap] fit, capture in
                MainActor.assumeIsolated {
                    // A newer calibration, or gaze turned off, makes this answer stale.
                    guard let self, let tile, let tap, self.liveGaze[device] === tap, tile.gaze == .fitting else { return }
                    self.gazeFits[device] = fit
                    self.gazeCaptures[device] = fit == nil ? nil : capture
                    self.feedGaze(.fitted(errorPercent: fit?.errorPercent), tile)
                }
            }
        }
    }

    // MARK: The 10 Hz tick

    private func tick() {
        let host = LabTakeClock.hostNow()
        take.tick(host: host)
        pointerLog?.flush()
        for (id, until) in suspended where until <= Date() { suspended[id] = nil; applyStreams() }
        for tile in tiles {
            lookAtGaze(tile, nowMs: Int((host * 1000).rounded()))
            if tile.silentSeconds != nil || hub.statuses[tile.id]?.silentSince != nil { refreshSilence(tile) }
            tile.level = LabAudioRules.meter(db: router.level(of: tile.id, now: host))
            let speaking = LabTileSpeechRules.isSpeaking(level: tile.level)
            if tile.speaking != speaking { tile.speaking = speaking }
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
        if talkTarget != nil { talkLevel = LabAudioRules.meter(db: router.talkDB()); checkTalkLinks(now: host) }
        refreshStorage()
        refreshRoundTrips()
        tickNotices()
        trimHeat(nowMs: Int((host * 1000).rounded()))
    }

    private var lastHeatTrim = 0
    private func trimHeat(nowMs: Int) {
        guard nowMs - lastHeatTrim > 5000 else { return }
        lastHeatTrim = nowMs
        for tile in tiles { router.trimHeat(of: tile.id, nowMs: nowMs) }
    }

    // MARK: Live heatmaps (seen only on this Mac)

    /// The map over a live machine now: this recording's, or the last five minutes' when nothing records.
    func liveHeatPoints(_ tile: LabTile, _ kind: LabHeatmapMode, nowMs: Int = Int((LabTakeClock.hostNow() * 1000).rounded())) -> [LabHeatPoint] {
        router.liveHeat(of: tile.id).points(kind, nowMs: nowMs, fromMs: tile.heat.since.fromMs(nowMs: nowMs))
    }

    private var lastRoundTrip = Date.distantPast

    private func refreshRoundTrips() {
        guard Date().timeIntervalSince(lastRoundTrip) > 2 else { return }
        lastRoundTrip = Date()
        applyPreviewQuality()
        for tile in tiles {
            refreshFacts(tile)
            let ms = tile.isConnected && tile.silentSeconds == nil ? hub.roundTripMs(for: tile.id) : nil
            if tile.roundTripMs != ms { tile.roundTripMs = ms }
        }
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
        let devices = state.isRunning ? take.recordedIDs.count : max(1, min(readyCount, LabDeviceRules.maxDevicesPerSession))
        storageLine = LabStorageRules.line(freeBytes: free, devices: devices)
    }

    // MARK: Console

    var readyCount: Int { tiles.filter(\.isConnected).count }

    /// Why these machines cannot be recorded now, nil when they can.
    func recordBlockReason(_ ids: [String]) -> String? {
        // A lab laptop records itself: this Mac never records it instead (CR46).
        if let id = ids.first(where: savedOnLaptop) { return LabLiveRecordRules.onLaptop(tile(id)?.label ?? "This laptop") }
        let picked = ids.compactMap(tile)
        let live = picked.filter(isAnswering), away = picked.filter { $0.silentSeconds != nil }
        // One laptop that is lost is said as on Lab's pages, and is not recorded.
        if picked.count == 1, !state.isRunning, state != .starting, state != .saving, let words = lostWords(picked[0]) {
            return "\(words). \(LabLivenessRules.lostCheck)"
        }
        if let why = LabRecordRules.blockReason(names: picked.map(\.label), connected: live.count + away.count,
                                                running: state.isRunning || state == .starting, saving: state == .saving) { return why }
        // A silent machine joins a take; it cannot be the whole of one.
        if live.isEmpty { return away.count == 1 ? "\(away[0].label) isn\u{2019}t responding." : "None of these machines is responding." }
        return nil
    }

    /// "Lab-01 has not been heard since 12:11", while it is lost. Not This Mac.
    func lostWords(_ tile: LabTile) -> String? {
        guard tile.id != LabThisMac.id, !isAnswering(tile), let since = tile.lostAt else { return nil }
        return LabLivenessRules.lost(tile.label, since: since)
    }

    func isAnswering(_ tile: LabTile) -> Bool { tile.isConnected && tile.silentSeconds == nil }

    /// Record all: every connected machine.
    var recordAllBlockReason: String? { recordBlockReason(recordAllIDs) }

    /// The laptop in this tile records itself, by the lab's order; set by `LabModel`.
    var savedOnLaptop: (String) -> Bool = { _ in false }

    /// What Record all records: This Mac only when it is picked itself (R54).
    var recordAllIDs: [String] { LabThisMac.forAll(tiles.map(\.id)) }

    var recordedTiles: [LabTile] { tiles.filter(\.recorded) }

    /// True when this machine's clicks and pointer are not reaching this Mac (`LabInputRules`).
    func inputUnavailable(_ tile: LabTile) -> Bool {
        LabInputRules.unavailable(permission: tile.permissions?.input, lost: tile.lostSources.contains("input"))
    }

    /// Recorded machines that are sending no clicks or pointer, for the warning beside the record controls.
    var recordedWithoutInput: [LabTile] { recordedTiles.filter { $0.isConnected && inputUnavailable($0) } }

    // MARK: Gaze (experimental, R44)

    /// Why a device cannot be calibrated now, nil when it can. No take is needed: the camera session starts by itself.
    func gazeBlockReason(for tile: LabTile) -> String? {
        // The laptop does not tell a member where it drew the dots, so the calibration cannot be fitted here.
        if savedOnLaptop(tile.id) { return "Live gaze does not work on a lab\u{2019}s laptop yet." }
        if !tile.isConnected { return "\(tile.device.name) is not connected." }
        switch tile.gaze {
        case .calibrating, .fitting: return "The calibration is on \(tile.device.name)\u{2019}s screen now."
        case .waitingCamera, .waitingPermission: return LabGazeText.status(tile.gaze, machine: tile.label)
        default: return nil
        }
    }

    /// Calibrating is not live gaze: a lab laptop shows the dots itself and notes them in its recording, so it is offered
    /// when the website offers it (`ready.caps` has `calibrate`, and there is a camera).
    func offersCalibration(_ tile: LabTile) -> Bool {
        !savedOnLaptop(tile.id) || (hub.capabilities(for: tile.id).names.contains("calibrate") && tile.permissions?.camera != false)
    }

    func calibrationBlockReason(for tile: LabTile) -> String? {
        guard savedOnLaptop(tile.id) else { return gazeBlockReason(for: tile) }
        return tile.isConnected ? nil : "\(tile.device.name) is not connected."
    }

    /// One click: the camera session starts, then the dots show on the tester's screen (`lookAtGaze`).
    func calibrateGaze(on tile: LabTile) {
        guard offersCalibration(tile), calibrationBlockReason(for: tile) == nil else { return }
        if savedOnLaptop(tile.id) {
            connection(of: tile)?.send(.gazeCalibrate(id: "laptop", points: [], dwellMs: 0))
            return
        }
        let tap = liveGaze[tile.id] ?? makeLiveGaze()
        let id = tile.id
        tap.onFrame = { [weak self, weak tap] ms, face, sample in
            DispatchQueue.main.async { MainActor.assumeIsolated { guard let self, let tap, self.liveGaze[id] === tap else { return }
                self.gazeFrame(device: id, ms: ms, face: face, sample: sample) } }
        }
        liveGaze[id] = tap
        gazeFits[id] = nil
        gazeCaptures[id] = nil
        tile.gazeLost = false
        tile.gazePoint = nil
        router.setGaze(tap, device: id)
        log(LabEventRules.gaze(.gazeStart, at: nowMs(), device: id))
        feedGaze(.request(nowMs: Int((LabTakeClock.hostNow() * 1000).rounded())), tile)
    }

    /// Every selected machine that can be.
    func calibrateGaze(on ids: [String]) { ids.compactMap(tile).forEach(calibrateGaze(on:)) }

    func stopGaze(on tile: LabTile) {
        gazeRuns[tile.id] = nil
        feedGaze(.off, tile)
        dropGaze(tile.id)
        tile.gazeLost = false; tile.gazePoint = nil; tile.showGazeDot = false
    }

    private func dropGaze(_ id: String) {
        router.setGaze(nil, device: id)
        liveGaze[id] = nil; gazeSeen[id] = nil; gazeFits[id] = nil; gazeCaptures[id] = nil; gazeRuns[id] = nil
    }

    /// Moves a tile's gaze on (`LabGazeFlow`), logs how it ended, and changes what the machine sends when that changes.
    func feedGaze(_ input: LabGazeFlow.Input, _ tile: LabTile) {
        let old = tile.gaze
        let step = LabGazeFlow.next(old, input, total: LabGazePlan.points.count)
        if step.state != old { tile.gaze = step.state }
        if step.send { sendCalibration(tile) }
        if step.state != old {
            switch step.state {
            case .ready(let e):
                gazeSeen[tile.id] = (nil, nil, Int((LabTakeClock.hostNow() * 1000).rounded()))
                log(LabEventRules.gaze(.gazeDone, at: nowMs(), device: tile.id, reason: LabGazeQuality.of(errorPercent: e).rawValue))
            case .failed(let why):
                log(LabEventRules.gaze(.gazeFailed, at: nowMs(), device: tile.id, reason: why.rawValue))
            default: break
            }
        }
        if step.state.isActive != old.isActive { applyStreams() }
    }

    private func sendCalibration(_ tile: LabTile) {
        gazeCounter += 1
        let id = "g\(gazeCounter)"
        gazeRuns[tile.id] = id
        tile.gazeStartedAt = Date()
        liveGaze[tile.id]?.beginCalibration()
        connection(of: tile)?.send(.gazeCalibrate(id: id, points: LabGazePlan.points, dwellMs: LabGazePlan.dwellMs))
        // If the device never answers, the button comes back.
        DispatchQueue.main.asyncAfter(deadline: .now() + LabGazePlan.timeoutSeconds()) { [weak self, weak tile] in
            MainActor.assumeIsolated {
                guard let self, let tile, self.gazeRuns[tile.id] == id else { return }
                self.gazeRuns[tile.id] = nil
                self.feedGaze(.noAnswer, tile)
            }
        }
    }

    /// The 10 Hz look at one machine's gaze.
    private func lookAtGaze(_ tile: LabTile, nowMs: Int) {
        switch tile.gaze {
        case .waitingCamera, .waitingPermission:
            feedGaze(.look(cameraReady: tile.stream == .full && router.has(.camera, device: tile.id),
                           permissionMissing: hub.statuses[tile.id]?.permissions?.camera == false, nowMs: nowMs), tile)
        case .calibrating:
            if let began = tile.gazeStartedAt {
                let step = LabGazeTileRules.step(elapsed: Date().timeIntervalSince(began), dwellMs: LabGazePlan.dwellMs, total: LabGazePlan.points.count)
                let now = LabGazeTileState.calibrating(step: step, total: LabGazePlan.points.count)
                if tile.gaze != now { tile.gaze = now }
            }
        case .ready:
            let seen = gazeSeen[tile.id]
            let lost = tile.isConnected && LabGazeHealth.isLost(lastFrameMs: seen?.frame, lastFaceMs: seen?.face, sinceMs: seen?.readySince ?? nowMs, nowMs: nowMs)
            if tile.gazeLost != lost { tile.gazeLost = lost; if lost { tile.gazePoint = nil } }
        default: break
        }
    }

    /// One analysed camera frame, on the main queue.
    private func gazeFrame(device: String, ms: Int, face: Bool, sample: LabGazeSample?) {
        guard let tile = tile(device) else { return }
        if var seen = gazeSeen[device] {
            seen.frame = ms
            if face { seen.face = ms }
            gazeSeen[device] = seen
        }
        guard let sample, tile.gaze.isReady else { return }
        router.noteGaze(sample, device: device)
        if tile.showGazeDot { tile.gazePoint = CGPoint(x: sample.x, y: sample.y) }
        take.noteGaze(sample, device: device, hostMs: ms, recorded: tile.recorded)
    }

    // MARK: What the laptop says (M7)

    /// Laptops whose full session has started on the present link, and the streams it named. Before that the agent
    /// answers `no_session`, and it forgets what it was told with the session and with the link.
    private var inSession = Set<String>()
    private var sessionStreams: [String: Set<String>] = [:]
    /// What each laptop's session was last told is being recorded.
    private var told: [String: LabHostCommand] = [:]

    /// Brings every laptop that takes `recording.state` up to date: said when what it should show changes, never twice.
    func tellRecording() {
        for tile in tiles {
            guard inSession.contains(tile.id), connected[tile.id] != nil, let connection = connection(of: tile),
                  hub.capabilities(for: tile.id).names.contains(LabRecordingStateWords.capability) else { continue }
            let want: LabHostCommand? = state == .recording && tile.recorded ? recordingNow(of: tile) : nil
            guard want != told[tile.id] else { continue }
            connection.send(want ?? .recordingState(on: false, screen: false, camera: false, mic: false, sound: false))
            told[tile.id] = want
        }
    }

    /// What is written to disk for this laptop: the session's streams, less what the take leaves out or has lost.
    private func recordingNow(of tile: LabTile) -> LabHostCommand {
        let streams = sessionStreams[tile.id]
        func written(_ stream: String, allowed: Bool?, assumed: Bool = true) -> Bool {
            (streams?.contains(stream) ?? assumed) && allowed != false && !tile.lostSources.contains(stream)
        }
        return .recordingState(on: true, screen: true,
                               camera: router.recordCamera && written("camera", allowed: tile.permissions?.camera),
                               mic: router.recordMic && written("mic", allowed: tile.permissions?.mic),
                               sound: written("sound", allowed: nil, assumed: hub.capabilities(for: tile.id).has(.systemAudio)))
    }

    // MARK: Talk-back

    /// Hold to talk to one machine.
    func beginTalk(to id: String) { beginTalk(to: [id]) }

    /// Hold to talk to several (Talk to all, or the selection).
    func beginTalk(to ids: [String]) {
        guard talkTarget == nil else { return }
        let talkable = ids.compactMap(tile).filter { hub.offers(.talk, on: $0.id) }
        let picked = talkable.filter(isAnswering)
        guard !picked.isEmpty else {
            if let silent = talkable.first(where: { $0.silentSeconds != nil }) { say("\(silent.label) isn\u{2019}t responding.", about: silent.id) }
            return
        }
        let target = picked.count == 1 ? picked[0].id : LabEventRules.allTarget
        talkTarget = target
        talkIDs = Set(picked.map(\.id))
        var connections: [LabAgentConnection] = []
        for tile in picked { if let c = connection(of: tile) { tile.talking = true; connections.append(c) } }
        LabLog.log("talk begin: \(picked.map { "\($0.label) [\($0.id)] stream=\($0.stream.map(String.init(describing:)) ?? "none")" }.joined(separator: ", ")) connections=\(connections.count)")
        applyStreams()
        log(LabEventRules.talk(true, to: picked.map(\.id), at: nowMs()))
        talk.begin(to: connections)
    }

    func endTalk() {
        press.reset()
        guard talkTarget != nil else { return }
        let ids = Array(talkIDs)
        talkTarget = nil
        talkIDs = []
        talkLevel = 0
        talkLostAt = [:]
        LabLog.log("talk end")
        for tile in tiles where tile.talking { tile.talking = false }
        log(LabEventRules.talk(false, to: ids, at: nowMs()))
        talk.end()
        applyStreams()
    }

    /// A talk whose machine stops answering goes on for `talkLinkGrace`, so a short drop changes nothing. After that the
    /// machine is out of it (the last one out ends the talk and closes the microphone), held or latched alike, and it does
    /// not start again by itself: the observer presses Talk again.
    func checkTalkLinks(now: Double = LabTakeClock.hostNow()) {
        guard talkTarget != nil else { return }
        for tile in tiles where talkIDs.contains(tile.id) {
            guard tile.linkIsDown || !tile.isConnected || tile.silentSeconds != nil else { talkLostAt[tile.id] = nil; continue }
            let since = talkLostAt[tile.id] ?? now
            talkLostAt[tile.id] = since
            if now - since >= Self.talkLinkGrace { dropFromTalk(tile) }
        }
    }

    func dropFromTalk(_ tile: LabTile) {
        guard talkIDs.contains(tile.id) else { return }
        say("Talk to \(tile.label) stopped because it isn\u{2019}t responding.", about: tile.id)
        LabLog.log("talk dropped: \(tile.label) [\(tile.id)]")
        if talkIDs.count == 1 { endTalk(); return }
        talkIDs.remove(tile.id)
        talkLostAt[tile.id] = nil
        tile.talking = false
        talk.drop(tile.id)
        log(LabEventRules.talkDropped(tile.id, at: nowMs()))
        applyStreams()
    }

    // MARK: Talk controls

    /// A talk button or the talk key went down: a quick click latches, a hold is push to talk (`LabTalkPress`).
    func talkDown(_ ids: [String], source: LabTalkSource, at now: Double = LabTakeClock.hostNow()) {
        // Another machine's button while latched moves the talk there.
        if press.isLatched, source == .pointer, talkIDs.isDisjoint(with: ids) { endTalk() }
        switch press.down(source, at: now) {
        case .begin:
            // A talk already running without a press (nothing does that today) is left alone.
            beginTalk(to: ids)
            if talkTarget == nil { press.reset() }
        case .end: finishTalk()
        case .none: break
        }
    }

    func talkUp(_ source: LabTalkSource, at now: Double = LabTakeClock.hostNow(), cancelled: Bool = false) {
        if press.up(source, at: now, cancelled: cancelled) == .end { endTalk() }
    }

    /// The click that stops a latched talk: the press stays "stopping" until it comes up.
    private func finishTalk() {
        let stopping = press
        endTalk()
        press = stopping
    }

    func isTalking(toAnyOf ids: [String]) -> Bool { !talkIDs.isDisjoint(with: ids) }

    /// "Talking to Lab-01", nil when nobody is being talked to.
    var talkingWords: String? {
        guard talkTarget != nil else { return nil }
        let names = tiles.filter { talkIDs.contains($0.id) }.map(\.label)
        return "Talking to " + (names.count == 1 ? names[0] : "\(names.count) machines")
    }

    private func talkFailed(_ text: String) {
        LabLog.log("talk failed: \(text)")
        endTalk()
        notice = text
    }

    // MARK: Per machine

    func toggleCameraHidden(on tile: LabTile) { tile.cameraHidden.toggle() }

    /// Flashes the device's name on its own screen. The call is `LabDeviceHub.identify`.
    func identify(_ tile: LabTile) {
        guard hub.offers(.identify, on: tile.id) else { return }
        logMachine(.machineIdentify, on: tile.id)
        if !hub.identify(id: tile.id, testerLabel: tile.label) { say("Identify is not available yet. Check that \(tile.label)\u{2019}s laptop is the one you mean by its name: \(tile.device.name).", about: tile.id) }
    }

    /// Off-screen renders: sets what a live fleet would have learned from the agents. Not used by the app.
    func applyPreview(state: LabTakeState = .idle, clockMs: Int = 0, takeName: String? = nil, notes: [ScreenroomNote] = [], storage: StorageEstimateRules.Line? = nil,
                      sections: [String: LabSectionRun]? = nil, naming: LabSectionNaming? = nil) {
        guard isPreview else { return }
        take.preview(state: state, clockMs: clockMs, takeName: takeName, notes: notes, sections: sections, naming: naming)
        storageLine = storage
    }

    // MARK: Picture

    /// Why a new Quality waits for this machine's next session: restarting now would cut a recording or control.
    func qualityNote(for tile: LabTile) -> String? {
        if tile.recorded { return "Applies after the recording." }
        if web.holds(tile.id) { return "Applies after the website is closed." }
        if tile.inControl || tile.controlPending { return "Applies after control ends." }
        return nil
    }

    /// The machine's stored Quality changed: a running full session restarts with it, unless `qualityNote` says to wait.
    func qualityChanged(on tile: LabTile) {
        logMachine(.qualityChanged, on: tile.id, detail: LabStreamQuality.stored(machine: tile.id).title)
        guard qualityNote(for: tile) == nil, requested[tile.id] == .full else { return }
        requested[tile.id] = nil
        applyStreams()
    }

    func selectDisplay(_ display: UInt32, on tile: LabTile) async -> LabCommandResult {
        chosenDisplays[tile.id] = display
        let result = await hub.run(.selectDisplay(id: display), on: tile.id)
        if !result.ok { chosenDisplays[tile.id] = nil }
        return result
    }

    /// A new full session shows the main screen again: ask for the chosen one.
    private func showChosen(_ display: UInt32, on tile: LabTile) async {
        let result = await selectDisplay(display, on: tile)
        if !result.ok, let why = result.reason { say(why, about: tile.id) }
    }

    // MARK: Full screen

    /// ⌃⌘F and the button: the machine's screen fills `screen`, viewing or in control, or goes back.
    func toggleFullScreen(_ tile: LabTile, on screen: NSScreen?) { fullScreen.toggle(tile, model: self, screen: screen) }
    /// Control that was asked to open full screen: already there, it stays.
    func openFullScreen(_ tile: LabTile, on screen: NSScreen?) { fullScreen.open(tile, model: self, screen: screen) }

    /// The size of a machine's screen picture, in pixels (Actual pixels).
    func screenSize(of tile: LabTile) -> CGSize? { router.size(of: tile.id, track: .screen) }

    /// The Control button, a card's Control or the menu bar's, once the machine's window is up.
    func takeControl(of tile: LabTile, fullScreen: Bool) {
        guard tile.isConnected, hub.offers(.control, on: tile.id) else { return }
        observerInput.send((tile.id, true))
        if tile.inControl { if fullScreen { tile.wantsFullScreen = false } ; return }
        tile.wantsFullScreen = fullScreen
        setControl(true, on: tile)
    }

    // MARK: Volume, brightness and Bluetooth

    /// A slider or the mute switch. `commit` (the drag ended, the switch flipped) is what the take's log records.
    func setVolume(_ level: Double, muted: Bool, on tile: LabTile, commit: Bool) {
        guard tile.levels?.volume != nil else { return }
        let level = LabLevelRules.clamp(level)
        tile.levels?.volume = level
        tile.levels?.muted = muted
        connection(of: tile)?.send(.setVolume(level: level, muted: muted))
        if commit { log(LabEventRules.volume(level: level, muted: muted, at: nowMs(), device: tile.id)) }
    }

    func setBrightness(_ level: Double, on tile: LabTile, commit: Bool) {
        guard tile.levels?.brightness != nil else { return }
        let level = LabLevelRules.clamp(level)
        tile.levels?.brightness = level
        connection(of: tile)?.send(.setBrightness(level: level))
        if commit { log(LabEventRules.brightness(level: level, at: nowMs(), device: tile.id)) }
    }

    /// What the machine's Bluetooth switch shows, nil when there is none to show.
    func bluetooth(of tile: LabTile) -> Bool? {
        hub.offers(.bluetooth, on: tile.id) ? LabBluetoothRules.state(hub.capabilities(for: tile.id), tile.levels) : nil
    }

    /// The switch shows the wish at once; the device's next report has the last word.
    func setBluetooth(_ on: Bool, on tile: LabTile) {
        guard let now = bluetooth(of: tile), now != on else { return }
        tile.levels?.bluetooth = on
        connection(of: tile)?.send(.setBluetooth(on: on))
        log(LabEventRules.bluetooth(on: on, at: nowMs(), device: tile.id))
    }

    // MARK: Listening and control

    func setMuted(_ muted: Bool, on tile: LabTile) {
        // This Mac is never played here (R54).
        guard tile.muted != muted, muted || hub.offers(.listen, on: tile.id) else { return }
        tile.muted = muted
        LabLog.log("listen \(muted ? "off" : "on"): \(tile.label) [\(tile.id)] output=\(LabLog.outputDeviceName())")
        router.monitor.setMuted(muted, device: tile.id)
        if !muted { sayBluetooth() }
        log(LabEventRules.simple(muted ? .listenOff : .listenOn, at: nowMs(), device: tile.id))
        applyStreams()
    }

    /// Whether this Mac's output is Bluetooth; tests give their own.
    var outputIsBluetooth: () -> Bool = { LabSoundOutput.isBluetooth() }
    private var saidBluetooth = false

    /// CR50: told when listening starts, once until the output is something else again.
    private func sayBluetooth() {
        guard outputIsBluetooth() else { saidBluetooth = false; return }
        guard !saidBluetooth else { return }
        saidBluetooth = true
        say(LabSoundDelayRules.bluetoothWords)
    }

    /// Mouth to ear for a laptop's voice, for its details (CR50). Nil before it has been listened to.
    func soundDelayMs(of tile: LabTile) -> Int? { router.monitor.delayMs(device: tile.id) }
    func soundBufferMs(of tile: LabTile) -> Int? { router.monitor.bufferMs(device: tile.id) }

    /// The talk microphone made ready before the first press (CR50). The session window asks.
    func prepareTalk() {
        guard !isPreview else { return }
        talk.prepare()
    }

    /// R39: asks the machine for control; it answers `.controlStarted` (then `inControl`) or `.controlDenied`. Asked before
    /// the full session runs (a window that just opened), the request goes when it does.
    func setControl(_ on: Bool, on tile: LabTile) {
        if on {
            // This Mac offers no control to the person; only Newbie's run, which says so first (`newbieHolding`).
            guard !tile.inControl, !tile.controlPending, tile.isConnected,
                  hub.offers(.control, on: tile.id) || newbieHolding.contains(tile.id) else { return }
            setPointing(false, on: tile)
            tile.controlPending = true
            tile.deniedPermission = nil; tile.awaitingAccessibility = nil
            log(LabEventRules.simple(.controlRequested, at: nowMs(), device: tile.id))
            if tile.stream == .full { connection(of: tile)?.send(.control(on: true)) }
        } else {
            tile.awaitingAccessibility = nil
            endControl(on: tile, sendToDevice: true)
        }
    }

    /// "⌘ works as Ctrl on this PC", the first time a Windows PC is controlled.
    private func sayControlHint(on tile: LabTile) {
        guard let words = LabPlatformCopy.controlHint(hub.family(for: tile.id)),
              !UserDefaults.standard.bool(forKey: LabPlatformCopy.controlHintKey) else { return }
        UserDefaults.standard.set(true, forKey: LabPlatformCopy.controlHintKey)
        tile.controlHint = words
        Task { [weak tile] in
            try? await Task.sleep(nanoseconds: UInt64(LabPlatformCopy.controlHintSeconds * 1_000_000_000))
            tile?.controlHint = nil
        }
    }

    private func endControl(on tile: LabTile, sendToDevice: Bool) {
        let was = tile.inControl
        guard was || tile.controlPending else { return }
        tile.inControl = false; tile.controlPending = false; tile.captured = false; tile.wantsFullScreen = false; tile.controlHint = nil
        if sendToDevice { connection(of: tile)?.send(.control(on: false)) }
        if was { log(LabEventRules.control(.controlEnd, at: nowMs(), device: tile.id)) }
        else { log(LabEventRules.simple(.controlDenied, at: nowMs(), device: tile.id, reason: "cancelled")) }
    }

    /// The mouse or keyboard over a tile in control. A press (and a click) is logged as `control.click` where it fell.
    /// Nothing goes while Draw is on: the mouse and keys are the pen's and this Mac's.
    func controlInput(_ input: LabControlInput, on tile: LabTile) {
        guard LabDrawControlRules.forwardsInput(inControl: tile.inControl, drawing: tile.drawing) else { return }
        // While an AI tester drives, nothing of the observer's reaches the machine: a press, a key or the wheel pauses the
        // run instead, and a passing pointer is dropped.
        if newbieHolding.contains(tile.id) {
            switch input {
            case .button(_, _, _, let action) where action != .up: _ = newbieStepIn(on: tile)
            case .key(_, true, _), .scroll: _ = newbieStepIn(on: tile)
            default: break
            }
            return
        }
        forward(input, on: tile)
    }

    // MARK: Newbie (LabNewbieLab)

    /// The observer acted on a machine. `takesControl`: the control is theirs now (their Control button or a menu);
    /// else they only pressed on the live picture, and the control is given back.
    let observerInput = PassthroughSubject<(id: String, takesControl: Bool), Never>()
    /// The machines whose control an AI tester's run holds now.
    var newbieHolding = Set<String>()
    /// This Mac while a run is on it: it stays on with a full picture though its window is hidden (R54).
    private(set) var newbieRunning = Set<String>()
    func setNewbieRunning(_ on: Bool, on tile: LabTile) {
        if on {
            newbieRunning.insert(tile.id)
            fullScreen.close(tile: tile.id)
        } else {
            newbieRunning.remove(tile.id)
        }
        applyStreams()
    }
    /// True when a run held this machine: it is paused.
    func newbieStepIn(on tile: LabTile) -> Bool {
        guard newbieHolding.contains(tile.id) else { return false }
        observerInput.send((tile.id, false))
        return true
    }
    func screenPicture(of tile: LabTile) -> LabPicture? { router.screenPicture(of: tile.id) }
    /// Newbie's own clicks and scrolls: they are not the observer stepping in.
    func newbieInput(_ input: LabControlInput, on tile: LabTile) {
        guard tile.inControl else { return }
        forward(input, on: tile)
    }
    func typesCharacters(on tile: LabTile) -> Bool { hub.blockReason(.typeText(""), on: tile.id) == nil }
    func refreshStreams() { applyStreams() }
    /// The take being recorded and where its clock is.
    var runningTake: (url: URL, ms: Int)? {
        guard state.isRunning, let url = take.takeURL else { return nil }
        return (url, nowMs())
    }

    private func forward(_ input: LabControlInput, on tile: LabTile) {
        // Sent even while silent: the connection drops it, but lets go of what it had already pressed.
        connection(of: tile)?.send(.controlInput(input))
        if inputPaused(on: tile) { return }
        if case let .button(x, y, button, action) = input, action != .up {
            log(LabEventRules.control(.controlClick, at: nowMs(), device: tile.id, x: x, y: y, button: button.rawValue))
        }
    }

    /// A Send keys chord: logged by its name.
    func sendKey(_ key: LabSendKey, to tile: LabTile) {
        guard tile.inControl, !inputPaused(on: tile) else { return }
        observerInput.send((tile.id, true))
        logMachine(.keysSent, on: tile.id, detail: "\(key.title) \(key.symbols)")
        send([key.stroke], to: tile)
    }

    /// Text typed as key presses (an agent without `input.type_text`): logged without the text.
    func sendTyped(_ strokes: [LabKeyStroke], to tile: LabTile) {
        guard tile.inControl, !inputPaused(on: tile) else { return }
        observerInput.send((tile.id, true))
        logMachine(.keysTyped, on: tile.id)
        send(strokes, to: tile)
    }

    /// Presses the keys the protocol carries (Send keys, Type text).
    /// Asked for from a menu, so it goes with Draw on too.
    func send(_ strokes: [LabKeyStroke], to tile: LabTile) {
        guard tile.inControl else { return }
        for s in strokes {
            forward(.key(name: s.name, down: true, modifiers: s.modifiers), on: tile)
            forward(.key(name: s.name, down: false, modifiers: s.modifiers), on: tile)
        }
    }

    /// Why control cannot be asked for now, nil when it can.
    func controlBlockReason(for tile: LabTile) -> String? {
        if !tile.isConnected { return "\(tile.label) is not connected." }
        let facts = LabMachineInfoRules.facts(tile.facts, info: hub.info(for: tile.id), holder: hub.holder(for: tile.id))
        return LabMachineNoticeRules.controlBlockReason(controlledByOtherHost: facts.controlledBy)
    }

    /// The machine can show a laser pointer (agent 0.1.5, capability `pointer`).
    func canPoint(_ tile: LabTile) -> Bool { hub.offers(.pointer, on: tile.id) && hub.capabilities(for: tile.id).has(.pointer) }

    func setDrawing(_ on: Bool, on tile: LabTile) {
        guard on else { closeDrawing(on: tile); return }
        guard hub.offers(.draw, on: tile.id) else { return }
        setPointing(false, on: tile)
        tile.drawing = true
        tile.annotation.tool = .arrow
    }

    /// Draw turned off (the button, Done, Esc, the window closing): the marks go, here and on the tester's screen.
    func closeDrawing(on tile: LabTile) {
        tile.drawing = false
        tile.annotation.tool = .pointer
        wipeMarks(on: tile, why: "draw off")
    }

    /// Clears both screens (`mark.clear` to the device, and in the take's log when one runs).
    private func wipeMarks(on tile: LabTile, why: String) {
        guard hasMarks(tile) || tile.annotation.inProgress != nil else { return }
        LabLog.log("marks cleared: \(tile.label) [\(tile.id)], \(why)")
        tile.annotation.tool = .pointer
        tile.annotation.inProgress = nil
        tile.annotation.clear()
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
