//
//  CoordinatorController+WifiCamera.swift
//  Greenroom
//
//  Phone over wifi (docs/specs/studio-recording.md, R39): a phone's browser becomes Camera 2. The Mac serves a
//  page on the local network; the phone sends compressed video over a secure WebSocket; `WifiCamDecoder` turns
//  it into BGRA pixel buffers and `WifiCameraModel` hands them to `ProgramCompositor.offerCamera2`, the same
//  path a local Camera 2 uses, so every R34 rule holds (recording only, never a Stage slot, never Zoom, never
//  the director). The server runs for as long as "Phone over wifi" is the chosen Camera 2, so the phone can
//  connect before any shot needs it; frames are decoded whenever a phone is connected, and only offered while a
//  program exists. This file is the glue: `syncWifiCamera` (start/stop), the in-use message, and the model the
//  Settings view reads.
//

import AppKit
import Foundation

/// The paired devices as every camera list sees them, the QR code's address, and the thread-safe bridge from the server
/// to the program. ONE published `state` (R47.2): every list, the sheet and the log read it, and the camera feed is
/// updated BEFORE it is published (the old code updated the feed in `didSet`, after the views had already refreshed from
/// the new value and read the old feed: the list lagged one change behind, so a phone only appeared once it stopped).
@MainActor
final class WifiCameraModel: ObservableObject {
    struct State: Equatable {
        var address: WifiCamServer.Address?
        var problem: String?
        /// R47.1: every paired device, with its state (Connected / Ready / Not connected).
        var devices: [WifiDeviceRow] = []
        /// The picture details of the device that is live (for the status line under the QR code).
        var liveHello: WifiCamWire.Hello?
        var sending = false
        var everConnected = false
        /// The Mac's address changed after a phone had been connected: the phones have to scan again (stage-mode S18.6).
        /// Cleared when the code is shown, and when the server stops.
        var addressChanged = false
        /// R121: what the Mac's Application Firewall does to incoming connections for this app.
        var firewall: WifiCamWire.FirewallVerdict = .unknown
    }

    @Published private(set) var state = State()

    /// R39.1, R42, R47: the live device changed, or a device was added or removed (main thread): the camera lists and
    /// the slots are re-checked. Arguments: the camera id that was live, and the one that is now.
    var onAvailabilityChange: ((_ was: String?, _ now: String?) -> Void)?
    /// R57.1: a new pairing replaced an older entry of the same device (main thread, before the list is published).
    var onMerge: ((WifiDeviceBook.Merge) -> Void)?
    /// Rooms: a phone that was a camera has left (main thread): its camera id and what it calls itself.
    var onPhoneLeft: ((_ uid: String, _ device: String) -> Void)?
    /// Rooms: the paired phone has not gone: here, waited for, or not seen yet.
    func holds(uid: String) -> Bool { Camera2Rules.wifiDeviceID(fromUID: uid).map(book.holds) ?? false }
    /// Rooms: paired phones that are not listed and have not left: waited for, or not seen yet.
    var waitedFor: [String] {
        guard rooms else { return [] }
        let listed = Set(book.listed.map(\.id))
        return paired.filter { !listed.contains($0.id) && book.holds(id: $0.id) }.map { Camera2Rules.wifiDeviceUID($0.id) }
    }
    private let rooms = RoomsSurface.isOn
    /// Rooms: the phones that have been in the lists, by id, with what each calls itself.
    private var shownPhones: [String: String] = [:]
    /// R39.3: the pairing sheet is open: the server listens so a device can be added.
    var pairing = false
    /// A device has the live socket (Ready or Connected).
    var isPhoneConnected: Bool { liveUID != nil }
    var liveUID: String? { WifiDeviceRules.liveUID(state.devices) }
    func isLive(uid: String?) -> Bool { uid != nil && uid == liveUID }
    var pairedCount: Int { state.devices.count }
    /// The card name of the device whose state last changed (for the lines about it).
    private(set) var lastName: String?
    func name(ofUID uid: String?) -> String? { state.devices.first { $0.uid == uid }?.name }
    func provider() -> CameraSourceProvider { WifiPhoneProvider(items: PhoneCameraFeed.shared.rows.map(\.source)) }
    var statusLine: String {
        if !isPhoneConnected, let line = WifiCamWire.firewallLine(state.firewall) { return line }
        return WifiCamWire.statusLine(phone: state.liveHello, sending: state.sending, everConnected: state.everConnected)
    }
    /// R121: the firewall is in the way and no device is connected (the panel offers "Open Firewall settings").
    var firewallInTheWay: Bool { !isPhoneConnected && WifiCamWire.firewallLine(state.firewall) != nil }
    var isRunning: Bool { running }

