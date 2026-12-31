//
//  LiveRoomsSetup.swift
//  Greenroom Rooms
//
//  The setup on the engine (`Store/RoomsSetupFlow.swift` decides, `FirstRun/` draws): when it is up, the facts it
//  reads, the person's own picture and microphone only while the camera page shows, and its presses. Also the
//  card shown before macOS asks over a room. App only.
//

import AppKit
import AVFoundation
import SwiftUI

/// The setup in place of the page, and the card shown before macOS asks over it.
struct RoomsFirstRunHost<Page: View>: View {
    let coordinator: CoordinatorController
    @ObservedObject var store: LiveRoomStore
    @ObservedObject var engine: RoomsFollow<RoomsEngineShown<CoordinatorController.MainPage>>
    @ViewBuilder var page: () -> Page

    var body: some View {
        ZStack {
            // In place of the page, not over it: the page's opening would take the first press.
            Group {
                if setsUp {
                    LiveRoomsSetupPage(coordinator: coordinator, store: store)
                        .ignoresSafeArea()
                } else {
                    page()
                }
            }
            .roomsBehind(store.askingAccess)
            if store.askingAccess {
                RoomsAccessCard(goOn: store.allowAccess, notNow: store.close)
                    .ignoresSafeArea()
            }
        }
        // The old setup window never shows: what would open it is answered here.
        .onChange(of: engine.value.showOnboarding, initial: true) { _, showing in
            let kept = RoomsSetupProgress.load(.standard)
            let again = kept?.again == true
            guard showing else {
                // Run again from Settings, and the app was reopened in the middle of it.
                if again { coordinator.presentOnboarding() }
                return
            }
            guard !again, kept?.update != true else { return }
            if UserDefaults.standard.bool(forKey: "hasCompletedOnboarding") {
                // A setup guide was asked for: what it set up is on the Settings page.
                coordinator.completeOnboarding()
                RoomsSettingsDoor.open()
            } else if !store.list.isFirstTime {
                coordinator.completeOnboarding()
            }
        }
    }

    /// A room opened from outside, and Settings (Command-comma), are shown over it.
    private var setsUp: Bool {
        engine.value.showOnboarding && store.current == nil && store.page != .settings && RoomsSetupFlow.shows(
            asked: engine.value.showOnboarding, completed: UserDefaults.standard.bool(forKey: "hasCompletedOnboarding"),
            isFirstTime: store.list.isFirstTime, again: RoomsSetupProgress.load(.standard)?.again == true,
            update: RoomsSetupProgress.load(.standard)?.update == true)
    }
}

/// A camera or microphone pick made outside a room's own menus.
@MainActor enum RoomsDevicePick {
    static func camera(_ uid: String, _ coordinator: CoordinatorController, _ store: LiveRoomStore) {
        // With a room open it is that room's pick, as in its own camera menu.
        if coordinator.roomIsOpen { return store.actions.chooseCamera(uid) }
        coordinator.applyCameraChange(CameraModeRules.pick(uid, slot: 0, mode: coordinator.cameraMode,
                                                           state: coordinator.cameraModeState))
    }

    static func mic(_ uid: String, _ coordinator: CoordinatorController, _ store: LiveRoomStore) {
        if coordinator.roomIsOpen { return store.actions.chooseMic(uid) }
        coordinator.micDeviceUID = uid
    }

    static func speaker(_ uid: String, _ coordinator: CoordinatorController, _ store: LiveRoomStore) {
        if coordinator.roomIsOpen { return store.actions.chooseSpeaker(uid) }
        coordinator.speakerDeviceUID = uid
    }

    static func lists(sources: [CameraSource], camera: String?, mics: [LocalDeviceResolver.Microphone], mic: String)
        -> RoomsSetupDevices {
        RoomsSetupDevices(
            cameraName: sources.first { $0.id == camera }?.name ?? "No camera",
            cameras: sources.map { RoomsSettingsChoice(id: $0.id, name: $0.name, isChosen: $0.id == camera) },
            micName: mics.first { $0.id == mic }?.name
                ?? (mic.isEmpty ? AVCaptureDevice.default(for: .audio)?.localizedName ?? "Same as the Mac" : "Not connected"),
            mics: [RoomsSettingsChoice(id: "", name: "Same as the Mac", isChosen: mic.isEmpty)]
                + mics.map { RoomsSettingsChoice(id: $0.id, name: $0.name, isChosen: $0.id == mic) })
    }
}

