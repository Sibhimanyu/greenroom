//
//  LabScreenTypes.swift
//
//  What was on the tester's screen, and when (docs/specs/lab.md R51): the recording cut into visits to screens, so a heatmap
//  can be of one screen, and what looks like trouble. Found after the take from `screen.mp4` by `LabScreenAnalyzer` and kept
//  in `Take N.<Device>.screens.json`. Times are ms into the take. Foundation only.
//
import Foundation

/// One screen the tester saw, however often. A page scrolled far enough to move what is under the pointer is its own
/// screen (a click there is somewhere else on the page) with `scrollOf` naming the page it is part of.
struct LabScreen: Codable, Equatable, Identifiable {
    /// 1, 2, 3... in the order first seen.
    var id: Int
    var scrollOf: Int?
    /// A settled moment that shows it well.
    var stillMs: Int

    /// The page: itself, or the one it is a scrolled part of.
    var page: Int { scrollOf ?? id }
}

/// A stay on one screen, `startMs` up to (not including) `endMs`.
struct LabScreenVisit: Codable, Equatable {
    var screen: Int
    var startMs: Int
    var endMs: Int
}

/// `Take N.<Device>.screens.json`.
struct LabScreenFile: Codable, Equatable {
    static let currentVersion = 1
    var version = LabScreenFile.currentVersion
    var screens: [LabScreen] = []
    /// In time order, end to end, no gaps between the first and the last.
    var visits: [LabScreenVisit] = []
    /// The times of clicks after which nothing on the screen changed.
    var unansweredClicks: [Int] = []
}

enum LabTroubleKind: String, CaseIterable {
    case repeatedClicks, unansweredClick, longPause, backAndForth
}

/// Something that may be trouble. A suggestion to look, never a finding.
struct LabTrouble: Equatable, Identifiable {
    var kind: LabTroubleKind
    var startMs: Int
    var endMs: Int
    /// Clicks, or visits for `backAndForth`; 0 for a pause.
    var count: Int
    var id: String { "trouble-\(kind.rawValue)-\(startMs)" }
}
