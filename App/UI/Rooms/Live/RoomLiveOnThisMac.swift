//
//  RoomLiveOnThisMac.swift
//  Greenroom Rooms
//
//  The live page with what this Mac has: its ears where it can hear, and Apple’s on-device model reading each
//  clause after the words have, where there is one; and the assistant found here (`RoomAssistantRunning`), whose
//  word at each pause counts over both.
//

import AppKit

extension RoomLiveModel {
    @MainActor static func onThisMac(existing: RoomSetupPage?, facts: RoomChangeFacts) -> RoomLiveModel {
        var hearing: RoomHearingSource?
        var model: RoomCommandModel?
        if #available(macOS 26.0, *) {
            hearing = RoomLiveHearing()
            if RoomLiveAppleModel.isAvailable { model = RoomLiveAppleModel() }
        }
        let draft = existing.map { RoomSpokenDraft(base: $0.room, facts: facts, editing: true) } ?? RoomSpokenDraft(facts: facts)
        let made = RoomLiveModel(draft: draft, hearing: hearing, model: model, assistant: RoomAssistantRunner(local: RoomAssistantLocal()))
        made.openMicSettings = {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else { return }
            NSWorkspace.shared.open(url)
        }
        return made
    }
}
