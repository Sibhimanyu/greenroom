//
//  RoomAskFirstRules.swift
//  Greenroom Rooms
//
//  What the presses that cannot be undone ask (`plans/rooms/UI-RULES.md`, "Ask first"). Foundation only.
//

import Foundation

extension RoomSessionRules {
    enum CloseChoice: String {
        case end = "End"
        case leave = "Keep it running"
        case stay = "Cancel"
        /// The window goes with no room open, and a room is half set up.
        case discard = "Discard"
    }
}

/// What End, Back and the window ask: the same question everywhere.
struct RoomCloseWords: Equatable {
    var title: String
    var text: String
    var button: String
}

extension RoomSessionRules {
    static let endTitle = "End the room?"

    /// `linkSent`: the link was copied or sent this visit. Else nobody is told of a link they sent.
    static func nobodyElse(linkKept: Bool, linkSent: Bool) -> String {
        let link = linkSent ? "The link you sent" : "This room\u{2019}s link"
        let until = linkSent ? " until you open the room again." : " until you open it again."
        return "Nobody else is here. \(link) stops working" + (linkKept ? until : ".")
    }

    /// `meeting`: see `meetingIsOpen`. `unnamed`: somebody is connected whose name is not known.
    static func closeWords(meeting: Bool, linkKept: Bool, recording: Bool, here: [String],
                           unnamed: Bool = false, waiting: String = "", linkSent: Bool = false) -> RoomCloseWords {
        let people = !here.isEmpty || unnamed
        let ends = meeting || people
        let alone = meeting && !people
        var parts: [String] = []
        if recording { parts.append("The recording is saved first.") }
        if alone { parts.append(nobodyElse(linkKept: linkKept, linkSent: linkSent)) }
        else if people {
            parts.append(here.isEmpty ? "Participants are disconnected."
                         : "\(RoomRecordingRules.names(here)) will be disconnected.")
        }
        if !waiting.isEmpty { parts.append(waiting) }
        if !alone { parts.append("The room keeps its setup for next time.") }
        return RoomCloseWords(title: endTitle, text: parts.joined(separator: " "), button: CloseChoice.end.rawValue)
    }
}

// MARK: Ask first

/// Why the call was not started on the personal meeting.
enum RoomPersonalBlock: Equatable { case inUse, unknown }

/// A press that ends, removes or deletes something one more press cannot bring back asks first, and these are its
/// words (`plans/rooms/UI-RULES.md`). The other button keeps things as they are.
enum RoomAskFirst {
    /// Questions turned off. `lost`: how many waiting ones go with it; with none, nothing is asked.
    static func questionsOff(lost: Int) -> RoomDeleteQuestion? {
        guard lost > 0 else { return nil }
        let words = lost == 1 ? "1 question is waiting. It is cleared." : "\(lost) questions are waiting. They are cleared."
        return RoomDeleteQuestion(title: "Turn questions off?", text: words, button: "Turn off")
    }

