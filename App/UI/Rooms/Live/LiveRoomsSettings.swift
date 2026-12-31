//
//  LiveRoomsSettings.swift
//  Greenroom Rooms
//
//  Settings on the engine (the first run is LiveRoomsSetup.swift): the page's values and presses, its own look through the camera
//  and microphone, and the one door every "open settings" call goes through. App only.
//

import AppKit
import AVFoundation
import Combine
import SwiftUI

/// Every "open Settings" call ends here while the rooms interface is on: a page of the rooms window.
@MainActor enum RoomsSettingsDoor {
    static var webApp: URL? { URL(string: QuestionsRules.serviceOrigin + "/rooms/") }
    static var connectionsPage: URL? { URL(string: QuestionsRules.serviceOrigin + "/app/account/#connections") }

    static func open(tab: String? = nil) {
        guard let coordinator = CoordinatorController.shared else { return }
        // "Show or hide Recording" (its key) asks for the Studio tab. With a room open that is the room's own panel,
        // and the key takes nothing from the app in front.
        if tab == SettingsTabs.studioID, coordinator.roomIsOpen {
            let store = LiveRoomStore.shared(coordinator)
            return store.actions.toggleRecordingPanel(in: store.current)
        }
        NSApp.activate(ignoringOtherApps: true)
        coordinator.mainWindowOpenedOnPurpose()
        SwiftUIActions.openWindow?(id: "main")
        coordinator.showMainWindow()
        switch coordinator.mainPage {
        case .sessions, .detail, .report: coordinator.mainPage = .home
        case .home, .stageConsole, .editor: break
        }
        LiveRoomStore.shared(coordinator).showSettings(RoomsSettingsPart.of(tab: tab))
    }
}

struct LiveRoomsSettingsPage: View {
    @ObservedObject var coordinator: CoordinatorController
    @ObservedObject var store: LiveRoomStore
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var share = ShareController.shared
    @ObservedObject private var shortcuts = RoomShortcuts.shared
    /// Why the key last pressed was not taken.
    @State private var keyRefused: String?
    @StateObject private var devices = RoomsSettingsDevices()
    @AppStorage(CloudRules.autoSaveKey) private var copies = true
    @State private var space = ""
    @State private var folderProblem: String?
    /// Why the folder last picked was not taken.
    @State private var folderRefused: String?

