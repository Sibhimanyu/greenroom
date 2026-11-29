//
//  NewScheduledMeetingSheet.swift
//  Greenroom
//
//  "New scheduled meeting…" and the Edit pencil on Home's My Meetings picker
//  (spec docs/specs/meeting-edit-sheets.md). The look is shared with the
//  Personal room sheet (MeetingEditContent). Create asks Zoom; Edit saves only
//  what changed and reads the meeting back; a refusal or a kept setting stays
//  on the sheet in plain words.
//
import SwiftUI
import AppKit

struct NewScheduledMeetingSheet: View {
    enum Mode: Identifiable {
        case new
        case edit(Int64)
        var id: String {
            switch self {
            case .new: return "new"
            case .edit(let id): return "edit-\(id)"
            }
        }
    }

    let mode: Mode
    init(mode: Mode = .new) { self.mode = mode }
    private var editID: Int64? { if case .edit(let id) = mode { return id } else { return nil } }

    @State private var loading = false
    @State private var loaded = false
    @State private var confirmingDelete = false

    @EnvironmentObject private var coordinator: CoordinatorController
    @Environment(\.closeMeetingWindow) private var dismiss

    @State private var request = NewMeetingRequest(name: "")
    @State private var original = NewMeetingRequest(name: "")
    @State private var invite: MeetingInvite?
    @State private var revealed = false
    @State private var creating = false
    @State private var failure: String?

    var body: some View {
        MeetingEditContent(
            title: editID == nil ? "New scheduled meeting" : "Edit meeting",
            numberText: editID.map { ZoomPersonalRoom.spaced(String($0)) },
            showsSchedule: true, request: $request, invite: invite,
            loading: loading, loaded: loaded || editID == nil, saving: creating,
            changed: editID == nil || request != original,
            message: failure, primaryTitle: editID == nil ? "Create" : "Save", revealed: $revealed,
            onCopyNumber: { copy(editID.map(String.init) ?? "") },
            onCopyLink: { copy(invite?.joinURL ?? "") },
            onCopyPasscode: { copy(invite?.passcode ?? "") },
            onDelete: editID == nil ? nil : { confirmingDelete = true },
            onCancel: { dismiss() }, onSave: save)
        .task { await loadIfEditing() }
        .confirmationDialog("Delete \(request.trimmedName.isEmpty ? "this meeting" : request.trimmedName)?",
                            isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The meeting link will stop working.")
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func loadIfEditing() async {
        guard let id = editID, !loaded else { return }
        loading = true
        failure = nil
        do {
            let load = try await coordinator.loadMeetingForEdit(id: id)
            request = load.request
            original = load.request
            invite = load.invite
            loaded = true
        } catch {
            failure = error.localizedDescription
        }
        loading = false
    }

    private func delete() {
        guard let id = editID else { return }
        creating = true
        failure = nil
        let name = request.trimmedName
        Task {
            do {
                try await coordinator.deleteScheduledMeeting(id: id, name: name)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
            creating = false
        }
    }

    private func save() {
        guard !creating else { return }
        creating = true
        failure = nil
        let spec = request
        let before = original
        Task {
            do {
                if let id = editID {
                    let result = try await coordinator.saveMeetingEdit(id: id, original: before, request: spec,
                                                                       schedule: true, label: spec.trimmedName)
                    if let sentence = result.sentence {
                        request = result.now.request
                        original = result.now.request
                        invite = result.now.invite
                        failure = sentence
                    } else {
                        dismiss()
                    }
                } else {
                    try await coordinator.createScheduledMeeting(spec)
                    dismiss()
                }
            } catch {
                failure = error.localizedDescription
            }
            creating = false
        }
    }
}
