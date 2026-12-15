//
//  HomeView+Chips.swift
//  Greenroom
//
//  The dock chips (Share, Camera, Mic, Layout, Record, More) and their small helpers.
//
//  Part of HomeView (split out of HomeView.swift; behaviour unchanged). The state lives in
//  HomeView itself; this file only holds the members, so they are not `private`.
//
import AVFoundation
import SwiftUI

extension HomeView {
    // MARK: Chips

    /// One dock button's face: a rounded orb with the glyph, the current value
    /// under it. `lit` fills the orb green (a setting that acts on its own);
    /// `warn` adds an amber dot and turns the value amber.
    func dockLabel(symbol: String, symbolBadge: String? = nil, value: String, lit: Bool = false,
                           warn: Bool = false, meter: MicLevelMonitor? = nil) -> some View {
        DockFace(symbol: symbol, symbolBadge: symbolBadge, value: value, lit: lit, warn: warn, meter: meter)
    }

    /// "MacBook Pro Camera" is "MacBook Pro" on the tile; the hover help and
    /// VoiceOver keep the full name.
    static func shortDeviceName(_ name: String) -> String {
        for suffix in [" Camera", " Microphone", " Mic"] where name.hasSuffix(suffix) && name.count > suffix.count {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    /// A submenu's title with the tick when the current pick is inside it.
    @ViewBuilder func checkedLabel(_ title: String, _ checked: Bool) -> some View {
        if checked { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    func pickDisplay(_ id: String) {
        coordinator.screenCaptureDisplayUUID = id
        var target = coordinator.shareTarget
        target.kind = .display
        coordinator.shareTarget = target
        // The display is not one of the three settings: the picture is asked for it here.
        coordinator.requestShapeApply(rebuild: true)
    }

    func choice(_ title: String, selected: Bool, disabled: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
        .disabled(disabled)
    }

    /// Share target: what is shared ("Everyone sees this" in Layouts), as a panel (HomeScreenPanel):
    /// the Share switch (off is just me), three choice tiles, displays, windows by app, slide-show follow.
    var shareChip: some View {
        Button { shareOpen.toggle() } label: {
            dockLabel(symbol: Self.symbol(for: coordinator.shareTarget.kind), value: shareValue,
                      warn: shareGone || problem("screen"))
        }
        .buttonStyle(DockButtonStyle())
        .greenroomPopover(isPresented: $shareOpen) {
            HomeScreenPanel(coordinator: coordinator, displays: displays, windows: windows,
                            gone: shareGone, permissionMissing: problem("screen"), value: shareValue,
                            cameraCount: cameras.count,
                            more: { shareOpen = false; openSettingsTab(SettingsTabs.shareID) },
                            close: { shareOpen = false })
        }
        // The panel explains itself, so no hover card.
        .help(shareGone ? SetupSummary.shareGoneHelp
              : problem("screen") ? "Screen: Greenroom needs Screen Recording permission to share. The line under the dock opens it."
              : coordinator.sessionMode == .record ? RecordTileRules.screenDockHelp
              : "Screen: what everyone sees behind you.")
        .accessibilityLabel(coordinator.sessionMode == .record ? "Screen" : "Behind you")
        .accessibilityValue(LookSummary.shareText(coordinator.shareTarget))
    }

    /// This meeting only (the camera state's live change); the saved default is untouched.
    func turnCameraOn() { coordinator.turnCameraOnFromHome() }

    /// The one camera tile (R18.5): who sees it, the cameras, switching, and the Look (shape, background, mirror).
    /// Camera: the same list and the same rule as Settings -> Devices' cards.
    /// The tile's icon: no camera connected, else the camera state's own (R17.3).
    var chipMeaning: VisibilitySymbol {
        CameraTileRules.chipMeaning(state: coordinator.cameraState, noDevice: cameras.isEmpty && !coordinator.cameraIsOff,
                                    videoStopped: coordinator.videoStopped)
    }

    var cameraChip: some View {
        let name = LookSummary.cameraText(coordinator, cameras: cameras)
        let warn = problem("camera") || (cameras.isEmpty && !coordinator.cameraIsOff)
        return Button { cameraOpen.toggle() } label: {
            dockLabel(symbol: chipMeaning.name, symbolBadge: chipMeaning.badge,
                      value: CameraTileRules.chipValue(state: coordinator.cameraState, cameraInPicture: !coordinator.cameraIsOff,
                                                       deviceName: Self.shortDeviceName(name),
                                                       videoStopped: coordinator.videoStopped),
                      warn: warn)
        }
        .buttonStyle(DockButtonStyle())
        .greenroomPopover(isPresented: $cameraOpen) {
            // R81: Record mode's camera pop-out is just the list of sources; Meeting mode's is HomeCameraPanel.
            if coordinator.sessionMode == .record {
                HomeRecordCameraPanel(coordinator: coordinator, allCameras: cameras, addPhone: {
                    cameraOpen = false
                    DispatchQueue.main.async { phonePairing = true }
                }) {
                    cameraOpen = false
                    openSettingsTab("devices")
                }
            } else { HomeCameraPanel(coordinator: coordinator, cameras: cameras, openRecordingPanel: {
                cameraOpen = false
                RecordingPanelController.shared.toggleFloating()
            }, addPhone: {
                // R42.7: the pop-out closes, then Home shows the same pairing sheet as Settings > Devices.
                cameraOpen = false
                DispatchQueue.main.async { phonePairing = true }
            }) {
                cameraOpen = false
                openSettingsTab("devices")
            } }
        }
        .sheet(isPresented: $phonePairing) {
            PhonePairingSheet(model: coordinator.wifiCamera) { phonePairing = false }
                .onAppear { phoneIDsAtOpen = Set(coordinator.wifiCamera.state.devices.map(\.id)); coordinator.wifiCamera.pairing = true; coordinator.syncWifiCamera() }
                .onDisappear { coordinator.wifiCamera.pairing = false; coordinator.syncWifiCamera() }
                .onReceive(coordinator.wifiCamera.$state.map { $0.devices.map(\.id) }.removeDuplicates()) { ids in
                    if WifiDeviceRules.addedWhileOpen(idsAtOpen: phoneIDsAtOpen, idsNow: ids) { phonePairing = false }
                }
        }
        // The panel explains itself, so no hover card.
        .help(coordinator.videoStopped ? "\(StopVideoRules.stoppedWords). \(StopVideoRules.stopNote)"
              : cameras.isEmpty && !coordinator.cameraIsOff ? SetupSummary.cameraMissingHelp
              : coordinator.cameraIsOff ? "Camera: \(coordinator.cameraState.name). \(coordinator.cameraState.detail)"
              : coordinator.sessionMode == .record ? "Camera: \(name). Which camera the recording shows."
              : "Camera: \(name). Which camera you appear on.")
        .accessibilityLabel("Camera")
        .accessibilityValue(CameraTileRules.chipValue(state: coordinator.cameraState, cameraInPicture: !coordinator.cameraIsOff,
                                                      deviceName: name, videoStopped: coordinator.videoStopped))
    }

    /// Microphone: system default or one pinned device, as Settings -> Devices.
    /// The level meter appears only while the microphone is already in use
    /// (a live session); Home never opens it on its own.
    var micChip: some View {
        let name = LookSummary.microphoneText(uid: coordinator.micDeviceUID, microphones: microphones,
                                              system: AVCaptureDevice.default(for: .audio)?.localizedName)
        return Button { micOpen.toggle() } label: {
            dockLabel(symbol: "mic", value: micCaption(name), warn: problem("mic"), meter: micMeter)
        }
        .buttonStyle(DockButtonStyle())
        .greenroomPopover(isPresented: $micOpen) {
            HomeMicPanel(coordinator: coordinator, microphones: microphones,
                         systemName: AVCaptureDevice.default(for: .audio)?.localizedName) {
                micOpen = false
                openSettingsTab("devices")
            }
        }
        // The panel explains itself, so no hover card.
        .help("Microphone: \(name). Which microphone everyone hears, and the recording takes.")
        .accessibilityLabel("Microphone")
        .accessibilityValue(name)
    }

    /// The tile's caption. The same laptop is often the camera and the
    /// microphone, and two tiles saying "MacBook Pro" tell nobody which is
    /// which, so the mic says "Mic" when the names would match.
    func micCaption(_ name: String) -> String {
        let short = Self.shortDeviceName(name)
        let camera = Self.shortDeviceName(LookSummary.cameraText(coordinator, cameras: cameras))
        return short == camera ? "Mic" : short
    }

    func pickMic(_ uid: String) {
        coordinator.micDeviceUID = uid
        coordinator.previewCamerasChanged()
    }

    /// Only the system's input, which is what the monitor listens to, and only
    /// while a session has the microphone open already.
    var micMeter: MicLevelMonitor? {
        coordinator.stageLive && coordinator.micDeviceUID.isEmpty ? meter : nil
    }


    var workspaceOn: Bool {
        WorkspaceSwitchRules.isOn(coordinator.layoutChoiceLocked ? coordinator.sessionTemplate : coordinator.layoutLibrary.active)
    }

    /// Workspace: the Arrange my windows switch and tiles with diagrams in a panel (HomeLayoutPanel). The tile
    /// stays clickable mid-meeting so the panel can say why the choices are off.
    var layoutChip: some View {
        Button { layoutOpen.toggle() } label: {
            dockLabel(symbol: WorkspaceSwitchRules.dockSymbol(on: workspaceOn),
                      value: WorkspaceSwitchRules.dockValue(name: coordinator.layoutChoiceName, on: workspaceOn))
        }
        .buttonStyle(DockButtonStyle())
        .greenroomPopover(isPresented: $layoutOpen) {
            HomeLayoutPanel(coordinator: coordinator, more: {
                layoutOpen = false
                openSettings()
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .showSettingsTab, object: "layout")
                }
            }, close: { layoutOpen = false })
        }
        // The panel explains itself, so no hover card.
        .help(coordinator.layoutChoiceLocked ? "Workspace: \(LayoutPanelRules.lockedNote)"
              : "Workspace: where Start puts the meeting, the chat and your apps.")
        .accessibilityLabel("Workspace")
        .accessibilityValue(WorkspaceSwitchRules.dockValue(name: coordinator.layoutChoiceName, on: workspaceOn))
    }

    /// Studio (R24.7, named Studio in both modes by R38.9): the lite studio pop-out. Lit green while recording starts with the meeting, so a
    /// recording that starts by itself is never a surprise.
    var recordControl: some View {
        // R77.1: Record mode's Recording tile is the layout of the recording (the sources are the Camera and Screen tiles).
        if mode.isRecordStyle { return AnyView(recordLayoutsControl) }
        // R115.1: the one answer to "does it start by itself", whatever the Scenes switch says.
        let on = coordinator.recordingStartsWithMeeting
        return AnyView(Button { recordOpen.toggle() } label: {
            dockLabel(symbol: "rectangle.3.group", value: RecordLiteRules.dockValue(startsWithMeeting: on), lit: on)
        }
        .buttonStyle(DockButtonStyle())
        .disabled(isLive)
        .greenroomPopover(isPresented: $recordOpen) {
            HomeRecordPanel(coordinator: coordinator, isLive: isLive) {
                recordOpen = false
                openSettingsTab("studio")
            }
        }
        // The panel explains itself, so no hover card.
        .help(RecordLiteRules.tileHelp(autoRecord: on))
        .accessibilityLabel(RecordLiteRules.tileLabel)
        .accessibilityValue(RecordLiteRules.tileSpoken(startsWithMeeting: on)))
    }

    /// R77.1: the Recording tile in Record mode: its value is the layout ("Corner camera", "Custom"). Open during a take
    /// too: a layout change reaches the take from that frame on (R61.6).
    var recordLayoutsControl: some View {
        let value = RecordLayoutRules.tileValue(coordinator.recordArrangement, coordinator.recordCombo,
                                                cameraOff: coordinator.cameraIsOff)
        return Button { recordOpen.toggle() } label: {
            dockLabel(symbol: "rectangle.inset.filled.and.person.filled", value: value)
        }
        .buttonStyle(DockButtonStyle())
        .greenroomPopover(isPresented: $recordOpen) {
            HomeRecordLayoutsPanel(coordinator: coordinator) {
                recordOpen = false
                openSettingsTab("studio")
            }
        }
        .help(RecordTileRules.tileHelp)
        .accessibilityLabel(RecordTileRules.label)
        .accessibilityValue(value)
    }

    /// More: every other setting, in Settings (owner, 2026-11-16).
    var moreControl: some View {
        Button { moreOpen.toggle() } label: {
            dockLabel(symbol: "ellipsis", value: "More")
        }
        .buttonStyle(DockButtonStyle())
        .greenroomPopover(isPresented: $moreOpen) {
            HomeMorePanel(
                openTab: { tab in
                    moreOpen = false
                    openSettings()
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .showSettingsTab, object: tab)
                    }
                },
                setupGuide: {
                    moreOpen = false
                    coordinator.presentOnboarding()
                },
                allSettings: {
                    moreOpen = false
                    openSettings()
                })
        }
        // The panel explains itself, so no hover card.
        .help("More: every other setting, camera, workspaces, shortcuts, Zoom, YouTube and more.")
        .accessibilityLabel("More settings")
    }

    static func symbol(for kind: ShareTarget.Kind) -> String {
        switch kind {
        case .display: return VisibilitySymbol.share.name
        case .app: return "macwindow"
        case .window: return "macwindow.on.rectangle"
        case .whiteboard: return "pencil.and.outline"
        case .presentation: return "play.rectangle.on.rectangle"
        case .nothing: return VisibilitySymbol.shareNothing.name
        }
    }
}
