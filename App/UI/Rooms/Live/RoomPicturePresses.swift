//
//  RoomPicturePresses.swift
//  Greenroom Rooms
//
//  The presses on a room's own pictures: added, chosen and removed, from Room settings or the audience panel.
//  Part of `RoomSetupPresses`; a choice is a `RoomChange` like any other. Foundation only; the chooser is the
//  engine's, so the tests never open one.
//

import Foundation

extension RoomSetupPresses {
    /// The room these presses are on: the one over the list, else the open one.
    private var pictureRoom: UUID? { page() == .rooms ? listSettingsID : visit.openID }
    private var pictureStore: RoomPictureStore { RoomPictureStore(appData: visit.library.folder) }

    /// A camera-sized photo is read off the main thread, and is in the room when that is done.
    private func addPicture(from file: URL, to id: UUID, for place: RoomPicturePlace, noScreen: Bool,
                            said: @escaping (String?) -> Void) {
        guard visit.library.room(id) != nil else { return }
        read(file, for: place) { [weak self] made in
            self?.keepPicture(made, in: id, for: place, noScreen: noScreen, said: said)
        }
    }

    private func read(_ file: URL, for place: RoomPicturePlace,
                      then: @escaping (Result<RoomPictureStore.Prepared, RoomPictureStore.Failure>) -> Void) {
        let prepare = place == .card ? RoomPictureStore.prepareCover : RoomPictureStore.prepare
        guard RoomPictureStore.isLarge(file) else { return then(prepare(file)) }
        Task {
            let made = await Task.detached(priority: .userInitiated) { prepare(file) }.value
            then(made)
        }
    }

    /// The layout editor\u{2019}s picture: kept as the shelf keeps one, and chosen for no screen before its Save.
    private func bringPicture(_ file: URL, to id: UUID, done: @escaping (RoomPictureBrought) -> Void) {
        guard visit.library.room(id) != nil else { return }
        read(file, for: .audience) { [weak self] made in
            guard let self, self.visit.library.room(id) != nil else { return }
            let store = self.pictureStore
            let kept = made.flatMap { store.keep($0, in: id) }
            var out = RoomPictureBrought(pictures: store.pictures(of: id))
            switch kept {
            case .success(let picture): out.id = picture
            case .failure(let failure): out.words = failure.words
            }
            done(out)
            self.publishList()
            self.redraw()
        }
    }

    private func keepPicture(_ made: Result<RoomPictureStore.Prepared, RoomPictureStore.Failure>, in id: UUID,
                             for place: RoomPicturePlace, noScreen: Bool, said: (String?) -> Void) {
        // The room may have been deleted while a large one was read.
        guard visit.library.room(id) != nil else { return }
        let store = place == .card ? RoomPictureStore.covers(appData: visit.library.folder) : pictureStore
        switch made.flatMap({ store.keep($0, in: id) }) {
        case .failure(let failure):
            said(failure.words)
        case .success(let picture):
            said(nil)
            choosePicture(picture, in: id, for: place, noScreen: noScreen)
        }
    }

    private func choosePicture(_ picture: String, in id: UUID, for place: RoomPicturePlace, noScreen: Bool) {
        let store = place == .card ? RoomPictureStore.covers(appData: visit.library.folder) : pictureStore
        guard store.pictures(of: id).contains(where: { $0.id == picture }) else { return redraw() }
        switch place {
        case .card:
            // One of its own at a time; the one before is put aside, not deleted.
            for old in store.pictures(of: id) where old.id != picture { store.remove(old.id, of: id) }
            changer.make([.picture(RoomArtRules.key(picture))], in: id)
        case .behindMe: changer.make([.background(RoomPictureRules.key(picture))], in: id)
        case .audience: changer.make([.audiencePicture(picture)], in: id, noScreen: noScreen)
        case .audienceNext:
            guard stagePicture(picture) else { return choosePicture(picture, in: id, for: .audience, noScreen: noScreen) }
            publishList()
            redraw()
        }
    }

    /// Asked every time: the original may be long gone.
    private func askToRemove(_ picture: String) {
        guard let id = pictureRoom, let room = visit.library.room(id) else { return }
        let setup = room.setup ?? RoomSetup()
        let used = RoomPictureRules.inUse(picture, setup, pictureStore.pictures(of: id))
        ask(RoomAskFirst.removePicture(room: room.name, inUse: used)) { [weak self] in self?.removePicture(picture, from: id) }
        redraw()
    }

    private func removePicture(_ picture: String, from id: UUID) {
        guard let room = visit.library.room(id) else { return }
        let pictures = pictureStore.pictures(of: id)
        let wasBehind = RoomPictureRules.behind(room.setup ?? RoomSetup(), is: picture)
        if wasBehind && id == visit.openID { engine.chooseRoomBackground(RoomBackground()) }
        changer.forgetPicture(picture, from: id, pictures)
        pictureStore.remove(picture, of: id)
        publishList()
        redraw()
    }

    func wirePictures(_ a: inout RoomActions) {
        a.pictures.add = { [weak self] place, noScreen, said in
            guard let self, let id = self.pictureRoom else { return }
            self.engine.chooseRoomPictureFile { [weak self] file in
                self?.addPicture(from: file, to: id, for: place, noScreen: noScreen, said: said)
            }
        }
        a.pictures.drop = { [weak self] file, place, noScreen, said in
            guard let self, let id = self.pictureRoom else { return }
            self.addPicture(from: file, to: id, for: place, noScreen: noScreen, said: said)
        }
        a.pictures.pick = { [weak self] picture, place, noScreen in
            guard let self, let id = self.pictureRoom else { return }
            self.choosePicture(picture, in: id, for: place, noScreen: noScreen)
        }
        a.pictures.remove = { [weak self] in self?.askToRemove($0) }
        a.pictures.bring = { [weak self] room, file, done in
            if let file { self?.bringPicture(file, to: room, done: done); return }
            self?.engine.chooseRoomPictureFile { [weak self] file in self?.bringPicture(file, to: room, done: done) }
        }
    }
}
