//
//  RoomScreenValues.swift
//  Greenroom Rooms
//
//  What else the open room draws: lines of chat and questions, the problem line, notices, Add people, sheets.
//
import CoreGraphics
import Foundation

struct RoomQuestionLine: Identifiable, Equatable {
    var id: String
    var text: String
    var asker: String
    var votes: Int
    var isOnScreen = false
    /// Who on the team wrote it ("you", "Priya"); nil for the audience's own. Never drawn where others look.
    var addedBy: String? = nil
    /// "Asked by Ravi, 14 votes".
    var byline: String { asker.isEmpty ? askerAndVotes : "Asked by \(askerAndVotes)" }
    /// What a screen may say: no name where there is none, and nothing about votes while there are none.
    var askerAndVotes: String {
        [asker, votes > 0 ? RoomsWords.count(votes, "vote") : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    /// The panel's line, which the team alone reads.
    var teamLine: String {
        guard asker.isEmpty, let addedBy else { return askerAndVotes }
        return ["Added by \(addedBy)", askerAndVotes].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct RoomFeedbackLine: Identifiable, Equatable {
    var id: String
    var text: String
    var byline: String
    /// You wrote it: it is never counted as unseen.
    var mine = false
    /// The service has it, so it can be changed and taken off for everyone.
    var canChange = false
    /// Who wrote it, for their circle: the name, and the `RoomPerson.id`.
    var author = ""
    var authorID: String? = nil
    var face: RoomFace? = nil

    /// "Ana, at 12:40" for a note of a recording, else the time of day.
    static func byline(_ name: String, take: Double?, at: Date) -> String {
        let when = take.map { "at " + RoomsClock.mmss(Int($0)) } ?? at.formatted(date: .omitted, time: .shortened)
        return "\(name), \(when)"
    }
}

/// A picture drawn in the chat on the audience screen: its still, and the words sent with it.
struct RoomChatPicture: Equatable {
    var image: CGImage
    var words = ""
    static func == (a: Self, b: Self) -> Bool { a.image === b.image && a.words == b.words }
}

struct RoomChatLine: Identifiable, Equatable {
    var id: String
    var name: String
    var text: String
    /// A guest's line the host can make a question (step 9).
    var canAsk = false
    var inQuestions = false

    // MARK: Chat (W-storage, step 20 C)
    var at: Date? = nil
    var mine = false
    /// The other person, for a private message.
    var privateWith: String? = nil
    /// The `RoomPerson.id` a private line is with; nil for everyone.
    var partner: String? = nil
    /// In a presenter's conversation, which Moderators and Operators see too.
    var team = false
    /// Known to have gone to everyone, said by where it came from. Unknown counts as private: a panelist-only or
    /// waiting-room message has nobody in `privateWith` either.
    var toEveryone = false
    /// Set only on a line that goes to the audience screen (`RoomChatRules.onScreen`).
    var picture: RoomChatPicture? = nil
    /// The line it answers, "Maya: Can you see them?".
    var quote: String? = nil
    /// And that line, when it is here: a press on the quote goes to it.
    var answersID: String? = nil
    /// The call message this is, the thread it is in when it is an answer, and the one it answers
    /// (`RoomChatReplies`).
    var callID: String? = nil
    var threadID: String? = nil
    var answersCall: String? = nil
    /// Your own as it went into the call.
    var callBody: String? = nil
    var file: RoomChatFile? = nil
    /// Yours, to a Moderator or Operator, that went by the call\u{2019}s private chat (day-29-where-a-line-goes).
    var sentInZoom = false
    /// Greenroom's own line.
    var quiet = false
    /// Who a grey line stands for; a press on it lists them (`RoomRunsOn.note`).
    var toNames: [String] = []
    var canReply = false
    /// The `RoomPerson.id` of whoever wrote it, when the call says; and their picture.
    var senderID: String? = nil
    var face: RoomFace? = nil
}

/// The most urgent thing wrong, shown along the top of the picture. At most one.
struct RoomProblem: Equatable {
    /// People may still hear or see you, or the take is in trouble: said before anything else.
    var isUrgent: Bool {
        [.stillHeard, .stillSeen, .notHeard].contains(kind) || (isAboutTheRecording && !button.isEmpty)
    }
    /// It stopped, didn't start or is running out of disk.
    var isAboutTheRecording: Bool { kind == .recordFailed || kind == .diskNearlyFull }
    enum Kind: String, CaseIterable { case mirrored, offline, phoneDropped, diskNearlyFull, remoteLost, recordFailed
        case micBlocked, micSilent, cameraGone, guestLost, shareRefused, batteryLow
        case stillHeard, stillSeen, notHeard, guestStopped
        case presenterEcho, presenterLost, presenterService }
    var kind: Kind
    var text: String
    /// The one button. "OK" only dismisses (`actions.dismissProblem`); anything else is `actions.fixProblem`.
    var button: String
    var isLoud: Bool { button != "OK" }
    /// A second button that puts the line away.
    var second: String? = nil
    /// Why the button cannot be pressed just now.
    var unavailable: String? = nil
    /// The words a phone may be told: the line as it is, or one with no name of a person, file or folder in it. Nil:
    /// not told at all.
    var away: String? = nil
    /// Where the kind\u{2019}s own symbol would say the wrong thing.
    var symbol: String? = nil
    var isMain = false
}

/// A warning that was closed, or passed, and is still true: the toolbar\u{2019}s mark (`RoomIslandDesk.closedWarning`).
struct RoomClosedWarning: Equatable {
    /// The most important one\u{2019}s own words, and how many there are.
    var words: String
    var count: Int
    static let showAgain = "Show it again"
    var spoken: String { (words.hasSuffix(".") ? String(words.dropLast()) : words) + ". " + Self.showAgain }
}

/// A message where the picture would be.
struct RoomPictureNotice: Equatable {
    enum Kind: String { case opening, cameraBlocked, waitingForShare, gettingCallReady, failed, cameraOff }
    var kind: Kind
    var title: String
    var text: String
    var button: String? = nil
    var second: String? = nil
}

struct RoomSavedTake: Equatable {
    var seconds: Int
    /// Why it cannot be watched or sent, if it cannot.
    var problem: RoomWatchProblem? = nil
    var title = "Saved"
    /// "Monday morning, today 10:16".
    var line: String
    /// The recording's id, for its picture.
    var id = ""
    /// The drawing that stands for it on sample data.
    var still = RoomStill.none
    /// There is an editor to open it in.
    var canEdit = false
    /// It could not be saved: nothing but finding the file is offered.
    var failed = false
}

/// A mic or camera in the bar's menu.
struct RoomDeviceChoice: Identifiable, Equatable {
    var id: String
    var name: String
    var isChosen = false
}

enum RoomTab: String, Equatable, CaseIterable {
    case people, chat, questions, feedback
    var title: String {
        switch self {
        case .people: return "Participants"
        case .chat: return "Chat"
        case .questions: return "Questions"
        case .feedback: return "Feedback"
        }
    }
}

/// The Add people panel's page; nil in the model means it is closed.
enum RoomAddPanel: String, Equatable, CaseIterable {
    case choose, participant, presenter, moderator, operatorRole = "operator"
    var role: RoomRole? { RoomRole(rawValue: rawValue) }
    var title: String { role?.invite ?? "Who do you want to add?" }
}

/// Where the guest page stands.
enum RoomGuestPage: Equatable {
    case needsAccount
    case gettingLink
    case ready(link: String, copied: Bool)
    /// One plain line, with Try again.
    case failed(String)
}

struct RoomAddState: Equatable {
    var panel: RoomAddPanel
    var guest: RoomGuestPage = .gettingLink
    var helper = RoomHelperPage()
    var guestMail = RoomGuestMailPage()
    /// The presenter's code, or why there is none yet; and who was emailed to present.
    var presenter: RoomInvite = .preparing
    var presenterMail = RoomGuestMailPage()
    /// Something wrong while presenters are in: said beside their code.
    var presenterWarning: String? = nil
    /// Why that row cannot be used now, and what to do; the row stays.
    var guestBlocked: String? = nil
    /// Connecting an account needs a Greenroom sign-in first.
    var guestNeedsSignIn = false
    /// This Mac was signed in before: it is asked to sign in again, not for the first time.
    var guestWasSignedIn = false
    /// The connected account stopped working since it was last used.
    var guestAccountRanOut = false
}

/// Where a way in that needs the service stands.
enum RoomInvite: Equatable {
    case signedOut(String)
    case later(String)
    /// What the service said went wrong, with Try again.
    case failed(String)
    case preparing
    case code(code: String, address: String)
}

enum RoomSheet: Equatable {
    case close
    /// The same question with changes not saved: only the room can show what is lost.
    case closeInRoom
    /// The question before ending a call, in its own words and buttons.
    case endCall(title: String, text: String)
    /// The question before stopping (the live room, step 3).
    case stopRecording(title: String, text: String)

    static let stopTitle = "Stop recording?"
    static let stopButton = "Stop and save"
    static let keepRecording = "Keep recording"
    /// The time runs on while the question is up.
    static func stopWords(seconds: Int) -> String {
        "\(RoomsClock.mmss(seconds)) so far. It is saved, and Record starts a new one."
    }

    /// Asked beside the bar while you share, so the room stays folded.
    var asksOnTheBar: Bool {
        switch self {
        case .stopRecording, .close: return true
        default: return false
        }
    }
}

/// A short message over the bottom of the picture. The button is `actions.toastButton`.
struct RoomToast: Equatable {
    var text: String
    var button: String
    /// A second thing to do, pressed with `toastSecondButton`.
    var second: String? = nil
    /// News with nothing to do about it: not worth saying late.
    var passes = false
    /// Said beside the recorded picture (a clip).
    var still = false
}