    private let server: WifiCamServer
    private let decoder = WifiCamDecoder()
    /// R122: the phone's own microphone (decoded, lined up, metered). Its blocks go to `onMicBlock` only.
    let micIngest = WifiMicIngest()
    /// R122: a block of the phone's microphone for the take's voice file: mono 48 kHz samples, host-clock second of the first
    /// frame, the device id and its voice name ("<phone> mic"). Main thread.
    var onMicBlock: (([Float], Double, String, String) -> Void)?
    private nonisolated(unsafe) var micIdentity: (id: String, name: String)?
    private let sinkLock = NSLock()
    private nonisolated(unsafe) var lastPicture: TimeInterval = 0
    private var book: WifiDeviceBook
    /// The remembered phones (`wifiPairedDevices`), here or not.
    @Published private(set) var paired: [WifiPairedDevice] = []
    private var running = false
    /// The Mac address the code last carried (to tell when it moved).
    private var lastIP: String?
    private var ticker: Timer?
    private var stopWork: DispatchWorkItem?
    private var firewallTimer: Timer?
    private var firewallBurst: Timer?
    private var checkingFirewall = false
    private static let savedKey = "wifiPairedDevices"

    init() {
        let devices = WifiDeviceRules.decode(UserDefaults.standard.data(forKey: Self.savedKey))
        book = WifiDeviceBook(devices: devices)
        book.onlyWhileHere = RoomsSurface.isOn
        server = WifiCamServer(devices: devices)
        paired = devices
        WifiCamLog.sink = { CoordinatorController.sessionLog($0) }
        PresentationFeed.shared.onNewLink = { [server] in server.rotatePresenter() }
        decoder.onNeedKeyframe = { [server] in server.sendKeyframeRequest() }
        decoder.onDropped = { [server] in server.noteDrop() }
        decoder.onPicture = { [weak self] buffer in self?.offer(buffer) }
        server.onAddress = { [weak self] address, problem in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let moved = address.map { $0.ip != self.lastIP && self.lastIP != nil } ?? false
                    if let address { self.lastIP = address.ip }
                    self.update {
                        $0.address = address; $0.problem = problem
                        if NetworkChangeRules.tellsAboutPhones(addressChanged: moved, phoneEverConnected: $0.everConnected || self.isPhoneConnected) { $0.addressChanged = true }
                    }
                }
            }
        }
        server.onSessionStart = { [decoder, micIngest] _ in decoder.reset(); micIngest.reset() }
        server.onSessionEnd = { [decoder, micIngest] in decoder.reset(); micIngest.reset() }
        server.onAudioConfig = { [micIngest] cfg in micIngest.configure(cfg) }
        server.onAudio = { [micIngest] header, payload in micIngest.submit(header, payload) }
        micIngest.onBlock = { [weak self] samples, time in
            guard let self else { return }
            self.sinkLock.lock(); let who = self.micIdentity; self.sinkLock.unlock()
            guard let who else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.onMicBlock?(samples, time, who.id, who.name) } }
        }
        server.onHello = { [weak self] hello in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.update { $0.liveHello = hello; $0.everConnected = true } } }
        }
        server.onMerge = { [weak self] merge in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.onMerge?(merge) } }
        }
        server.onBook = { [weak self] book in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(book) } }
        }
        server.onConfig = { [decoder] config in decoder.configure(config) }
        server.onFrame = { [decoder] header, payload in decoder.submit(header, payload) }
        // The saved list is on screen from launch (as Not connected), before the server is even listening.
        commit(rebuilt(State()))
    }

    // MARK: One place that publishes

    /// The one way `state` changes. Order matters: the feed first, then the published value (so a subscriber that reads
    /// the feed when it is told sees the new devices), then the log and the availability callback.
    private func commit(_ new: State) {
        let old = state
        guard new != old else { return }
        PhoneCameraFeed.shared.setRows(new.devices)
        let live = new.devices.first { $0.uid == WifiDeviceRules.liveUID(new.devices) }
        sinkLock.lock(); micIdentity = live.map { ($0.id, PhoneMicRules.voiceName(cardName: $0.name)) }; sinkLock.unlock()
        state = new
        // Pairing and forgetting are not written down.
        for line in WifiDeviceRules.transitions(old: old.devices, new: new.devices) where !line.hasSuffix(" paired") && !line.hasSuffix(" removed") {
            WifiCamServer.log(line)
        }
        let was = WifiDeviceRules.liveUID(old.devices), now = WifiDeviceRules.liveUID(new.devices)
        let changed = old.devices.map(\.id) != new.devices.map(\.id)
        if let changedRow = new.devices.first(where: { r in old.devices.first { $0.id == r.id }?.link != r.link }) ?? old.devices.first(where: { r in !new.devices.contains { $0.id == r.id } }) {
            lastName = changedRow.name
        }
        if was != now || changed { onAvailabilityChange?(was, now) }
    }

    private func update(_ change: (inout State) -> Void) {
        var next = state
        change(&next)
        commit(next)
    }

    private func rebuilt(_ base: State) -> State {
        var next = base
        let live = book.live != nil
        next.sending = live && base.sending
        if !live { next.liveHello = nil }
        next.devices = WifiDeviceRules.rows(book: book,
                                            now: ProcessInfo.processInfo.systemUptime, sending: next.sending)
        return next
    }

    /// The server's book changed (on the main thread): rows, saved list, state.
    private func take(_ new: WifiDeviceBook) {
        book = new
        if new.devices != paired {
            paired = new.devices
            UserDefaults.standard.set(WifiDeviceRules.encode(new.devices), forKey: Self.savedKey)
        }
        commit(rebuilt(state))
        guard rooms else { return }
        for device in new.listed { shownPhones[device.id] = device.device }
        let there = Set(new.devices.map(\.id)).subtracting(new.left)
        for (id, device) in shownPhones where !there.contains(id) {
            shownPhones[id] = nil
            onPhoneLeft?(Camera2Rules.wifiDeviceUID(id), device)
        }
    }

    /// A finished picture, on the decoder's queue.
    private nonisolated func offer(_ buffer: CVPixelBuffer) {
        sinkLock.lock()
        lastPicture = ProcessInfo.processInfo.systemUptime
        sinkLock.unlock()
        // R42.2: to the Stage while the phone is the main camera, to the second-camera relay while it is the second.
        PhoneCameraFeed.shared.send(buffer)
    }

    /// Where the pictures go: the same owner a Mac camera uses (it routes them to whoever draws the second camera).
    func setRelay(_ camera: SecondCamera?) {
        PhoneCameraFeed.shared.setSecondReceiver(camera.map { camera in { camera.sendPhoneFrame($0) } })
    }

    func start() {
        stopWork?.cancel(); stopWork = nil
        guard !running else { return }
        running = true
        server.start()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        recheckFirewall()
        firewallTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.isPhoneConnected == false { self?.recheckFirewall() } }
        }
    }

    /// R121: asks the Application Firewall about this app, off the main thread (no root needed); logs once per change.
    func recheckFirewall() {
        guard running, !checkingFirewall else { return }
        checkingFirewall = true
        let path = Bundle.main.bundlePath
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let tool = "/usr/libexec/ApplicationFirewall/socketfilterfw"
            let verdict = WifiCamWire.firewallVerdict(
                globalState: Self.runTool(tool, ["--getglobalstate"]),
                blockAll: Self.runTool(tool, ["--getblockall"]),
                appBlocked: Self.runTool(tool, ["--getappblocked", path]))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.checkingFirewall = false
                    guard self.running, verdict != self.state.firewall else { return }
                    self.update { $0.firewall = verdict }
                    CoordinatorController.sessionLog("Wifi camera: firewall \(verdict)")
                }
            }
        }
    }

    /// R121: "Open Firewall settings"; looks again every 5 s for a minute so the message clears by itself.
    func openFirewallSettings() {
        for s in ["x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall",
                  "x-apple.systempreferences:com.apple.preference.security?Firewall"] {
            if let u = URL(string: s), NSWorkspace.shared.open(u) { break }
        }
        firewallBurst?.invalidate()
        var left = 12
        firewallBurst = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                self?.recheckFirewall()
                left -= 1
                if left <= 0 { t.invalidate() }
            }
        }
    }

    private nonisolated static func runTool(_ tool: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// R47.8: stopping waits a little (`WifiDeviceRules.stopGrace`) so a device that has just scanned, with the sheet
    /// already closed, is not cut off in the middle of its hello. `recheck` runs when the wait is over.
    func stop(clearing camera: SecondCamera?, after delay: Double = 0, recheck: @escaping () -> Void = {}) {
        guard running else { return }
        if delay > 0 {
            guard stopWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.stopWork = nil; recheck() }
            }
            stopWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return
        }
        stopWork?.cancel(); stopWork = nil
        running = false
        ticker?.invalidate(); ticker = nil
        firewallTimer?.invalidate(); firewallTimer = nil
        firewallBurst?.invalidate(); firewallBurst = nil
        server.stop()
        decoder.reset()
        book.dropLive()
        if rooms { book.leaveAll(); shownPhones.removeAll() }
        var next = rebuilt(state)
        next.address = nil; next.problem = nil; next.liveHello = nil; next.sending = false; next.addressChanged = false
        lastIP = nil
        commit(next)
        camera?.clearPictures()
    }

    /// R57.1: the saved list as it is now (for the one-time cleanup).
    var pairedDevices: [WifiPairedDevice] { paired }
    /// R57.1: drops entries without telling their pages (the cleanup of one phone paired twice).
    func dropDevices(ids: [String]) { for id in ids { server.remove(deviceID: id) } }

    /// R122: the live phone's microphone, for the console: its voice name and meter reading, nil when none is sending.
    func phoneMic() -> (name: String, levelDB: Double?)? {
        guard isPhoneConnected, micIngest.isSending else { return nil }
        sinkLock.lock(); let who = micIdentity; sinkLock.unlock()
        guard let who else { return nil }
        return (who.name, micIngest.levelDB())
    }

    /// The "address changed" line has been seen (the code was shown).
    func acknowledgeAddressChange() { if state.addressChanged { update { $0.addressChanged = false } } }

    func newCode() { server.newCode() }
    /// R47.6: "Disconnect" on a device's row: it is told "paused" and stays paired.
    func disconnect(uid: String) { if let id = Camera2Rules.wifiDeviceID(fromUID: uid) { server.disconnect(deviceID: id) } }
    /// R47.4: "Remove": forgotten here; if it is connected its page is told and stops.
    func remove(uid: String) { if let id = Camera2Rules.wifiDeviceID(fromUID: uid) { server.remove(deviceID: id) } }
    /// Rooms, "Remove from the room": it stays remembered.
    func sendAway(uid: String) { if let id = Camera2Rules.wifiDeviceID(fromUID: uid) { server.sendAway(deviceID: id) } }
    func setInUse(_ on: Bool) { server.setInUse(on) }
    func setKeeps(_ on: Bool) { server.setKeeps(on) }

    /// Stage mode (S8): a new presenter token (the old page and QR stop working, a live presenter is dropped).
    func newPresenterLink() { server.rotatePresenter() }
    /// Stage mode left (S8): the presenter's socket closes and its deck, mirror and temp files are thrown away.
    func endPresenterSession() { server.endPresenterSession() }

    /// "Sending" means a picture arrived in the last two seconds.
    private func tick() {
        if rooms { server.followLeaving() }
        sinkLock.lock(); let last = lastPicture; sinkLock.unlock()
        let sending = isPhoneConnected && ProcessInfo.processInfo.systemUptime - last < 2
        if sending != state.sending {
            var next = state
            next.sending = sending
            commit(rebuilt(next))
        }
    }
}

