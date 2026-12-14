//
//  SceneLibraryRules.swift
//  Greenroom
//
//  Spec: studio-recording R75. The scene library owns its saving, its import and its undo. Pure (Foundation only), so the
//  test target covers it: `SceneLibraryStore` (load and save through `SavedSettings`), `SceneLibraryImport` (a settings
//  file brings the scenes, this Mac keeps its order) and `SceneLibraryHistory` (undo and redo for every surface that edits
//  the library; a drag is one step). `CoordinatorController+SceneLibrary.swift` is the one place that writes the library.
//

import Foundation

// MARK: Saving

enum SceneLibraryStore {
    /// What was saved on this Mac: the scenes, and their order.
    static func load(from defaults: UserDefaults) -> ShotLibrary {
        ShotLibrary(saved: SavedSettings.shotDesigns.load(from: defaults), order: SavedSettings.lookOrder.load(from: defaults))
    }

    /// Writes only what changed.
    static func save(_ library: ShotLibrary, replacing old: ShotLibrary, to defaults: UserDefaults) {
        if library.saved != old.saved { SavedSettings.shotDesigns.save(library.saved, to: defaults) }
        if library.order != old.order { SavedSettings.lookOrder.save(library.order, to: defaults) }
    }
}

// MARK: Import

enum SceneLibraryImport {
    /// R75.2: a settings file brings the scenes; the order of the scenes stays on this Mac (it is declared "stays here"),
    /// so an import never wipes it. Ids the order does not name follow in the default order.
    static func imported(saved: [ShotDesign], keeping current: ShotLibrary) -> ShotLibrary {
        ShotLibrary(saved: saved, order: current.order)
    }
}

// MARK: Undo

struct SceneLibraryHistory: Equatable {
    struct Step: Equatable {
        var name: String
        /// The library as it was before this step (undo goes back to it).
        var library: ShotLibrary
        var at: Date
    }

    /// R75.3: edits of the same kind this close together are one step (a drag, typing a name).
    static let coalesceWindow: TimeInterval = 1.0
    static let limit = 100

    private(set) var undoSteps: [Step] = []
    private(set) var redoSteps: [Step] = []

    var undoName: String? { undoSteps.last?.name }
    var redoName: String? { redoSteps.last?.name }

    /// Notes an edit. Returns true when it made a new step (false when it was folded into the one before, or changed nothing).
    @discardableResult
    mutating func record(name: String, before: ShotLibrary, after: ShotLibrary, at now: Date) -> Bool {
        guard before != after else { return false }
        redoSteps.removeAll()
        if let last = undoSteps.last, last.name == name, now.timeIntervalSince(last.at) < Self.coalesceWindow {
            undoSteps[undoSteps.count - 1].at = now
            return false
        }
        undoSteps.append(Step(name: name, library: before, at: now))
        if undoSteps.count > Self.limit { undoSteps.removeFirst(undoSteps.count - Self.limit) }
        return true
    }

    /// The library to go back to, and the step's name. `current` becomes the redo.
    mutating func undo(current: ShotLibrary) -> (library: ShotLibrary, name: String)? {
        guard let step = undoSteps.popLast() else { return nil }
        redoSteps.append(Step(name: step.name, library: current, at: .distantPast))
        return (step.library, step.name)
    }

    mutating func redo(current: ShotLibrary) -> (library: ShotLibrary, name: String)? {
        guard let step = redoSteps.popLast() else { return nil }
        undoSteps.append(Step(name: step.name, library: current, at: .distantPast))
        return (step.library, step.name)
    }
}