private struct LiveRoomsSetupPage: View {
    @ObservedObject var coordinator: CoordinatorController
    @ObservedObject var store: LiveRoomStore
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var share = ShareController.shared
    @StateObject private var devices = RoomsSettingsDevices()
    @State private var progress = RoomsSetupProgress.load(.standard) ?? RoomsSetupProgress()
    @State private var granted = Granted.read()
    @State private var asking = false
    /// The camera page has waited long enough for a picture and for sound, with its window on screen.
    @State private var waitedTooLong = false
    @State private var onScreen = false

    /// What macOS says, read when the page appears, the app comes forward and after asking.
    private struct Granted: Equatable {
        var camera = PermissionFlag.notAsked
        var mic = PermissionFlag.notAsked
        var screen = false

        static func read() -> Granted {
            Granted(camera: RoomPermissions.camera, mic: RoomPermissions.microphone, screen: RoomPermissions.screen)
        }
    }

    private var flow: RoomsSetupFlow {
        var facts = RoomsSetupFacts()
        (facts.camera, facts.mic, facts.screen, facts.asking) = (granted.camera, granted.mic, granted.screen, asking)
        facts.noCamera = granted.camera == .allowed && mainCamera == nil
        // Only a camera of this Mac shows here (a phone shows in the room), and only an asked one is proven.
        let looking = wanted.camera.flatMap(AVCaptureDevice.init(uniqueID:)) != nil
        facts.cameraProof = proof(looking, works: devices.look.picture != nil)
        facts.micProof = proof(wanted.mic != nil, works: devices.meter.delivering)
        switch account.state {
        case .signedOut: facts.account = .signedOut(problem: account.problem)
        case .signingIn(let code): facts.account = .signingIn(code: code)
        case .signedIn(let profile): facts.account = .signedIn(name: profile.name, email: profile.email)
        }
        facts.zoomOffered = !ZoomSignInAvailability.isComingSoon
        facts.zoomConnected = facts.zoomOffered && coordinator.zoomSDKReady && coordinator.zoomHostingReady
            && !coordinator.zoomNeedsMorePermission
        return RoomsSetupFlow(progress: progress, facts: facts)
    }

    /// Proven by a real picture or real sound; broken only after the time a working one needs.
    private func proof(_ looked: Bool, works: Bool) -> SetupProof {
        guard looked else { return .notChecked }
        if works { return .proven }
        return .waiting(seconds: waitedTooLong ? SetupStepRules.proofTimeout : 0)
    }

