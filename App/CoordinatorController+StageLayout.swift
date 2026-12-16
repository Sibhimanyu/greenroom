//
//  CoordinatorController+StageLayout.swift
//  Greenroom
//
//  stage-mode S17: the Stage's layout follows what is on stage. The rules are pure (`StageLayoutRules`); the saved value is
//  `stageLayoutState`. This file says which cameras are on, turns each press (a card, a drag, Reset, the Screen switch) into a new
//  saved value, and hands the layout to the director through `makeProgramInputs`.
//
import Foundation

extension CoordinatorController {

    /// The cameras switched on, in order (the camera list's own answer).
    var stageCameraIDs: [String] { RecordCameraRules.selected(cameraModeState, off: cameraIsOff) }

    /// The layout as shown now (the chosen one, with the host's changes). Nil with nothing on stage.
    var stageLayoutShown: StageLayoutRules.Layout? { stageLayoutState.layout(cameras: stageCameraIDs) }

    var stageLayoutCards: [StageLayoutRules.Card] { stageLayoutState.cards(cameras: stageCameraIDs) }
    var stageLayoutIsEdited: Bool { stageLayoutState.isEdited(cameras: stageCameraIDs) }

    func chooseStageLayout(_ id: String) { stageLayoutState = stageLayoutState.choosing(id, cameras: stageCameraIDs) }

    /// A box moved or resized by hand (live during the drag, kept with the settings).
    func setStagePiece(_ slot: StageLayoutRules.Slot, rect: UnitRect) {
        stageLayoutState = stageLayoutState.moving(slot, to: rect, cameras: stageCameraIDs)
    }

    func resetStageLayout() { stageLayoutState = stageLayoutState.resetting(cameras: stageCameraIDs) }

    /// The arranger's piece id ("screen", "camera1", "camera2") as a slot.
    func setStagePiece(id: String, rect: UnitRect) {
        guard let piece = RecordPiece(rawValue: id) else { return }
        setStagePiece(piece == .screen ? .screen : .camera(piece == .camera1 ? 0 : 1), rect: rect)
    }

    /// The boxes the arranger outlines on the picture: the rectangles the program draws, back to front (never with one box:
    /// nothing to arrange).
    func stageArrangeItems() -> [ArrangeItem] {
        guard let layout = stageLayoutShown, layout.boxes.count > 1 else { return [] }
        let design = StageLayoutRules.design(layout)
        let outlines: [ShotOutlineRules.Outline]
        if let live = program?.onAirNow() {
            outlines = ShotOutlineRules.outlines(of: live.shot, sources: live.sources, cameraShape: live.cameraShape, cameraCount: live.cameraCount)
        } else {
            outlines = ShotOutlineRules.outlines(of: design)
        }
        return outlines.compactMap { o in
            guard let piece = RecordPiece(boxID: o.id) else { return nil }
            return ArrangeItem(id: piece.rawValue, title: piece.title, rect: o.rect, isOnTop: o.id == outlines.last?.id)
        }
    }

    func setStageScreenOn(_ on: Bool) { stageLayoutState.screenOn = on }
}
