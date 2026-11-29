//
//  ZoomGuideStartRules.swift
//  Greenroom
//
//  Where the guided flow starts (docs/specs/zoom-setup-assist.md, R21). A new session knows nothing, so
//  `ZoomSetupFlow.step(for:)` used to answer step 1 ("Create the meeting app") even when the setup page showed
//  the Meeting app Done (owner bug, 2026-11-29). These rules turn what the app already knows (the remembered
//  app IDs, which parts have all their keys, the last Check Zoom setup) into the session's starting facts.
//  Pure: Foundation only.
//
import Foundation

enum ZoomGuideStartRules {
    /// The remembered app IDs as evidence: "create the app" is done for an app whose ID is known.
    static func seed(ids: ZoomAppIDs) -> Evidence {
        var e = Evidence()
        if let id = ids.meeting { e.apps[.meeting] = AppEvidence(id: id) }
        if let id = ids.hosting { e.apps[.hosting] = AppEvidence(id: id) }
        return e
    }

    /// The last Check Zoom setup's lines as the session's checks, so the flow lands on the fix the check found.
    static func seedChecks(lines: [ZoomCheckLine]) -> [ZoomApp: AppCheck] {
        ZoomSetupFlow.checks(from: lines, at: 0)
    }

    /// The apps the flow may treat as done: every key filled and the app's ID known (its steps need the address).
    /// A flagged fix does not undo this; the check's own fix step takes over.
    static func doneApps(_ f: ZoomGuideFlowFacts, ids: ZoomAppIDs) -> Set<ZoomApp> {
        var out: Set<ZoomApp> = []
        if f.sdkFilled >= 2, ids.meeting != nil { out.insert(.meeting) }
        if f.s2sFilled >= 3, ids.hosting != nil { out.insert(.hosting) }
        return out
    }
}
