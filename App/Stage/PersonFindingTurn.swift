//
//  PersonFindingTurn.swift
//  Greenroom
//
//  Apple's person finding (`VNGeneratePersonSegmentationRequest`) crashes when it is first used from two threads at the
//  same moment: on 27 December 2026 the warm-up and a live camera both started it, and one freed something the other
//  was still reading (`+[VNGenerateSemanticSegmentationCompoundRequest detectorTypeForSemanticSegmentationRequest]`).
//  So every use in the app takes its turn here, one at a time. An answer takes a few milliseconds, so two cameras still
//  fit in a frame.
//
//  Loading the model takes a second or two. A live frame never waits for that: it gets no answer, and with none the
//  whole frame counts as background, so nothing is ever shown unblurred.
//

import Foundation

final class PersonFindingTurn {

    static let shared = PersonFindingTurn()

    private let turn = NSLock()        // held while the finding runs
    private let state = NSLock()
    private var asked = false
    private var loading = false

    /// The first call answers true, and live frames go without until `warmUp` has run. Later calls answer false.
    func beginWarmUp() -> Bool {
        state.withLock {
            guard !asked else { return false }
            asked = true
            loading = true
            return true
        }
    }

    func warmUp(_ load: () -> Void) {
        turn.withLock(load)
        state.withLock { loading = false }
    }

    /// One live frame. Nil without running `find` while the model loads.
    func live<Answer>(_ find: () -> Answer?) -> Answer? {
        guard !state.withLock({ loading }) else { return nil }
        return turn.withLock(find)
    }
}
