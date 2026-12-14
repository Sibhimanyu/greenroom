//
//  DevicesCameraSection.swift
//
//  Settings > Devices > Camera (docs/specs/studio-recording.md, R42.1): the ONE place to see and choose cameras. A compact
//  list, one row per camera (a symbol for its kind, the device name, then "Main" / "In use" or "Use"), "+ Add a phone" as
//  the last row (the QR pairing sheet), and, with two cameras on this Mac, the "switch to the camera you are facing"
//  controls under it. A phone added here is a normal camera: it can be the main camera or the second camera, and Home's
//  Camera pop-out lists it too (R42.3). R47: every paired phone or browser is a row from the moment it is paired, with its state
//  (Connected / Ready / Not connected); right-click offers Disconnect (pause) and "Remove this phone..." (forget). `DevicesCameraContent` draws from plain values so the off-screen render can use
//  sample data; `DevicesCameraSection` is the coordinator adapter. Which row says what is decided by `CameraCardRules`.
//
import AVFoundation
import SwiftUI

struct DevicesCameraContent<Facing: View>: View {
    let cards: [StudioCameraCard]
    let slots: CameraSlots
    var applySlots: (CameraSlots) -> Void = { _ in }
    var addPhone: () -> Void = {}
    /// R47.6: pause a connected phone or browser (it stays paired). R47.4: forget it.
    var disconnectPhone: (String) -> Void = { _ in }
    var removeDevice: (String) -> Void = { _ in }
    /// Which paired devices are browsers (the menu says "this browser"); the rest are phones.
    var deviceKinds: [String: WifiDeviceKind] = [:]
    /// R47.1: devices chosen as the main or second camera that are not connected: "Chosen" instead of "Use" (the Mac's own camera
    /// stands in until they connect, R42.4).
    var chosenAway: Set<String> = []
    /// One plain line from the last pick or a phone that came or went (R42.4).
    var notice: String?
    /// The facing switch is offered; its rows' extra menu items need it on.
    var facingOn = false
    var cutOrder: [String] = []
    var canAim = false
    var toggleCut: (String) -> Void = { _ in }
    var aim: (String) -> Void = { _ in }
    @ViewBuilder var facing: () -> Facing

