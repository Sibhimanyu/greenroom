//
//  RecordingCards.swift
//  Greenroom Rooms
//
//  The two cards beside the room's picture: this room's recordings, and what Stop just saved.
//

import SwiftUI

/// The panel with a line under its title.
private struct RecordingCard<Content: View>: View {
    let title: String
    var line: String? = nil
    let onClose: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        RoomSidePanel(title: title, onClose: onClose) {
            VStack(alignment: .leading, spacing: 0) {
                if let line {
                    Text(line).font(.rooms(.small)).foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, RoomsSpace.x3)
                }
                content
            }
            .padding(.horizontal, RoomsSpace.x3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct RoomRecordingsCard: View {
    let recordings: [RoomRecording]
    let actions: RoomActions
    /// false while the first read is under way.
    var isRead: Bool = true
    /// Drives with recordings on them that are not connected.
    var away: [String] = []

    var body: some View {
        RecordingCard(title: "Recordings", onClose: actions.closeRecordings) {
            if recordings.isEmpty && !isRead {
                EmptyView()
            } else if recordings.isEmpty {
                note(away.isEmpty ? "Nothing recorded here yet. Press Record and it is listed here."
                     : RoomRecordingRules.awayLine(away))
            } else {
                if !away.isEmpty { note(RoomRecordingRules.awayLine(away)) }
                // Only as tall as its rows, until there are more than fit.
                ViewThatFits(in: .vertical) {
                    rows
                    // Lazy, so a long list asks only for the lengths of the rows on screen.
                    ScrollView { framed(LazyVStack(spacing: 0) { everyRow }) }
                }
            }
        }
    }

    private func note(_ words: String) -> some View {
        Text(words).font(.rooms(.body)).foregroundStyle(Brand.ink2).fixedSize(horizontal: false, vertical: true)
    }

    private var rows: some View { framed(VStack(spacing: 0) { everyRow }) }

    private var everyRow: some View { ForEach(recordings) { row($0) } }

    private func framed(_ list: some View) -> some View {
        list
        .padding(6)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
    }

    private func row(_ recording: RoomRecording) -> some View {
        // A recording given a name of its own leads with it.
        let named = recording.name != recording.roomName
        let title = named ? recording.name : recording.when
        let under = [named ? recording.when : "", recording.length].filter { !$0.isEmpty }.joined(separator: ", ")
        let said = [under, recording.holds].filter { !$0.isEmpty }.joined(separator: ", ")
        // With no video there is nothing to watch: the row shows where it is.
        let folderOnly = !recording.holds.isEmpty && !recording.watchable
        let words = RoomShownRules.recordingProblemWords(recording.problem)
        // A damaged or missing one opens its page, where what helps is. One being saved opens nothing.
        return Button {
            if folderOnly { return actions.showInFinder(recording.id) }
            if recording.problem != .saving && recording.watchable { actions.watch(recording.id) }
        } label: {
            HStack(spacing: RoomsSpace.x3) {
                RoomsIcon("film")
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.rooms(.body, .semibold)).lineLimit(1)
                    if let words {
                        Text(words).font(.rooms(.small))
                            .foregroundStyle(recording.problem == .saving ? Brand.muted : Brand.amber).lineLimit(1)
                    } else if !recording.watchable && !folderOnly {
                        Text(recording.place).font(.rooms(.small)).foregroundStyle(Brand.amber).lineLimit(1)
                    } else {
                        ForEach([under, recording.holds].filter { !$0.isEmpty }, id: \.self) {
                            Text($0).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, recording.holds.isEmpty ? 0 : 6)
            .frame(minHeight: 56)
        }
        .buttonStyle(RoomsHoverStyle(corner: RoomsCorner.control))
        .allowsHitTesting(recording.problem != .saving && (recording.watchable || folderOnly))
        .focusable(recording.watchable || folderOnly)
        .accessibilityLabel(words.map { "\(title), \($0)" }
                            ?? (folderOnly ? "Show in Finder, \(title), \(said)" : recording.watchable ? "Watch \(title), \(said)" : "\(title), \(recording.place)"))
        .onAppear { RoomStills.shared.want(recording.id) }
        .onDisappear { RoomStills.shared.drop(recording.id) }
    }
}

/// After Stop. Record again makes another recording, so there is nothing to decide here.
struct SavedCard: View {
    let saved: RoomSavedTake
    let actions: RoomActions

    var body: some View {
        RecordingCard(title: saved.title, line: saved.line, onClose: actions.dismissSaved) {
            VStack(spacing: RoomsSpace.x2) {
                RoomStillTile(id: saved.id, still: saved.still)
                    .frame(maxWidth: .infinity)
                    // Gives way in a short window, so the buttons and the bar stay whole.
                    .frame(minHeight: 72, maxHeight: 176)
                    .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
                    .padding(.bottom, RoomsSpace.x2)
                let works = saved.failed ? (watch: false, edit: false, send: false, finder: saved.problem != .missing)
                    : RoomShownRules.savedCard(saved.problem, canEdit: saved.canEdit)
                if !saved.failed, let words = RoomShownRules.recordingProblemWords(saved.problem) {
                    Text(words).font(.rooms(.body, .semibold))
                        .foregroundStyle(saved.problem == .saving ? Brand.muted : Brand.amber)
                        .padding(.bottom, RoomsSpace.x1)
                }
                if works.watch {
                    MainButton("Watch", size: .big, fillsWidth: true, spoken: "Watch the recording", action: actions.watchSaved)
                }
                if works.edit {
                    QuietButton("Edit", icon: "pencil", size: .big, fillsWidth: true, spoken: "Edit the recording") {
                        actions.editSaved()
                    }
                }
                if works.send {
                    QuietButton("Send", size: .big, fillsWidth: true, spoken: "Send the recording", action: actions.sendSaved)
                }
                if works.finder {
                    QuietButton("Show in Finder", size: .big, fillsWidth: true) { actions.showInFinder(saved.id) }
                }
            }
        }
    }
}