extension WifiDeviceRow {
    /// R36.1: as a camera source, with its state in a word under the name (R47.1).
    var source: CameraSource { CameraSource(id: uid, name: name, kind: .phoneOverWiFi, detail: link.title) }
}

/// R39.1, R47.1: the paired devices as a camera-source provider (R36.1): one source each, connected or not.
struct WifiPhoneProvider: CameraSourceProvider {
    let items: [CameraSource]
    var kind: CameraSourceKind { .phoneOverWiFi }
    func sources() -> [CameraSource] { items }
}

extension CoordinatorController {

    /// Starts or stops the device server. R47.3: it listens while any device is paired (so a phone can come back by itself),
    /// while the pairing sheet is open, and while a saved camera choice points at a phone. With none of those it stops, after
    /// a short grace (`WifiDeviceRules.stopGrace`) so a device that has just scanned is not cut off. Main thread; cheap to call
    /// again.
    func syncWifiCamera() {
        if wifiShouldListen {
            wifiCamera.setRelay(secondCamera)
            wifiCamera.start()
        } else {
            wifiCamera.stop(clearing: secondCamera, after: WifiDeviceRules.stopGrace) { [weak self] in
                guard let self, !self.wifiShouldListen else { return }
                self.wifiCamera.stop(clearing: self.secondCamera)
            }
        }
    }

