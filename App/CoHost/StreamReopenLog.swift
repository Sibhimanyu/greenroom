//
//  StreamReopenLog.swift
//  Greenroom
//
//  What of a held stream's reopening is worth a log line. The other end cuts a healthy stream about every 45 s and it
//  is opened again at once, for hours: with `quiet` that is said the first time only. The first opening, a new code,
//  anything going wrong and the first cut after it are always said. Foundation only, so the tests compile it.
//

import Foundation

struct StreamReopenLog {
    /// False: everything is said, as everyday Greenroom does.
    let quiet: Bool
    private var code: String?
    private var cut = false
    private var saidCut = false

    init(quiet: Bool) { self.quiet = quiet }

    /// The stream is open. True when that is to be said.
    mutating func opened(_ code: String) -> Bool {
        if code != self.code { (self.code, cut, saidCut) = (code, false, false) }
        defer { cut = false }
        return !quiet || !cut
    }

    /// The other end closed a healthy stream. True when that is to be said.
    mutating func closedHealthy() -> Bool {
        cut = true
        defer { saidCut = true }
        return !quiet || !saidCut
    }

    /// Anything else: the next lines are said again. True when it came after a cut that the stream has not yet
    /// come back from, so the log may not show that it was being opened.
    @discardableResult
    mutating func trouble() -> Bool {
        defer { (cut, saidCut) = (false, false) }
        return cut
    }
}
