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
}
