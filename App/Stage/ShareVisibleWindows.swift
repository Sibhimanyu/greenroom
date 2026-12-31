//
//  ShareVisibleWindows.swift
//  Greenroom
//
//  "Show on my share": the windows of ours that are let into the picture of a
//  shared display. Greenroom leaves all its own windows out of a display share
//  (StageScreenSource excludes the whole app); each window here is excepted from
//  that exclusion. The rule is ShowOnShare (pure, tested); this is the live list.
//
//  Window numbers, because an SCWindow's windowID is the NSWindow's windowNumber.
//
import AppKit

@MainActor
enum ShareVisibleWindows {
    /// Posted when a window is added or removed, or the kind of share changes.
    static let didChange = Notification.Name("ShareVisibleWindowsDidChange")

    private(set) static var windowNumbers: Set<Int> = []
    /// The kind the eyes describe: what is captured (`ShowOnShare.capturedKind`), not just what was chosen.
    static var kind: ShowOnShare.ShareKind { ShowOnShare.capturedKind(chosen: chosenKind, fellBackToDisplay: captureFellBack) }
    private static var chosenKind: ShowOnShare.ShareKind = .other
    private static var captureFellBack = false

    /// Other apps kept out of everyone's picture (their 📡 is off), set from the
    /// layout by `LayoutShareChoice`; `Visibility.hiddenAppIDs` is the only rule.
    private(set) static var hiddenAppIDs: Set<String> = []

