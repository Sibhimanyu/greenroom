//
//  ShotEditorLive.swift
//  Greenroom
//
//  The shot editor's live picture (docs/specs/studio-recording.md, R33.7): while a meeting runs, the design on the
//  canvas is drawn by the program's own drawing (`ShotDrawing`, through its own `ShotPreviewRenderer`) from the real
//  pictures at the preview rate (5 a second, 480x270), so what you design is exactly what is recorded. It runs only
//  while the editor is on screen and has a design with a box; without a meeting the canvas shows sample placeholders.
//
import CoreGraphics
import Foundation

@MainActor
final class ShotEditorLive: ObservableObject {
    @Published private(set) var picture: CGImage?
    /// Boxes of the draft whose role has nothing right now.
    @Published private(set) var emptyBoxes: Set<String> = []

    private weak var program: ProgramCompositor?
    private var renderer: ShotPreviewRenderer?
    private var draft: ShotDesign?
    private static let requestID = "shot-editor"
    private static let scale: CGFloat = 0.25

    /// The program to draw from (nil: no meeting, nothing runs).
    func attach(_ next: ProgramCompositor?) {
        guard next !== program || (next != nil) != (renderer != nil) else { return }
        stopRenderer()
        program = next
        if next != nil { startIfWanted() }
        else { picture = nil; emptyBoxes = [] }
    }

    /// The draft on the canvas; nil when there is none (or the editor went away).
    func setDraft(_ next: ShotDesign?) {
        draft = next
        guard let next else { stopRenderer(); picture = nil; emptyBoxes = []; return }
        if renderer == nil { startIfWanted() }
        renderer?.setRequests([.init(id: Self.requestID, shot: .design(next), scale: Self.scale)])
        updateEmpty(for: next)
    }

    private func startIfWanted() {
        guard let program, renderer == nil, let draft else { return }
        let made = ShotPreviewRenderer(program: program)
        made.onPictures = { [weak self] pictures in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.picture = pictures[Self.requestID]
                if let d = self.draft { self.updateEmpty(for: d) }
            }
        }
        made.setRequests([.init(id: Self.requestID, shot: .design(draft), scale: Self.scale)])
        made.start()
        renderer = made
    }

    private func stopRenderer() {
        renderer?.stop()
        renderer = nil
    }

    private func updateEmpty(for design: ShotDesign) {
        guard let inputs = program?.previewInputs() else { emptyBoxes = []; return }
        let empty = ShotEditorRules.emptyBoxes(design, inputs.sources, hasMessages: !(inputs.overlay?.messages.isEmpty ?? true),
                                               hasReactions: !(inputs.overlay?.reactions.isEmpty ?? true))
        if empty != emptyBoxes { emptyBoxes = empty }
    }

    deinit { renderer?.stop() }
}
