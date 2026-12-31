//
//  RoomCallEndRules.swift
//  Greenroom Rooms
//
//  A room's call and its end (day 29): why it ended, in words and a symbol; the words for starting it again; the
//  warning before a time limit; and who can see your screen. One table each. Foundation only.
//

import Foundation

/// Why the call ended under the room, from what the call software said (`MeetingEnd`).
enum RoomCallEnd: CaseIterable, Equatable {
    case timeLimit, endedElsewhere, anotherMeeting, connectionLost, other

    /// How little of the free time was left for an end that says nothing to have been the limit.
    static let ranOut: TimeInterval = 5

    init(_ end: MeetingEnd?) {
        guard let end else { self = .other; return }
        switch end.reason {                       // EndMeetingReason
        case 6: self = .timeLimit                 // FreeMeetingTimeOut
        case 5: self = .anotherMeeting            // HostStartAnotherMeeting
        case 2: self = .endedElsewhere            // EndByHost, and not by this Mac
        case 1, 3, 4, 8: self = .other
        default:                                  // 0, Undefined or a new one: the SDK has said nothing.
            // ZoomSDKMeetingError: ConnectionError, ReconnectFailed, SessionError.
            if end.reason == 0 && [1, 2, 5].contains(end.error) {
                self = .connectionLost
            } else if let left = end.freeLeft, left <= Self.ranOut {
                self = .timeLimit
            } else {
                // Or Failed with nothing said.
                self = end.reason == 0 && end.failed && [0, 101].contains(end.error) ? .connectionLost : .other
            }
        }
    }

    /// `words` for the notice; `brief` for the second line of Zoom\u{2019}s card.
    private var table: (words: String, brief: String, symbol: String) {
        switch self {
        case .timeLimit: return ("Zoom\u{2019}s free time limit ended the call. The room is still open.",
                                 "Zoom\u{2019}s free time limit ended it.", "clock")
        case .endedElsewhere: return ("The call was ended from another device. The room is still open.",
                                      "It was ended from another device.", "laptopcomputer.and.iphone")
        case .anotherMeeting: return ("Your account started another meeting, so this call ended. The room is still open.",
                                      "Your account started another meeting.", "rectangle.on.rectangle")
        case .connectionLost: return ("The connection to the call was lost. The room is still open.",
                                      "The connection was lost.", "wifi.slash")
        case .other: return ("The call ended. The room is still open.", "The call ended.", "phone.down")
        }
    }
    var words: String { table.words }
    var brief: String { table.brief }
    var symbol: String { table.symbol }
}

/// Starting the same call again. People open the link again themselves, so nothing here says they come back.
enum RoomCallWords {
    static let restart = "Restart call"
    static let restarting = "Restarting the call\u{2026}"
    static let notRestarted = "Couldn\u{2019}t restart the call. The room is still open."
    static let onAgain = "The call is on again. Participants need to open the link again."
    static let copyLink = "Copy link"
    static let copied = "Copied"

    /// Why the call would not start again: what the call software said where it can be put plainly, else `plain`
    /// (`RoomPeopleRules.whyNoGuests`).
    static func whyNotRestarted(_ said: String, plain: String) -> String {
        if said.contains("TooFrequentCall") { return "Wait a moment before starting another call." }
        if said.contains("refused the join") {
            return said.contains("(code 29)") ? "This account isn\u{2019}t allowed to start a call right now."
                : "The call was refused. Wait a moment and try again."
        }
        return plain
    }
}

/// The warning before a time limit, once for each call. It goes only by what the call software says is left.
struct RoomCallWarning: Equatable {
    /// How long before the end it is said.
    static let ahead: TimeInterval = 5 * 60
    /// How long "Sent" stays before the notice goes.
    static let sentStays: TimeInterval = 3
    static let tell = "Tell participants"
    static let sentWord = "Sent"
    static let notSent = "Not sent."
    static let ok = "OK"

    private(set) var isUp = false
    private(set) var left: TimeInterval = 0
    private var warned = false
    private var sentAt: Date?
    private(set) var failed = false
    var isSent: Bool { sentAt != nil }

    /// `endsAt`: nil while the call software has given no limit. A call that is over starts a new count.
    mutating func follow(isCall: Bool, endsAt: Date?, now: Date) {
        guard isCall else { self = RoomCallWarning(); return }
        left = endsAt.map { $0.timeIntervalSince(now) } ?? 0
        if left <= 0 || sentAt.map({ now.timeIntervalSince($0) >= Self.sentStays }) == true { isUp = false; return }
        if !warned && left <= Self.ahead { (warned, isUp) = (true, true) }
    }

    mutating func close() { isUp = false }

    static func time(_ left: TimeInterval) -> String {
        let minutes = Int((left / 60).rounded())
        return minutes >= 2 ? "about \(minutes) minutes" : (left >= 45 ? "about a minute" : "less than a minute")
    }

    static func words(_ left: TimeInterval) -> String { "Zoom\u{2019}s free plan ends this call in \(time(left))." }

    static func message(_ left: TimeInterval, link: String) -> String {
        "Zoom will end this call in \(time(left)). Open the same link to join again: \(link)"
    }

    /// One press, one line to everyone. `send` answers whether it went.
    mutating func tell(link: String?, now: Date, send: (String) -> Bool) {
        guard isUp, sentAt == nil, let link else { return }
        if send(Self.message(left, link: link)) { (sentAt, failed) = (now, false) } else { failed = true }
    }

    /// What the notice says and offers. The press to tell is there only with somebody to tell and a link to give.
    func notice(others: Bool, link: String?, chatOff: Bool, copied: Bool) -> RoomCallEnding? {
        guard isUp else { return nil }
        var made = RoomCallEnding(text: Self.words(left) + (failed ? " \(Self.notSent)" : ""))
        if isSent {
            made.press = .sent
        } else if others && link != nil {
            made.press = chatOff ? .copyLink(copied: copied) : .tell
        }
        return made
    }
}

/// The warning as it is drawn: in the room above the picture, and on the bar while you share.
struct RoomCallEnding: Equatable {
    enum Press: Equatable {
        case tell, sent, copyLink(copied: Bool)
        var title: String {
            switch self {
            case .tell: return RoomCallWarning.tell
            case .sent: return RoomCallWarning.sentWord
            case .copyLink(let copied): return copied ? RoomCallWords.copied : RoomCallWords.copyLink
            }
        }
    }
    var text: String
    var press: Press? = nil
}

/// Who, besides you, can see the screen you share. With nobody, it is only kept for the recording.
struct RoomScreenViewers: Equatable {
    var call = false
    /// The call would not take the share.
    var callRefused = false
    var directGuests = 0
    var presenters = 0
    var audienceScreen = false
    var any: Bool { call && !callRefused || directGuests > 0 || presenters > 0 || audienceScreen }
}

/// The words of the press that ends a share, for what it really does.
enum RoomShareStopWords {
    static let stop = "Stop sharing"
    static let remove = "Remove screen"
    static func tip(recording: Bool) -> String {
        recording ? "Take your screen out of the recording" : "Take your screen out of the picture"
    }
}
