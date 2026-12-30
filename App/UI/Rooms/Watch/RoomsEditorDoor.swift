//
//  RoomsEditorDoor.swift
//  Greenroom Rooms
//
//  Watch's way into editing without knowing the editor: the app fills this in (`Edit/RoomEditLive`); renders and
//  Rooms Sample leave it empty, and then there is no Edit button.
//

import AppKit
import AVFoundation
import SwiftUI

@MainActor final class RoomsEditorDoor: ObservableObject {
    static let shared = RoomsEditorDoor()

    /// A recording just saved whose other files are still being written: it is not edited until they are done.
    @Published var stillWriting: URL?

    /// The recording being edited, by id.
    @Published var editing: String?

    /// The editor for a recording's file; the last closure leaves it.
    var page: ((URL, String, RoomActions, @escaping () -> Void) -> AnyView)?
    var isEdited: (URL) -> Bool = { _ in false }
    /// What Watch plays for an edited recording.
    var item: (URL) async throws -> AVPlayerItem = { AVPlayerItem(url: $0) }
    var saveCopy: (URL, String) -> Void = { _, _ in }
    /// Why a link to this recording will not get its edit; nil when it will, or there is none.
    var linkNote: (URL) -> String? = { _ in nil }
    /// Someone has a link to this recording that will get the edit.
    var linkShared: (URL) -> Bool = { _ in false }
}

// MARK: - Keys of a page

/// Whether a control has the keyboard, and so keeps Space, the arrows and Return for itself.
enum RoomPageFocus {
    @MainActor static func onControl(_ window: NSWindow) -> Bool {
        guard let responder = window.firstResponder, responder !== window, responder !== window.contentView else { return false }
        // The hosting view holds the keyboard when nothing in the page does.
        return !String(describing: type(of: responder)).contains("HostingView")
    }
}

/// The window the page is in.
struct RoomPageWindow: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    private final class Probe: NSView {
        var found: (NSWindow?) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            found(window)
        }
    }

    func makeNSView(context: Context) -> NSView {
        let view = Probe()
        view.found = found
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
