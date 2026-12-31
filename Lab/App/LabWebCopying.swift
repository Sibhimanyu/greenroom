//
//  LabWebCopying.swift
//
//  Turning a finished session folder into what a browser can play (docs/specs/lab-web.md LW4). The upload asks for
//  this before it sends anything.
//
import Foundation

protocol LabWebCopying {
    /// Idempotent and cancellable.
    func prepare(session: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}
