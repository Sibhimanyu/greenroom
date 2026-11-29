//
//  ZoomPurposeRules.swift
//  Greenroom
//
//  A Zoom window opened FROM a check line has a purpose (docs/specs/zoom-setup-assist.md, R20): add the missing
//  scopes, copy an app's keys, turn the app on. While it is active the bar and the card show the purpose's step
//  instead of the guided flow's, so "Open Scopes page" never lands on "Create the meeting app" (owner bug,
//  2026-11-29). This file holds the purpose, its step, what Check again means and when the purpose ends. The
//  buttons run the same plans Set up for me runs (`ZoomSetupFlow`). Pure: Foundation only.
//
import Foundation

enum ZoomPurpose: Equatable {
    case addScopes([String])
    case copyKeys(ZoomOwnApp)
    case activate

    /// The purpose of a check line's button; nil when it has none (the normal guided flow runs).
    static func from(_ action: ZoomCheckAction, missingScopes: [String]) -> ZoomPurpose? {
        switch action {
        case .openScopesPage: return missingScopes.isEmpty ? nil : .addScopes(missingScopes)
        case .openAppCredentials(let app): return .copyKeys(app)
        case .openApp(.s2s): return .activate
        default: return nil
        }
    }

    var app: ZoomOwnApp {
        switch self {
        case .addScopes, .activate: return .s2s
        case .copyKeys(let app): return app
        }
    }
}

struct ZoomPurposeState: Equatable {
    var purpose: ZoomPurpose
    /// The app's Marketplace ID (a purpose is never made without one).
    var appID: String
    /// The window has shown the app's own page at least once (until then an old page does not end the purpose).
    var arrived = false
    /// Check again found nothing left.
    var finished = false
    /// What the last Check again said, shown on the card.
    var note: String?

    /// The state after the window shows `page`; nil when the purpose ends (another app, or no app's page).
    /// A page still loading (nil) is not leaving.
    func after(page: ZoomMarketplacePage?) -> ZoomPurposeState? {
        guard let page else { return self }
        let mine = page.app == purpose.app && page.appID == appID
        if mine { var s = self; s.arrived = true; return s }
        return arrived ? nil : self
    }
}

enum ZoomPurposeRules {
    /// A new purpose for a check line's button; nil without a purpose or without the app's known ID.
    static func start(_ action: ZoomCheckAction, missingScopes: [String], ids: ZoomAppIDs) -> ZoomPurposeState? {
        guard let purpose = ZoomPurpose.from(action, missingScopes: missingScopes), let id = ids.id(for: purpose.app) else { return nil }
        return ZoomPurposeState(purpose: purpose, appID: id)
    }

    private static func appName(_ app: ZoomOwnApp) -> String { app == .sdk ? "Meeting app" : "Hosting app" }

    /// Where the purpose's work is done.
    static func place(_ s: ZoomPurposeState) -> ZoomMarketplacePage {
        switch s.purpose {
        case .addScopes: return .s2s(s.appID, .scopes)
        case .copyKeys(.s2s): return .s2s(s.appID, .credentials)
        case .copyKeys(.sdk): return .general(s.appID, .information)
        case .activate: return .s2s(s.appID, .activation)
        }
    }

    /// Check again, applied: what is left (scopes), or finished. An empty check (it could not run) changes nothing.
    static func checked(_ s: ZoomPurposeState, lines: [ZoomCheckLine]) -> ZoomPurposeState {
        var next = s
        guard !lines.isEmpty else { next.note = "Greenroom could not run the check."; return next }
        switch s.purpose {
        case .addScopes:
            let left = ZoomCheckSummary.missingScopes(lines)
            if left.isEmpty { next.finished = true; next.note = nil }
            else { next.purpose = .addScopes(left); next.note = "Zoom still shows \(left.count) missing. Add \(left.count == 1 ? "it" : "them") and check again." }
        case .copyKeys(let app):
            let line = lines.first { app == .sdk ? $0.id == "sdk" : $0.id == "account" }
            apply(line, to: &next)
        case .activate:
            apply(lines.first { $0.id == "account" }, to: &next)
        }
        return next
    }

    private static func apply(_ line: ZoomCheckLine?, to s: inout ZoomPurposeState) {
        if let line, line.status == .passed { s.finished = true; s.note = nil }
        else { s.note = line.map { "Zoom still says: \($0.detail)" } ?? "Greenroom could not run the check." }
    }

    /// What the bar and the card show for the purpose, at the page the window is on.
    static func step(_ s: ZoomPurposeState, address: ZoomMarketplacePage?) -> SetupStep {
        let place = place(s)
        func make(_ title: String, _ why: String, cta: CallToAction, label: String? = nil, secondary: String? = "Check again",
                  copyable: [String] = []) -> SetupStep {
            SetupStep(number: nil, title: title, app: nil, why: why, place: place, status: s.note, cta: cta,
                      label: label, secondary: secondary, copyable: copyable)
        }
        func go(_ text: String, _ plan: ActionPlan, _ label: String) -> (CallToAction, String?) {
            address == place ? (.doThisStep(plan), label) : (.goTo(place, text), nil)
        }
        if s.finished {
            let title: String
            switch s.purpose {
            case .addScopes: title = "Done. Greenroom has the permissions."
            case .copyKeys: title = "Done. Greenroom has the keys."
            case .activate: title = "Done. The app is on."
            }
            return make(title, "You can close this window.", cta: .checkAgain, label: "Close", secondary: nil)
        }
        switch s.purpose {
        case .addScopes(let names):
            let (cta, label) = go("Open Scopes", ZoomSetupFlow.scopesPlan(missing: names), "Add them for me")
            let title = "Add \(names.count) \(names.count == 1 ? "permission" : "permissions") to the Hosting app"
            return make(title, "Missing: \(names.joined(separator: ", ")). Click Add scopes, search each name, tick it, click Done, then Save.",
                        cta: cta, label: label, copyable: names)
        case .copyKeys(let app):
            let fields: [ZoomKeyField] = app == .s2s ? [.accountID, .clientID, .clientSecret] : [.clientID, .clientSecret]
            let (cta, label) = go(app == .s2s ? "Open App Credentials" : "Open Basic information",
                                  ZoomSetupFlow.keysPlan(app == .s2s ? .hosting : .meeting, fields), "Copy them for me")
            return make("Copy the keys from the \(appName(app))",
                        "Press Copy next to each key. Greenroom picks them up and keeps them safe.", cta: cta, label: label)
        case .activate:
            let (cta, label) = go("Open Activation", ZoomSetupFlow.activatePlan, "Turn it on for me")
            return make("Turn on the Hosting app", "Zoom only answers an app that is switched on. Press Activate.", cta: cta, label: label)
        }
    }
}
