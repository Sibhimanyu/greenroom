//
//  LiveRoomNextPicture.swift
//  Greenroom Rooms
//
//  The picture of the layout in Next on the engine: small and slow (`ProgramCompositor.addRoomNextSink`), asked for
//  only while this is on screen and its window can be seen.
//

import AppKit
import SwiftUI

struct LiveRoomNextPicture: View {
    let coordinator: CoordinatorController

    static func handed(_ coordinator: CoordinatorController) -> RoomsNextPicture {
        RoomsNextPicture { AnyView(LiveRoomNextPicture(coordinator: coordinator)) }
    }

    var body: some View { Canvas(coordinator: coordinator) }

    @MainActor private final class Held: ObservableObject {
        // Above the program\u{2019}s own pace for it, so the sink drops none.
        let preview = ProgramPreviewController(width: ProgramCompositor.nextSize.width, framesPerSecond: 15, roomNext: true)
        var seen = true
        var up = false

        func sync(_ coordinator: CoordinatorController) {
            preview.sync(program: coordinator.program, wanted: up && seen)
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
                    held.sync(coordinator)
                })
                .onAppear { held.up = true; held.sync(coordinator) }
                // The program is made again when the stage is.
                .onReceive(coordinator.objectWillChange.receive(on: DispatchQueue.main)) { _ in held.sync(coordinator) }
                .onDisappear { held.up = false; held.sync(coordinator) }
        }
    }

    private struct Picture: View {
        @ObservedObject var feed: ProgramPreviewFeed

        var body: some View {
            ProgramPicture(image: feed.image) { EmptyView() }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
