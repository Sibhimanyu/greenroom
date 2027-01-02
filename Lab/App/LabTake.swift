//
//  LabTake.swift
//
//  The recording on this Mac: its session folder, recorder, clock, sections and notes. Needed for laptops paired by
//  code and for This Mac; a lab laptop records itself (docs/specs/lab-crew.md CR46). Owned by `LabControlRoomModel`,
//  which owns the connections and what each laptop is doing; what the take asks of it is listed under "The room".
//
import Combine
import Foundation

@MainActor
final class LabTake: ObservableObject {
    /// The session being recorded; nil when nothing records.
    @Published private(set) var session: LabSessionSummary?
    private(set) var folder: URL?
    var file: LabSessionFile = LabTake.emptyFile
    /// A laptop left during a recording: what the window says, until it is put away or the next Record (M8).
    @Published var ended: LabTakeEnd?
    /// The take's own list of what it records: a laptop that leaves is gone from the tiles and still belongs to the take.
    private struct Taken {
        let id: String
        var folderName: String
        var aspect: Double
        var fit: LabGazeCalibration?
        var capture: LabGazeCapture?
        var left = false
    }
    private var takeList: [Taken] = []
    /// The last recording that was saved, for the window to list it.
    @Published private(set) var lastSaved: LabSessionSummary?
    @Published private(set) var state: LabTakeState = .idle {
        didSet {
            // Heavy reading waits while a take records or saves.
            gazeQueue.setRecording(state != .idle)
            if !state.canStop { stopQuestion = nil }
            tellRecording()
            if let words = LabAnnounce.recording(from: oldValue, to: state) { announce(words) }
        }
    }
    @Published private(set) var clockMs = 0
    @Published private(set) var takeName: String?
    @Published private(set) var takes: [String] = []
    /// Notes written in the running take, with the machine each is about (a device id), in order.
    @Published private(set) var noteTags: [UUID: String] = [:]
    @Published private(set) var takeNotes: [ScreenroomNote] = []
    /// The tags of this take's notes (`LabTagRules`).
    @Published private(set) var takeMarks: [UUID: LabNoteMark] = [:]
    /// The mark just made, while it can still be undone.
    @Published private(set) var lastMark: LabMarkReceipt?
    /// Sections of the running take (LW9): each recorded laptop's own, by device id. Nothing about them is ever sent to
    /// a laptop or logged.
    @Published private(set) var sectionRuns: [String: LabSectionRun] = [:]
    /// The name field that is open.
    @Published private(set) var sectionNaming: LabSectionNaming?
    /// "Stop the recording?" is waiting to be answered there. Every Stop a person presses only asks (`askToStop`).
    @Published private(set) var stopQuestion: LabStopPlace?
    /// The devices the take records.
    private(set) var recordedIDs = Set<String>()
    /// When the take began (host ms), nil when none runs.
    private(set) var startHostMs: Int?
    /// The running take's gaze, on the take clock.
    private var takeGaze: [String: [LabGazeSample]] = [:]
    private var clock: LabTakeClock?
    private var recorder: LabRecorder?
    private var startPressed = 0.0
    private var startTimer: Timer?
    private var madeSessionForStart = false
    /// Greenroom's own power hold (App/Recording/StayAwake.swift) with Lab's reason: the Mac stays awake while a take runs.
    private let stayAwake = StayAwake(hold: StayAwake.Hold(
        begin: { ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled],
                                                       reason: "Greenroom Lab is recording") },
        end: { ProcessInfo.processInfo.endActivity($0) }), log: { _ in })

    static var emptyFile: LabSessionFile { LabSessionFile(name: "", createdAt: Date(), devices: []) }

    // MARK: The room

    private unowned let room: LabControlRoomModel
    init(room: LabControlRoomModel) { self.room = room }

    private var tiles: [LabTile] { room.tiles }
    private var recordedTiles: [LabTile] { room.recordedTiles }
    private var hub: LabDeviceHub { room.hub }
    private var store: LabSessionStore { room.store }
    private var options: () -> LabSessionOptions { room.options }
    private var web: LabWebSession { room.web }
    private var router: LabMediaRouter { room.router }
    private var talkTarget: String? { room.talkTarget }
    private var talkIDs: Set<String> { room.talkIDs }
    private var gazeFits: [String: LabGazeCalibration] { room.gazeFits }
    private var gazeCaptures: [String: LabGazeCapture] { room.gazeCaptures }
    private var gazeQueue: LabGazeQueue { room.gazeQueue }
    private var gazeModelAfterTake: () -> Bool { room.gazeModelAfterTake }
    private var freeBytes: () -> Int64? { room.freeBytes }
    private var startTimeout: TimeInterval { room.startTimeout }
    private var announce: (String) -> Void { room.announce }
    private var onTakeSaved: ((String, URL, [String]) -> Void)? { room.onTakeSaved }
    private var pointerLog: LabObserverPointerLog? {
        get { room.pointerLog }
        set { room.pointerLog = newValue }
    }
    private var notice: String? {
        get { room.notice }
        set { room.notice = newValue }
    }
    private func tile(_ id: String) -> LabTile? { room.tile(id) }
    private func say(_ text: String, hold: LabNoticeHold? = nil) { room.say(text, hold: hold) }
    private func dropNews() { room.dropNews() }
    private func applyStreams() { room.applyStreams() }
    private func testerName(_ id: String) -> String { room.testerName(id) }
    private func isAnswering(_ tile: LabTile) -> Bool { room.isAnswering(tile) }
    private func linkDown(_ tile: LabTile, reason: String, at ms: Int) { room.linkDown(tile, reason: reason, at: ms) }
    private func setControl(_ on: Bool, on tile: LabTile) { room.setControl(on, on: tile) }
    private func endTalk() { room.endTalk() }
    private func dropFromTalk(_ tile: LabTile) { room.dropFromTalk(tile) }
    private func tellRecording() { room.tellRecording() }
    private func recordBlockReason(_ ids: [String]) -> String? { room.recordBlockReason(ids) }

    // MARK: What the room asks

    /// A tester's name, changed at any time: a running recording's session file says it too.
    func renameTester(_ id: String, to name: String) {
        guard let session, let i = file.devices.firstIndex(where: { $0.id == id }) else { return }
        file.devices[i].label = name.isEmpty ? nil : name
        _ = store.save(file, in: session.folderName)
    }

    /// Seconds-on-the-take-clock of a host time, in ms; nil when nothing records.
    func ms(at host: Double) -> Int? { clock?.ms(at: host) }
    var takeURL: URL? { recorder?.takeURL }

    /// A live gaze dot seen at `hostMs`, kept if the take records that laptop.
    func noteGaze(_ sample: LabGazeSample, device: String, hostMs: Int, recorded: Bool) {
        guard state.isRunning, recorded, let clock, let seconds = clock.seconds(at: Double(hostMs) / 1000) else { return }
        takeGaze[device, default: []].append(LabGazeSample(t: Int((seconds * 1000).rounded()), x: sample.x, y: sample.y, confidence: sample.confidence))
    }

    /// The events a calibration leaves, placed on the take clock.
    func logCalibration(_ dots: [LabGazeShownDot], device: String) {
        guard state.isRunning, let clock else { return }
        for event in LabGazeRules.events(device: device, shown: dots, ms: { clock.seconds(at: $0).map { Int(($0 * 1000).rounded()) } }) { log(event) }
    }

    func tick(host: Double) {
        if let clock, state.isRunning { clockMs = Int((clock.position(at: host) * 1000).rounded()) }
    }

    /// Off-screen renders only.
    func preview(state: LabTakeState, clockMs: Int, takeName: String?, notes: [ScreenroomNote],
                 sections: [String: LabSectionRun]?, naming: LabSectionNaming?) {
        if let sections { sectionRuns = sections }
        sectionNaming = naming
        self.state = state; self.clockMs = clockMs; self.takeName = takeName
        takeNotes = notes
    }

    private func createSessionIfNeeded(_ recording: [LabTile]) -> Bool {
        guard session == nil else { return true }
        let chosen = options()
        var draft = LabSessionDraft()
        draft.name = LabDeviceViewRules.defaultSessionName(now: Date())
        draft.deviceIDs = recording.map(\.id)
        draft.testerLabels = Dictionary(uniqueKeysWithValues: recording.map { ($0.id, testerName($0.id).isEmpty ? $0.label : testerName($0.id)) })
        draft.recordCamera = chosen.recordCamera
        draft.recordMic = chosen.recordMic
        switch store.create(draft, devices: hub.machines) {
        case .success(let summary):
            guard let written = store.file(in: summary.folderName) else { notice = "The session could not be saved."; return false }
            file = written
            folder = store.folder(summary.folderName)
            router.recordCamera = written.recordCamera
            router.recordMic = written.recordMic
            let names = LabTakeFiles.folderNames(for: written.devices.map(\.name))
            for t in recording { if let n = written.devices.firstIndex(where: { $0.id == t.id }) { t.folderName = names[n] } }
            session = summary
            web.sessionCreated()
            return true
        case .failure(.blocked(let why)): notice = why; return false
        case .failure(.disk): notice = "Could not save the session folder in Documents/\(LabIdentity.folderName)."; return false
        }
    }

    func nowMs() -> Int { clock?.ms(at: LabTakeClock.hostNow()) ?? 0 }

    func log(_ event: LabEvent) {
        guard state.isRunning else { return }
        // A machine that is not in this take has nothing in its log.
        if let device = event.device, !recordedIDs.contains(device) { return }
        var event = event
        // Stamped as it happens, the wall clock can be kept beside the take time (a note or a gaze dot is stamped later).
        if event.payload.wall == nil, abs(event.t - nowMs()) < 500 { event.payload.wall = wallNow() }
        recorder?.event(event)
    }

    private func wallNow() -> Int { Int((Date().timeIntervalSince1970 * 1000).rounded()) }

    func reloadTakes() {
        takes = folder.map { LabTakeRules.takeNames(inFolderNames: (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? []) } ?? []
    }

    /// Asks the machines for the full picture, then begins the take when it has arrived (`LabStartGate`).
    func record(_ ids: [String]) {
        guard recordBlockReason(ids) == nil else { notice = recordBlockReason(ids); return }
        // Under this the layers stop at once and the take would hold no picture, so it does not start.
        if LabStorageRules.watchdog(freeBytes: freeBytes()) == .stop { say(LabStorageRules.noSpaceToRecordSentence, hold: .disk); return }
        // The ones not responding or reconnecting are in the take too, and join when they are back.
        let recording = ids.compactMap(tile).filter { isAnswering($0) || $0.silentSeconds != nil }
        ended = nil
        madeSessionForStart = session == nil
        guard createSessionIfNeeded(recording) else { return }
        recordedIDs = Set(recording.map(\.id))
        clockMs = 0; takeNotes = []; dropNews(); noteTags = [:]
        for tile in tiles { tile.recentClicks = []; tile.recorded = recordedIDs.contains(tile.id) }
        startPressed = LabTakeClock.hostNow()
        state = .starting
        // A previewing machine now sends the whole picture, the camera and the sound.
        applyStreams()
        checkStart()
        guard state == .starting else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkStart() }
        }
        RunLoop.main.add(timer, forMode: .common)
        startTimer = timer
    }

    private func checkStart() {
        guard state == .starting else { return }
        // Only the ones that are answering are waited for.
        let machines = recordedTiles.filter(isAnswering).map {
            LabStartGate.Machine(name: $0.label, hasScreen: router.has(.screen, device: $0.id), hasCamera: router.has(.camera, device: $0.id),
                                 cameraExpected: hasCameraToSend($0))
        }
        if machines.isEmpty, LabTakeClock.hostNow() - startPressed < startTimeout { return }
        let decision = LabStartGate.decide(machines, cameraWanted: router.recordCamera,
                                           elapsed: LabTakeClock.hostNow() - startPressed, timeout: startTimeout)
        if case .start(let late) = decision { beginTake(late: late) }
    }

    /// False once the machine says there is no camera picture to come: not allowed, or lost (none, off, taken).
    private func hasCameraToSend(_ tile: LabTile) -> Bool {
        tile.permissions?.camera != false && !tile.lostSources.contains("camera")
    }

    private func beginTake(late: [String]) {
        startTimer?.invalidate(); startTimer = nil
        guard let folder else { return }
        let recording = recordedTiles
        reloadTakes()
        let name = LabTakeRules.nextTakeName(existing: takes)
        let clock = LabTakeClock()
        clock.begin(at: LabTakeClock.hostNow())
        let recorder = LabRecorder(session: folder, takeName: name,
                                   devices: recording.map { LabRecordedDevice(id: $0.id, name: $0.device.name, folderName: $0.folderName) },
                                   clock: clock, freeBytes: freeBytes, log: { _ in })
        recorder.onStorage = { [weak self] level in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.storage(level) } }
        }
        self.clock = clock; self.recorder = recorder
        takeName = name
        sectionRuns = [:]
        sectionNaming = nil
        takeGaze = [:]
        takeList = recording.map { Taken(id: $0.id, folderName: $0.folderName, aspect: Double($0.screenAspect)) }
        startHostMs = Int((LabTakeClock.hostNow() * 1000).rounded())
        let away = recording.filter { !isAnswering($0) }
        // The last picture of a silent machine is old: it must not be recorded as if it were live.
        for tile in away { router.forget(tile.id) }
        recorder.start { router.attach(recorder) }
        router.webLog.begin(take: recorder.takeURL, clock: clock, folders: Dictionary(uniqueKeysWithValues: recording.map { ($0.id, $0.folderName) }))
        pointerLog = LabObserverPointerLog(take: recorder.takeURL, folderNames: Dictionary(uniqueKeysWithValues: recording.map { ($0.id, $0.folderName) }))
        stayAwake.begin()
        state = .recording
        // What is true at the start, so a reader of the log never has to look back: who is there, the marks on screen.
        log(LabEventRules.simple(.recordingStart, at: 0))
        for tile in recording {
            tile.linkIsDown = false; tile.lostSources.formIntersection(["camera", "input"])
            if away.contains(where: { $0 === tile }) { linkDown(tile, reason: "not responding at the start, joins when back", at: 0) }
            else {
                log(LabEventRules.device(connected: true, reason: "start of take", at: 0, device: tile.id))
                if router.recordCamera, !hasCameraToSend(tile) { log(LabEventRules.device(connected: false, reason: "camera lost", at: 0, device: tile.id)) }
            }
            if !tile.markState.marks.isEmpty { log(LabEventRules.markErase(at: 0, device: tile.id, remaining: tile.markState.marks)) }
            if tile.pointing { log(LabEventRules.pointer(.pointerOn, at: 0, device: tile.id)) }
            if tile.drawing { log(LabEventRules.simple(.drawOn, at: 0, device: tile.id)) }
            if !tile.muted { log(LabEventRules.simple(.listenOn, at: 0, device: tile.id)) }
            if tile.inControl { log(LabEventRules.control(.controlStart, at: 0, device: tile.id)) }
            else if tile.controlPending { log(LabEventRules.simple(.controlRequested, at: 0, device: tile.id)) }
            if tile.captured { log(LabEventRules.simple(.keyboardCaptured, at: 0, device: tile.id)) }
            if let p = tile.permissions {
                for missing in LabPlatformCopy.missing(p, hub.family(for: tile.id)) { log(LabEventRules.simple(.permissionDenied, at: 0, device: tile.id, detail: missing.wireName)) }
            }
            // Known later even if nothing was ever clicked: the player says why a heatmap is empty.
            if !away.contains(where: { $0 === tile }),
               let input = LabInputRules.status(permission: tile.permissions?.input, lost: tile.lostSources.contains("input")) {
                log(LabEventRules.inputState(input, at: 0, device: tile.id))
            }
            if case .ready(let e) = tile.gaze { log(LabEventRules.gaze(.gazeDone, at: 0, device: tile.id, reason: LabGazeQuality.of(errorPercent: e).rawValue)) }
        }
        if talkTarget != nil { log(LabEventRules.talk(true, to: Array(talkIDs), at: 0)) }
        var lines: [String] = []
        if !late.isEmpty { lines.append("Recording started after waiting \(Int(startTimeout)) seconds: \(late.joined(separator: "; ")).") }
        if !away.isEmpty {
            let who = away.map(\.label).joined(separator: " and ")
            lines.append("\(who) \(away.count == 1 ? "isn\u{2019}t" : "aren\u{2019}t") responding. \(away.count == 1 ? "It joins" : "They join") the recording when back.")
        }
        if !lines.isEmpty {
            say(lines.joined(separator: " "), hold: late.isEmpty && !away.isEmpty ? .away(devices: away.map(\.id)) : nil)
            LabLog.log(lines.joined(separator: " "))
        }
        reloadTakes()
    }

    /// Stop pressed before the take began: nothing was written, so nothing is kept.
    func cancelStart() {
        startTimer?.invalidate(); startTimer = nil
        if madeSessionForStart, let folder { try? FileManager.default.removeItem(at: folder) }
        session = nil; folder = nil; file = Self.emptyFile
        takes = []; takeName = nil; recordedIDs = []
        for tile in tiles { tile.recorded = false }
        state = .idle
        applyStreams()
    }

    func pauseOrResume() {
        guard let clock, state.isRunning else { return }
        let host = LabTakeClock.hostNow()
        if state == .paused {
            clock.resume(at: host); state = .recording
            router.webLog.resumed()
            log(LabEventRules.simple(.recordingResume, at: nowMs()))
        } else {
            clock.pause(at: host); state = .paused
            log(LabEventRules.simple(.recordingPause, at: nowMs()))
        }
    }

    // MARK: Sections (LW9)

    /// Sections belong to a laptop of the running take.
    func showsSections(for tile: LabTile) -> Bool { tile.recorded && state.isRunning }

    /// The recorded laptops.
    var sectionTiles: [LabTile] { tiles.filter(showsSections) }

    func addSectionBlockReason(on tile: LabTile) -> String? {
        sectionRuns[tile.id]?.isFull == true ? "\(LabSectionRun.maxSections) sections is the most a recording holds." : nil
    }

    /// Begins a section now, on this laptop or on every recorded one, and opens its name. Pause holds the take's time,
    /// so a press in a pause lands where the pause began.
    func addSection(on tile: LabTile, everywhere: Bool = false, surface: UUID, now: Double = LabTakeClock.hostNow()) {
        guard showsSections(for: tile), let clock else { return }
        finishSectionNaming()
        let seconds = clock.position(at: now)
        clockMs = Int((seconds * 1000).rounded())
        var refs: [LabSectionRef] = []
        // The one being looked at first: its names are what the field shows.
        for one in [tile] + (everywhere ? sectionTiles.filter { $0.id != tile.id } : []) {
            var run = sectionRuns[one.id] ?? LabSectionRun()
            guard let id = run.add(at: seconds) else { continue }
            sectionRuns[one.id] = run
            saveSections(of: one.id)
            refs.append(LabSectionRef(device: one.id, id: id))
        }
        nameSections(refs, surface: surface, isNew: true)
    }

    func renameSection(_ id: String, on tile: LabTile, surface: UUID) {
        guard state.isRunning else { return }
        finishSectionNaming()
        nameSections([LabSectionRef(device: tile.id, id: id)], surface: surface, isNew: false)
    }

    private func nameSections(_ refs: [LabSectionRef], surface: UUID, isNew: Bool) {
        guard let first = refs.first, let section = sectionRuns[first.device]?.section(first.id) else { return }
        let placeholder = LabSectionRun.defaultName(section.n)
        sectionNaming = LabSectionNaming(surface: surface, refs: refs, draft: section.name == placeholder ? "" : section.name,
                                         placeholder: placeholder, isNew: isNew)
    }

    func typeSectionName(_ words: String) { sectionNaming?.draft = words }

    /// Closes the name field. `keep` false: Escape, the names stay as they were.
    func finishSectionNaming(keep: Bool = true) {
        guard let naming = sectionNaming else { return }
        sectionNaming = nil
        guard keep else { return }
        for ref in naming.refs where sectionRuns[ref.device]?.rename(ref.id, to: naming.draft) == true {
            saveSections(of: ref.device)
        }
    }

    func removeSection(_ id: String, on tile: LabTile) {
        guard state.isRunning, sectionRuns[tile.id]?.section(id) != nil else { return }
        finishSectionNaming()
        sectionRuns[tile.id]?.remove(id)
        saveSections(of: tile.id)
    }

    /// The menu beside Add section.
    func sectionRows(on tile: LabTile, surface: UUID) -> [LabMenuRow] {
        guard showsSections(for: tile) else { return [] }
        var all: [LabMenuRow] = []
        if sectionTiles.count > 1 {
            all.append(LabMenuRow("Add to all recordings", symbol: "plus.square.on.square") { [weak self, weak tile] in
                MainActor.assumeIsolated { if let self, let tile { self.addSection(on: tile, everywhere: true, surface: surface) } }
            })
        }
        let list: [LabMenuRow] = (sectionRuns[tile.id]?.sections ?? []).enumerated().map { index, section in
            var row = LabMenuRow(section.name, id: section.id)
            row.keys = LabConsoleRules.clock(ms: Int((section.from * 1000).rounded()))
            let after = index == 0 ? "Its time then belongs to no section." : "Its time goes to the section before it."
            row.page = { [weak self, weak tile] in
                var remove = LabMenuRow("Remove section", id: "removeNow-\(section.id)") {
                    MainActor.assumeIsolated { if let self, let tile { self.removeSection(section.id, on: tile) } }
                }
                remove.destructive = true
                var ask = LabMenuRow("Remove\u{2026}", id: "remove-\(section.id)")
                ask.page = { [.note(after), remove] }
                return [LabMenuRow("Rename", id: "rename-\(section.id)") {
                    MainActor.assumeIsolated { if let self, let tile { self.renameSection(section.id, on: tile, surface: surface) } }
                }, ask]
            }
            return row
        }
        return LabMenuRules.groups([(nil, all), ("This recording", list)])
    }

    private func saveSections(of device: String) {
        guard let folder, let takeName, let tile = tile(device), let run = sectionRuns[device] else { return }
        run.save(to: LabTakeFiles.sectionsURL(device: tile.folderName, for: LabTakeFiles.takeURL(name: takeName, in: folder)))
    }

    /// Stop keeps a name being typed, ends every running section and leaves the times with the take.
    private func stopSections(at seconds: Double) {
        finishSectionNaming()
        for device in sectionRuns.keys {
            sectionRuns[device]?.end(at: seconds)
            saveSections(of: device)
        }
        sectionRuns = [:]
    }

    // MARK: A laptop leaves (M8)

    /// Called before the laptop's tile goes. Its part of the take is ended and saved; the others go on.
    func laptopLeaving(_ id: String, _ why: LabDeparture) {
        guard let tile = tile(id), recordedIDs.contains(id), takeList.first(where: { $0.id == id })?.left != true else { return }
        let label = tile.label
        func say(_ outcome: LabTakeEnd.Outcome) { ended = LabTakeEnd(laptop: label, why: why, outcome: outcome) }
        switch state {
        case .idle: break
        case .saving:
            // The take was copied when Stop was pressed.
            if why != .byPerson { say(.alreadyStopping) }
            if let i = takeList.firstIndex(where: { $0.id == id }) { takeList[i].left = true }
        case .starting:
            if recordedIDs == [id] {
                cancelStart()
                say(.nothingRecorded)
            } else {
                recordedIDs.remove(id)
                tile.recorded = false
                file.devices.removeAll { $0.id == id }
                if madeSessionForStart, let session { _ = store.save(file, in: session.folderName) }
                say(.notInIt)
            }
        case .recording, .paused:
            if recordedIDs == [id] {
                stop(reason: "laptop left")
                if let i = takeList.firstIndex(where: { $0.id == id }) { takeList[i].left = true }
                say(.stopped)
            } else {
                leaveTake(tile)
                say(.partEnded)
            }
        }
    }

    /// What Stop does for one laptop, while the take goes on. Its voice file closes, and its words and gaze are read,
    /// when the take stops.
    private func leaveTake(_ tile: LabTile) {
        guard let recorder, let clock else { return }
        let id = tile.id
        if talkTarget != nil, talkIDs.contains(id) { dropFromTalk(tile); dropNews() }
        if tile.inControl || tile.controlPending { setControl(false, on: tile) }
        if !tile.linkIsDown { log(LabEventRules.device(connected: false, reason: "left the recording", at: nowMs(), device: id)) }
        if sectionNaming?.refs.contains(where: { $0.device == id }) == true { finishSectionNaming() }
        sectionRuns[id]?.end(at: clock.position(at: LabTakeClock.hostNow()))
        saveSections(of: id)
        sectionRuns[id] = nil
        keep(tile)
        if let i = takeList.firstIndex(where: { $0.id == id }) { takeList[i].left = true }
        recorder.leave(id)
        recordedIDs.remove(id)
        tile.recorded = false
        tellRecording()
    }

    /// What only the tile knows, copied into the take's list before it goes.
    private func keep(_ tile: LabTile) {
        guard let i = takeList.firstIndex(where: { $0.id == tile.id }) else { return }
        takeList[i].aspect = Double(tile.screenAspect)
        takeList[i].fit = gazeFits[tile.id]
        takeList[i].capture = gazeCaptures[tile.id]
    }

    // MARK: Stop (M9)

    func askToStop(in place: LabStopPlace) {
        guard state.canStop else { return }
        stopQuestion = place
    }

    func answerStop(_ yes: Bool) {
        stopQuestion = nil
        if yes { stopWithoutAsking() }
    }

    /// For the app's own stops, and after a question that already said the recording ends (End session, Restart).
    /// A Stop button or command calls `askToStop`.
    func stopWithoutAsking() { stop(reason: nil) }

    private func stop(reason: String?) {
        if state == .starting { cancelStart(); return }
        guard state.isRunning, let recorder, let clock, let folder else { return }
        let host = LabTakeClock.hostNow()
        // A held talk button and an open take control end with the take.
        if talkTarget != nil { endTalk() }
        for tile in tiles where tile.recorded && (tile.inControl || tile.controlPending) { setControl(false, on: tile) }
        log(LabEventRules.simple(.recordingStop, at: nowMs(), reason: reason))
        stopSections(at: clock.position(at: host))
        lastMark = nil
        router.webLog.stop(at: host)
        pointerLog?.finish()
        pointerLog = nil
        state = .saving
        let taken = takeName ?? ""
        for tile in tiles where recordedIDs.contains(tile.id) { keep(tile) }
        let aspects = Dictionary(uniqueKeysWithValues: takeList.map { ($0.id, $0.aspect) })
        let folderNames = Dictionary(uniqueKeysWithValues: takeList.map { ($0.id, $0.folderName) })
        let fits = Dictionary(uniqueKeysWithValues: takeList.compactMap { t in t.fit.map { (t.id, $0) } })
        let sessionFolder = folder
        // Gaze collected live during this take, for each calibrated machine.
        let gazeFiles = takeGaze.compactMap { id, samples -> (folderName: String, id: String, file: LabGazeRules.File)? in
            guard let name = folderNames[id], let fit = fits[id], !samples.isEmpty else { return nil }
            let ordered = LabGazeAnalyzer.shifted(samples.sorted { $0.t < $1.t }, byMs: fit.delayMs)
            let model = fit.method == .vision ? nil : LabGazeModelKind.allCases.first { $0.method == fit.method }?.modelName
            return (name, id, LabGazeRules.file(ordered, calibration: fit, model: model))
        }
        let captures = Dictionary(uniqueKeysWithValues: takeList.compactMap { t in t.capture.map { (t.id, $0) } })
        takeGaze = [:]; startHostMs = nil
        let micFiles = folderNames.mapValues { LabTakeFiles.micVoiceFile(device: $0) }
        Task { [weak self] in
            // The take's pauses stop counting here: later samples belong to no take.
            self?.router.recorder = nil
            var result = await recorder.stop(at: host)
            // While the clock still runs: late events are placed by it.
            if let router = self?.router {
                result.notes += await router.webLog.finish()
                let taken = Array(folderNames.values)
                Task.detached(priority: .utility) { LabWebCheck.report(take: recorder.takeURL, folders: taken) }
            }
            clock.end()
            await LabSpeechAnalyzer.analyse(take: recorder.takeURL, micFiles: micFiles)
            // Experimental: the gaze collected live (R44). The camera files are read again in the background afterwards
            // (`LabGazeQueue`), so saving never waits for it.
            for g in gazeFiles { LabGazeAnalyzer.write(g.file, device: g.folderName, for: recorder.takeURL) }
            let contents = LabTakeLoader.load(takeName: taken, in: sessionFolder, deviceFolders: Array(folderNames.values))
            let dotted = Set(LabEventStore.load(for: recorder.takeURL).filter { $0.kind == .gazeCalibration }.compactMap(\.device))
            var jobs: [LabGazeJob] = []
            for (id, name) in folderNames where captures[id] != nil || dotted.contains(id) {
                guard let camera = contents.devices.first(where: { $0.folderName == name })?.cameraFile else { continue }
                jobs.append(LabGazeJob(take: recorder.takeURL, device: id, folderName: name, camera: camera,
                                       aspect: aspects[id] ?? 16.0 / 9, capture: captures[id]))
            }
            await MainActor.run {
                guard let self else { return }
                self.state = .idle
                self.stayAwake.end()
                self.clock = nil; self.recorder = nil; self.recordedIDs = []; self.takeList = []
                self.ended?.saved = true
                self.ended?.session = self.session
                let live = Set(gazeFiles.map(\.id))
                for job in jobs where self.gazeModelAfterTake() || !live.contains(job.device) { self.gazeQueue.enqueue(job) }
                var line = "\(taken) saved: \(LabConsoleRules.clock(ms: Int(result.seconds * 1000)))"
                if let first = result.notes.first { line += ". \(first)" }
                self.notice = line
                self.onTakeSaved?(taken, sessionFolder, Array(folderNames.values))
                self.finishSession()
            }
        }
    }

    /// A recording is one session: the next Record makes a new one.
    private func finishSession() {
        lastSaved = session
        session = nil; folder = nil; file = Self.emptyFile
        takes = []; takeName = nil; clockMs = 0; takeNotes = []; noteTags = [:]; takeMarks = [:]; lastMark = nil
        for tile in tiles { tile.recorded = false }
        applyStreams()
    }

    private func storage(_ level: LabStorageRules.Watchdog) {
        switch level {
        case .ok: room.dropDiskNotice()
        case .low: say(LabStorageRules.lowSentence(freeBytes: freeBytes()), hold: .disk)
        case .stop:
            guard state.isRunning else { return }
            stop(reason: "disk full")
            say(LabStorageRules.stoppedForDiskSentence, hold: .disk)
        }
    }

    // MARK: Notes

    var noteBlockReason: String? { LabNoteRules.blockReason(state: state) }

    /// The take-clock time now, for a note stamped at its first keystroke; nil when nothing records.
    func noteStart() -> Int? { state.isRunning ? nowMs() : nil }

    /// A note about `device`, or, from the fleet's field (nil), about whom an "@2" at its start names among the recorded.
    func submitNote(_ text: String, startedAt: Int?, device: String?) {
        guard noteBlockReason == nil, let takeName, let folder else { return }
        let ms = startedAt ?? nowMs()
        let recorded = recordedTiles
        let parsed = LabNoteTagRules.parse(text, testerCount: recorded.count, focusedIndex: nil)
        guard let note = LabNoteRules.note(text: parsed.text, firstKeystrokeMs: ms, takeName: takeName) else { return }
        let about = device ?? parsed.testerIndex.flatMap { recorded.indices.contains($0) ? recorded[$0].id : nil }
        ScreenroomNotesFile.append(note, in: folder)
        log(LabEventRules.note(id: note.id.uuidString, at: ms, device: about))
        takeNotes.append(note)
        if let about { noteTags[note.id] = about }
    }

    /// The notes about one machine, newest last, for its window's inspector. A mark on every machine is one of them.
    func notes(about tile: LabTile) -> [ScreenroomNote] {
        takeNotes.filter { noteTags[$0.id] == tile.id || (tile.recorded && noteTags[$0.id] == nil && takeMarks[$0.id] != nil) }
    }

    // MARK: Moment tags

    /// Whom a mark from `scope` would be about, nil when none of them is being recorded.
    func markWho(_ scope: LabMarkScope) -> String? {
        let recorded = recordedTiles
        let ids = recorded.map(\.id), targets = LabTagRules.targets(scope, recorded: ids)
        guard !targets.isEmpty else { return nil }
        return LabTagRules.who(targets: targets, recorded: ids, labels: Dictionary(uniqueKeysWithValues: recorded.map { ($0.id, $0.label) }))
    }

    /// Marks this moment (or `startedAt`, where the first key of `text` fell). nil when nothing records there.
    @discardableResult
    func mark(_ tag: LabTag, scope: LabMarkScope, text: String = "", startedAt: Int? = nil, now: Date = Date()) -> LabMarkReceipt? {
        guard state.isRunning, let takeName, let folder else { return nil }
        guard let who = markWho(scope) else { notice = "That machine is not being recorded."; return nil }
        let recorded = recordedTiles.map(\.id)
        let targets = LabTagRules.targets(scope, recorded: recorded)
        let ms = startedAt ?? nowMs()
        let mark = LabTagNames.shared.mark(tag)
        var receipt = LabMarkReceipt(mark: mark, text: LabTagRules.pill(mark, who: who, ms: ms), ms: ms, markedAt: now)
        for device in LabTagRules.noteDevices(targets: targets, recorded: recorded) {
            var note = ScreenroomNote(atMs: max(0, ms), text: text.trimmingCharacters(in: .whitespacesAndNewlines), markedAt: now)
            note.timedFrom = takeName
            LabNotesFile.append(note, mark: mark, in: folder)
            let event = LabEventRules.note(id: note.id.uuidString, at: ms, device: device)
            log(event)
            takeNotes.append(note)
            takeMarks[note.id] = mark
            if let device { noteTags[note.id] = device }
            receipt.noteIDs.insert(note.id)
            receipt.eventIDs.insert(event.id)
        }
        lastMark = receipt
        announce(receipt.text)
        let id = receipt.id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LabTagRules.undoSeconds * 1_000_000_000))
            if self?.lastMark?.id == id { self?.lastMark = nil }
        }
        return receipt
    }

    /// Words typed after a mark. False when the mark is gone (undone, or the take ended).
    @discardableResult
    func addWords(_ text: String, to receipt: LabMarkReceipt) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard state.isRunning, let folder, !words.isEmpty, takeNotes.contains(where: { receipt.noteIDs.contains($0.id) }) else { return false }
        LabNotesFile.setText(words, of: receipt.noteIDs, in: folder)
        for i in takeNotes.indices where receipt.noteIDs.contains(takeNotes[i].id) { takeNotes[i].text = words }
        return true
    }

    func undoMark(now: Date = Date()) {
        guard let receipt = lastMark else { return }
        lastMark = nil
        guard state.isRunning, let folder, LabTagRules.canUndo(markedAt: receipt.markedAt, now: now) else { return }
        LabNotesFile.remove(receipt.noteIDs, in: folder)
        recorder?.remove(events: receipt.eventIDs)
        takeNotes.removeAll { receipt.noteIDs.contains($0.id) }
        for id in receipt.noteIDs { takeMarks[id] = nil; noteTags[id] = nil }
        announce(LabAnnounce.markRemoved)
    }
}