    /// Cancel in the layout editor, with something changed.
    static func discardLayout(_ name: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Discard changes?", text: "What you changed in \u{201C}\(name)\u{201D} is lost.",
                           button: "Discard")
    }

    /// Ending the room with changes not saved: added to the close question, or asked alone.
    static let unsavedLost = "Your unsaved changes are lost."
    static let discardOnClose = RoomCloseWords(title: "Discard changes?", text: unsavedLost,
                                               button: RoomSessionRules.CloseChoice.end.rawValue)

    /// Quit with changes not saved and nothing else to lose.
    static let discardOnQuit = RoomPrompt(
        title: discardOnClose.title, text: unsavedLost,
        presses: [RoomPress("Quit", .destructive), RoomPress(RoomPrompt.cancel, .wayOut)])

    /// What quitting stops in the editor. Closing a room or its window stops none of it, so neither asks.
    static func workLost(adding: Bool, making: Bool) -> String? {
        let lost = (adding ? ["The recording you\u{2019}re adding won\u{2019}t be added."] : [])
            + (making ? ["The part you\u{2019}re making won\u{2019}t be saved."] : [])
        return lost.isEmpty ? nil : lost.joined(separator: " ")
    }

    /// Quit with nothing live: one question for the work in the editor and any changes not saved.
    static func quitLosing(work: String?, unsaved: Bool) -> RoomPrompt {
        guard let work else { return discardOnQuit }
        return RoomPrompt(title: "Quit Greenroom?", text: unsaved ? "\(work) \(unsavedLost)" : work,
                          presses: [RoomPress("Quit", .destructive), RoomPress(RoomPrompt.cancel, .wayOut)])
    }

    /// Back out of "Describe it" with something chosen.
    static func leaveBuilder(editing: Bool) -> RoomDeleteQuestion {
        editing ? RoomDeleteQuestion(title: "Discard changes?", text: "What you changed here is lost.", button: "Discard")
            : RoomDeleteQuestion(title: "Discard this room?", text: "What you chose here is lost.", button: "Discard")
    }

    static let deleteFeedback = RoomDeleteQuestion(title: "Delete this feedback?",
                                                   text: "It is taken off for everyone helping.", button: "Delete")

    static let hideQuestion = RoomDeleteQuestion(title: "Hide this question?",
                                                 text: "It leaves the list, and this room cannot bring it back.",
                                                 button: "Hide")

    /// A helper\u{2019}s invite taken back. Nil for one that never went, or whose link has run out.
    static func withdraw(_ row: RoomInvitedRow) -> RoomDeleteQuestion? {
        guard row.menu.contains(.withdraw), row.id != RoomHelperOutgoing.id(row.who),
              RoomGuestMailRules.parts(of: row.id) == nil else { return nil }
        return RoomDeleteQuestion(title: "Withdraw \(row.who)\u{2019}s invite?", text: "The link they were sent stops working.",
                                  button: "Withdraw")
    }

    static func removeWatcher(_ email: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Remove \(email)?",
                           text: "They can no longer watch it. The recording stays on this Mac.",
                           button: "Remove")
    }

    /// `device`: your own phone or other gear, not somebody.
    static func remove(_ name: String, device: Bool) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Remove \(name)?",
                           text: device ? "It has to be paired again to come back."
                                        : "They are out right away. To come back, they have to ask you.",
                           button: "Remove")
    }

    /// The room changes to the personal meeting link, or back: whoever holds the other one will not reach it.
    static func personalLink(on: Bool, waits: Bool, opensStraight: Bool) -> RoomDeleteQuestion {
        let when = waits ? "From the next time the room is opened, people" : "People"
        if on {
            let open = opensStraight ? " Your personal meeting link lets people in without asking." : ""
            return RoomDeleteQuestion(
                title: "Use your personal meeting link?",
                text: "\(when) who have this room\u{2019}s other link will not reach this room. Switching back brings that link back.\(open)",
                button: "Use it", kind: .main)
        }
        return RoomDeleteQuestion(
            title: "Go back to the room\u{2019}s own link?",
            text: "\(when) who have your personal meeting link will not reach this room.",
            button: "Use the room\u{2019}s link", kind: .main)
    }

    static let personalBusy = RoomDeleteQuestion(
        title: "Your personal meeting link is in use",
        text: "This meeting is already running on another device, and was left running. You can send this room\u{2019}s own link for this visit. The call starts once the other meeting ends.",
        button: "Use the room\u{2019}s link", keep: RoomPrompt.notNow, kind: .main)

    static let personalUnknown = RoomDeleteQuestion(
        title: "Your personal meeting link couldn\u{2019}t be checked",
        text: "It could not be read whether this meeting is already running, so nothing was started on it. You can send this room\u{2019}s own link for this visit.",
        button: "Use the room\u{2019}s link", keep: RoomPrompt.notNow, kind: .main)

    static func personalBlocked(_ why: RoomPersonalBlock) -> RoomDeleteQuestion {
        why == .inUse ? personalBusy : personalUnknown
    }

    static let newHelperCode = RoomDeleteQuestion(
        title: "Make a new code?",
        text: "The old code stops working, and anyone waiting with it has to type the new one. Who is in now stays in. Anyone away has to ask again.",
        button: "New code")

    static let signOut = RoomDeleteQuestion(title: RoomSignOut.title, text: RoomSignOut.text,
                                            button: RoomSignOut.button)

    static func turnOffShare(_ name: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Turn off the link?",
                           text: "Nobody you added can watch \(name) any more. The recording stays on this Mac.",
                           button: "Turn off")
    }

    static func turnOffAnyone(_ name: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Turn off the link for anyone?",
                           text: "Its address stops working at once. People you added by email can still watch \(name).",
                           button: "Turn off")
    }

    /// The same link, turned off from a Mac that has no copy of the recording.
    static func turnOffAwayLink(_ name: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Turn off the link for anyone?",
                           text: "Nobody with the link can watch \(name) any more.", button: "Turn off")
    }

    /// "Delete" asks about the recording again.
    static let anyoneNotStopped = RoomDeleteQuestion(
        title: "Nothing was deleted", text: "Its link for anyone could not be turned off. Try again when you are online.",
        button: "Delete")

    static func removePicture(room: String, inUse: Bool) -> RoomDeleteQuestion {
        let kept = "The room stops offering it. Recordings made with it keep it."
        return RoomDeleteQuestion(title: "Remove this picture?",
                           text: inUse ? "It is in use in \(room). \(kept)" : kept,
                           button: "Remove picture")
    }

    static func removeRoomLink(_ address: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Remove \(address)?",
                           text: "It stops working at once, and anyone else can take the name.", button: "Remove link")
    }

    /// Your own room, back as it was at the start. An open one closes first, its recording saved.
    static func startOver(_ name: String, closes: Bool = false, records: Bool = false) -> RoomDeleteQuestion {
        var text = "Its settings go back to how they were at the start. Recordings stay."
        if records { text += " The room closes, and this recording is saved first." }
        else if closes { text += " The room closes." }
        return RoomDeleteQuestion(title: "Start over with \(name)?", text: text, button: "Start over")
    }

    static func deleteRoom(_ name: String, text: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Delete \(name)?", text: text, button: "Delete room")
    }

    /// `shared`: people can watch it, so there are two ways to delete.
    static func deleteRecording(_ text: String, shared: Bool = false) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Delete this recording?", text: text,
                           button: shared ? RoomStillWatched.keepSharingButton : "Delete",
                           stopButton: shared ? RoomStillWatched.stopButton : nil)
    }

    /// `made`: there is a video of it, which goes to the Trash.
    static func deleteClip(at: String, made: Bool) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Delete this clip?",
                           text: "The clip at \(at) " + (made ? "goes to the Trash." : "is not made yet, and will not be.")
                               + " The recording stays.",
                           button: "Delete")
    }

    // MARK: The rest of the questions

    static let newLink = RoomPrompt(
        title: "Make a new link?",
        text: "The link you sent before will stop working. Send the new one to everyone who still needs it.",
        presses: [RoomPress("Make a new link", .destructive), RoomPress(RoomPrompt.cancel, .wayOut)])

    static let startAgain = RoomPrompt(
        title: "Start again from the recording?", text: "Anything the old edits hid or removed will show again.",
        presses: [RoomPress("Start again", .destructive), RoomPress(RoomPrompt.cancel, .wayOut)])

    static let stopAdding = RoomPrompt(
        title: "Stop adding it?", text: "The other recording is not added to this one.",
        presses: [RoomPress("Stop adding", .destructive), RoomPress(RoomPrompt.cancel, .wayOut)])

    static func close(_ words: RoomCloseWords) -> RoomPrompt {
        RoomPrompt(title: words.title, text: words.text,
                   presses: [RoomPress(words.button, .destructive), RoomPress(RoomPrompt.cancel, .wayOut)])
    }

    /// The window\u{2019}s: `choices` in the order it answers them.
    static func closeWindow(title: String, text: String, choices: [RoomSessionRules.CloseChoice]) -> RoomPrompt {
        RoomPrompt(title: title, text: text, presses: choices.map {
            RoomPress($0.rawValue, $0 == .stay ? .wayOut : $0 == .leave ? .other : .destructive)
        })
    }

    static func endCall(title: String, text: String) -> RoomPrompt {
        RoomPrompt(title: title, text: text,
                   presses: [RoomPress("End call", .destructive), RoomPress(RoomPrompt.cancel, .wayOut)])
    }

    static func stop(_ text: String) -> RoomPrompt {
        RoomPrompt(title: RoomSheet.stopTitle, text: text,
                   presses: [RoomPress(RoomSheet.stopButton, .destructive), RoomPress(RoomSheet.keepRecording, .wayOut)])
    }

    // MARK: The app asks by itself: the way out is "Not now"

    static func offer(_ title: String, _ yes: String) -> RoomPrompt {
        RoomPrompt(title: title, presses: [RoomPress(yes, .main), RoomPress(RoomPrompt.notNow, .wayOut)])
    }

    static func door(_ name: String) -> RoomPrompt { offer("\(name) is here", "Let in") }

    /// Someone with the helper code: either role is the yes, so both look the same and neither has Return.
    static func helper(_ name: String, roles: [RoomRole], titles: [String]? = nil) -> RoomPrompt {
        var presses = (titles ?? roles.map(\.word)).map { RoomPress($0, .main) }
        presses.append(RoomPress(RoomPrompt.notNow, .wayOut))
        return RoomPrompt(title: RoomHelperCodeRules.wants(name), presses: presses)
    }

    static var slideShow: RoomPrompt { offer(RoomSlideShowWords.opened, RoomSlideShowWords.show) }
    static func cable(_ name: String) -> RoomPrompt {
        offer(RoomLaptopWords.questionWords(name), RoomLaptopWords.yesWords)
    }
    static func shareAgain(_ line: String) -> RoomPrompt { offer(line, RoomShareAgain.button) }

    /// A display this room knows is back. Nothing is put on it before the press.
    static func displayAgain(_ name: String, _ title: String) -> RoomPrompt {
        RoomPrompt(title: title, text: name, presses: [
            RoomPress(RoomDisplaysRules.showIt, .main), RoomPress(RoomDisplaysRules.somethingElse, .other),
            RoomPress(RoomPrompt.notNow, .wayOut),
        ])
    }

    /// A screen of yours and its layout go. `shown`: the displays that have it, in words.
    static func removeScreen(_ name: String, shown: String?) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Remove \(name)?",
                           text: shown.map { "\($0) It will be asked what it is. Recordings stay as they are." }
                               ?? "Its layout goes with it.", button: RoomDisplaysRules.remove)
    }

    /// The person pressed Forget: the way out is "Cancel".
    static func forgetDisplay(_ name: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Forget \(name)?",
                           text: "Greenroom asks what it should show the next time it is plugged in.",
                           button: RoomDisplaysRules.forget)
    }
}

extension RoomShareCard {
    var prompt: RoomPrompt {
        var presses = main.map { [RoomPress($0.title, .main)] } ?? []
        presses += others.map { RoomPress($0.title, $0 == .notNow ? .wayOut : .other) }
        return RoomPrompt(title: title, text: note ?? "", presses: presses)
    }
}
