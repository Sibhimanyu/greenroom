//
//  ProjectorStateRules.swift
//  Greenroom
//
//  What the Projector's state means for the presenter, the room screen and the console, as pure decisions
//  (docs/specs/stage-webrtc.md S27, owner 2026-12-18). Foundation only, so the test target compiles it as it is.
//
//  The principle behind every rule here: Greenroom never stops or restarts a presenter's share because a display or
//  the Projector changed. Only the presenter (or the host's Stop / Remove) ends it, and the recording keeps the screen.
//
import Foundation

enum ProjectorStateRules {

    // MARK: What `caps` says

    /// Why the Projector is not showing: the host turned it off, or its display is gone and it waits for one.
    enum Reason: String, Equatable { case off, noDisplay }

    /// `projector` and `reason` for `caps`: true (no reason) while open; false with `noDisplay` while it waits for its
    /// display; false with no reason (the page reads "off") otherwise.
    static func capsFacts(open: Bool, waitingForDisplay: Bool) -> (projector: Bool, reason: Reason?) {
        if open { return (true, nil) }
        return (false, waitingForDisplay ? .noDisplay : nil)
    }

    // MARK: The audience screen going and coming (E2)

    /// What the Projector window does when the set of displays changed.
    enum DisplayChange: Equatable {
        case nothing
        /// Its display is gone: the window closes (never onto the main screen) and the Projector waits for a display.
        case waitForDisplay
        /// It was waiting and a display is back.
        case reopen(onDisplay: String)
    }

    struct Display: Equatable {
        var uuid: String
        var isMain: Bool
        init(uuid: String, isMain: Bool) { self.uuid = uuid; self.isMain = isMain }
    }

    /// `open`: the window exists. `roomUUID`: the display it was on (also kept while waiting). `waiting`: it is waiting for one.
    static func onDisplaysChanged(open: Bool, waiting: Bool, roomUUID: String, displays: [Display]) -> DisplayChange {
        if open { return displays.contains { $0.uuid == roomUUID } ? .nothing : .waitForDisplay }
        guard waiting, let target = returnTarget(lastUUID: roomUUID, displays: displays) else { return .nothing }
        return .reopen(onDisplay: target)
    }

    /// Where a waiting Projector goes back: the same display when it is identifiable, else the first one that is not the
    /// main screen. Never the main screen (it carries the host's own windows); nil when there is none.
    static func returnTarget(lastUUID: String, displays: [Display]) -> String? {
        if let same = displays.first(where: { $0.uuid == lastUUID && !$0.isMain }) { return same.uuid }
        return displays.first(where: { !$0.isMain })?.uuid
    }

    // MARK: A presenter's picture that stopped coming (E9)

    /// The room screen never holds a frozen picture longer than this.
    static let holdSeconds: TimeInterval = 3
    /// After this long the console and the crew are told.
    static let quietSeconds: TimeInterval = 10

    enum Freshness: Equatable {
        case live
        /// Quiet for under 3 s: the last frame stays.
        case holdLast
        /// Quiet for 3 s or more: a calm "Waiting for the presenter" card.
        case waitingCard
    }

    /// `quietFor`: seconds since the presenter's page said its capture went quiet (nil: it did not).
    static func freshness(quietFor: TimeInterval?) -> Freshness {
        guard let quietFor else { return .live }
        return quietFor >= holdSeconds ? .waitingCard : .holdLast
    }

    static let quietLine = "No new picture from the presenter for 10 s"
    static func quietNote(quietFor: TimeInterval?) -> String? {
        guard let quietFor, quietFor >= quietSeconds else { return nil }
        return quietLine
    }

    // MARK: Words for the console and the crew

    static let offLine = "Audience screen off \u{00B7} presenter still sharing"
    static let noDisplayLine = "Audience screen waiting for its display \u{00B7} presenter still sharing"
    static let stoppedLine = "Presenter stopped sharing"
    static let leftLine = "Presenter left"

    /// The same for the Room screen choice: nothing with the presenter's laptop (it is the room screen), else by `reason`.
    static func projectorLine(reason: Reason?, projector: Bool, open: Bool, presenterSharing: Bool) -> String? {
        guard presenterSharing, !open, projector else { return nil }
        return reason == .noDisplay ? noDisplayLine : offLine
    }

    /// The line while a presenter is sharing and the Projector is not showing (nil while it shows, or nobody shares).
    static func projectorLine(open: Bool, waitingForDisplay: Bool, presenterSharing: Bool) -> String? {
        guard presenterSharing, !open else { return nil }
        return waitingForDisplay ? noDisplayLine : offLine
    }
}