    @State private var replacing: String?
    @State private var removing: StudioCameraCard?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if cards.isEmpty {
                Text(CameraCardRules.footnote(connected: 0) ?? "").font(.callout).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                    if index > 0 { Divider() }
                    row(card)
                }
                if !cards.isEmpty { Divider() }
                addPhoneRow
            }
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))

            if let line = CameraCardRules.footnote(connected: cards.count), !cards.isEmpty {
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
            if let notice {
                Text(notice).font(.caption).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
            }
            facing()
        }
    }

    // MARK: Rows

    /// R42.1: "+ Add a phone", the last row.
    private var addPhoneRow: some View {
        Button(action: addPhone) {
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 13)).frame(width: 22)
                Text(CameraCardRules.addPhoneTitle).font(.system(size: 13))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Brand.link)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(CameraCardRules.addPhoneHelp)
        .accessibilityLabel(CameraCardRules.addPhoneTitle)
        .accessibilityHint(CameraCardRules.addPhoneHelp)
    }

    private func row(_ card: StudioCameraCard) -> some View {
        HStack(spacing: 10) {
            Image(systemName: card.kind.symbol).font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 22)
            Text(card.name).font(.system(size: 13)).lineLimit(1)
            if let detail = card.detail { linkChip(detail) }
            Spacer(minLength: 8)
            if let badge = card.badge {
                DevicesBadge(text: badge)
            } else if chosenAway.contains(card.id) {
                DevicesBadge(text: "Chosen")
            } else {
                Button("Use") { use(card.id) }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
                    .accessibilityLabel("Use \(card.name)")
                    .greenroomPopover(isPresented: Binding(get: { replacing == card.id }, set: { if !$0 { replacing = nil } })) {
                        replacePopover(for: card)
                    }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .contentShape(Rectangle())
        .contextMenu {
            if CameraCardRules.canMakeMain(card.id, slots: slots) {
                Button("Make main") { applySlots(CameraCardRules.makingMain(card.id, slots: slots)) }
            }
            if CameraCardRules.canStopUsing(card.id, slots: slots) {
                Button("Stop using") { applySlots(CameraCardRules.stoppingUse(of: card.id, slots: slots)) }
            }
            if card.showsUseLink { Button("Use") { use(card.id) } }
            if facingOn, card.kind.isDevice {
                Divider()
                Button(cutOrder.contains(card.id) ? "Leave out of the switching" : "Add to the switching") { toggleCut(card.id) }
                if canAim { Button("Aim this camera") { aim(card.id) } }
            }
            if card.kind == .phoneOverWiFi {
                Divider()
                if card.detail != WifiLink.notConnected.title { Button(WifiDeviceRules.disconnectTitle) { disconnectPhone(card.id) } }
                Button(WifiDeviceRules.removeMenuTitle(kind: deviceKinds[card.id] ?? .phone)) { removing = card }
            }
        }
        .confirmationDialog(removing.map { WifiDeviceRules.removeConfirmTitle(name: $0.name) } ?? "", isPresented: Binding(get: { removing?.id == card.id }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button(WifiDeviceRules.removeConfirmButton, role: .destructive) { removeDevice(card.id); removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { Text(WifiDeviceRules.removeConfirmMessage) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(card.name)\(card.badge.map { ", \($0)" } ?? "")")
    }

    /// R47.1: a paired device's state, in a word with a dot: green while it is connected, quiet otherwise.
    private func linkChip(_ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(text == WifiLink.connected.title ? AnyShapeStyle(Brand.green) : AnyShapeStyle(.secondary.opacity(text == WifiLink.ready.title ? 0.8 : 0.35)))
                .frame(width: 6, height: 6)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .accessibilityLabel(text)
    }

    private func use(_ id: String) {
        let plan = CameraCardRules.use(id, slots: slots)
        if case .askReplace = plan { replacing = id } else { applySlots(CameraCardRules.applying(plan, id: id, slots: slots)) }
    }

    /// With two in use, a third asks which of the two to replace (R38.2).
    private func replacePopover(for card: StudioCameraCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(CameraCardRules.replaceTitle(newName: card.name)).font(.system(size: 12, weight: .semibold)).padding(.bottom, 2)
            ForEach([slots.main, slots.second].compactMap { $0 }, id: \.self) { old in
                let name = cards.first { $0.id == old }?.name ?? "Camera"
                Button {
                    replacing = nil
                    applySlots(CameraCardRules.replacing(old, with: card.id, slots: slots))
                } label: {
                    HStack {
                        Text(name).font(.system(size: 13))
                        Spacer(minLength: 12)
                        Text(CameraCardRules.replaceRowRole(isMain: old == slots.main)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12).frame(width: 260)
    }
}

/// The capsule on a camera in use ("Main", "In use").
struct DevicesBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium))
            .foregroundStyle(Brand.text)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Brand.green.opacity(0.18), in: Capsule())
    }
}

/// R39.3, R42.1: the pairing sheet: the QR code and what the phone is doing. One phone at a time (R42.4).
struct PhonePairingSheet: View {
    @ObservedObject var model: WifiCameraModel
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(CameraCardRules.addPhoneTitle).font(.system(size: 17, weight: .semibold))
            WifiCameraPanel(model: model)
            Text(PhoneCameraRules.oneAtATimeLine).font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Done", action: done).keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 480)
    }
}

// MARK: - The coordinator adapter

/// Re-draws its content whenever the director or the probe publishes.
///
/// Both are ObservableObjects owned by the coordinator, and SwiftUI does not
/// see through one observable to another: reading `coordinator.cameraDirector
/// .sight` subscribes to the coordinator, which never changes when the sight
/// does. So the angle and the switch countdown only moved when something else
/// happened to redraw the window. Observing the two directly fixes that
/// without making the whole coordinator republish three times a second.
struct LiveReadings<Content: View>: View {
    @ObservedObject var director: CameraDirector
    @ObservedObject var probe: CameraProbe
    @ViewBuilder var content: () -> Content

    var body: some View { content() }
}

struct DevicesCameraSection: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @State private var sources: [CameraSource] = []
    @State private var slots = CameraSlots(main: nil, second: nil)
    @State private var pairing = false
    @State private var idsAtOpen: Set<String> = []

    private var aiming: String? { coordinator.cameraProbe.phase == .measuring ? coordinator.cameraProbe.cameraUID : nil }
    private var aimed: String? { coordinator.cameraProbe.phase == .finished ? coordinator.cameraProbe.cameraUID : nil }
    private var settings: Binding<CameraDirectorSettings> { $coordinator.cameraDirectorSettings }

    var body: some View {
        LiveReadings(director: coordinator.cameraDirector, probe: coordinator.cameraProbe) {
            DevicesCameraContent(
                cards: CameraCardRules.cards(sources: sources, slots: slots),
                slots: slots,
                applySlots: { next in coordinator.applyStudioCameraSlots(next); refresh() },
                addPhone: { pairing = true },
                disconnectPhone: { coordinator.disconnectWifiDevice(uid: $0) },
                removeDevice: { coordinator.removeWifiDevice(uid: $0); refresh() },
                deviceKinds: Dictionary(uniqueKeysWithValues: PhoneCameraFeed.shared.rows.map { ($0.uid, $0.kind) }),
                chosenAway: chosenAway,
                notice: coordinator.cameraSlotNotice,
                facingOn: coordinator.cameraDirectorSettings.enabled,
                cutOrder: coordinator.cameraDirectorSettings.cameraUIDs,
                canAim: !coordinator.stageLive,
                toggleCut: toggleCut,
                aim: { coordinator.aimCamera(uid: $0) }) {
                    picture
                }
        }
        .onAppear(perform: refresh)
        .onChange(of: coordinator.camera2UID) { _, _ in refresh() }
        .onChange(of: coordinator.cameraDirectorSettings.cameraUIDs) { _, _ in refresh() }
        // R47.2: any change of any device (paired, connected, ready, sending, gone, removed) re-draws the list. The model has
        // already put the new devices in `PhoneCameraFeed` (which `refresh` reads) before it publishes.
        .onReceive(coordinator.wifiCamera.$state.map(\.devices).removeDuplicates()) { rows in
            refresh()
            // R39.3, R47.1: the sheet closes by itself when a device is added while it is open.
            if pairing, WifiDeviceRules.addedWhileOpen(idsAtOpen: idsAtOpen, idsNow: rows.map(\.id)) { pairing = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in refresh() }
        .onChange(of: coordinator.cameraDirectorSettings.enabled) { _, on in if !on { coordinator.stopAiming() } }
        .onDisappear { coordinator.stopAiming() }
        .sheet(isPresented: $pairing) {
            PhonePairingSheet(model: coordinator.wifiCamera) { pairing = false }
                .onAppear { idsAtOpen = Set(coordinator.wifiCamera.state.devices.map(\.id)); coordinator.wifiCamera.pairing = true; coordinator.syncWifiCamera() }
                .onDisappear { coordinator.wifiCamera.pairing = false; coordinator.syncWifiCamera() }
        }
    }

    // MARK: The camera picture (R49.3)

    private var livePhones: Set<String> { coordinator.wifiCamera.liveUID.map { [$0] } ?? [] }
    private var pictureState: CameraModeRules.State { coordinator.cameraModeState }

    private func pictureMissingName(_ uid: String) -> String? {
        Camera2Rules.isWifiPhone(uid) ? "Phone" : LocalDeviceResolver.cameraName(uid: uid)
    }

    private func picturePicker(_ pair: (first: String, second: String), slot: Int, mode: CameraMode, usable: [CameraSource]) -> CameraModeRules.Picker {
        let selected = slot == 0 ? pair.first : pair.second
        let other = slot == 0 ? pair.second : pair.first
        return CameraModeRules.picker(sources: usable, selected: selected, other: other, deviceOnly: mode == .auto,
                                      missingName: pictureMissingName(selected))
    }

    /// R49.3: the one camera picture: mode, pickers, arrangement, auto-switch, then Background and Mirror.
    @ViewBuilder private var picture: some View {
        let state = pictureState
        let mode = coordinator.cameraMode
        let usable = CameraModeRules.usable(CameraInUseRules.listable(sources, livePhoneIDs: livePhones),
                                            inUse: CameraModeRules.inUse(mode: mode, state: state))
        let pair = CameraModeRules.pair(mode: mode, state: state)
        CameraPictureContent(
            modes: CameraModeRules.available(usable: usable, saved: mode), mode: mode, arrangement: coordinator.cameraArrangement,
            first: picturePicker(pair, slot: 0, mode: mode, usable: usable), second: picturePicker(pair, slot: 1, mode: mode, usable: usable),
            fallback: CameraPictureRules.sentence(coordinator.cameraPicture.fallback),
            setMode: { coordinator.applyCameraChange(CameraModeRules.change(to: $0, state: state, usable: usable)); refresh() },
            pickFirst: { pictureTap($0, slot: 0, mode: mode) },
            pickSecond: { pictureTap($0, slot: 1, mode: mode) },
            setArrangement: { coordinator.cameraArrangement = $0 },
            followFirst: coordinator.isFollowingMe(camera: pair.first), followSecond: coordinator.isFollowingMe(camera: pair.second),
            setFollowFirst: { coordinator.setFollowMe($0, camera: pair.first) },
            setFollowSecond: { coordinator.setFollowMe($0, camera: pair.second) },
            look: CameraLookModel(background: $coordinator.cameraBackground, backgroundImage: $coordinator.cameraBackgroundImage,
                                  mirror: $coordinator.cameraMirror,
                                  chooseImage: { coordinator.chooseCameraBackgroundImage() }),
            greenScreenNotes: GreenScreenRules.noteLines(found: coordinator.greenScreenFound)) {
            FacingSwitchContent(dwell: settings.dwellSeconds, transition: settings.transition,
                                reading: reading, note: switchingNote, liveDetail: { liveDetail })
        }
    }

    private func pictureTap(_ uid: String, slot: Int, mode: CameraMode) {
        switch CameraModeRules.tap(uid, slot: slot, mode: mode, state: pictureState) {
        case .cameraOff: coordinator.setLiveCameraState(.off)
        case .change(let change): coordinator.applyCameraChange(change)
        }
        refresh()
    }

    /// R47.1: the saved main or second camera when it is a paired device that is away.
    private var chosenAway: Set<String> {
        let saved = [coordinator.cameraDirectorSettings.cameraUIDs.first, coordinator.camera2UID].compactMap { $0 }
        return Set(saved.filter { Camera2Rules.isWifiPhone($0) && !coordinator.wifiCamera.isLive(uid: $0) })
    }

    private func refresh() {
        sources = LocalDeviceResolver.cameraSources(providers: coordinator.cameraSourceProviders)
        slots = coordinator.studioCameraSlots
    }

    /// R43.1: which cameras the switch moves between, in plain words (nil with fewer than two on this Mac in the list).
    private var switchingNote: String? {
        let order = coordinator.cameraDirectorSettings.cameraUIDs
        return CameraCardRules.switchingLine(names: order.compactMap { uid in sources.first { $0.id == uid }?.name })
    }

    /// Ticking a camera appends it, so the order follows the order they were chosen in.
    private func toggleCut(_ uid: String) {
        var uids = coordinator.cameraDirectorSettings.cameraUIDs
        if uids.contains(uid) { uids.removeAll { $0 == uid } } else { uids.append(uid) }
        coordinator.cameraDirectorSettings.cameraUIDs = uids
    }

    /// The live reading. During a meeting it is the director's, because the director owns the cameras then.
    private var reading: CameraReading {
        let sight = coordinator.stageLive ? coordinator.cameraDirector.sight : coordinator.cameraProbe.sight
        let threshold = coordinator.cameraDirectorSettings.awayDegrees
        let name = (aiming ?? aimed).flatMap { uid in sources.first { $0.id == uid }?.name }
        return CameraReading(degrees: sight.degrees, threshold: threshold,
                             status: Self.status(sight, threshold: threshold, aiming: aiming != nil),
                             source: coordinator.stageLive ? "In the meeting" : name)
    }

    private static func status(_ sight: CameraSight, threshold: Double, aiming: Bool) -> String {
        switch sight {
        case .idle: return aiming ? "Opening the camera\u{2026}" : "Right-click a camera and choose Aim to measure"
        case .noPicture(let why): return why
        case .noFace: return "Nobody in the picture"
        case .noAngle: return "Can\u{2019}t tell which way you face"
        case .seen(let degrees): return degrees <= threshold ? "Facing this camera" : "Turned away"
        }
    }

    /// During a meeting: every camera's angle side by side, the countdown to a switch, and how many cuts so far.
    @ViewBuilder private var liveDetail: some View {
        let director = coordinator.cameraDirector
        if coordinator.stageLive, director.isRunning {
            let best = director.angles.enumerated().compactMap { index, angle in angle.map { (index, $0) } }.min { $0.1 < $1.1 }?.0
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(director.cameraNamesInOrder.enumerated()), id: \.offset) { index, name in
                    let angle = director.angles.indices.contains(index) ? director.angles[index] : nil
                    HStack(spacing: 8) {
                        Text(angle.map { "\(Int($0.rounded()))\u{00B0}" } ?? "\u{2014}")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(index == best ? AnyShapeStyle(Brand.text) : AnyShapeStyle(.secondary))
                            .frame(width: 40, alignment: .leading)
                        Text(name).font(.caption).lineLimit(1)
                        if index == director.liveSlot { PictureChip(text: "LIVE", dot: Brand.green) }
                        Spacer()
                    }
                }
                if let pending = director.pendingSwitch {
                    ProgressView(value: pending.progress).tint(Brand.green)
                        .animation(.linear(duration: CameraDirector.readingSeconds), value: pending.progress)
                        .help("Switching to \(pending.cameraName)")
                }
            }
            .help("Lower is more head-on. Everyone gets whichever camera is clearly lower for the whole delay. \(director.cuts) cut\(director.cuts == 1 ? "" : "s") this session.")
        }
    }
}
