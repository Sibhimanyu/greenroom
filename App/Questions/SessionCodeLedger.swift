//
//  SessionCodeLedger.swift
//  Greenroom
//
//  Who owns "the current Stage session's codes" (docs/specs/stage-mode.md S9.15), as one small pure value. A pair of codes (the
//  audience's and the team's) is made the first time anything needs one (Home's presenter panel, or the console), is KEPT
//  from Home into the session it leads to, and is dropped when the session ends, when Stage mode is left, or at quit. The
//  next need makes a fresh pair: a pair is never reused. The service does the network; this decides when.
//
import Foundation

struct SessionCodeLedger: Equatable {
    /// How many pairs have been made so far: a pair's identity (a new need after a drop makes number n + 1).
    private(set) var serial = 0
    private(set) var held = false

    /// Something needs the codes. True: make a pair now (call `made()` once it exists). False: the held pair serves.
    mutating func need() -> Bool { !held }

    /// A pair was made.
    mutating func made() { serial += 1; held = true }

    /// The session ended, Stage mode was left, or the app quit: the pair is gone for good.
    mutating func drop() { held = false }
}
