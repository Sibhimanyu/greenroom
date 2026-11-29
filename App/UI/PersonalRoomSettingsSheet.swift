//
//  PersonalRoomSettingsSheet.swift
//  Greenroom
//
//  Edit pencil on Home's My Meetings row with "Your personal room" chosen
//  (specs docs/specs/personal-room-settings.md and meeting-edit-sheets.md).
//  Reads the room from Zoom first, saves only what changed, then reads it
//  back: a 204 does not mean Zoom kept the change. Zoom keeping an old value
//  stays on the sheet in a plain sentence naming the setting. The look is
//  shared with the scheduled-meeting sheet (MeetingEditContent).
//
import SwiftUI
import AppKit

extension ZoomPersonalRoom: Identifiable {
    var id: Int64 { number }
}

struct PersonalRoomSettingsSheet: View {
    let room: ZoomPersonalRoom

    @EnvironmentObject private var coordinator: CoordinatorController
    @Environment(\.closeMeetingWindow) private var dismiss

    @State private var loading = true
    @State private var loaded = false
    /// What Zoom last said; the form differs from it when there is something to save.
    @State private var original = NewMeetingRequest(name: "")
    @State private var request = NewMeetingRequest(name: "")
    @State private var invite: MeetingInvite?
    @State private var revealed = false
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        MeetingEditContent(title: "Personal room", numberText: room.spacedNumber, showsSchedule: false,
                           request: $request, invite: invite, loading: loading, loaded: loaded, saving: saving,
                           changed: !request.options.changed(from: original.options).isEmpty,
                           message: message, primaryTitle: "Save", revealed: $revealed,
                           onCopyNumber: { copy(room.meetingNumber) },
                           onCopyLink: { copy(invite?.joinURL ?? room.joinURL) },
                           onCopyPasscode: { copy(invite?.passcode ?? "") },
                           onCancel: { dismiss() }, onSave: save)
            .task { await load() }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func load() async {
        guard !loaded else { return }
        loading = true
        message = nil
        do {
            apply(try await coordinator.loadMeetingForEdit(id: room.number))
            loaded = true
        } catch {
            message = error.localizedDescription
        }
        loading = false
    }

    private func apply(_ load: MeetingEditLoad) {
        original = load.request
        request = load.request
        invite = load.invite
    }

    private func save() {
        guard !saving, loaded else { return }
        saving = true
        message = nil
        let asked = request
        let before = original
        Task {
            do {
                let result = try await coordinator.saveMeetingEdit(id: room.number, original: before, request: asked,
                                                                   schedule: false, label: "your personal room")
                if let sentence = result.sentence {
                    apply(result.now)
                    message = sentence
                } else {
                    dismiss()
                }
            } catch {
                message = error.localizedDescription
            }
            saving = false
        }
    }
}
