//
//  CoordinatorController+WifiCamera.swift
//  Greenroom
//
//  Phone over wifi (docs/specs/studio-recording.md, R35): a phone's browser becomes Camera 2. The Mac serves a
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

    @Published private(set) var state = State()
    var statusLine: String { WifiCamWire.statusLine(phone: state.phone, sending: state.sending, everConnected: state.everConnected) }
    var isRunning: Bool { running }

    private let server = WifiCamServer()
    private let decoder = WifiCamDecoder()
    private let sinkLock = NSLock()
    private nonisolated(unsafe) var sink: ProgramCompositor?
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
        let program = sink
        lastPicture = ProcessInfo.processInfo.systemUptime
        sinkLock.unlock()
        program?.offerCamera2(buffer)
    }

    /// The program that gets the pictures (nil while there is none: pictures are then decoded and dropped).
    func setProgram(_ program: ProgramCompositor?) {
        sinkLock.lock(); sink = program; sinkLock.unlock()
    }

    func start() {
        guard !running else { return }
        running = true
        server.start()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop(clearing program: ProgramCompositor?) {
        guard running else { return }
        running = false
        ticker?.invalidate(); ticker = nil
        server.stop()
        decoder.reset()
        state = State()
        program?.clearCamera2()
    }

    func newCode() { server.newCode() }
    func setInUse(_ on: Bool) { server.setInUse(on) }

    /// "Sending" means a picture arrived in the last two seconds.
    private func tick() {
        sinkLock.lock(); let last = lastPicture; sinkLock.unlock()
        let sending = state.phone != nil && ProcessInfo.processInfo.systemUptime - last < 2
        if sending != state.sending { state.sending = sending }
    }
}

extension CoordinatorController {

    /// Starts or stops the phone server to match the Camera 2 choice. Main thread; cheap to call again.
    func syncWifiCamera() {
        if Camera2Rules.isWifiPhone(camera2UID) {
            wifiCamera.setProgram(program)
            wifiCamera.start()
        } else {
            wifiCamera.stop(clearing: program)
        }
    }

    /// R35.7: tells the phone whether the recording is drawing Camera 2 right now (best effort).
    func reportWifiCameraInUse(live: Shot, previewed: [Shot]) {
        guard Camera2Rules.isWifiPhone(camera2UID) else { return }
        wifiCamera.setInUse(program != nil && Camera2Rules.needsCamera2(chosen: true, live: live, previewed: previewed))
    }
}
