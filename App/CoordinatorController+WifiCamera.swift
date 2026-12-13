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

/// What Settings > Studio shows under the picker, and the thread-safe bridge from the server to the program.
@MainActor
final class WifiCameraModel: ObservableObject {
    struct State: Equatable {
        var address: WifiCamServer.Address?
        var problem: String?
        var phone: WifiCamWire.Hello?
        var sending = false
        var everConnected = false
    }

    @Published private(set) var state = State() {
        didSet {
            if let phone = state.phone { lastName = WifiCamWire.cardName(device: phone.device, owner: CoordinatorController.ownerFirstName) }
            // R42: the phone is one more camera in every list (`LocalDeviceResolver.availableCameras()` reads the feed).
            PhoneCameraFeed.shared.setPhone(name: state.phone == nil ? nil : lastName)
            if (oldValue.phone != nil) != (state.phone != nil) { onAvailabilityChange?() }
        }
    }
    /// R39.1, R42: the phone connected or went (main thread): the camera lists and the slots are re-checked.
    var onAvailabilityChange: (() -> Void)?
    /// R39.3: the pairing sheet is open: the server listens so a phone can be added, chosen or not.
    var pairing = false
    var isPhoneConnected: Bool { state.phone != nil }
    /// The card name of the phone that was last connected (for the line when it goes).
    private(set) var lastName: String?
    /// R39.1: the connected phone as a camera source; nil when none is connected.
    func sourceForList(owner: String) -> CameraSource? {
        guard let phone = state.phone else { return nil }
        return CameraSource(id: Camera2Rules.wifiPhoneUID, name: WifiCamWire.cardName(device: phone.device, owner: owner), kind: .phoneOverWiFi)
    }
    func provider(owner: String) -> CameraSourceProvider { WifiPhoneProvider(source: sourceForList(owner: owner)) }
    var statusLine: String { WifiCamWire.statusLine(phone: state.phone, sending: state.sending, everConnected: state.everConnected) }
    var isRunning: Bool { running }

    private let server = WifiCamServer()
    private let decoder = WifiCamDecoder()
    private let sinkLock = NSLock()
    private nonisolated(unsafe) var lastPicture: TimeInterval = 0
    private var running = false
    private var ticker: Timer?

    init() {
        WifiCamLog.sink = { CoordinatorController.sessionLog($0) }
        decoder.onNeedKeyframe = { [server] in server.sendKeyframeRequest() }
        decoder.onPicture = { [weak self] buffer in self?.offer(buffer) }
        server.onAddress = { [weak self] address, problem in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.state.address = address; self?.state.problem = problem } }
        }
        server.onPhoneConnected = { [weak self, decoder] in
            decoder.reset()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.state.phone = nil; self?.state.sending = false; self?.state.everConnected = true } }
        }
        server.onHello = { [weak self] hello in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.state.phone = hello } }
        }
        server.onConfig = { [decoder] config in decoder.configure(config) }
        server.onFrame = { [decoder] header, payload in decoder.submit(header, payload) }
        server.onPhoneGone = { [weak self, decoder] in
            decoder.reset()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.state.phone = nil; self?.state.sending = false } }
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

    /// Where the pictures go: the same relay a Mac camera uses (the program and the meeting camera).
    func setRelay(_ relay: Camera2Relay?) {
        PhoneCameraFeed.shared.setSecondReceiver(relay.map { relay in { relay.send($0) } })
    }

    func start() {
        guard !running else { return }
        running = true
        server.start()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop(clearing relay: Camera2Relay?) {
        guard running else { return }
        running = false
        ticker?.invalidate(); ticker = nil
        server.stop()
        decoder.reset()
        state = State()
        relay?.clear()
    }

    func newCode() { server.newCode() }
    /// R39.1: "Disconnect" on the phone's card: the phone is dropped (it can scan again).
    func disconnect() { server.newCode() }
    func setInUse(_ on: Bool) { server.setInUse(on) }

    /// "Sending" means a picture arrived in the last two seconds.
    private func tick() {
        sinkLock.lock(); let last = lastPicture; sinkLock.unlock()
        let sending = state.phone != nil && ProcessInfo.processInfo.systemUptime - last < 2
        if sending != state.sending { state.sending = sending }
    }
}

/// R39.1: the phone as a camera-source provider (R36.1): one source while a phone is connected, none otherwise.
struct WifiPhoneProvider: CameraSourceProvider {
    let source: CameraSource?
    var kind: CameraSourceKind { .phoneOverWiFi }
    func sources() -> [CameraSource] { source.map { [$0] } ?? [] }
}

extension CoordinatorController {

    /// Starts or stops the phone server. It listens while the phone is the saved second camera (so a dropped phone
    /// can come back), while the pairing sheet is open, and while a phone is connected (its card stays).
    /// Main thread; cheap to call again.
    func syncWifiCamera() {
        let run = WifiCamRules.shouldListen(saved: camera2UID, mainChoices: cameraDirectorSettings.cameraUIDs, pairing: wifiCamera.pairing, phoneConnected: wifiCamera.isPhoneConnected)
        if run {
            wifiCamera.setRelay(camera2Relay)
            wifiCamera.start()
        } else {
            wifiCamera.stop(clearing: camera2Relay)
        }
    }

    /// R39.7, R42.2: tells the phone whether it is on air: the Stage films it as the main camera, or the recording or the
    /// meeting draws it as the second camera (`secondNeeded`). Best effort.
    func reportWifiCameraInUse(_ secondNeeded: Bool) {
        let mainInUse = stage != nil && cameraRuns && phoneIsMainCamera
        wifiCamera.setInUse(PhoneCameraRules.inUse(mainInUse: mainInUse, secondNeeded: secondNeeded, connected: wifiCamera.isPhoneConnected))
    }

    /// R42.2: the connected phone is the main camera right now.
    var phoneIsMainCamera: Bool {
        guard wifiCamera.isPhoneConnected else { return false }
        return mainCameraUID(available: LocalDeviceResolver.availableCameras().map(\.id)) == Camera2Rules.wifiPhoneUID
    }

    /// R42.4: the phone connected or went. As the main camera it falls back to the next camera while it is away (the
    /// meeting never freezes on its last picture) and returns by itself when it reconnects; one short line each way. As
    /// the second camera R39.1's line is said. Then the slots and the server are re-checked.
    func phoneAvailabilityChanged() {
        let connected = wifiCamera.isPhoneConnected
        let name = wifiCamera.lastName ?? "The phone"
        if !connected, Camera2Rules.isWifiPhone(camera2UID) {
            let note = WifiCamRules.lostLine(name: name)
            cameraSlotNotice = note
            log(note)
        }
        let change = PhoneCameraRules.mainChange(phoneIsSavedMain: PhoneCameraRules.isSavedMain(cameraDirectorSettings.cameraUIDs),
                                                 wasConnected: !connected, isConnected: connected)
        if change != .none {
            let note = change == .lost
                ? PhoneCameraRules.lostMainLine(phoneName: name, fallbackName: mainCameraUID(available: LocalDeviceResolver.availableCameras().map(\.id)).flatMap { LocalDeviceResolver.cameraName(uid: $0) })
                : PhoneCameraRules.backMainLine(phoneName: name)
            cameraSlotNotice = note
            log(note)
            if phase.isInMeeting { ToastController.show(note, kind: .info, dismissAfter: 8) }
            applyCameraStateLive()   // the Stage opens or lets go of the phone's input
        }
        syncCamera2()
    }
}