    var body: some View {
        RoomsSetupView(flow: flow, name: store.list.next.room.name, devices: lists, meter: devices.meter,
                       actions: actions, picture: devices.look.picture == nil ? nil : AnyView(LookPicture(look: devices.look)))
            .background(WindowVisibility { devices.visible = $0; onScreen = $0; run() })
            .onAppear {
                devices.read()
                refresh()
                keep(RoomsSetupFlow(progress: progress, facts: flow.facts).resumed)
            }
            .onDisappear { devices.stop() }
            .onChange(of: wanted, initial: true) { _, _ in run() }
            .task(id: [wanted.camera, wanted.mic, onScreen ? "seen" : nil]) {
                waitedTooLong = false
                guard onScreen else { return }
                try? await Task.sleep(for: .seconds(SetupStepRules.proofTimeout))
                if !Task.isCancelled { waitedTooLong = true }
            }
            // The picture arrives on an object of its own: looked at again so the page follows.
            .onReceive(devices.look.$picture.map { $0 != nil }.removeDuplicates()) { _ in devices.objectWillChange.send() }
            .onReceive(devices.meter.$delivering.removeDuplicates()) { _ in devices.objectWillChange.send() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                // Back from the browser or System Settings.
                refresh()
                devices.read()
                run()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in devices.read() }
            .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in devices.read() }
    }

    private struct LookPicture: View {
        @ObservedObject var look: CameraLookPreview
        var body: some View { RoomsLookPicture(look: look) }
    }

    private func refresh() {
        granted = .read()
        store.permissions.readAgain()
        RoomScreenAccess.kept.readAgain()
        Task {
            await ConnectionsStore.shared.sync()
            await share.refreshConnectionIfDue(activated: true)
        }
    }

    // MARK: The camera and microphone, only while their page shows

    private var mainCamera: String? {
        coordinator.cameraSetup.main(coordinator.cameraDevices(from: devices.cameras))
    }

    private var lists: RoomsSetupDevices {
        RoomsDevicePick.lists(sources: coordinator.recordCameraSources(from: devices.cameras), camera: mainCamera,
                              mics: devices.mics, mic: coordinator.micDeviceUID)
    }

    private struct Wanted: Equatable { var camera: String?; var mic: String? }

    private var wanted: Wanted {
        guard progress.page == .camera, !coordinator.roomIsOpen else { return Wanted() }
        let free = !coordinator.sceneInUse && !coordinator.isRunning && !coordinator.stageLive
            && coordinator.cameraProbe.phase != .measuring
        return Wanted(camera: free && granted.camera == .allowed ? mainCamera : nil,
                      mic: granted.mic == .allowed ? coordinator.micDeviceUID : nil)
    }

    private func run() {
        let w = wanted
        devices.run(camera: w.camera, mic: w.mic, background: coordinator.cameraBackground,
                    image: coordinator.cameraBackgroundImage)
    }

    // MARK: Presses

    private func keep(_ next: RoomsSetupProgress) {
        progress = next
        next.save(.standard)
    }

    private func move(_ change: (inout RoomsSetupFlow) -> Void) {
        var next = flow
        change(&next)
        keep(next.progress)
    }

    private var actions: RoomsSetupActions {
        var a = RoomsSetupActions()
        a.back = { move { $0.back() } }
        a.chooseCamera = { RoomsDevicePick.camera($0, coordinator, store) }
        a.chooseMic = { RoomsDevicePick.mic($0, coordinator, store) }
        a.press = { press($0) }
        a.finish = { finish(name: $0) }
        return a
    }

    private func press(_ wanted: RoomsSetupPress) {
        switch wanted {
        case .start, .goOn, .notNow: move { $0.advance() }
        case .skipAll, .close: end()
        case .finish, .waiting: break
        case .askCameraAndMic:
            asking = true
            Task { @MainActor in
                if RoomPermissions.camera == .notAsked { await RoomPermissions.askCameraAndMicrophone() }
                else { await RoomPermissions.askMicrophone() }
                asking = false
                refresh()
                devices.read()
                run()
            }
        case .openCameraSettings: RoomPermissions.openPane(.camera)
        case .openMicSettings: RoomPermissions.openPane(.microphone)
        case .askScreen:
            var next = progress
            next.askedScreen = true
            keep(next)
            RoomPermissions.askScreen()
            refresh()
        case .openScreenSettings: RoomPermissions.openPane(.screen)
        case .reopen: reopen()
        case .signIn: account.signIn()
        case .openSignInPage: if let page = account.linkPage { NSWorkspace.shared.open(page) }
        case .cancelSignIn: account.cancel()
        case .connectZoom: if let url = RoomsSettingsDoor.connectionsPage { NSWorkspace.shared.open(url) }
        }
    }

    /// Kept at the next step without moving the page on screen: a quit that is turned down leaves it as it was.
    private func reopen() {
        flow.afterReopen.save(.standard)
        UserDefaults.standard.synchronize()   // the quit may be an _exit
        AppReopen.requested = true
        // A quit that was cancelled leaves no reopen waiting for a later one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { AppReopen.requested = false }
        NSApp.terminate(nil)
    }

    private func end() {
        devices.stop()
        RoomsSetupProgress.clear(.standard)
        coordinator.completeOnboarding()
    }

    private func finish(name: String) {
        guard !progress.again else { return end() }
        let id = store.list.next.room.id
        if !name.isEmpty { store.actions.renameRoom(id, name) }
        end()
        store.open(id)
    }
}
