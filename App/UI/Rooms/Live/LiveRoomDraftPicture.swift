//
//  LiveRoomDraftPicture.swift
//  Greenroom Rooms
//
//  The layout editor's canvas on the engine: the draft as the recording would draw it now. Made only while this
//  is on screen and its window can be seen; let go as the editor closes.
//

import AppKit
import SwiftUI

struct LiveRoomDraftPicture: View {
    static let width: CGFloat = 960
    static let framesPerSecond = 12.0

    let coordinator: CoordinatorController

    var body: some View { Canvas(coordinator: coordinator) }

    @MainActor private final class Held: ObservableObject {
        let preview = ProgramPreviewController(width: LiveRoomDraftPicture.width,
                                               framesPerSecond: LiveRoomDraftPicture.framesPerSecond, roomDraft: true)
        var seen = true

        func sync(_ coordinator: CoordinatorController, wanted: Bool) {
            preview.sync(program: coordinator.program, wanted: wanted && seen)
        }
    }

    private struct Canvas: View {
        let coordinator: CoordinatorController
        @StateObject private var held = Held()

        var body: some View {
            Picture(feed: held.preview.feed)
                .background(WindowVisibility { [weak held] seen in
                    guard let held else { return }
                    held.seen = seen
                    held.sync(coordinator, wanted: true)
                })
                .onAppear { held.sync(coordinator, wanted: true) }
                // The program is made again when the stage is: the canvas moves to the new one.
                .onReceive(coordinator.objectWillChange.receive(on: DispatchQueue.main)) { _ in
                    held.sync(coordinator, wanted: true)
                }
                .onDisappear { held.sync(coordinator, wanted: false) }
        }
    }

    private struct Picture: View {
        @ObservedObject var feed: ProgramPreviewFeed

        var body: some View {
            Group {
                // An audience layout\u{2019}s draft has the screen\u{2019}s shape, as the canvas has: it fills it. The program\u{2019}s
                // picture view holds everything to 16:9.
                if let image = feed.image, image.size.height > 0, abs(image.size.width / image.size.height - 16.0 / 9) > 0.01 {
                    Image(nsImage: image).resizable()
                } else {
                    ProgramPicture(image: feed.image) { EmptyView() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