    static func setHiddenApps(_ ids: Set<String>) {
        guard ids != hiddenAppIDs else { return }
        hiddenAppIDs = ids
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// Everything the display filter depends on. The capture compares it once a
    /// second, so a switch flipped mid-meeting, a window that came or went, and an
    /// excluded app that launched or quit all rebuild the filter.
    struct FilterState: Equatable {
        var windowNumbers: Set<Int> = []
        var hiddenAppIDs: Set<String> = []
        /// The running processes of those apps: a relaunch is a new process.
        var hiddenPIDs: Set<pid_t> = []
        /// The hidden apps that have a running process right now (`ExclusionResolution` compares
        /// them with what ScreenCaptureKit lists).
        var runningHiddenIDs: Set<String> = []
        /// Raised by `askAgain`, so a capture builds its filter afresh though nothing else changed.
        var again = 0
    }

    static var filterState: FilterState {
        // Only a whole-display share has an app exclusion (Visibility.hiddenAppIDs says so too).
        let hidden = kind == .display ? hiddenAppIDs : []
        // One lookup per app: its processes give both the pids and whether it runs at all.
        var pids = Set<pid_t>()
        var running = Set<String>()
        for id in hidden {
            let processes = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            guard !processes.isEmpty else { continue }
            running.insert(id)
            pids.formUnion(processes.map(\.processIdentifier))
        }
        return FilterState(windowNumbers: effectiveNumbers, hiddenAppIDs: hidden, hiddenPIDs: pids, runningHiddenIDs: running, again: asked)
    }

    // MARK: What the running captures really let in

    /// One display capture's filter: what it has, and what it is changing to and has not yet confirmed.
    struct CaptureList: Equatable {
        var lets: Set<Int> = []
        var trying: Set<Int> = []
    }

    /// Posted when what any running capture lets in, or may, changes. Apart from `didChange`, which is what was asked.
    static let captureDidChange = Notification.Name("ShareVisibleWindowsCaptureDidChange")

    /// One entry for each display capture that runs or is starting; none, and no window of ours is in a picture.
    private static var captures: [UUID: CaptureList] = [:]
    private static var asked = 0

    /// In the picture, confirmed by ScreenCaptureKit.
    static var captureLets: Set<Int> { captures.values.reduce(into: []) { $0.formUnion($1.lets) } }
    /// In the picture, or possibly: a filter that has it is on its way.
    static var captureMayLet: Set<Int> { captures.values.reduce(into: []) { $0.formUnion($1.lets.union($1.trying)) } }

    /// nil: that capture runs no more.
    static func setCapture(_ capture: UUID, _ list: CaptureList?) {
        guard captures[capture] != list else { return }
        captures[capture] = list
        NotificationCenter.default.post(name: captureDidChange, object: nil)
    }

    static func tryingCapture(_ capture: UUID, _ numbers: Set<Int>) {
        var list = captures[capture] ?? CaptureList()
        list.trying = numbers
        setCapture(capture, list)
    }

    static func askAgain() { asked += 1 }

    static func contains(_ number: Int) -> Bool { windowNumbers.contains(number) }

    static func add(_ number: Int) {
        guard windowNumbers.insert(number).inserted else { return }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func remove(_ number: Int) {
        guard windowNumbers.remove(number) != nil else { return }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func setKind(_ new: ShowOnShare.ShareKind) {
        let before = kind
        chosenKind = new
        if kind != before { NotificationCenter.default.post(name: didChange, object: nil) }
    }

    /// The capture could not find the chosen app or window and took the whole display (`ShareTarget.resolve`'s fallback).
    static func setCaptureFellBack(_ fellBack: Bool) {
        let before = kind
        captureFellBack = fellBack
        if kind != before { NotificationCenter.default.post(name: didChange, object: nil) }
    }

    /// What the capture should except right now: the listed windows that are
    /// really on screen, and nothing at all unless a whole display is shared.
    static var effectiveNumbers: Set<Int> {
        let visible = windowNumbers.filter { NSApp.window(withWindowNumber: $0)?.isVisible ?? false }
        // The rule (Visibility.windowBadge) decides whether the browser is in.
        let always = Set([BrowserWindowController.visibleWindowNumber].compactMap { $0 })
        return ShowOnShare.exceptionIDs(kind: kind, registry: Set(visible), alwaysShared: always) ?? []
    }
}

extension ShowOnShare.ShareKind {
    init(_ kind: ShareTarget.Kind) {
        switch kind {
        case .display: self = .display
        case .app: self = .app
        case .window: self = .window
        case .whiteboard, .presentation, .nothing: self = .other
        }
    }
}

extension Visibility.Target {
    /// The rule's view of what is shared now.
    init(_ target: ShareTarget) {
        switch target.kind {
        case .display: self = .wholeScreen
        case .app, .window: self = .window(bundleID: target.appBundleID.isEmpty ? nil : target.appBundleID)
        case .whiteboard: self = .whiteboard
        case .presentation: self = .presentation
        case .nothing: self = .justMe
        }
    }
}

#if DEBUG
import os

extension ShareVisibleWindows {
    /// DEBUG cross-check: the live windows of the pieces, against the list the
    /// stream really passes to ScreenCaptureKit (`effectiveNumbers`). A disagreement
    /// is logged and trips an assertion: it is the Greenroom Browser bug again.
    /// It asks the rule about the capture's own kind (`Visibility.Target(captureKind:)`),
    /// so it compares like with like, and only runs while a capture is live: with no
    /// meeting there is no list to compare against.
    static func crossCheck(pieces: [LayoutPiece]) {
        guard let c = CoordinatorController.shared, c.stage != nil, c.sceneInUse || c.isRunning else { return }
        let target = Visibility.Target(captureKind: kind)
        var live: [(piece: LayoutPiece, number: Int)] = []
        for p in pieces {
            var number: Int?
            switch p.kind {
            case .chat: number = ChatWindowController.currentWindow.flatMap { $0.isVisible ? $0.windowNumber : nil }
            case .meeting: number = ParticipantGridWindowController.meetingWindow.flatMap { $0.isVisible ? $0.windowNumber : nil }
            case let .app(a): number = AppCatalog.isBuiltInBrowser(a.bundleID) ? BrowserWindowController.visibleWindowNumber : nil
            case .view, .roomScreen, .recordingPanel: number = nil
            }
            if let number { live.append((p, number)) }
        }
        let bad = Visibility.mismatches(windows: live, target: target, exceptionList: effectiveNumbers)
        guard !bad.isEmpty else { return }
        Logger(subsystem: AppIdentity.bundleID, category: "Visibility")
            .error("Preview: Everyone disagrees with the capture's exception list for \(bad.count, privacy: .public) piece(s)")
        assertionFailure("Visibility rule and the capture's exception list disagree")
    }
}
#endif
