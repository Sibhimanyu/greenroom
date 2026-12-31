//
//  RoomLayoutEditorHost.swift
//  Greenroom Rooms
//
//  The layout editor over the room\u{2019}s page, while the store\u{2019}s `layoutDoor` has one up.
//

import AppKit
import SwiftUI

private struct RoomPictureCoveredKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// A page of the rooms window lies over this one, so its live picture asks for nothing (`LiveRoomPicture`). Set by
    /// the hosts of those pages with `transformEnvironment`, as one host sits inside another.
    var roomsPictureCovered: Bool {
        get { self[RoomPictureCoveredKey.self] }
        set { self[RoomPictureCoveredKey.self] = newValue }
    }
}

struct RoomLayoutEditorHost: ViewModifier {
    @ObservedObject var door: RoomLayoutDoor
    let page: RoomsPage
    /// The open room, and the one whose settings are up over the list.
    let open: UUID?
    let settingsOf: UUID?
    /// The room is asking something on a sheet of its own.
    let covered: Bool
    let actions: RoomActions
    var canvas: (() -> AnyView)? = nil

    @State private var window = RoomsWindowBox()

    /// The editor is the page, except over the sharing bar or while the room asks something.
    private var up: Bool { door.editor != nil && page != .folded && !covered }
    /// The room it was asked for is neither open nor having its settings looked at.
    private var roomGone: Bool {
        guard let request = door.editor?.request, request.keep == nil else { return false }
        let room = request.room
        return open != room && settingsOf != room
    }

    func body(content: Content) -> some View {
        content
            .transformEnvironment(\.roomsPictureCovered) { $0 = $0 || up }
            .roomsBehind(up)
            .overlay {
                if up, let editor = door.editor {
                    RoomLayoutEditorPage(editor: editor, actions: actions,
                                         live: open == editor.request.room && !editor.request.forMine ? canvas : nil, close: door.close)
                        .id(ObjectIdentifier(editor))
                }
            }
            // Thrown away at the window\u{2019}s question, while there was no window.
            .onAppear { if actions.setup.layoutDiscarded() { door.close() } }
            .onChange(of: roomGone, initial: true) { _, gone in if gone { door.close() } }
            // Asked from the panel\u{2019}s own window, or over another app: the room\u{2019}s window comes to the front.
            .onChange(of: door.editor == nil) { _, gone in if gone { actions.unsaved(.layout, false) } }
            .onChange(of: door.asks) { _, _ in
                RoomsMenus.shared.close()
                if page == .folded { actions.unfold() }
                window.window?.makeKeyAndOrderFront(nil)
            }
            .background(RoomsWindowReader(box: window))
    }
}
