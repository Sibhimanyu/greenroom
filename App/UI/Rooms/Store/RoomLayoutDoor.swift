//
//  RoomLayoutDoor.swift
//  Greenroom Rooms
//
//  The layout editor while it is up. The store owns one: `actions.editLayout` opens it, from the Recording panel
//  (in the room or in its own window) and from Room settings, and the room\u{2019}s window (`RoomsScreen`) shows the
//  page. The draft stays here while the page is put away for a question or the sharing bar.
//

import Combine
import Foundation

/// The questions and sheets on the screen now (`roomsAsks`). A key monitor under one passes its keys on.
@MainActor enum RoomAskingNow {
    static var up = 0
}

/// Where "Describe it" takes the saved layout. Two requests are not told apart by it.
struct RoomLayoutKeep: Equatable {
    let take: (RoomOwnLayout) -> Void
    func callAsFunction(_ layout: RoomOwnLayout) { take(layout) }
    static func == (_: RoomLayoutKeep, _: RoomLayoutKeep) -> Bool { true }
}

extension RoomLayoutEditRequest {
    /// The editor for a room that is not made yet, or not saved yet: sample tiles, Save calls `keep`, nothing is
    /// written to any room. `room` is nobody\u{2019}s.
    static func forBuilder(_ ask: RoomLayoutAsk, own: [RoomOwnLayout], secondCamera: Bool,
                           pictures: [RoomPictureItem], keep: @escaping (RoomOwnLayout) -> Void) -> RoomLayoutEditRequest {
        var request = make(ask, room: UUID(), own: own, screen: true, others: 1,
                           secondCamera: secondCamera, pictures: pictures)
        request.keep = RoomLayoutKeep(take: keep)
        return request
    }

    /// What the editor\u{2019}s changes count as while not saved.
    var unsavedPlace: RoomUnsaved { keep == nil ? .layout : .builderLayout }
}

@MainActor final class RoomLayoutEditorModel: ObservableObject {
    let request: RoomLayoutEditRequest
    @Published var editing: RoomLayoutEditing
    /// "Discard changes?" is up.
    @Published var asking = false
    /// Presses of "Tidy up": with Reduce Motion the canvas fades from one to the next.
    @Published var tidies = 0
    /// The shapes of the pictures arriving now, read as `refresh` is asked; `arriving` is set by the live room.
    @Published var shapes = RoomSourceShapes()
    var arriving: () -> RoomSourceShapes = { RoomSourceShapes() }

    func refresh() {
        let now = shapes.keeping(arriving())
        if now != shapes { shapes = now }
    }

    /// The shape of the chosen part\u{2019}s picture.
    var ownShape: Double? { editing.part.flatMap(shape(of:)) }

    /// A panel of yours has no shape of its own to go back to.
    func shape(of part: RoomLayoutPart) -> Double? {
        RoomPartShape.isTall(part.known, mine: request.forMine) ? nil : shapes.shape(of: part)
    }

    init(_ request: RoomLayoutEditRequest) {
        self.request = request
        editing = RoomLayoutEditing(request.layout, mine: request.forMine)
    }

    /// The editor\u{2019}s keys are its own only while nothing is over it.
    func takesKeys(menuOpen: Bool) -> Bool { !asking && !menuOpen && RoomAskingNow.up == 0 }
}

@MainActor final class RoomLayoutDoor: ObservableObject {
    @Published private(set) var editor: RoomLayoutEditorModel?
    /// Counted up by every press that asks for it: the host brings its window forward and unfolds the room.
    @Published private(set) var asks = 0

    /// One at a time: asked again while it is up, the one there stays, and comes forward.
    func open(_ request: RoomLayoutEditRequest) {
        if editor == nil { editor = RoomLayoutEditorModel(request) }
        asks += 1
    }

    func close() { editor = nil }

    /// "Describe it" was left: its editor goes with it. A room\u{2019}s own editor stays.
    func leaveBuilder() {
        if editor?.request.keep != nil { close() }
    }
}
