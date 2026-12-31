//
//  RecordingRow.swift
//  Greenroom Rooms
//
//  One recording as a row: its picture, name, day and time, where it is, its length, Watch and More.
//

import SwiftUI

/// What More and a right click offer for one recording, on its row and on its Watch page (`asButtons`: there Edit and
/// Send are buttons). `edited`: "Save a copy" saves the edit, as what is watched is.
@MainActor func roomsRecordingRows(_ recording: RoomRecording, actions: RoomActions, asButtons: Bool = false,
                                   edited: (() -> Bool)? = nil, copied: @escaping (String) -> Void = { _ in },
                                   rename: @escaping () -> Void) -> [RoomsMenuRow] {
    let door = RoomsEditorDoor.shared
    let file = URL(fileURLWithPath: recording.id)
    let offers = !recording.holds.isEmpty ? RoomShownRules.heldMenu(canDelete: recording.deleteBlocked == nil, hasReport: recording.hasReport)
        : RoomShownRules.recordingMenu(recording.problem, canEdit: door.page != nil, hasLink: recording.hasLink,
                                       canDelete: recording.deleteBlocked == nil, asButtons: asButtons,
                                       hasReport: recording.hasReport)
    let rows: [RoomsMenuRow] = offers.map { offer in
        switch offer {
        case .edit:
            return RoomsMenuRow(title: "Edit", icon: "pencil") {
                door.editing = recording.id
                actions.watch(recording.id)
            }
        case .send: return RoomsMenuRow(title: "Send", icon: "paperplane") { actions.openSend(recording.id) }
        case .saveCopy:
            if recording.savingCopy {
                return RoomsMenuRow(title: "Stop saving the copy", icon: RoomsSymbol.close) {
                    actions.stopSavingCopy(recording.id)
                }
            }
            return RoomsMenuRow(title: "Save a copy", icon: RoomsSymbol.duplicate) {
                if edited?() ?? door.isEdited(file) { return door.saveCopy(file, recording.name) }
                actions.saveRecordingCopy(recording.id)
            }
        case .copyLink:
            return RoomsMenuRow(title: "Copy link", icon: RoomsSymbol.link) {
                copied(actions.copyRecordingLink(recording.id))
            }
        case .report:
            return RoomsMenuRow(title: RoomReport.menu, icon: RoomsSymbol.notes) { actions.after.openReport(recording.id) }
        case .rename: return RoomsMenuRow(title: "Rename", icon: "textformat", action: rename)
        case .finder:
            return RoomsMenuRow(title: "Show in Finder", icon: "folder") { actions.showInFinder(recording.id) }
        case .delete:
            return RoomsMenuRow(title: "Delete", icon: RoomsSymbol.trash, destructive: true) {
                actions.deleteRecording(recording.id)
            }
        }
    }
    return RoomYouTube.rows(rows, recording, actions: actions)
}

struct RecordingRow: View {
    let recording: RoomRecording
    let actions: RoomActions

    @State private var renaming = false
    /// What "Copy link" just did: said where the place is.
    @State private var copied: String?
    @State private var inside = false

    private var spoken: String { "\(recording.name), \(recording.when)" }

    var body: some View {
        HStack(spacing: RoomsSpace.x5) {
            Button { watch() } label: {
                RoomStillTile(id: recording.id, still: recording.still)
                    .frame(width: 128, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(recording.watchable)
            .focusable(recording.watchable)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if renaming {
                    NewRoomStart(name: recording.name, size: .heading, label: "Recording name") {
                        renaming = false
                        actions.renameRecording(recording.id, $0)
                    }
                    .frame(maxWidth: 320)
                } else {
                    Text(recording.name).font(.rooms(.heading, .semibold)).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(recording.when).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                if let note = recording.note, recording.problem == nil {
                    Text(note).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(2)
                }
                if !recording.holds.isEmpty {
                    Text(recording.holds).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                }
                if recording.clips > 0, recording.problem == nil {
                    Text(RoomsWords.count(recording.clips, "clip")).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { if !renaming { watch() } }
            // While it is saved that is said once, where the buttons come.
            if recording.problem != .saving {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(problemWords ?? (copied ?? recording.place)).font(.rooms(.small))
                        .foregroundStyle(problemWords == nil && !(recording.gone && copied == nil) ? Brand.muted : Brand.amber)
                        .lineLimit(1)
                    RoomYouTubeLine(recording: recording, actions: actions)
                    if recording.offersUploadAgain && recording.problem == nil {
                        RoomsLinkButton(RoomGoneRules.again) { actions.uploadAgain(recording.id) }
                            .accessibilityLabel("\(RoomGoneRules.again), \(spoken)")
                    }
                }
                .padding(.trailing, RoomsSpace.x3)
            }
            if !recording.size.isEmpty {
                Text(recording.size).font(.rooms(.body, .semibold)).lineLimit(1)
                    .frame(width: 80, alignment: .trailing)
            }
            Text(recording.length).font(.rooms(.body, .semibold)).lineLimit(1)
                .frame(width: 68, alignment: .trailing)
            // Hidden ones keep their place, so the columns stay put.
            HStack(spacing: RoomsSpace.x1) {
                QuietButton("Watch", size: .small, spoken: "Watch \(spoken)") { watch() }
                    .shown(recording.problem == nil && recording.watchable)
                // Nothing but watching it for one that is only in the cloud.
                if recording.cloudOnly || rows().isEmpty { Color.clear.frame(width: 36, height: 36) }
                else { more }
            }
            .overlay(alignment: .trailing) {
                if recording.problem == .saving {
                    Text(problemWords ?? "").font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, RoomsSpace.x3)
        .background(inside ? Brand.quiet.opacity(0.6) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onHover { inside = $0 }
        .roomsContextMenu(name: spoken, rows: rows)
    }

    private func say(_ words: String) {
        copied = words
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { copied = nil }
    }

    private var problemWords: String? { RoomShownRules.recordingProblemWords(recording.problem) }

    /// As in the room's card: a damaged or missing one opens its page, where what helps is. One being saved opens nothing.
    private func watch() { if recording.problem != .saving && recording.watchable { actions.watch(recording.id) } }

    private var more: some View {
                RoomsMenuButton(name: "More for \(spoken)",
                                rows: rows) {
                    RoomsIcon(RoomsSymbol.more).frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .accessibilityLabel("More for \(spoken)")
    }

    private func rows() -> [RoomsMenuRow] {
        if recording.cloudOnly {
            return !recording.watchable ? [] : [RoomsMenuRow(title: "Watch", icon: RoomsSymbol.play) { actions.watch(recording.id) }]
        }
        return roomsRecordingRows(recording, actions: actions, copied: say) { renaming = true }
    }
}
