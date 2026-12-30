//
//  RoomEditLive.swift
//  Greenroom Rooms
//
//  The editor put behind Watch's door, and what an edit means outside the editor: Save a copy gives the edited
//  video, and a link that exists plays the latest edit.
//

import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor enum RoomEditLive {
    static func install() {
        let door = RoomsEditorDoor.shared
        guard door.page == nil else { return }
        door.page = { take, name, actions, done in
            AnyView(RoomEditWhenWritten(take: take, done: done) {
                RoomEditHost(take: take, name: name, done: done) { render, range, part in
                    actions.sendEditedPart(take, render, range, part)
                }
            }
            .id(take))
        }
        door.isEdited = { RoomEditRender.needsMaking(take: $0) }
        door.item = { try await RoomEditRender.playerItem(take: $0) }
        door.saveCopy = { saveCopy($0, name: $1) }
    }

    private static func saveCopy(_ take: URL, name: String) {
        if let why = RoomEditRender.refusal(for: take) { return ToastController.show("The copy was not saved", detail: why) }
        if RoomSaveCopy.app.underWay(take) { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + ".mp4"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        RoomSaveCopy.app.start(take, name: name, to: url)
    }
}

/// The editor, once the take's other files (the layers it composes from) are written.
private struct RoomEditWhenWritten<Editor: View>: View {
    @ObservedObject private var door = RoomsEditorDoor.shared
    let take: URL
    let done: () -> Void
    @ViewBuilder let editor: () -> Editor

    var body: some View {
        if door.stillWriting == take {
            VStack(spacing: RoomsSpace.x3) {
                Text("Finishing this recording\u{2026}").font(Font.rooms(.input))
                QuietButton("Back", spoken: "Back to the recording", action: done)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            editor()
        }
    }
}

/// Keeps one editor model for as long as the page is up.
private struct RoomEditHost: View {
    @StateObject private var model: RoomEditModel

    init(take: URL, name: String, done: @escaping () -> Void,
         sendPart: @escaping (URL, ClosedRange<Double>, String) -> Void) {
        _model = StateObject(wrappedValue: {
            // One still at work from before is the same editor, with what it is making.
            let model = RoomEditModel.kept(for: take)
                ?? RoomEditModel(take: take, name: name, done: done, sendPart: sendPart)
            (model.done, model.sendPart) = (done, sendPart)
            model.saidAway = { ToastController.show($0, detail: $1) }
            model.confirmStartAgain = RoomsStartAgain.ask
            return model
        }())
    }

    var body: some View {
        RoomEditPage(state: model.state, actions: model.actions,
                     picture: AnyView(RoomPlayerPicture(player: model.player).accessibilityLabel("The recording")))
            .onAppear { model.left = false }
            .onDisappear { model.pageLeft() }
    }
}