    private var wifiShouldListen: Bool {
        // The rooms interface listens only when a room asked for its devices.
        if RoomsSurface.isOn { return RoomPeopleRules.deviceServerRuns(askedInRoom: roomDevicesAsked, pairing: wifiCamera.pairing) }
        return WifiCamRules.shouldListen(saved: camera2UID, mainChoices: cameraDirectorSettings.cameraUIDs, pairing: wifiCamera.pairing,
                                  phoneConnected: wifiCamera.isPhoneConnected, paired: wifiCamera.pairedCount,
                                  stageMode: RoomSessionRules.stageWantsDeviceServer(stageMode: meetingMode == .stage,   // S2.4: the presenter page outlives a quick tab switch
                                                                             roomsInterface: RoomsSurface.isOn,
                                                                             stageServicesUp: stageServicesUp))
    }

    /// R39.7, R42.2: tells the phone whether it is on air: the Stage films it as the main camera, or the recording or the
    /// meeting draws it as the second camera (`secondNeeded`). Best effort.
    func reportWifiCameraInUse(_ secondNeeded: Bool) {
        let mainInUse = stage != nil && cameraRuns && phoneIsMainCamera
        wifiCamera.setInUse(PhoneCameraRules.inUse(mainInUse: mainInUse, secondNeeded: secondNeeded, connected: wifiCamera.isPhoneConnected))
    }

