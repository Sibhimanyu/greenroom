//
//  RoomSecondCameraPresses.swift
//  Greenroom Rooms
//
//  The second camera's presses: from the bar and the People list on the open room, and from Room settings on the open
//  room or one over the list. Part of `RoomSetupPresses`, whose changer keeps the choice with its room. Foundation only.
//

import Foundation

/// The phones as they are now, and whether the sheet that adds one is up.
struct RoomPhonesNow: Equatable {
    var paired: [String] = []
    var connected: [String] = []
    var sheetOpen = false
}

/// What choosing a camera for a room needs of the engine, for its presses and its beat.
@MainActor protocol RoomPhoneEngine: AnyObject {
    var mainCameraUID: String? { get }
    var roomPhonesNow: RoomPhonesNow { get }
    func roomCameraName(_ uid: String) -> String?
    /// A phone that is nowhere any more (stopped, removed, not back in time, or from an earlier run).
    func roomPhoneHasLeft(_ uid: String) -> Bool
    /// The camera the open room filmed before a phone took its place.
    var roomCameraBeforePhone: String? { get }
    /// The phone by the code here that has just come in, once.
    func takeRoomPhoneArrival() -> RoomPhoneArrival?
    func stopRoomPhone(uid: String)
    /// The camera that row is, when it is your phone by the code here.
    func roomHerePhoneUID(person: String) -> String?
}

extension RoomPhoneEngine {
    var mainCameraUID: String? { nil }
    var roomPhonesNow: RoomPhonesNow { RoomPhonesNow() }
    func roomCameraName(_ uid: String) -> String? { nil }
    func roomPhoneHasLeft(_ uid: String) -> Bool { false }
    var roomCameraBeforePhone: String? { nil }
    func takeRoomPhoneArrival() -> RoomPhoneArrival? { nil }
    func stopRoomPhone(uid: String) {}
    func roomHerePhoneUID(person: String) -> String? { nil }
}

extension RoomVisit {
    /// Each beat: a phone that has left is no longer the open room\u{2019}s camera, so nothing waits for it.
    func followGonePhones(_ engine: RoomPhoneEngine) {
        guard let id = openID, let room = library.room(id) else { return }
        if let second = room.setup?.secondCamera, engine.roomPhoneHasLeft(second) {
            RoomChanger.press(.secondCamera(nil), in: id, of: self)
        }
        if let first = room.cameraUID, engine.roomPhoneHasLeft(first) {
            RoomChanger.press(.camera(engine.roomCameraBeforePhone), in: id, of: self)
        }
    }

    /// Each beat: the phone that was asked for has connected, so it becomes the second camera if none is chosen.
    func followPhoneForSecond(_ engine: RoomPhoneEngine) {
        takeArrivedPhone(engine)
        guard var wait = state.phoneForSecond else { return }
        let now = engine.roomPhonesNow
        let step = wait.step(paired: now.paired, connected: now.connected, sheetOpen: now.sheetOpen)
        state.phoneForSecond = step == .wait ? wait : nil
        guard case .take(let uid) = step, let room = library.room(wait.room) else { return }
        let first = wait.room == openID ? engine.mainCameraUID : room.cameraUID ?? engine.mainCameraUID
        let kept = room.setup?.secondCamera ?? ""
        // Asked for, so it takes the place from any other second camera.
        guard uid != first, uid != kept else { return }
        RoomChanger.keepPhone(uid, name: engine.roomCameraName(uid), for: wait.room, in: self)
    }

    /// A phone that scanned the code here is the second camera as soon as it is in.
    private func takeArrivedPhone(_ engine: RoomPhoneEngine) {
        guard let came = engine.takeRoomPhoneArrival(), let open = openID else { return }
        let id = came.remembered ? open : state.phoneForSecond?.room ?? open
        state.phoneForSecond = nil
        guard let room = library.room(id), came.mayTake(kept: room.setup?.secondCamera) else { return engine.stopRoomPhone(uid: came.uid) }
        RoomChanger.keepPhone(came.uid, name: came.name, for: id, in: self)
    }
}

extension RoomSetupPresses {
    func wireSecondCamera(_ a: inout RoomActions) {
        a.chooseSecondCamera = { [weak self] in self?.second($0, in: self?.visit.openID) }
        a.chooseCallCameras = { [weak self] in self?.callSees($0, in: self?.visit.openID) }
        a.setup.secondCamera = { [weak self] in self?.second($0, in: self?.roomID) }
        a.setup.callCameras = { [weak self] in self?.callSees($0, in: self?.roomID) }
        // Over the entrance\u{2019}s: asked for from the camera\u{2019}s menu or the second camera\u{2019}s choices.
        let addPhone = a.addPhone
        a.addPhone = { [weak self] in
            self?.waitForPhone()
            addPhone()
        }
        // Over the People list's own presses (`RoomEntrance`, wired before): one phone has one meaning.
        let person = a.personMenu
        a.personMenu = { [weak self] id, entry in
            if self?.secondPress(id, entry) != true { person(id, entry) }
        }
    }

    /// Read before the sheet is up, which turns to the room. Over the list it is that room\u{2019}s settings.
    private func waitForPhone() {
        guard let id = page() == .rooms ? roomID ?? visit.openID : visit.openID else { return }
        let now = engine.roomPhonesNow
        visit.state.phoneForSecond = RoomPhoneForSecond(room: id, paired: Set(now.paired), connected: Set(now.connected))
    }

    private func second(_ uid: String?, in id: UUID?) {
        guard let id else { return }
        changer.make([.secondCamera(uid)], in: id)
    }

    private func callSees(_ call: RoomCallCameras, in id: UUID?) {
        guard let id else { return }
        changer.make([.callCameras(call)], in: id)
    }

    /// A phone's "Use this camera" makes it the second camera, unless it has to be the first; "Stop camera" on the
    /// second turns it off. True: the press is done.
    private func secondPress(_ id: String, _ entry: RoomPersonMenu) -> Bool {
        guard let open = visit.openID else { return false }
        let kept = visit.library.room(open)?.setup?.secondCamera
        // Your phone by the code here: stopping it turns the second camera off, and the press goes on to let it go.
        if let uid = engine.roomHerePhoneUID(person: id) {
            if entry == .stopCamera || entry == .remove, kept == uid { second(nil, in: open) }
            return false
        }
        if id == RoomSecondCameraRules.person {
            if entry == .stopCamera { second(nil, in: open) }
            return true
        }
        guard Camera2Rules.isWifiPhone(id) else { return false }
        switch entry {
        case .useCamera:
            guard let first = engine.mainCameraUID, first != id else { return false }
            second(id, in: open)
            return true
        case .stopCamera:
            guard kept == id else { return false }
            second(nil, in: open)
            return true
        case .remove:
            if kept == id { second(nil, in: open) }
            return false
        default:
            return false
        }
    }
}
