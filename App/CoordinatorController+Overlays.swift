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
        program.setOverlays(overlaySettings)
        zoomChatClient.roomEvents.onReaction = { [weak self, weak program] userID, glyph in
            // Main actor: RoomEvents is.
            guard let self, let program else { return }
            let name = self.zoomChatClient.meetingRoster().first(where: { $0.id == userID })?.name ?? "Someone"
            program.noteReaction(OverlayReaction(id: UUID().uuidString, sender: name, glyph: glyph,
                                                 arrival: ProcessInfo.processInfo.systemUptime))
        }
    }

    /// A new chat message. Only what was sent to everyone goes on (R21.2); the program keeps the
    /// latest few whatever the style, so switching on mid-take shows the chat of the last minute.
    func noteOverlayChat(_ message: ChatMessage) {
        guard let program, let text = OverlayRules.admit(content: message.content, isPrivate: message.privateTo != nil) else { return }
        program.noteChat(OverlayMessage(id: message.id, sender: message.senderName, text: text,
                                        arrival: ProcessInfo.processInfo.systemUptime))
    }

    /// A choice changed (the gear, or an imported settings file): kept, handed to the program, and noted
    /// in the layer timeline with its style (R21.6). Works mid-take with no new file and no gap.
    func overlaySettingsChanged(from old: OverlaySettings) {
        SavedSettings.overlayChatStyle.save(overlaySettings.chatStyle, to: defaults)
        SavedSettings.overlayChatCorner.save(overlaySettings.chatCorner, to: defaults)
        SavedSettings.overlayReactions.save(overlaySettings.reactionsChosen, to: defaults)
        program?.setOverlays(overlaySettings)
        recorder?.noteLayerEvent("overlays", overlaySettings.timelineFields.mapValues { LayerValue.string($0) })
        log("Overlays: chat \(overlaySettings.chatStyle.title.lowercased()), reactions \(overlaySettings.reactionsOn ? "on" : "off").")
    }
}
