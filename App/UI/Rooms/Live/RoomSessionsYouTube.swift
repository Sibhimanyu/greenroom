//
//  RoomSessionsYouTube.swift
//  Greenroom Rooms
//
//  What the recordings list hands its YouTube side (`RoomYouTubeUploads`).
//

import AppKit
import Combine

extension RoomSessionsReader {
    func followYouTube(_ door: RoomYouTubeAppDoor, in bag: inout Set<AnyCancellable>) {
        youtube.page = .init(
            find: { [weak self] id in
                guard let self, let found = self.find(id) else { return nil }
                return (found.file, RoomSessions.name(of: found, room: RoomSessions.room(of: found, in: self.store.rooms())))
            },
            edited: { RoomEditRender.needsMaking(take: $0) },
            isBeingWritten: { [weak self] in self?.sender.isBeingWritten($0) ?? false },
            ask: { [weak self] in self?.store.ask($0, $1) },
            signIn: { [weak self] in self?.store.signIn($0) },
            copy: { roomsCopy($0) },
            say: { [weak self] in self?.store.say($0) },
            changed: { [weak self] in self?.store.changed() })
        door.follow(moved: { [weak self] in
            self?.youtube.forget()
            self?.store.changed()
        }, changed: { [weak self] in self?.store.changed() })
            .forEach { bag.insert($0) }
    }
}
