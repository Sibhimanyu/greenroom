//
//  RoomFaceShelf.swift
//  Greenroom Rooms
//
//  People's pictures for the open room: one small one per person, in memory only, dropped when the room closes.
//  Never written to a file, a log or anything a room keeps. Any thread may read it (the audience screen's cards
//  are drawn on their own queue); `Live/RoomFaceLoader` fills it.
//

import CoreGraphics
import Foundation

final class RoomFaceShelf: ObservableObject, @unchecked Sendable {
    static let shared = RoomFaceShelf()
    /// Pixels across.
    static let side = 96

    enum Source: Hashable { case call(RoomCallFace), account(String) }

    private let lock = NSLock()
    private var pictures: [Source: CGImage] = [:]
    private var changes = 0

    /// Moves on with every picture that comes or goes.
    var revision: Int { lock.lock(); defer { lock.unlock() }; return changes }

    /// The call picture, else the account photo. Nil: the initials.
    func image(_ face: RoomFace?) -> CGImage? {
        guard let face else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let call = face.call, let picture = pictures[.call(call)] { return picture }
        return face.email.flatMap { pictures[.account($0.lowercased())] }
    }

    /// Main thread. The views are told.
    func put(_ picture: CGImage, for source: Source) {
        lock.lock(); pictures[source] = picture; changes += 1; lock.unlock()
        objectWillChange.send()
    }

    func clear() {
        lock.lock()
        let had = !pictures.isEmpty
        pictures = [:]
        if had { changes += 1 }
        lock.unlock()
        if had { objectWillChange.send() }
    }

    /// The middle square of a picture, `side` across.
    static func small(_ picture: CGImage) -> CGImage? {
        let across = min(picture.width, picture.height)
        guard across > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let square = picture.cropping(to: CGRect(x: (picture.width - across) / 2, y: (picture.height - across) / 2,
                                                       width: across, height: across)),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(square, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }
}
