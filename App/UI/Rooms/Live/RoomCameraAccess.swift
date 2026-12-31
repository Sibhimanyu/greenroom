//
//  RoomCameraAccess.swift
//  Greenroom Rooms
//
//  The camera and the microphone before and in the open room: macOS’s questions and the card said first, starting
//  the room, doing without a camera, Try again and the camera button. App only.
//

import AVFoundation

@MainActor final class RoomCameraAccess {
    private let coordinator: CoordinatorController
    private let visit: RoomVisit
    private let permissions: RoomAccessKept

    /// The access card is up: camera and microphone have not been asked for yet.
    private(set) var access = RoomAccessAsk.none {
        willSet { willChange() }
    }
    var willChange: () -> Void = {}
    var redraw: () -> Void = {}
    /// A new room is starting on the engine.
    var started: () -> Void = {}

    private var openID: UUID? { visit.openID }
    private var library: RoomLibrary { get { visit.library } set { visit.library = newValue } }
    private var engineAsked: Bool { visit.state.engineAsked }
    private var notice: RoomPictureNotice? { get { visit.state.notice } set { visit.state.notice = newValue } }

    init(coordinator: CoordinatorController, visit: RoomVisit, permissions: RoomAccessKept) {
        self.coordinator = coordinator
        self.visit = visit
        self.permissions = permissions
    }

    /// The room has gone.
    func forget() { access = .none }

    /// Camera permission first; a room needs only the camera and the microphone, and can do without the camera.
    func startEngine() {
        guard let id = openID, !engineAsked, let chosen = library.room(id) else { return }
        let trouble = LiveRoomDevices.shared.trouble(chosen)
        if let trouble, !chosen.withoutCamera {
            notice = trouble.card
            return redraw()
        }
        // The camera can be used again: the choice to do without it is over.
        if trouble == nil && chosen.withoutCamera { library.update(id) { $0.withoutCamera = false } }
        if trouble != nil {
            // Only the microphone is left to ask for, and it never stands in the way.
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                if access != .asking { askForMicrophoneAlone() }
                return redraw()
            }
        } else {
            // Said on a rooms page before macOS asks (the access card; `allowAccess` comes back here).
            let ask = access.opening(undetermined: permissions.answers.undetermined)
            if access != ask.next { access = ask.next }
            guard ask.goOn else {
                notice = nil
                // With macOS already asking there is nothing to do until it is answered.
                return redraw()
            }
        }
        guard let room = library.room(id) else { return }
        // The room just closed is still being saved: "Just a moment", and `sync` comes back here.
        if visit.start(room) { started() }
        redraw()
    }

    private func askForMicrophoneAlone() {
        access = .asking
        let id = openID
        Task { @MainActor [weak self] in
            await RoomPermissions.askMicrophone()
            self?.permissions.readAgain()
            guard let self, self.openID == id else { return }
            self.access = .none
            self.startEngine()
        }
    }

    func carryOnWithoutCamera() {
        guard let id = openID else { return }
        notice = nil
        library.update(id) { $0.withoutCamera = true }
        if engineAsked { return redraw() }
        startEngine()
    }

    /// The camera card's Try again, and coming back from System Settings.
    func tryCameraAgain() {
        guard openID != nil, notice?.kind == .cameraBlocked else { return }
        notice = nil
        if engineAsked { return turnCameraOn() }
        startEngine()
    }

    /// The camera button. In a room that does without one it says why again, unless the camera can now be used.
    func turnCameraOn() {
        guard let id = openID, var room = library.room(id) else { return }
        if room.withoutCamera {
            if let trouble = LiveRoomDevices.shared.trouble(room) {
                notice = trouble.card
                return redraw()
            }
            library.update(id) { $0.withoutCamera = false }
            room.withoutCamera = false
            if let uid = room.cameraUID { coordinator.chooseRoomCamera(uid) }
        }
        coordinator.setRoomCamera(on: true)
        redraw()
    }

    func allow() {
        access = .asking
        let id = openID
        Task { @MainActor [weak self] in
            await RoomPermissions.askCameraAndMicrophone()
            self?.permissions.readAgain()
            guard let self, self.openID == id else { return }
            self.access = .none
            self.startEngine()
        }
    }
}

extension RoomAccessAnswers {
    static func fromMacOS() -> RoomAccessAnswers {
        let camera = RoomPermissions.camera
        let mic = RoomPermissions.microphone
        return RoomAccessAnswers(cameraAsked: camera != .notAsked, cameraAllowed: camera == .allowed,
                                 micAsked: mic != .notAsked, micBlocked: mic == .denied)
    }
}

/// May this app record the screen. Each asking holds the main thread for milliseconds, so what the beat asks is
/// kept; a press, the app coming forward and a room opening ask afresh.
@MainActor enum RoomScreenAccess {
    static let kept = RoomAnswerKept<RoomNoKey, Bool>(for: 5) { _ in RoomPermissions.screen }
}
