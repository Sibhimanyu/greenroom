//
//  CoordinatorController+RoomSecondCamera.swift
//  Greenroom Rooms
//
//  The room owner's second camera on the engine's side. In a room of the new interface it is the room's own choice
//  (`RoomSetup.secondCamera`), never the everyday Camera 2 setting, which is neither read nor written. The one owner
//  `SecondCamera` opens it; the program draws it as a tile of its own (`RoomSecondTile`) and the call gets both in one
//  picture. Everything here is nothing outside such a room.
//

import Foundation

extension CoordinatorController {
    var roomOwnsSecondCamera: Bool { RoomsSurface.isOn && roomIsOpen }

    /// The room's second camera as it counts now: here, not the first camera, and your camera on.
    func roomSecondUID(_ devices: CameraSetup.Devices) -> String? {
        // Your phone is no camera of this Mac\u{2019}s list: it is there while it is connected with its camera on.
        if roomSecond.pick.uid.hasPrefix(SecondCameraRules.guestPrefix) {
            return roomOwnsSecondCamera && !cameraIsOff ? roomPhoneSecondUID(roomSecond.pick.uid) : nil
        }
        return roomSecond.uid(owns: roomOwnsSecondCamera, cameraOff: cameraIsOff, available: devices.available,
                       liveWifi: Set(devices.liveWifi), main: cameraSetup.main(devices))
    }

    /// The Stage's cameras less the room's second: with auto-switch on it may be on the switch list, and one camera is
    /// never opened twice. The first camera always stays.
    func withoutRoomSecond(_ uids: [String]) -> [String] {
        // Asked first: the everyday app must not look for cameras here.
        guard roomOwnsSecondCamera, !roomSecond.pick.uid.isEmpty, let second = roomSecondUID(cameraDevices()) else { return uids }
        return uids.filter { $0 != second }
    }

    /// What the call's one picture does with two cameras; nil is the first alone.
    var meetingArrangement: CameraArrangement? {
        guard roomOwnsSecondCamera else { return cameraPicture.plan.arrangement }
        return roomSecond.arrangement(there: roomSecond.hasPicture(effectiveCamera2UID))
    }

    var roomPhonesNow: RoomPhonesNow {
        let rows = wifiCamera.state.devices
        return RoomPhonesNow(paired: rows.map(\.uid), connected: rows.filter { $0.link != .notConnected }.map(\.uid),
                             sheetOpen: wifiCamera.pairing)
    }

    /// "First camera only" while there are two: nothing that goes to the call may hold the second.
    var roomKeepsSecondFromCall: Bool {
        roomOwnsSecondCamera && roomSecond.keepsFromCall(there: effectiveCamera2UID != nil)
    }

    func roomCameraName(_ uid: String) -> String? {
        roomGuestCameraName(uid) ?? wifiCamera.name(ofUID: uid) ?? LocalDeviceResolver.cameraName(uid: uid)
    }

    /// The name of a Wi-Fi phone\u{2019}s voice file while it is the room\u{2019}s second camera.
    func roomPhoneTrackName(_ id: String) -> String? {
        guard roomOwnsSecondCamera, Camera2Rules.wifiDeviceID(fromUID: roomSecond.pick.uid) == id else { return nil }
        return RoomSecondCameraRules.trackName(roomCameraName(roomSecond.pick.uid) ?? "Phone")
    }

    /// Only a phone\u{2019}s microphone is a track under the second camera\u{2019}s name.
    var roomHoldsSecondCameraVoice: Bool {
        roomOwnsSecondCamera && (roomSecond.pick.uid.hasPrefix(SecondCameraRules.guestPrefix) || Camera2Rules.isWifiPhone(roomSecond.pick.uid))
    }

    // MARK: A phone that leaves

    func rememberCameraBeforePhone(was: String?, now: String?) {
        guard roomOwnsSecondCamera, let was, let now, !Camera2Rules.isWifiPhone(was), Camera2Rules.isWifiPhone(now) else { return }
        roomCameraBeforePhone = was
    }

