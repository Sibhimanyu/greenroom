//
//  CoordinatorController+RecordArrangement.swift
//  Greenroom
//
//  Record mode's pieces (docs/specs/studio-recording.md, R61): with no meeting the recording is not a scene but up to three
//  boxes (Camera 1, Camera 2, Screen), each with a saved place per combination. The rules are pure
//  (`RecordArrangementRules`); the saved value is `recordArrangement` (declared on the coordinator, key `recordArrangement`).
//  This file decides which combination is live and keeps the program's shot equal to the arrangement of it.
//

import Foundation

extension CoordinatorController {

    /// R61.1: the pieces the take has right now: Camera 1; Camera 2 when the camera picture is Two and a second camera is
    /// there; the Screen while something is shared. (`cameraPicture` already counts Two with no second camera as One.)
    var recordCombo: RecordCombo {
        RecordArrangementRules.combo(cameraPlan: cameraPicture.plan, secondCameraAvailable: cameraPicture.plan.arrangement != nil,
                                     sharing: !shareTarget.sharesNothing)
    }

    /// R61.1: the program's shot for a Record take: the design of the live combination. The one place the shot is decided.
    func recordShotNow() -> Shot {
        .design(RecordArrangementRules.design(combo: recordCombo, arrangement: recordArrangement))
    }

    /// R61.5: a piece moved or resized (live during a drag, saved with the settings). The current combination only;
    /// touching a camera puts it on top.
    func setRecordPiece(_ piece: RecordPiece, rect: UnitRect) {
        recordArrangement = recordArrangement.setting(piece, rect, recordCombo)
    }

    /// R61.4: "Reset arrangement": the current combination back to its starting arrangement.
    func resetRecordArrangement() {
        recordArrangement = recordArrangement.resetting(recordCombo)
    }

    /// R61.4: Reset arrangement has something to undo in the current combination.
    var recordArrangementIsEdited: Bool { recordArrangement.differsFromDefaults(recordCombo) }

    /// Keeps a Record take's shot equal to `recordShotNow()` when the combination or the arrangement changes. A no-op in a
    /// meeting, with no program, or when nothing changed.
    func applyRecordShot() {
        guard phase.isRecordMode, program != nil else { return }
        let next = recordShotNow()
        if next != shot { setShot(next) }
    }
}
