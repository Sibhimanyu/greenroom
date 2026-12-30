//
//  SessionMode.swift
//  Greenroom
//
//  What the session is for: one value, read by the director and by every pure rule that differs between a
//  meeting and a recording-only session. Foundation only, so the tests and the render tools compile it as it is.
//  Spec: studio-recording R65.1
//

import Foundation

/// R65.1: what the session is for, one value for the whole session and its takes.
enum SessionMode: Equatable {
    case meeting
    case record
    /// A Stage session (stage-mode S2.6): its own mode, derived from Home's tab in `syncSessionMode` and nowhere else. It takes
    /// Record's path (no meeting, no other people, the program is the arrangement of its pieces) but speaks for the stage and
    /// its audience, not "the recording".
    case stage

    /// The rules where Stage genuinely behaves like Record: the director's arrangement shot, the Room, the start, share
    /// delivery, take storage and Record's overlay rules. Wording and Stage's own console never read this; they ask `== .stage`.
    var takesTheRecordPath: Bool { self != .meeting }
}
