//
//  LiveRoomLayoutShapes.swift
//  Greenroom Rooms
//
//  The layout editor's "which shape is this picture": read from the frames the canvas is drawn from, as they are
//  shown. The last shape seen is kept for a source that has stopped.
//

import CoreImage
import CoreVideo

@MainActor final class LiveRoomLayoutShapes {
    private weak var coordinator: CoordinatorController?
    private var seen = RoomSourceShapes()

    init(coordinator: CoordinatorController) { self.coordinator = coordinator }

    func now() -> RoomSourceShapes {
        if let inputs = coordinator?.program?.previewInputs() { seen = seen.keeping(Self.read(inputs)) }
        return seen
    }

    private static func read(_ inputs: ShotDrawing.Inputs) -> RoomSourceShapes {
        func shape(_ width: CGFloat, _ height: CGFloat) -> Double? { width > 0 && height > 0 ? Double(width / height) : nil }
        func buffer(_ buffer: CVPixelBuffer?) -> Double? {
            buffer.flatMap { shape(CGFloat(CVPixelBufferGetWidth($0)), CGFloat(CVPixelBufferGetHeight($0))) }
        }
        func image(_ image: CIImage?) -> Double? { image.flatMap { shape($0.extent.width, $0.extent.height) } }
        var out = RoomSourceShapes()
        out.camera = image(inputs.layers?.picture?.image) ?? inputs.layers?.camera.flatMap { shape($0.size.width, $0.size.height) }
        out.second = buffer(inputs.camera2)
        out.screen = inputs.share.flatMap { shape(CGFloat($0.width), CGFloat($0.height)) } ?? image(inputs.layers?.screen)
        /// A person in the call by number; you are your own camera.
        func person(_ id: UInt32) -> Double? {
            id == SpeakerDwell.owner ? out.camera : inputs.people[id].flatMap { shape(CGFloat($0.width), CGFloat($0.height)) }
        }
        let speaking = (inputs.sources.speaker.map { [$0] } ?? []) + inputs.sources.recent + inputs.sources.people
        var found: [Double] = []
        var done: Set<UInt32> = []
        for id in speaking where found.count < 2 && done.insert(id).inserted {
            if let shape = person(id) { found.append(shape) }
        }
        out.talking = found.first
        out.next = found.count > 1 ? found[1] : nil
        return out
    }
}
