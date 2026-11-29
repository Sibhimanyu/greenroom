//
//  PersonalRoomSettingsContent.swift
//  Greenroom
//
//  What the "Personal room" sheet draws (spec docs/specs/personal-room-settings.md):
//  one choice, whether people join on their own or wait in Zoom's waiting room,
//  in the scheduled-meeting sheet's words and control. Stateless, so the
//  off-screen render (scripts/render/scheduled.sh) can show every state; the
//  coordinator-bound sheet is PersonalRoomSettingsSheet.
//
import SwiftUI

struct PersonalRoomSettingsContent: View {
    let numberText: String
    let loading: Bool
    @Binding var waitingRoom: Bool
    /// The one plain sentence under the choice: a load failure, Zoom keeping the value, a refusal.
    let message: String?
    let saving: Bool
    /// The choice and Save are off until Zoom's current value has been read.
    let loaded: Bool
    let changed: Bool
    let onCancel: () -> Void
    let onSave: () -> Void

    static let straightIn = "Come straight in"
    static let waitForMe = "Wait for me to let them in"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Personal room").font(.title3.weight(.semibold))
                Text(numberText).font(.callout).foregroundStyle(.secondary)
            }
            if loading {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Loading\u{2026}").foregroundStyle(.secondary) }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("When people join").font(.callout).foregroundStyle(.secondary)
                GreenroomSegmented("When people join",
                                   selection: Binding(get: { waitingRoom ? Self.waitForMe : Self.straightIn },
                                                      set: { waitingRoom = ($0 == Self.waitForMe) }),
                                   options: [Self.straightIn, Self.waitForMe]) { Text($0) }
                Text(waitingRoom
                     ? "Zoom\u{2019}s waiting room is on. You admit each person from Participants."
                     : "No waiting room. Anyone with the link joins at once.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!loaded || saving)
            .opacity(loaded ? 1 : 0.5)
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            HStack {
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction).disabled(saving)
                Button("Save", action: onSave)
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving || !loaded || !changed)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