    var body: some View {
        RoomsSettingsView(values: values, actions: actions, meter: devices.meter,
                          picker: store.settingsPart == .background ? .background : nil,
                          dialog: store.settingsPart == .shortcuts ? .shortcuts : store.settingsPart == .help ? .help : nil) { AnyView(picture) }
            .id(store.settingsPart)
            .roomsRememberedPhones(coordinator)
            .background(WindowVisibility { devices.visible = $0; run() })
            .onAppear {
                devices.read()
                coordinator.followSpeaker()   // a speaker plugged in or out redraws the page
                readSpace()
                refresh()
            }
            .onDisappear { devices.stop() }
            .roomsShortcutsStopListening(shortcuts)
            .onChange(of: wanted, initial: true) { _, _ in run() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                // Back from the browser or System Settings.
                devices.read()
                readSpace()
                refresh()
                run()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in devices.read() }
            .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in devices.read() }
    }

    @ViewBuilder private var picture: some View {
        if values.picture == .room {
            LiveRoomPicture(coordinator: coordinator, mine: true)
        } else {
            RoomsLookPicture(look: devices.look)
        }
    }

    private func refresh() {
        coordinator.loadSecretsIfNeeded()
        Task {
            await ConnectionsStore.shared.sync()
            await share.refreshConnectionIfDue(activated: true)
        }
    }

    private func readSpace() {
        let chosen = AppIdentity.recordingsFolder
        let needs = SessionRecorder.minimumFreeBytes * 3
        // Looked at again each time: a drive that came back is no longer a problem.
        folderProblem = RoomsFolderRules.troubleWords(chosen: chosen, needs: needs) ?? RoomsFolderRules.slowWords(chosen)
        let used = RoomsFolderRules.place(chosen: chosen, needs: needs).folder
        let free = RoomsFolderRules.isDefault(used) ? SessionFolders.recordingsFreeBytesIn(used)
            : RoomsFolderRules.Probe.real.freeBytes(used)
        let settings = StorageEstimateRules.Settings(kind: .record)
        let rate = StorageEstimateRules.rate(settings: settings, samples: [])
        space = RoomsSettingsValues.spaceLine(freeBytes: free,
                                              secondsLeft: StorageEstimateRules.secondsLeft(freeBytes: free ?? 0, rate: rate))
    }

    // MARK: The camera and microphone, only while the page shows

    private var roomHasTheCamera: Bool { store.current != nil || coordinator.roomIsOpen }

    private var mainCamera: String? {
        coordinator.cameraSetup.main(coordinator.cameraDevices(from: devices.cameras))
    }

    private struct Wanted: Equatable { var camera: String?; var mic: String?; var background: CameraBackground; var image: String }

    /// What this page should have open: nothing of the camera while a room or anything else has it.
    private var wanted: Wanted {
        let camera = !roomHasTheCamera && !coordinator.sceneInUse && !coordinator.isRunning && !coordinator.stageLive
            && coordinator.cameraProbe.phase != .measuring && AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        return Wanted(camera: camera ? mainCamera : nil,
                      mic: MicrophoneTap.isAuthorized ? coordinator.micDeviceUID : nil,
                      background: coordinator.cameraBackground, image: coordinator.cameraBackgroundImage)
    }

    private func run() {
        let w = wanted
        devices.run(camera: w.camera, mic: w.mic, background: w.background, image: w.image)
    }

    // MARK: Values

    private var values: RoomsSettingsValues {
        var v = RoomsSettingsValues()
        switch account.state {
        case .signedOut: v.account = .signedOut(problem: account.problem)
        case .signingIn(let code): v.account = .signingIn(code: code)
        case .signedIn(let profile): v.account = .signedIn(name: profile.name, email: profile.email)
        }
        v.guestsConnected = coordinator.zoomSDKReady && coordinator.zoomHostingReady && !coordinator.zoomNeedsMorePermission
        v.guestsRanOut = coordinator.zoomNeedsMorePermission

        let video = AVCaptureDevice.authorizationStatus(for: .video)
        let uid = mainCamera
        if roomHasTheCamera {
            v.picture = .room
        } else if video == .notDetermined {
            v.picture = .needsAccess
        } else if video != .authorized {
            v.picture = .blocked
        } else if coordinator.sceneInUse || coordinator.isRunning || coordinator.stageLive {
            v.picture = .nothing("Your camera is in use")
        } else if uid == nil {
            v.picture = .nothing("No camera is connected")
        } else if uid.flatMap(AVCaptureDevice.init(uniqueID:)) == nil {
            v.picture = .nothing("Your phone shows in the room")
        } else {
            v.picture = .camera
        }

        if v.picture == .camera { v.pictureShape = devices.shape }
        let sources = coordinator.recordCameraSources(from: devices.cameras)
        let lists = RoomsDevicePick.lists(sources: sources, camera: uid, mics: devices.mics, mic: coordinator.micDeviceUID)
        (v.cameras, v.cameraName, v.mics, v.micName) = (lists.cameras, lists.cameraName, lists.mics, lists.micName)
        let outputs = LiveRoomDevices.shared.speakers
        let speaker = coordinator.speakerDeviceUID
        if outputs.count > 1 || (!speaker.isEmpty && !outputs.contains { $0.id == speaker }) {
            v.speakers = [RoomsSettingsChoice(id: "", name: "Same as the Mac", isChosen: speaker.isEmpty)]
                + outputs.map { RoomsSettingsChoice(id: $0.id, name: $0.name, isChosen: $0.id == speaker) }
            v.speakerName = v.speakers.first(where: \.isChosen)?.name ?? "Not connected"
        }
        let audio = AVCaptureDevice.authorizationStatus(for: .audio)
        v.micBlocked = audio == .denied || audio == .restricted

        let kind = coordinator.cameraBackground
        let image = coordinator.cameraBackgroundImage
        let preset = CameraBackgroundPreset(rawValue: CameraBackgroundPreset.shown(image))
        v.background = kind == .normal ? RoomSetupRules.noBackground : (kind == .blur ? RoomSetupRules.blurBackground : preset?.label ?? "Your picture")
        v.backgrounds = [RoomsSettingsChoice(id: "normal", name: RoomSetupRules.noBackground, isChosen: kind == .normal),
                         RoomsSettingsChoice(id: "blur", name: RoomSetupRules.blurBackground, isChosen: kind == .blur)]
            + CameraBackgroundPreset.offered.map {
                RoomsSettingsChoice(id: $0.rawValue, name: $0.label, isChosen: kind == .image && preset == $0)
            }
            + [RoomsSettingsChoice(id: "own", name: "Choose a picture\u{2026}", isChosen: kind == .image && preset == nil)]

        v.spaceLine = space
        v.folderTitle = RoomsFolderRules.title(AppIdentity.recordingsFolder)
        v.folderProblem = folderRefused ?? folderProblem
        v.copiesToCloud = account.profile != nil && share.cloudContext.connected ? copies : nil
        v.countdown = coordinator.recordingCountdownSeconds
        v.keys = .of(shortcuts.map, off: shortcuts.off, recording: shortcuts.recording, refused: keyRefused,
                     anywhere: shortcuts.anywhere, voiceOver: shortcuts.voiceOver, wispr: shortcuts.wisprRunning)
        v.version = "Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")"
        if let take = store.current?.recording {
            v.recording = take.paused ? "Paused \(RoomsClock.mmss(take.seconds))" : "Recording \(RoomsClock.mmss(take.seconds))"
        }
        v.signOutBlocked = RoomSignOut.blocked(roomIsOpen: coordinator.roomIsOpen)
        return v
    }

    // MARK: Presses

    private var actions: RoomsSettingsActions {
        var a = RoomsSettingsActions()
        let coordinator = coordinator
        let store = store
        let account = account
        let devices = devices
        a.back = { store.leaveSettings() }
        a.wireShortcuts(shortcuts, refused: $keyRefused)
        a.signIn = { account.signIn() }
        a.cancelSignIn = { account.cancel() }
        a.openSignInPage = { if let page = account.linkPage { NSWorkspace.shared.open(page) } }
        a.signOut = { account.signOut() }
        a.connectGuests = {
            // The page in the browser can only finish for a signed-in Mac.
            switch RoomPeopleRules.connect(signedIn: account.isSignedIn) {
            case .signIn: account.signIn()
            case .connections: if let url = RoomsSettingsDoor.connectionsPage { NSWorkspace.shared.open(url) }
            }
        }
        a.chooseCamera = { uid in
            RoomsDevicePick.camera(uid, coordinator, store)
        }
        a.chooseMic = { uid in RoomsDevicePick.mic(uid, coordinator, store) }
        a.chooseSpeaker = { uid in RoomsDevicePick.speaker(uid, coordinator, store) }
        a.chooseBackground = { id in
            // In a room the choice is the room\u{2019}s, and the room says what is wanted.
            if coordinator.roomIsOpen {
                // Cancelled, or a file it cannot use: the room's choice stays.
                if id == "own", !coordinator.chooseCameraBackgroundImage() { return }
                return store.actions.setup.background(id)
            }
            switch id {
            case "normal": coordinator.cameraBackground = .normal
            case "blur": coordinator.cameraBackground = .blur
            case "own": coordinator.chooseCameraBackgroundImage()
            default:
                coordinator.cameraBackgroundImage = id
                coordinator.cameraBackground = .image
            }
        }
        a.showFolder = {
            let folder = AppIdentity.recordingsFolder
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
        a.changeFolder = { changeFolder() }
        a.toggleCloudCopy = { $copies.wrappedValue.toggle() }
        a.setCountdown = { seconds in
            if coordinator.roomIsOpen { return store.actions.setup.countdown(seconds) }
            coordinator.recordingCountdownSeconds = seconds
        }
        a.runSetup = {
            RoomsSetupProgress(again: true).save(.standard)
            store.leaveSettings()
            coordinator.presentOnboarding()
        }
        a.askAccess = {
            Task { @MainActor in
                await RoomPermissions.askCameraAndMicrophone()
                devices.read()
                store.permissions.readAgain()
                coordinator.objectWillChange.send()
            }
        }
        a.openCameraSettings = { Self.openPrivacy("Privacy_Camera") }
        a.openMicSettings = { Self.openPrivacy("Privacy_Microphone") }
        return a
    }

    private func changeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save here"
        panel.directoryURL = AppIdentity.recordingsFolder
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        // Asked after the panel: a recording may have started while it was up.
        let recording = coordinator.isRecording || coordinator.isSavingRecording || coordinator.takeBusy
        folderRefused = RoomsFolderRules.refusal(folder, isRecording: recording)
        guard folderRefused == nil else { return }
        RoomsFolderRules.use(folder, defaults: .standard)
        readSpace()
    }

    private static func openPrivacy(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - The page's own devices

@MainActor final class RoomsSettingsDevices: ObservableObject {
    @Published private(set) var cameras: [LocalDeviceResolver.Camera] = []
    @Published private(set) var mics: [LocalDeviceResolver.Microphone] = []
    /// Width over height of what the camera sends: the picture's box takes it, so there are no bands.
    @Published private(set) var shape: CGFloat = 16.0 / 9
    let meter = RoomsSettingsMeter()
    /// The camera with your look on it, from the same publisher as everywhere: the only picture this page has.
    let look = CameraLookPreview()
    /// The window is on screen: nothing is open while it isn't.
    var visible = false { didSet { if !visible { stop() } } }

    private var mic: String?
    private var tap: MicrophoneTap?

    init() {
        look.onShape = { [weak self] shape in
            MainActor.assumeIsolated { if self?.shape != shape { self?.shape = shape } }
        }
    }

    func read() {
        cameras = LocalDeviceResolver.availableCamerasWithPaired()
        mics = LocalDeviceResolver.availableMicrophones()
    }

    func run(camera chosen: String?, mic wantedMic: String?, background: CameraBackground, image: String) {
        guard visible else { return }
        look.run(camera: chosen, background: background, image: image)
        if wantedMic != mic {
            mic = wantedMic
            tap?.stop()
            tap = nil
            meter.level = 0
            meter.delivering = false
            guard let uid = wantedMic else { return }
            let made = MicrophoneTap()
            let meter = meter
            made.onSamples = { buffer in
                let level = Self.level(buffer)
                DispatchQueue.main.async {
                    meter.level = level
                    if !meter.delivering { meter.delivering = true }
                }
            }
            made.start(uid: uid) { _ in }
            tap = made
        }
    }

    func stop() {
        look.stop()
        mic = nil
        tap?.stop()
        tap = nil
        meter.level = 0
    }

    /// The tap's format is interleaved 32-bit float. -50 dB and below is still, -10 dB is full.
    nonisolated private static func level(_ buffer: CMSampleBuffer) -> Double {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return 0 }
        var length = 0
        var data: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &length, totalLengthOut: nil,
                                          dataPointerOut: &data) == noErr, let data, length >= 4 else { return 0 }
        let count = length / MemoryLayout<Float>.size
        let sum = data.withMemoryRebound(to: Float.self, capacity: count) { samples in
            (0..<count).reduce(Float(0)) { $0 + samples[$1] * samples[$1] }
        }
        let decibels = 10 * log10(Double(sum) / Double(count) + 1e-12)
        return min(max((decibels + 50) / 40, 0), 1)
    }
}

// MARK: - AppKit

/// Says whether the window holding it can be seen: closed, minimised or covered counts as not.
struct WindowVisibility: NSViewRepresentable {
    let changed: (Bool) -> Void

    final class Probe: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var observer: NSObjectProtocol?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            if let window {
                observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                                  object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tell() }
                }
            }
            tell()
        }
        private func tell() {
            let seen = window?.occlusionState.contains(.visible) ?? false
            DispatchQueue.main.async { [changed] in changed(seen) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.changed = changed
        return probe
    }
    func updateNSView(_ probe: Probe, context: Context) { probe.changed = changed }
}