    /// Stopped, or not back in time: it leaves every place that held it. A recording carries on. The room\u{2019}s own
    /// choice is put to Off by its beat (`RoomVisit.followGonePhones`).
    func roomPhoneLeft(uid: String, device: String) {
        guard roomIsOpen else { return }
        let wasFirst = cameraSetup.director.cameraUIDs.first == uid
        applyCameraSetup(.wifiRemoved(uid))
        if wasFirst, let before = roomCameraBeforePhone, LocalDeviceResolver.cameraName(uid: before) != nil {
            applyCameraSetup(.pickMain(before))
        }
        if let id = Camera2Rules.wifiDeviceID(fromUID: uid) { roomPhoneMics.remove(id); roomPhoneCameras.remove(id) }
        RoomSettingsSnapshot.mark(["cameraDirectorSettings", "camera2UID", "cameraArrangement"], in: defaults)
        if stage != nil { applyCameraStateLive() }
        cameraSetupChanged()
        let line = PhoneLeaving.stoppedLine(device: device)
        log(line)
        roomPhoneSay = line
        objectWillChange.send()
    }

    /// Rooms: a phone that a room still names, and that is nowhere any more.
    func roomPhoneHasLeft(_ uid: String) -> Bool {
        RoomsSurface.isOn && Camera2Rules.isWifiPhone(uid) && !wifiCamera.holds(uid: uid)
    }

    func chooseRoomSecondCamera(_ uid: String?, call: RoomCallCameras) {
        followRoomSecondCamera(uid, call: call)
    }

    /// The room's choice, told on every beat: it also notices a camera that came, went or was turned off.
    func followRoomSecondCamera(_ uid: String?, call: RoomCallCameras) {
        guard roomOwnsSecondCamera else { return }
        // Another camera chosen, or Off: your phone is told, and lets go.
        let was = roomSecond.pick.uid
        if was.hasPrefix(SecondCameraRules.guestPrefix), was != uid ?? "" { stopRoomPhone(uid: was) }
        let changed = roomSecond.take(uid, call: call)
        if changed { recorder?.holdsSecondCameraVoice = roomHoldsSecondCameraVoice }
        // A paired phone is listened for, or it could never connect.
        if Camera2Rules.isWifiPhone(roomSecond.pick.uid) { roomDevicesAsked = true }
        refreshRoomSecondCamera(force: changed)
        watchRoomSecondCamera()
    }

    /// Each beat: whether it has a picture yet. One that would not open (another app has it) is tried again every few
    /// seconds, from here, so the second camera\u{2019}s owner does nothing new.
    private func watchRoomSecondCamera() {
        let was = roomSecond.watch.picture, shown = roomSecond.watch.shows
        // The program is what draws it: before there is one, nothing is judged.
        let counts = program == nil ? nil : effectiveCamera2UID
        if roomSecond.watch.step(uid: counts, open: counts != nil && secondCamera.isOpen,
                                 hasPicture: program?.newestSecondCamera() != nil, now: ProcessInfo.processInfo.systemUptime) {
            secondCamera.quietFailures = true   // said once, below
            secondCamera.update(plan: .two(.sideBySide), source: SecondCameraRules.source(uid: counts))
            secondCamera.quietFailures = false
        }
        let now = roomSecond.watch.picture
        if was != .unusable, now == .unusable { log("The second camera can\u{2019}t be used right now; it is tried again every few seconds.") }
        if was == .unusable, now == .there { log("The second camera has its picture again.") }
        guard shown != roomSecond.watch.shows else { return }
        // The call\u{2019}s one picture has it only once there is something to show.
        cameraOnlyCompositor?.setArrangement(meetingArrangement)
        previewCameraCompositor?.setArrangement(meetingArrangement)
    }

    /// Opens, closes and redraws when what counts has changed. Turning your camera off stops both at once.
    func refreshRoomSecondCamera(force: Bool = false) {
        guard roomOwnsSecondCamera else { return }
        guard roomSecond.act(on: effectiveCamera2UID, force: force) else { return }
        // The Stage lets go of it first, if it was holding it as a switch camera.
        refreshStagePicture()
        cameraSetupChanged()
        followRoomPhones()
        // With a question up, what the call is sent depends on the second camera.
        syncRoomCards()
        shareDeliveryMayHaveChanged()
    }
}
