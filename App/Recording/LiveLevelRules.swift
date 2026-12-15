//
//  LiveLevelRules.swift
//  Greenroom
//
//  The Stage console's sound meters and the co-host's levels: one source, read when someone is watching. The
//  recorder's own microphone reading (`SessionRecorder.micFlow`) is that source, but the microphone only opens for a
//  take, a clip buffer or a probe. So whoever reads a level takes a short lease on a probe (`LevelLease`), and the
//  microphone is open exactly while someone watches: a sound check works before Record. A paused take still moves
//  the meters (a pause drops the sound from the file, not from the check). Pure: Foundation only.
//  Spec: docs/specs/stage-mode.md S10 (sound meters), studio-recording R27.
//
import Foundation

enum LiveLevelRules {
    /// A reader holds the probe this long after its last read; the one-second sound tick lets go after that.
    static let leaseSeconds: TimeInterval = 2.0

    /// dBFS to a meter fraction, 0...1; no reading (nothing arriving) rests at 0. Paused or not: no argument for it.
    static func target(db: Double?) -> Double {
        guard let db, db.isFinite else { return 0 }
        return MicBarRules.fraction(db: db)
    }

    /// A read at `now` holds the probe until this time.
    static func leaseEnd(readAt now: TimeInterval) -> TimeInterval { now + leaseSeconds }

    /// Whether the probe stays open: a lease that has not run out.
    static func probeHeld(now: TimeInterval, leaseUntil: TimeInterval?) -> Bool {
        guard let leaseUntil else { return false }
        return now < leaseUntil
    }
}
