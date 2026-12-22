//
//  ShareScopeRules.swift
//  Greenroom
//
//  What a Can view person sees (docs/specs/sections.md SC12 to SC16, SC21). Foundation only; Tests/ShareModalRulesTests and CarrierRulesTests.
//  A person gets the WHOLE session (the default, and what every old row means) or only SECTIONS, and for sections either
//  "Only their part" (the video is cut to the section clip) or "Whole video, their feedback" (the whole video, only their sections' feedback).
//  Can edit people and the crew are never limited (SC12, SC21), so the choice only exists for Can view.
//
import Foundation

enum ShareVideoMode: String, Codable, Equatable, CaseIterable {
    /// "Only their part": the player and the API are limited to the section clips.
    case part
    /// "Whole video, their feedback".
    case whole

    var title: String { self == .part ? "Only their part" : "Whole video, their feedback" }
    var help: String {
        self == .part ? "They watch just the section. Greenroom prepares a copy of it first."
                      : "They watch the whole video, but see only the feedback and questions from their sections."
    }
}

/// One person's limit: nil in the record means the whole session.
struct SharePersonScope: Codable, Equatable {
    /// Section ids (`s<hex8>`), sorted so two equal scopes are equal.
    var sections: [String]
    var video: ShareVideoMode

    init(sections: [String], video: ShareVideoMode = .part) {
        self.sections = Array(Set(sections)).sorted()
        self.video = video
    }
}

enum ShareScopeRules {
    /// A limit exists for Can view only (SC12, SC21).
    static func scopeAllowed(role: ShareRole) -> Bool { role == .viewer }

    /// The scope that goes out with a role: an editor is always whole.
    static func effective(_ scope: SharePersonScope?, role: ShareRole) -> SharePersonScope? {
        guard scopeAllowed(role: role), let scope, !scope.sections.isEmpty else { return nil }
        return scope
    }

    /// Why a scope cannot be shared yet (nil: fine).
    static func problem(role: ShareRole, scope: SharePersonScope?, wantsSections: Bool) -> String? {
        guard wantsSections else { return nil }
        if !scopeAllowed(role: role) { return "Section sharing is for Can view." }
        if (scope?.sections.isEmpty ?? true) { return "Tick at least one section." }
        return nil
    }

    /// "Shared: Asha's talk · only their part", "Shared: 3 sections · whole video, their feedback"; nil for the whole session.
    static func line(_ scope: SharePersonScope?, names: [String: String]) -> String? {
        guard let scope, !scope.sections.isEmpty else { return nil }
        let shown = scope.sections.map { names[$0] ?? "A section" }
        let what = shown.count <= 2 ? shown.joined(separator: ", ") : "\(shown.count) sections"
        let how = scope.video == .part ? "only their part" : "whole video, their feedback"
        return "Shared: \(what) \u{00B7} \(how)"
    }

    /// The popup's label for the current choice.
    static func menuTitle(_ scope: SharePersonScope?) -> String {
        guard let scope, !scope.sections.isEmpty else { return "Whole session" }
        return scope.sections.count == 1 ? "1 section" : "\(scope.sections.count) sections"
    }

    static let wholeTitle = "Whole session"
    static let sectionsTitle = "Sections\u{2026}"
    static let noSectionsLine = "This session has no sections yet. Start one on the Stage console, or add one in the editor."
    static let changeToEditWarning = "Can edit people always see the whole session, so their section limit is dropped."

    /// The JSON the service takes: `{"mode":"sections","sections":[...],"video":"part"}`; a whole-session share sends `{"mode":"whole"}`.
    static func json(_ scope: SharePersonScope) -> [String: Any] { ["mode": "sections", "sections": scope.sections, "video": scope.video.rawValue] }

    /// Changing a limited person to Can edit drops the limit (the UI warns first).
    static func scopeAfterRoleChange(_ scope: SharePersonScope?, to role: ShareRole) -> SharePersonScope? { effective(scope, role: role) }

    /// The 403 words for a section-scoped reader who tries to download (SC16).
    static let sectionOnlyLine = "This session was shared with you in part. Watch it on the web."
    static let openOnWebTitle = "Open on the web"

    /// Section ids in a stored `personScopes` that are still real sections (a removed section leaves a scope).
    static func pruned(_ scope: SharePersonScope?, existing: Set<String>) -> SharePersonScope? {
        guard let scope else { return nil }
        let kept = scope.sections.filter(existing.contains)
        return kept.isEmpty ? nil : SharePersonScope(sections: kept, video: scope.video)
    }
}
