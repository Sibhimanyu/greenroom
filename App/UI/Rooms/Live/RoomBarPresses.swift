//
//  RoomBarPresses.swift
//  Greenroom Rooms
//
//  The bar’s presses on the open room: microphone and camera, sharing, folding and saving a clip.
//  Foundation only, so the tests drive it with a fake.
//

import Foundation

@MainActor protocol RoomBarEngine: AnyObject {
    var roomFacts: RoomEngineFacts { get }
    func setRoomMic(on: Bool)
    func setRoomCamera(on: Bool)
    func setRoomPhoneMic(_ uid: String, on: Bool)
    func chooseRoomCamera(_ uid: String)
    func chooseRoomMic(_ uid: String)
    func chooseRoomSpeaker(_ uid: String)
    var cameraIsOff: Bool { get }
    var extraMicUIDs: [String] { get }
    func chooseRoomExtraMics(_ uids: [String])
    /// The take under way listens to the extra microphones that are there now.
    func applyRoomExtraMics()
    /// False when the share was refused.
    func startRoomShare() -> Bool
    func stopRoomShare()
}

@MainActor final class RoomBarPresses {
    private let engine: RoomBarEngine
    private let visit: RoomVisit

    var redraw: () -> Void = {}
    var micBlocked: () -> Bool = { false }
    var openMicSettings: () -> Void = {}
    /// The camera button on, which may first have to open the camera.
    var turnCameraOn: () -> Void = {}
    var saveClip: (Int) -> Void = { _ in }
    var screenAllowed: () -> Bool = { true }
    /// What is said when macOS refuses the screen.
    var screenRefused: () -> RoomToast? = { nil }
    /// A laptop's screen on air makes way for yours.
    var forgetLaptops: () -> Void = {}
    var youStopped: () -> Void = {}
    var fold: () -> Void = {}
    var unfold: () -> Void = {}

    init(engine: RoomBarEngine, visit: RoomVisit) {
        self.engine = engine
        self.visit = visit
    }

    private func change(_ body: () -> Void) {
        body()
        redraw()
    }

    private func share() {
        guard visit.openID != nil, engine.roomFacts.isUp else { return }
        forgetLaptops()
        visit.waits.begin(.share)
        if engine.startRoomShare() {
            if let id = visit.openID { visit.library.update(id) { $0.lastShared = true } }
        } else {
            visit.waits.drop(.share)
            if !screenAllowed() { visit.state.toast = screenRefused() }
        }
        redraw()
    }

    /// A camera or microphone was plugged in while the room is open: the room\u{2019}s own are used again.
    func cameBack(cameras: Set<String>, mics: Set<String>) {
        guard engine.roomFacts.isOpen, visit.openID != nil, let room else { return }
        if let uid = room.cameraUID, cameras.contains(uid) { useRoomCamera() }
        if let uid = room.micUID, mics.contains(uid) { engine.chooseRoomMic(uid) }
        if !mics.isDisjoint(with: engine.extraMicUIDs) { engine.applyRoomExtraMics() }
        redraw()
    }

    private var room: SavedRoom? { visit.openID.flatMap { visit.library.room($0) } }

    /// Never turns on a camera that is off, or one the room does without.
    private func useRoomCamera() {
        guard !engine.cameraIsOff, let room, !room.withoutCamera, let uid = room.cameraUID else { return }
        engine.chooseRoomCamera(uid)
    }

    // MARK: The presses

    func wire(_ a: inout RoomActions) {
        a.setMic = { [weak self] on in
            guard let self else { return }
            switch RoomPeopleRules.micPress(on: on, blocked: self.micBlocked()) {
            case .openSettings: self.openMicSettings()
            case .set(let on): self.change { self.engine.setRoomMic(on: on) }
            }
        }
        a.setPhoneMic = { [weak self] uid, on in self?.change { self?.engine.setRoomPhoneMic(uid, on: on) } }
        a.setCamera = { [weak self] on in
            // The room\u{2019}s camera may have come back while it was off.
            if on { self?.turnCameraOn(); self?.useRoomCamera(); return }
            self?.change { self?.engine.setRoomCamera(on: false) }
        }
        a.chooseCamera = { [weak self] uid in
            guard let self, let id = self.visit.openID else { return }
            self.engine.chooseRoomCamera(uid)
            self.change { RoomChanger.press(.camera(uid), in: id, of: self.visit) }
        }
        a.chooseMic = { [weak self] uid in
            guard let self, let id = self.visit.openID else { return }
            self.engine.chooseRoomMic(uid)
            self.change { RoomChanger.press(.microphone(uid), in: id, of: self.visit) }   // "" is "Same as the Mac"
        }
        a.chooseSpeaker = { [weak self] uid in
            guard let self, let id = self.visit.openID else { return }
            self.engine.chooseRoomSpeaker(uid)
            self.change { RoomChanger.press(.speaker(uid), in: id, of: self.visit) }
        }
        a.setExtraMic = { [weak self] uid, on in
            guard let self, let id = self.visit.openID else { return }
            let now = self.engine.extraMicUIDs
            self.engine.chooseRoomExtraMics(ExtraMicRules.toggled(now, uid: uid, on: on))
            self.change { RoomChanger.press(.alsoRecord(mic: uid, on: on), in: id, of: self.visit, extraMics: now) }
        }
        a.saveClip = { [weak self] in self?.saveClip($0) }
        a.share = { [weak self] in self?.share() }
        a.stopShare = { [weak self] in
            self?.change { self?.youStopped(); self?.forgetLaptops(); self?.engine.stopRoomShare() }
        }
        a.fold = { [weak self] in self?.change { self?.visit.state.menuOpen = false; self?.fold() } }
        a.unfold = { [weak self] in self?.change { self?.visit.state.menuOpen = false; self?.unfold() } }
    }
}
