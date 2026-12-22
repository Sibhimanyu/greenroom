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
            let name = self.zoomChatClient.meetingRoster().first(where: { $0.id == userID })?.name ?? "Someone"
            let id = UUID().uuidString
            SessionLibrary.shared.zoomReaction(emoji: glyph, from: name)
            // R63.3: kept for the take's Timeline whether or not the overlay is on; the recorder stamps the position.
            if let recorder = self.recorder, recorder.isRecording, recorder.recordsReactions {
                recorder.appendReaction(ReactionLogEntry(id: id, sender: name, glyph: glyph, time: Date(), positionMs: 0))
            }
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
    /// chat overlay, nothing waits for anyone. The program keeps the list whatever the style, so switching the chat
    /// on mid-take shows the last minute.
    func noteOverlayChat(_ message: ChatMessage) {
        guard let text = OverlayRules.admit(content: message.content, isPrivate: message.isPrivateForRecording) else {
            let why = ChatIntakeRules.rejection(content: message.content, isPrivate: message.isPrivateForRecording) ?? "not admitted"
            log("Chat not on the overlay (\(why)): id \(message.id), sender \(message.senderUserID), \(message.content.count) characters.")
            return
        }
        log("Chat on the overlay: id \(message.id), sender \(message.senderUserID), \(text.count) characters.")
        overlayChat.append(OverlayMessage(id: message.id, sender: message.senderName, text: text,
                                          arrival: ProcessInfo.processInfo.systemUptime))
        overlayChat = Array(overlayChat.suffix(OverlayRules.feedHistory))
        pushChatToProgram()
    }

    /// R133: the messages already up when a take starts (a Chat box keeps them) go in its timeline, with their age.
    func logChatAtTakeStart() {
        guard let recorder, recorder.isRecording, recorder.overlaysSeparate else { return }
        let events = OverlayPlaybackRules.takeStartChatEvents(messages: overlayChat, now: ProcessInfo.processInfo.systemUptime,
                                                              shown: &loggedChatShown)
        for e in events {
            recorder.noteOverlayEvent(ProgramLayoutEntry(t: 0, chatShown: e.message.id, sender: e.message.sender,
                                                         text: e.message.text), age: e.age)
        }
    }

    /// A meeting ended or a new one is starting. The overlay's chat, the messages already seen and the program's chat and
    /// reactions all go, so nothing of the old meeting can be drawn on the next recording.
    func resetOverlaysForMeeting() {
        overlayChat = []
        overlaySettings.liveCommentsWithChatBox = false   // R143: this meeting's answer only
        chatForwarded = 0
        loggedChatShown = []
        program?.clearOverlays()
    }

    private func pushChatToProgram() {
        program?.setChat(overlayChat)
        // R63.6: each message that went on the overlay is kept in the take's timeline with its words.
        let events = OverlayPlaybackRules.chatEvents(messages: overlayChat, shown: &loggedChatShown)
        guard let recorder, recorder.isRecording, recorder.overlaysSeparate else { return }
        for m in events { recorder.noteOverlayEvent(ProgramLayoutEntry(t: 0, chatShown: m.id, sender: m.sender, text: m.text)) }
    }

    /// R30.6: what the Studio button and the Bar say while chat or reactions are on the recording.
    var overlayIndicator: OverlayIndicator.Line? {
        // R133: the scene on air counts too: its Chat or Reactions box shows with the switch off.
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
        log("Overlays: chat \(overlaySettings.chatOn ? "on" : "off"), reactions \(overlaySettings.reactionsOn ? "on" : "off").")
    }
}
