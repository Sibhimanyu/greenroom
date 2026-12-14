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

    /// Made with the program (`makeProgram`): the program starts with the saved choices, and Zoom's
    /// reactions flow to it.
    func wireOverlays(to program: ProgramCompositor) {
        program.setOverlays(RecordModeRules.overlays(overlaySettings, recordMode: phase.isRecordMode))   // R36.3
        program.setChat(chatModeration.overlayMessages())
        zoomChatClient.roomEvents.onReaction = { [weak self, weak program] userID, glyph in
            // Main actor: RoomEvents is.
            guard let self else { return }
            let name = self.zoomChatClient.meetingRoster().first(where: { $0.id == userID })?.name ?? "Someone"
            let id = UUID().uuidString
            // R63.3: kept for the take's Timeline whether or not the overlay is on; the recorder stamps the position.
            if let recorder = self.recorder, recorder.isRecording, recorder.recordsReactions {
                recorder.appendReaction(ReactionLogEntry(id: id, sender: name, glyph: glyph, time: Date(), positionMs: 0))
            }
            program?.noteReaction(OverlayReaction(id: id, sender: name, glyph: glyph,
                                                  arrival: ProcessInfo.processInfo.systemUptime))
        }
    }

    /// A new chat message. Only what was sent to everyone goes on (R21.2); moderation (R22) then decides
    /// whether it waits for Show, is held by the word filter or shows at once. The program keeps whatever
    /// the moderation lets through, whatever the style, so switching the chat on mid-take shows the last minute.
    func noteOverlayChat(_ message: ChatMessage) {
        guard let text = OverlayRules.admit(content: message.content, isPrivate: message.privateTo != nil) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        chatModeration.receive(OverlayMessage(id: message.id, sender: message.senderName, text: text, arrival: now),
                               settings: overlaySettings, now: now)
        pushChatToProgram()
    }

    /// R22.7: a meeting ended or a new one is starting. The moderation list (waiting, shown, hidden, held),
    /// the messages already seen and the program's chat and reactions all go, so nothing of the old meeting
    /// can be drawn on, or listed for, the next recording.
    func resetOverlaysForMeeting() {
        chatModeration.clear()
        chatSeen = []
        program?.clearOverlays()
    }

    private func pushChatToProgram() {
        program?.setChat(chatModeration.overlayMessages())
    }

    /// R30.6: what the Studio button and the Bar say while chat or reactions are on the recording.
    var overlayIndicator: OverlayIndicator.Line? {
        OverlayIndicator.line(settings: overlaySettings,
                              waiting: chatModeration.counts(now: ProcessInfo.processInfo.systemUptime).waiting)
    }

    /// The Studio panel's Chat strip: what waits, what is on the recording, what the filter holds.
    func chatStrip() -> ChatStrip {
        chatModeration.strip(now: ProcessInfo.processInfo.systemUptime)
    }

    /// R22.2: Show, Skip, Show all, R22.3: Hide, R22.4: Show anyway. Each Show and Hide is noted in the
    /// layer timeline with its message id (R22.5) so an edit can redo it.
    func chatShow(_ id: String) {
        let now = ProcessInfo.processInfo.systemUptime
        if chatModeration.show(id, now: now) { noteChatDecision("show", [id]) }
        pushChatToProgram()
    }

    func chatSkip(_ id: String) {
        chatModeration.skip(id, now: ProcessInfo.processInfo.systemUptime)
    }

    func chatShowAll() {
        let ids = chatModeration.showAll(now: ProcessInfo.processInfo.systemUptime)
        noteChatDecision("show", ids)
        pushChatToProgram()
    }

    func chatHide(_ id: String) {
        if chatModeration.hide(id, now: ProcessInfo.processInfo.systemUptime) { noteChatDecision("hide", [id]) }
        pushChatToProgram()
    }

    func chatShowAnyway(_ id: String) {
        if chatModeration.showHeld(id, now: ProcessInfo.processInfo.systemUptime) { noteChatDecision("show", [id], viaFilter: true) }
        pushChatToProgram()
    }

    /// Return and Delete in the panel act on the newest waiting message (R22.2).
    func chatKey(_ key: ChatModerationRules.Key) {
        guard let top = chatModeration.topWaiting(now: ProcessInfo.processInfo.systemUptime) else { return }
        switch key {
        case .show: chatShow(top.id)
        case .skip: chatSkip(top.id)
        }
    }

    private func noteChatDecision(_ action: String, _ ids: [String], viaFilter: Bool = false) {
        for id in ids {
            var fields: [String: LayerValue] = ["action": .string(action), "id": .string(id)]
            if viaFilter { fields["filter"] = .string("shown anyway") }
            recorder?.noteLayerEvent("chatModeration", fields)
        }
    }

    /// A choice changed (the gear, or an imported settings file): kept, handed to the program, and noted
    /// in the layer timeline with its style (R21.6). Works mid-take with no new file and no gap.
    func overlaySettingsChanged(from old: OverlaySettings) {
        SavedSettings.overlayChatStyle.save(overlaySettings.savedChatStyle, to: defaults)
        SavedSettings.overlayReactions.save(overlaySettings.reactionsChosen, to: defaults)
        SavedSettings.overlayApproveFirst.save(overlaySettings.approveFirst, to: defaults)
        SavedSettings.overlayFilterOn.save(overlaySettings.filterOn, to: defaults)
        SavedSettings.overlayFilterWords.save(overlaySettings.ownerWords, to: defaults)
        program?.setOverlays(RecordModeRules.overlays(overlaySettings, recordMode: phase.isRecordMode))
        // R21.6: only a change of what shows is a timeline event; the moderation switches are not.
        if old.timelineFields != overlaySettings.timelineFields {
            recorder?.noteLayerEvent("overlays", overlaySettings.timelineFields.mapValues { LayerValue.string($0) })
        }
        log("Overlays: chat \(overlaySettings.chatOn ? "on" : "off"), reactions \(overlaySettings.reactionsOn ? "on" : "off").")
    }
}
