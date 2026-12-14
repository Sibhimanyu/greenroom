//
//  CoordinatorController+SceneLibrary.swift
//  Greenroom
//
//  Spec: studio-recording R75. The one door to the scene library. Settings' scene editor, Home's preview arranger,
//  "Reset to defaults" and a settings-file import all send their edit here; nothing else writes `shotLibrary`.
//  Saving and telling the director are `shotLibrary`'s didSet (R65.2); undo is `sceneHistory` (pure, SceneLibraryRules.swift).
//

import Foundation

extension CoordinatorController {
    /// R41.5: replaces the whole library; the scene on air follows its saved version (or cuts to My stage if it is gone).
    /// Pass the surface's `undoManager` and Edit > Undo there takes it back, from any window.
    func replaceShotLibrary(_ library: ShotLibrary, named name: String = "Edit Scene", undoManager: UndoManager? = nil) {
        let old = shotLibrary
        guard library != old else { return }
        if case .design(let d) = shot, d.id != RecordArrangementRules.designID, library.design(d.id) == nil {
            log("The scene on the recording was deleted; the program went back to Me.")
        }
        commitShotLibrary(library)
        if sceneHistory.record(name: name, before: old, after: library, at: Date()) {
            registerSceneUndo(named: name, with: undoManager)
        }
    }

    /// One edit of the library by name, from any surface.
    func editShotLibrary(_ name: String, undoManager: UndoManager? = nil, _ edit: (inout ShotLibrary) -> Void) {
        var next = shotLibrary
        edit(&next)
        replaceShotLibrary(next, named: name, undoManager: undoManager)
    }

    /// R41.1: "Reset to defaults": the built-in scenes in the built-in order, the recording starts on My stage.
    func resetStudioScenes(undoManager: UndoManager? = nil) {
        replaceShotLibrary(ShotLibrary(), named: "Reset Scenes", undoManager: undoManager)
        startingLookID = ""
        startingShot = .myStage
    }

    /// R75.2: a settings file brings the scenes; this Mac keeps their order.
    func importShotDesigns(_ designs: [ShotDesign]) {
        replaceShotLibrary(SceneLibraryImport.imported(saved: designs, keeping: shotLibrary), named: "Import Settings")
    }

    // MARK: Undo

    func undoSceneLibrary(with undoManager: UndoManager?) {
        guard let step = sceneHistory.undo(current: shotLibrary) else { return }
        applyHistory(step.library, named: step.name, redo: false, undoManager: undoManager)
    }

    func redoSceneLibrary(with undoManager: UndoManager?) {
        guard let step = sceneHistory.redo(current: shotLibrary) else { return }
        applyHistory(step.library, named: step.name, redo: true, undoManager: undoManager)
    }

    private func applyHistory(_ library: ShotLibrary, named name: String, redo: Bool, undoManager: UndoManager?) {
        if case .design(let d) = shot, d.id != RecordArrangementRules.designID, library.design(d.id) == nil {
            log("The scene on the recording was deleted; the program went back to Me.")
        }
        commitShotLibrary(library)
        guard let um = undoManager else { return }
        // Inside an undo, registering puts the opposite step on the manager's redo stack, so Edit > Redo works too.
        um.registerUndo(withTarget: self) { target in
            if redo { target.undoSceneLibrary(with: um) } else { target.redoSceneLibrary(with: um) }
        }
        um.setActionName(name)
    }

    private func registerSceneUndo(named name: String, with undoManager: UndoManager?) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { target in target.undoSceneLibrary(with: um) }
        um.setActionName(name)
    }
}
