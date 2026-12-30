//
//  CoordinatorController+Overlays.swift
//  Greenroom
//
//  The coordinator's half of the chat and reactions overlays (docs/specs/studio-recording.md, R21):
//  the saved choices, the qualifying chat messages and Zoom reactions handed to the program with
//  the host time they arrived, and each change noted in the take's layer timeline. The rules are
//  `OverlayRules`; the drawing is `ShotDrawing.applyOverlays`, shared by the program and the previews.
//

import Foundation

extension CoordinatorController {

    /// Made with the program (`makeProgram`): the program starts with the chat so far, and Zoom's reactions flow to it.
    /// The choices themselves are part of the program's one configuration (R62.3).
    func wireOverlays(to program: ProgramCompositor) {
        program.setChat(overlayChat)
        zoomChatClient.roomEvents.onReaction = { [weak self, weak program] userID, glyph in
            // Main actor: RoomEvents is.
            guard let self else { return }
            // Greenroom Rooms: no names anywhere, and the room\u{2019}s own switch says what rises (`RoomReactionsOut`).
            let room = RoomsSurface.isOn && self.roomIsOpen
            let name = room ? "Someone"
                : self.zoomChatClient.meetingRoster().first(where: { $0.id == userID })?.name ?? "Someone"
            let id = UUID().uuidString
            SessionLibrary.shared.zoomReaction(emoji: glyph, from: name)
            // R63.3: kept for the take's Timeline whether or not the overlay is on; the recorder stamps the position.
            // A room\u{2019}s own log has the name and every one of them (`RoomReactionKeeper`).
            if !room, let recorder = self.recorder, recorder.isRecording, recorder.recordsReactions {
                recorder.appendReaction(ReactionLogEntry(id: id, sender: name, glyph: glyph, time: Date(), positionMs: 0))
            }
            guard !room else { return }
            // R63.6, R133: the overlay is drawn later from the take, so a reaction that could be on the overlay (a switch, or
            // a Reactions box) is kept in its timeline; the layout entries say whether it shows.
            if let recorder = self.recorder, recorder.isRecording, recorder.overlaysSeparate,
               program?.appliedConfiguration?.overlays.available == true {
                recorder.noteOverlayEvent(ProgramLayoutEntry(t: 0, sender: name, reaction: id, glyph: glyph))
            }
            program?.noteReaction(OverlayReaction(id: id, sender: name, glyph: glyph,
                                                  arrival: ProcessInfo.processInfo.systemUptime))
        }
    }

    /// A new chat message. Only what was sent to everyone goes on (R21.2); it goes straight onto the recording's
    /// chat overlay, nothing waits for anyone. The program keeps the list whatever the scene, so a Chat box added
    /// mid-take shows what was said.
    func noteOverlayChat(_ message: ChatMessage) {
        noteOverlayChat(id: message.id, sender: message.senderName, content: message.content,
                        isPrivate: message.isPrivateForRecording)
    }

    /// A line from either kind of guest: a call's, or a direct one's.
    func noteOverlayChat(id: String, sender: String, content: String, isPrivate: Bool) {
        guard let admitted = OverlayRules.admitted(content: content, isPrivate: isPrivate) else {
            let why = ChatIntakeRules.rejection(content: content, isPrivate: isPrivate) ?? "not admitted"
            log("Chat not on the overlay (\(why)): id \(id), \(content.count) characters.")
            return
        }
        log("Chat on the overlay: id \(id), \(admitted.text.count) characters.")
        appendToOverlayChat(OverlayMessage(id: id, sender: sender, text: admitted.text,
                                           arrival: ProcessInfo.processInfo.systemUptime, links: admitted.links))
    }

