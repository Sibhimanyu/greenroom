//
//  RoomPromptTable.swift
//  Greenroom Rooms
//
//  Every question in one place (`Store/RoomPrompts.swift`). Here rather than in Store/ for the words Live/ keeps.
//

import Foundation

// MARK: - The table

extension RoomPrompt {
    /// Every question the rooms interface words itself, each as its view draws it, with sample names. The test walks
    /// this, and the render draws it. A macOS alert the everyday app words keeps those words.
    static var table: [(id: String, prompt: RoomPrompt)] {
        let maya = "Maya"
        var row = RoomInvitedRow(id: "7", who: "maya@example.com", role: .moderator, status: "")
        row.menu = [.withdraw]
        let close = RoomSessionRules.closeWords(meeting: true, linkKept: true, recording: true, here: [maya])
        let idle = RoomSessionRules.closeWords(meeting: false, linkKept: true, recording: true, here: [])
        let window = RoomSessionRules.closeQuestion(recording: true, here: RoomPeopleHere(guests: [maya]))
        let asks: [(String, RoomDeleteQuestion?)] = [
            ("discard-layout", RoomAskFirst.discardLayout("My layout")),
            ("reset-layouts", RoomLayoutReset.question(RoomSetup(), recordingNow: false)),
            ("leave-making", RoomAskFirst.leaveBuilder(editing: false)),
            ("leave-changes", RoomAskFirst.leaveBuilder(editing: true)),
            ("questions-off", RoomAskFirst.questionsOff(lost: 2)),
            ("hide-question", RoomAskFirst.hideQuestion),
            ("delete-feedback", RoomAskFirst.deleteFeedback),
            ("withdraw", RoomAskFirst.withdraw(row)),
            ("remove-watcher", RoomAskFirst.removeWatcher("maya@example.com")),
            ("remove-person", RoomAskFirst.remove(maya, device: false)),
            ("remove-device", RoomAskFirst.remove("Your phone", device: true)),
            ("link-personal-on", RoomAskFirst.personalLink(on: true, waits: false, opensStraight: true)),
            ("link-personal-off", RoomAskFirst.personalLink(on: false, waits: false, opensStraight: false)),
            ("personal-busy", RoomAskFirst.personalBusy),
            ("personal-unknown", RoomAskFirst.personalUnknown),
            ("new-code", RoomAskFirst.newHelperCode),
            ("sign-out", RoomAskFirst.signOut),
            ("share-off", RoomAskFirst.turnOffShare("Monday talk")),
            ("anyone-off", RoomAskFirst.turnOffAnyone("Monday talk")),
            ("away-link-off", RoomAskFirst.turnOffAwayLink("Monday talk")),
            ("anyone-not-off", RoomAskFirst.anyoneNotStopped),
            ("remove-picture", RoomAskFirst.removePicture(room: "Hall", inUse: true)),
            ("remove-room-link", RoomAskFirst.removeRoomLink("greenroom.onslate.in/book-reading")),
            ("start-over", RoomAskFirst.startOver("Maya\u{2019}s room")),
            ("delete-room", RoomAskFirst.deleteRoom("Hall", text: "Its setup goes. You can bring it back for 30 days.")),
            ("delete-recording", RoomAskFirst.deleteRecording("Monday talk, today, 4:00 PM. It goes to the Trash.")),
            ("delete-shared", RoomAskFirst.deleteRecording(
                "Monday talk, today, 4:00 PM, goes to the Trash. 1 person can still watch the shared copy in your cloud.",
                shared: true)),
            ("not-deleted", RoomStillWatched.notStopped("Try again when you are online.")),
        ]
        var all = asks.compactMap { id, question in question.map { (id: id, prompt: $0.prompt) } }
        all += [
            ("close", RoomAskFirst.close(close)),
            ("close-recording", RoomAskFirst.close(idle)),
            ("close-unsaved", RoomAskFirst.close(RoomAskFirst.discardOnClose)),
            ("quit-unsaved", RoomAskFirst.discardOnQuit),
            ("close-window", RoomAskFirst.closeWindow(title: close.title, text: window.text, choices: window.choices)),
            ("quit", RoomSessionRules.quitQuestion(recording: false, disconnects: [maya], uploading: false)),
            ("quit-recording", RoomSessionRules.quitQuestion(recording: true, disconnects: [maya], uploading: false)),
            ("new-link", RoomAskFirst.newLink),
            ("start-again", RoomAskFirst.startAgain),
            ("stop-adding", RoomAskFirst.stopAdding),
            ("end-call", RoomAskFirst.endCall(title: "End the call?", text: "Everyone on the call leaves.")),
            ("stop", RoomAskFirst.stop(RoomSheet.stopWords(seconds: 724))),
            ("door", RoomAskFirst.door(maya)),
            ("door-helper", RoomAskFirst.helper(maya, roles: [.moderator, .operatorRole])),
            ("slide-show", RoomAskFirst.slideShow),
            ("laptop", RoomAskFirst.laptop(maya)),
            ("cable", RoomAskFirst.cable(maya)),
            ("screen", RoomAskFirst.displayAgain("LG TV", "Show Gallery + chat again?")),
            ("forget-display", RoomAskFirst.forgetDisplay("LG TV").prompt),
            ("remove-screen", RoomAskFirst.removeScreen("Chat screen", shown: "On LG TV.").prompt),
            ("share-again", RoomAskFirst.shareAgain("LG TV is back.")),
            ("share", RoomShareCard(title: RoomShareAsk.question, main: .share, others: [.notNow]).prompt),
            ("share-record", RoomShareCard(title: RoomShareAsk.withRecording, main: .start,
                                           others: [.recordWithout, .notNow]).prompt),
        ]
        return all
    }
}
