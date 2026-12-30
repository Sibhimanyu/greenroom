//
//  RoomFaceLoader.swift
//  Greenroom Rooms
//
//  Who each face in the room is (`RoomFaceRules.Known`), and their pictures onto the shelf: the call's picture
//  files by user id (`ParticipantAvatarStore`), and account photos by an address the Mac already has
//  (`ProfilePhotoStore`, by its own rules). Decoded off the main thread.
//

import AppKit
import Combine
import ImageIO

@MainActor final class RoomFaceLoader {
    private let coordinator: CoordinatorController
    private var held = RoomFaceHeld()
    /// What is on the shelf or being made: the file or the photo it came from.
    private var taken: [RoomFaceShelf.Source: AnyHashable] = [:]
    /// Moves on when the room closes: a picture still being made belongs to the room before.
    private var room = 0
    private var watching: [AnyCancellable] = []
    /// The room draws again: the audience screen\u{2019}s page is a picture, made with what was there.
    var changed: () -> Void = {}

    init(coordinator: CoordinatorController) { self.coordinator = coordinator }

    /// Gives everyone in the model their face, and asks for the pictures.
    func write(into model: inout RoomModel) {
        if held.enter(model.room.id) { drop() }
        watch()
        let calls = ParticipantAvatarStore.shared
        var known = RoomFaceRules.Known(visit: calls.visit)
        known.myCallID = coordinator.zoomChatClient.myUserID ?? 0
        known.myEmail = AccountStore.shared.profile?.email
        if coordinator.roomCrewAsked {
            for (id, email) in CoHostService.shared.faceAddresses { known.emails["crew:\(id)"] = email }
        }
        known.emails.merge(emails) { had, _ in had }
        RoomFaceRules.apply(&model, known, book: &held.book)
        held.wanted = Set(model.people.compactMap(\.face) + model.chat.compactMap(\.face) + model.knocks.compactMap(\.face)
            + model.chatPanel.people.compactMap(\.face) + model.feedback.compactMap(\.face))
        load()
    }

    var emails: [String: String] {
        get { held.emails }
        set { held.emails = newValue }
    }

    static func emails(_ code: RoomHelperCode?) -> [String: String] {
        var out: [String: String] = [:]
        guard let code else { return out }
        for ask in code.asks where !ask.guest { out[RoomHelperCodeRules.knockID(ask)] = ask.email }
        for person in code.joining where !person.guest { out["joining:\(person.person)"] = person.email }
        for person in code.away where !person.guest { out["away:\(person.person)"] = person.email }
        return out
    }

    /// The room closed: no picture of it is kept.
    func clear() {
        held = RoomFaceHeld()
        drop()
    }

    /// The pictures, the pictures being made and the crew\u{2019}s addresses.
    private func drop() {
        room += 1
        taken = [:]; watching = []
        RoomFaceShelf.shared.clear()
        CoHostService.shared.forgetFaceAddresses()
    }

    private func watch() {
        guard watching.isEmpty else { return }
        // A turn later: these are told before the change.
        watching = [ParticipantAvatarStore.shared.$revision.dropFirst().receive(on: DispatchQueue.main)
                        .sink { [weak self] _ in MainActor.assumeIsolated { self?.load() } },
                    ProfilePhotoStore.shared.$version.dropFirst().receive(on: DispatchQueue.main)
                        .sink { [weak self] _ in MainActor.assumeIsolated { self?.load() } }]
    }

    private func load() {
        let calls = ParticipantAvatarStore.shared
        let photos = ProfilePhotoStore.shared
        for face in held.wanted {
            // An id from a call that ended is somebody else's now.
            if let call = face.call, call.visit == calls.visit, let path = calls.pathProvider(call.id), !path.isEmpty {
                make(.call(call), from: path) {
                    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                   kCGImageSourceCreateThumbnailWithTransform: true,
                                   kCGImageSourceThumbnailMaxPixelSize: RoomFaceShelf.side * 2] as CFDictionary
                    guard let file = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                          let read = CGImageSourceCreateThumbnailAtIndex(file, 0, options) else { return nil }
                    return RoomFaceShelf.small(read)
                }
            }
            if let email = face.email {
                photos.request(email: email)
                guard let photo = photos.image(for: email) else { continue }
                var whole = CGRect(origin: .zero, size: photo.size)
                guard let read = photo.cgImage(forProposedRect: &whole, context: nil, hints: nil) else { continue }
                make(.account(email.lowercased()), from: ObjectIdentifier(photo)) { RoomFaceShelf.small(read) }
            }
        }
    }

    private func make(_ source: RoomFaceShelf.Source, from: AnyHashable, _ picture: @escaping @Sendable () -> CGImage?) {
        guard taken[source] != from else { return }
        taken[source] = from
        let room = self.room
        Task.detached(priority: .utility) { [weak self] in
            let made = picture()
            await MainActor.run {
                guard let self, self.room == room else { return }
                // A file still being written is read again when the call says it changed.
                guard let made else { self.taken[source] = nil; return }
                RoomFaceShelf.shared.put(made, for: source)
                self.changed()
            }
        }
    }
}