    /// R149.5, R149.6: files sent to everyone. A file goes on as a row; a picture takes its place once the file is here and
    /// read. Called with the whole list on every change of it. Logs ids and sizes only, never a file's name.
    func noteOverlayFiles(_ messages: [ChatMessage]) {
        for message in messages {
            guard let attachment = message.attachment else { continue }
            if !overlayFilesShown.contains(message.id) {
                guard ChatIntakeRules.showsFile(isPrivate: message.isPrivateForRecording, isOutgoing: message.isOutgoing,
                                                finished: attachment.finishedFile != nil || attachment.state == .sent) else { continue }
                overlayFilesShown.insert(message.id)
                log("File on the chat overlay: id \(message.id), sender \(message.senderUserID), \(attachment.sizeBytes) bytes.")
                appendToOverlayChat(OverlayMessage(id: message.id, sender: message.senderName, text: "",
                                                   arrival: ProcessInfo.processInfo.systemUptime,
                                                   file: OverlayRules.fileName(attachment.name)))
            }
            guard attachment.isImage, !message.isPrivateForRecording, let url = attachment.finishedFile,
                  overlayPicturesAsked.insert(message.id).inserted else { continue }
            let id = message.id
            ChatPictures.queue.async { [weak self] in
                let picture = ChatPictures.make(from: url, id: id)
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.showOverlayPicture(picture, on: id) } }
            }
        }
    }

    private func showOverlayPicture(_ picture: OverlayPicture?, on id: String) {
        // Gone when the meeting ended or newer messages pushed it off the list.
        guard let i = overlayChat.firstIndex(where: { $0.id == id }), overlayChat[i].file != nil else { return }
        guard let picture else { log("Chat picture not readable: id \(id)."); return }
        log("Chat picture on the overlay: id \(id), \(Int(picture.pixels.width)) by \(Int(picture.pixels.height)).")
        overlayChat[i].picture = picture
        program?.setChat(overlayChat)
        guard let recorder, recorder.isRecording, recorder.overlaysSeparate, loggedChatShown.contains(id) else { return }
        recorder.noteOverlayEvent(ProgramLayoutEntry(t: 0, picture: picture.name, pictureFor: id), picture: picture)
    }

    private func appendToOverlayChat(_ message: OverlayMessage) {
        overlayChat.append(message)
        overlayChat = Array(overlayChat.suffix(OverlayRules.feedHistory))
        pushChatToProgram()
    }

    /// R133: the messages already up when a take starts (a Chat box keeps them) go in its timeline, with their age.
    func logChatAtTakeStart() {
        guard let recorder, recorder.isRecording, recorder.overlaysSeparate else { return }
        let events = OverlayPlaybackRules.takeStartChatEvents(messages: overlayChat, now: ProcessInfo.processInfo.systemUptime,
                                                              shown: &loggedChatShown)
        for e in events {
            recorder.noteOverlayEvent(.chat(e.message), age: e.age, picture: e.message.picture)
        }
    }

    /// A meeting ended or a new one is starting. The overlay's chat, the messages already seen and the program's chat and
    /// reactions all go, so nothing of the old meeting can be drawn on the next recording.
    func resetOverlaysForMeeting() {
        overlayChat = []
        chatForwarded = 0
        loggedChatShown = []
        overlayFilesShown = []
        overlayPicturesAsked = []
        program?.clearOverlays()
    }

    private func pushChatToProgram() {
        program?.setChat(overlayChat)
        // R63.6: each message that went on the overlay is kept in the take's timeline with its words.
        let events = OverlayPlaybackRules.chatEvents(messages: overlayChat, shown: &loggedChatShown)
        guard let recorder, recorder.isRecording, recorder.overlaysSeparate else { return }
        for m in events { recorder.noteOverlayEvent(.chat(m), picture: m.picture) }
    }

    /// R30.6: what the Studio button and the Bar say while chat or reactions are on the recording.
    var overlayIndicator: OverlayIndicator.Line? {
        // R149.1: chat is on the recording when the scene on air has a Chat box.
        OverlayIndicator.line(settings: RecordModeRules.overlays(overlaySettings, mode: sessionMode)
            .effective(in: directorState.shot.design))
    }

    /// A choice changed (the gear, or an imported settings file): kept, handed to the program, and noted
    /// in the layer timeline with its style (R21.6). Works mid-take with no new file and no gap.
    func overlaySettingsChanged(from old: OverlaySettings) {
        SavedSettings.overlayChatStyle.save(overlaySettings.savedChatStyle, to: defaults)
        SavedSettings.overlayReactions.save(overlaySettings.reactionsChosen, to: defaults)
        applyProgramConfiguration()   // R62.3, R36.3
        // R21.6: only a change of what shows is a timeline event.
        if old.timelineFields != overlaySettings.timelineFields {
            recorder?.noteLayerEvent("overlays", overlaySettings.timelineFields.mapValues { LayerValue.string($0) })
        }
        log("Overlays: reactions \(overlaySettings.reactionsOn ? "on" : "off").")
    }
}
