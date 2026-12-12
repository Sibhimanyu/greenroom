//
//  ShotPreviewStore.swift
//  Greenroom
//
//  The newest preview picture of each tile (docs/specs/studio-recording.md, R20.5). One small
//  observable per tile, so a new picture redraws only its own tile, never the grid.
//
import SwiftUI

final class TilePicture: ObservableObject {
    @Published var image: CGImage?
}

final class ShotPreviewStore {
    private var boxes: [String: TilePicture] = [:]

    func box(for id: String) -> TilePicture {
        if let box = boxes[id] { return box }
        let made = TilePicture()
        boxes[id] = made
        return made
    }

    /// Main queue: the renderer's pictures. A tile not in the batch keeps its last one.
    func publish(_ pictures: [String: CGImage]) {
        for (id, image) in pictures { box(for: id).image = image }
    }

    /// Tiles that are gone let their pictures go.
    func prune(keeping ids: Set<String>) {
        boxes = boxes.filter { ids.contains($0.key) }
    }

    func clear() { for box in boxes.values { box.image = nil } }
}
