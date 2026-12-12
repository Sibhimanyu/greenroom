//
//  JoinRules.swift
//  Greenroom
//
//  Join a meeting from Home (docs/specs/studio-recording.md R17): what the
//  pasted link means for the sheet (the field's state, the one sentence under
//  it, whether Join is on, whether the passcode field shows), what End says
//  and does in a meeting somebody else hosts, which controls only a host or
//  co-host has, and the one sentence for a refusal.
//
//  Pure: Foundation only (and `ZoomMeetingLinkParser`, also Foundation only),
//  so the test target compiles this file as it is.
//
import Foundation

/// The one switch for Join a meeting (R17.7). Off until Zoom's Marketplace approval allows joining meetings on
/// other accounts. The code behind it (`JoinRules`, `JoinMeetingSheet`, `joinMeeting`, `HomeJoinAction`) stays.
enum JoinFeature {
    static let isEnabled = false
    /// Home's "Join a meeting" beside Start.
    static var showsHomeEntry: Bool { isEnabled }
}

enum JoinRules {

    // MARK: The link (R17.2)

    /// What the pasted text is.
    enum Field: Equatable {
        case empty
        /// No meeting number could be read from it.
        case invalid
        /// A number, and the passcode the text carried ("" when it carried none).
        case ready(number: String, passcode: String)
    }

    /// Spec: studio-recording R17.2
    static let invalidLinkSentence = "That doesn\u{2019}t look like a Zoom meeting link."

    static func field(link: String) -> Field {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        guard let parsed = ZoomMeetingLinkParser.parse(text) else { return .invalid }
        return .ready(number: parsed.number, passcode: parsed.password)
    }

    /// The sentence under the field: only for a text that is not a link.
    static func message(link: String) -> String? {
        field(link: link) == .invalid ? invalidLinkSentence : nil
    }

    /// Join is on for a readable link, and never while a join is under way.
    static func canJoin(link: String, busy: Bool) -> Bool {
        guard !busy, case .ready = field(link: link) else { return false }
        return true
    }

    /// The passcode field shows only when the pasted text carries none (R17.1).
    static func showsPasscodeField(link: String) -> Bool {
        if case .ready(_, let passcode) = field(link: link), !passcode.isEmpty { return false }
        return true
    }

    struct Request: Equatable {
        var number: String
        var passcode: String
    }

    /// What Join sends. The link's own passcode wins; the typed one fills in when the link has none.
    static func request(link: String, typedPasscode: String) -> Request? {
        guard case .ready(let number, let fromLink) = field(link: link) else { return nil }
        let typed = typedPasscode.trimmingCharacters(in: .whitespacesAndNewlines)
        return Request(number: number, passcode: fromLink.isEmpty ? typed : fromLink)
    }

    // MARK: End reads Leave and only leaves (R17.4)

    /// The words on End. A meeting joined by link is somebody else's: Leave, even when Zoom
    /// has made the owner host (their own meeting, opened from a link).
    static func endWords(joinedByLink: Bool, hostNow: Bool) -> String {
        leaveEndsMeeting(joinedByLink: joinedByLink, hostNow: hostNow)
            ? LiveExitChoice.endMeetingForAll.title : LiveExitChoice.leaveMeeting.title
    }

    /// Whether leaving asks Zoom to end the meeting for everyone. Never for a join.
    static func leaveEndsMeeting(joinedByLink: Bool, hostNow: Bool) -> Bool {
        !joinedByLink && hostNow
    }

    // MARK: Host-only controls (R16.7, R17.4)

    enum HostOnly: CaseIterable {
        case waitingRoom, muteOthers, lockMeeting
    }

    /// Hidden or disabled unless Zoom says the owner is host or co-host right now.
    /// Joining by link grants nothing.
    static func available(_ control: HostOnly, hostOrCoHost: Bool) -> Bool {
        hostOrCoHost
    }

    // MARK: A refusal (R17.5)

    /// One plain sentence. Zoom's own words (`joinFailureText`) already say it for the
    /// ordinary refusals; error 63 (another account's meeting) gets its own.
    static func refusal(_ zoomWords: String, crossAccount: Bool) -> String {
        crossAccount ? "Zoom would not let this account join a meeting on another Zoom account." : zoomWords
    }
}
