//
//  LabWebCopying.swift
//
//  The step before an upload: making what a browser can play (the session folder's `web/` and `lab-web.json`,
//  docs/specs/lab-web.md LW4). The upload only knows this protocol.
//
import Foundation

protocol LabWebCopying {
    /// Makes what is missing and leaves what is there (idempotent). Cancelling the task stops it.
    func prepare(session: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}

/// Makes nothing: the recording goes up as it is.
struct LabNoWebCopies: LabWebCopying {
    func prepare(session: URL, progress: @escaping @Sendable (Double) -> Void) async throws { progress(1) }
}
