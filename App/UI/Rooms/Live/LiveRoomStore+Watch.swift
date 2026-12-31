//
//  LiveRoomStore+Watch.swift
//  Greenroom Rooms
//
//  What the store listens to, and the links it keeps for the engine.
//

import AppKit
import AVFoundation
import Combine

extension LiveRoomStore {
    /// What the store listens to for as long as it lives.
    func listen() {
        // First, so what else listens for this reads the new answers.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.permissions.readAgain()
                RoomScreenAccess.kept.readAgain()
            }.store(in: &bag)
        reacting.changed = { [weak self] in self?.sync() }

        // Four times a second at most: the engine says something many times a second in a call, and each beat reads
        // the whole room. Your own presses call `sync` themselves.
        coordinator.objectWillChange
            .throttle(for: .milliseconds(250), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.sync() } }
            .store(in: &bag)
        // At once, not on a later turn: a quit or a crash mid-take still leaves the session in its room.
        coordinator.$roomTakeFolder.compactMap { $0 }
            .sink { [weak self] in self?.keep($0) }
            .store(in: &bag)
        sharingBar.cover.changed = { [weak self] in DispatchQueue.main.async { self?.sync() } }
        sharingBar.onRoomWanted = { [weak self] in self?.change { self?.sharingBar.openRoom() } }
        // Command-Tab to the app. A press on one of our other windows activates it too, and leaves the bar.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard NSEvent.pressedMouseButtons == 0 else { return }
                self?.openLeftRoom()
            }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .sink { [weak self] note in
                guard let self, let window = note.object as? NSWindow, MainWindow.matches(window),
                      !BrowserWindowController.owns(window) else { return }
                self.closer.windowClosed()
            }.store(in: &bag)
        coordinator.$roomTakeFile.compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.tookOne($0) }
            .store(in: &bag)
        // The people: each redraws the room, no more often than it can be read.
        Publishers.MergeMany([coordinator.wifiCamera.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                              PresenterRTC.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                              QuestionsService.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                              CoHostService.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                              AccountStore.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                              coordinator.zoomChatBridge.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                              coordinator.drawing.model.objectWillChange.map { _ in () }.eraseToAnyPublisher()])
            .throttle(for: .milliseconds(150), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.readDevices(); self?.sync() } }
            .store(in: &bag)
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.devicesChanged()
                    // A camera plugged in answers the card that asked for one.
                    if self?.notice?.button == RoomCameraTrouble.tryAgain { self?.cameraAccess.tryCameraAgain() }
                    self?.sync()
                }.store(in: &bag)
        }
        // Back from the browser with something waiting for the account: it may be connected now.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self, self.openID != nil, RoomPeopleRules.looksForAccount(addingParticipant: self.add == .participant, guests: self.visit.state.guests, ready: self.coordinator.roomZoomReady) else { return }
                Task { @MainActor [weak self] in
                    await ConnectionsStore.shared.sync()
                    self?.sync()
                }
            }.store(in: &bag)
        // Back from System Settings with the camera allowed: the room opens.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self, self.notice?.kind == .cameraBlocked,
                      AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
                self.cameraAccess.tryCameraAgain()
            }.store(in: &bag)
    }

    // MARK: Each room's own link (W-storage)

    func linkRooms() {
        coordinator.roomLinks = RoomLinkKeeper(
            openRoom: { [weak self] in self?.openID },
            room: { [weak self] id in self?.library.room(id).map { ($0.name, $0.guestLink) } },
            save: { [weak self] id, link in self?.library.update(id) { $0.guestLink = link } },
            personal: { [weak self] id in
                guard let self, let room = self.library.room(id) else { return nil }
                return id == self.openID ? self.visit.state.personalInForce(room) : room.personalLink
            },
            savePersonal: { [weak self] id, link in
                // Only while it is still the room's choice.
                self?.library.update(id) { if $0.personalLink != nil { $0.personalLink = link } }
                if self?.visit.state.linkHeld?.personal?.meetingID == link.meetingID { self?.visit.state.linkHeld?.personal = link }
            },
            dropPersonal: { [weak self] id in
                self?.library.update(id) { $0.personalLink = nil }
                if id == self?.openID { self?.visit.state.linkHeld = nil }
            },
            holdOwn: { [weak self] id in
                if id == self?.openID { self?.visit.state.linkHeld = RoomLinkHeld(personal: nil, fellBack: true) }
            })
        library.linkedRoomChanged = { [weak coordinator] link, name in
            if let name { coordinator?.renameRoomMeeting(link, to: name) } else { coordinator?.deleteRoomMeeting(link) }
        }
        // A turn later: it is called from inside a change to the library.
        library.saveFailed = { [weak self] in
            DispatchQueue.main.async { self?.saying.say(RoomListToast.notSaved) }
        }
    }
}