    /// R42.2: the connected device is the main camera right now.
    var phoneIsMainCamera: Bool {
        guard let live = wifiCamera.liveUID else { return false }
        return mainCameraUID == live
    }

    /// R47.4: "Remove this phone": it is forgotten, leaves any slot (the main camera falls back per R42.4, the second
    /// camera becomes none), and its page is told and stops. In a room, "Remove from the room" keeps it remembered.
    func removeWifiDevice(uid: String) { dropWifiDevice(uid: uid, forgetting: !RoomsSurface.isOn) }

    /// Rooms, Settings: "Forget". It is out of the remembered list and needs a new scan.
    func forgetWifiPhone(uid: String) { dropWifiDevice(uid: uid, forgetting: true) }

    private func dropWifiDevice(uid: String, forgetting: Bool) {
        applyCameraSetup(.wifiRemoved(uid))
        if forgetting { wifiCamera.remove(uid: uid) } else { wifiCamera.sendAway(uid: uid) }
        if stage != nil { applyCameraStateLive() }
        cameraSetupChanged()
    }

    /// R57.1: the same phone paired again (its page lost its id): the slots that pointed at the old entry follow it.
    func wifiDeviceMerged(_ merge: WifiDeviceBook.Merge) {
        remapSlots(from: Camera2Rules.wifiDeviceUID(merge.oldID), to: Camera2Rules.wifiDeviceUID(merge.newID))
    }

