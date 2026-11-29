//
//  PersonalRoomSettingsSheet.swift
//  Greenroom
//
//  Edit pencil on Home's My Meetings row with "Your personal room" chosen
//  (spec docs/specs/personal-room-settings.md). Reads the room's waiting room
//  from Zoom first, saves only that, then reads it back: a 204 does not mean
//  Zoom kept the change. Zoom keeping the old value stays on the sheet in a
//  plain sentence.
//
import SwiftUI

extension ZoomPersonalRoom: Identifiable {
    var id: Int64 { number }
}

struct PersonalRoomSettingsSheet: View {
    let room: ZoomPersonalRoom

    @EnvironmentObject private var coordinator: CoordinatorController
    @Environment(\.dismiss) private var dismiss

    @State private var loading = true
    @State private var loaded = false
    /// What Zoom last said; the switch differs from it when there is something to save.
    @State private var current = false
    @State private var waitingRoom = false
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        PersonalRoomSettingsContent(numberText: room.spacedNumber, loading: loading,
                                    waitingRoom: $waitingRoom, message: message, saving: saving,
                                    loaded: loaded, changed: waitingRoom != current,
                                    onCancel: { dismiss() }, onSave: save)
            .task { await load() }
    }

    private func load() async {
        guard !loaded else { return }
        loading = true
        message = nil
        do {
            let reading = try await coordinator.loadPersonalRoomSettings(number: room.number)
            current = reading.waitingRoom
            waitingRoom = reading.waitingRoom
            loaded = true
        } catch {
            message = error.localizedDescription
        }
        loading = false
    }

    private func save() {
        guard !saving, loaded else { return }
        saving = true
        message = nil
        let asked = waitingRoom
        Task {
            do {
                let result = try await coordinator.setPersonalRoomWaitingRoom(number: room.number, on: asked)
                if let sentence = PersonalRoomSettingsRules.sentence(result.outcome) {
                    current = result.now.waitingRoom
                    waitingRoom = result.now.waitingRoom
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
