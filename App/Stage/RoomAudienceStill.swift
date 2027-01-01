//
//  RoomAudienceStill.swift
//  Greenroom Rooms
//
//  What an own layout's picture on the audience screen is made of, so that the program composes it only when one of
//  those things changed. Pictures are compared as objects, held here so that no new one can take an old one's place in
//  memory. A live camera has no such answer: a layout with one in it is composed every time.
//

import CoreImage
import CoreVideo

struct RoomAudienceStill: Equatable {
    /// Composed again at least this often, whatever is compared here: nothing missed stays on the screen longer.
    static let longest: TimeInterval = 1

    private let shot: ResolvedShot
    private let page: CGSize
    private let room: String
    private let look: RoomLook?
    private let names: [UInt32: String]
    private let faces: [UInt32: FaceTile]
    private var pictures: [AnyObject] = []
    private var numbers: [Int64] = []
    private var cards: [RoomPanelFeed.Stamp] = []

    /// Nil: something in it moves by itself, so it is always composed.
    init?(_ shot: ResolvedShot, _ inputs: ShotDrawing.Inputs, page: CGSize, panels: RoomPanelFeed) {
        self.shot = shot
        self.page = page
        room = inputs.roomName
        look = inputs.sources.look
        names = inputs.names
        faces = inputs.sources.faces
        for box in shot.boxes {
            if let kind = box.picture.flatMap(RoomPanelKind.init(key:)) {
                cards.append(panels.stamp(kind, size: box.sizedAs ?? box.rect.size, host: look?.owner ?? ""))
            }
            for source in box.sources {
                switch source {
                case .ownerScreen:
                    if let given = inputs.pictures[source] { pictures.append(given) }
                    else {
                        numbers.append(Int64(bitPattern: inputs.layers?.screenSeq ?? 0))
                        if let screen = inputs.layers?.screen { pictures.append(screen) }
                        if let marks = inputs.layers?.marks { pictures.append(marks) }
                    }
                case .share:
                    if let given = inputs.pictures[source] { pictures.append(given) }
                    else if let frame = inputs.share {
                        pictures.append(frame.pixelBuffer)
                        numbers.append(frame.hostTime.value)
                    }
                // A person with the camera off is a tile of their initials.
                case .person(let id): if id == RoomSecondTile.id || faces[id] == nil { return nil }
                case .ownerCamera, .camera1, .stage: if faces[SpeakerDwell.owner] == nil { return nil }
                case .camera2: return nil
                }
            }
        }
    }

    static func == (a: Self, b: Self) -> Bool {
        a.shot == b.shot && a.page == b.page && a.room == b.room && a.look == b.look && a.names == b.names
            && a.faces == b.faces && a.numbers == b.numbers && a.cards == b.cards
            && a.pictures.count == b.pictures.count && zip(a.pictures, b.pictures).allSatisfy { $0 === $1 }
    }
}