    private func remapSlots(from old: String, to new: String) {
        applyCameraSetup(.wifiRenamed(from: old, to: new))
    }

    /// R57.1: once, at launch: one phone paired twice (same label) is merged into the entry a slot uses.
    func mergeDuplicateWifiDevicesOnce() {
        let key = "wifiDuplicatesMerged"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let slots = Set(([camera2UID] + cameraDirectorSettings.cameraUIDs).compactMap { Camera2Rules.wifiDeviceID(fromUID: $0) })
        let result = WifiDeviceRules.mergeDuplicates(wifiCamera.pairedDevices, slotIDs: slots)
        guard !result.merged.isEmpty else { return }
        for m in result.merged {
            remapSlots(from: Camera2Rules.wifiDeviceUID(m.old), to: Camera2Rules.wifiDeviceUID(m.keeper))
        }
        wifiCamera.dropDevices(ids: result.merged.map(\.old))
    }

    /// R47.6: "Disconnect": the device is paused (it stays paired and can connect again when its person taps Start).
    func disconnectWifiDevice(uid: String) { wifiCamera.disconnect(uid: uid) }

    /// R47.8: a camera choice saved by an older build (one phone, one id) moves to the device that is there.
    private func migrateLegacyPhoneChoice() {
        let rows = wifiCamera.state.devices
        guard !rows.isEmpty else { return }
        let devices = rows.map { WifiPairedDevice(id: $0.id, device: "", kind: $0.kind) }
        let legacy = Camera2Rules.wifiPhoneUID
        let moved = WifiDeviceRules.migratedUID(legacy, rows: rows, devices: devices)
        if moved != legacy { applyCameraSetup(.wifiRenamed(from: legacy, to: moved)) }
    }

    /// R42.4, R47: the live device changed, or one was added or removed. As the main camera it falls back to the next camera
    /// while it is away (the meeting never freezes on its last picture) and returns by itself when it reconnects; one short
    /// line each way. As the second camera R39.1's line is said. Then the slots and the server are re-checked.
    func phoneAvailabilityChanged(was: String?, now: String?) {
        migrateLegacyPhoneChoice()
        let name = wifiCamera.lastName ?? "The phone"
        let second = camera2UID
        // Rooms say nothing of a short drop, and have a line of their own for a phone that left (`roomPhoneLeft`).
        if !RoomsSurface.isOn, was != now, Camera2Rules.isWifiPhone(second), was == second, now != second {
            let note = WifiCamRules.lostLine(name: name)
            cameraSlotNotice = note
            log(note)
        }
        let savedMain = cameraDirectorSettings.cameraUIDs.first
        let change = PhoneCameraRules.mainChange(phoneIsSavedMain: Camera2Rules.isWifiPhone(savedMain),
                                                 wasConnected: was != nil && was == savedMain, isConnected: now != nil && now == savedMain)
        if change != .none, RoomsSurface.isOn {
            applyCameraStateLive()
        } else if change != .none {
            let note = change == .lost
                ? PhoneCameraRules.lostMainLine(phoneName: name, fallbackName: mainCameraUID.flatMap { LocalDeviceResolver.cameraName(uid: $0) })
                : PhoneCameraRules.backMainLine(phoneName: name)
            cameraSlotNotice = note
            log(note)
            if phase.isInMeeting { ToastController.show(note, kind: .info, dismissAfter: 8) }
            applyCameraStateLive()   // the Stage opens or lets go of the phone's input
        }
        cameraSetupChanged()
    }
}
