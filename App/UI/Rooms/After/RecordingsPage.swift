//
//  RecordingsPage.swift
//  Greenroom Rooms
//
//  Every recording in one list, newest first, from every room. With more than one room, one button narrows it.
//

import SwiftUI

/// The whole Recordings page, its title bar included.
struct RecordingsPage: View {
    let recordings: [RoomRecording]
    let actions: RoomActions

    /// false while the first read is under way: the page says nothing yet.
    var isRead: Bool = true
    /// Drives with recordings on them that are not connected.
    var away: [String] = []

    @State private var chosen: UUID?
    @State private var finding: Bool
    @State private var typed: String
    @FocusState private var typing: Bool

    /// `find`: Find already open with these words.
    init(recordings: [RoomRecording], actions: RoomActions, isRead: Bool = true, find: String? = nil,
         away: [String] = []) {
        self.away = away
        self.recordings = recordings
        self.actions = actions
        self.isRead = isRead
        _finding = State(initialValue: find != nil)
        _typed = State(initialValue: find ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            RoomsHomeBar(page: .recordings, actions: actions)
            HStack(spacing: RoomsSpace.x4) {
                Text("Recordings").roomsHeading(.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if rooms.count > 1 { filter }
                if finding { find } else if RoomShownRules.showsFind(recordings: recordings.count) {
                    QuietButton("Find", icon: RoomsSymbol.find, size: .small) { finding = true }
                }
            }
            .frame(height: 40)
            .padding(.horizontal, RoomsLayout.pageEdge + 14)
            .padding(.top, RoomsSpace.x6)
            .padding(.bottom, RoomsSpace.x3)
            if !away.isEmpty && !recordings.isEmpty {
                Text(RoomRecordingRules.awayLine(away))
                    .font(.rooms(.body)).foregroundStyle(Brand.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, RoomsLayout.pageEdge + 14)
                    .padding(.bottom, RoomsSpace.x3)
            }
            if recordings.isEmpty && !isRead {
                EmptyView()
            } else if recordings.isEmpty {
                nothingYet
            } else if shown.isEmpty {
                Text("Nothing here has that name, room or person.")
                    .font(.rooms(.heading)).foregroundStyle(Brand.ink2)
                    .padding(.top, 140)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(shown) { RecordingRow(recording: $0, actions: actions) }
                    }
                    .padding(.horizontal, RoomsLayout.pageEdge)
                    .padding(.bottom, RoomsSpace.x6)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// As warm as the Rooms page: a photo, the one sentence, and the way to a room.
    private var nothingYet: some View {
        ZStack(alignment: .bottomLeading) {
            // Its left half is quiet, where the words are.
            RoomsArtFill(art: .homeRecording, focus: .trailing)
            LinearGradient(stops: [.init(color: Brand.photoShade.opacity(0.05), location: 0.3),
                                   .init(color: Brand.photoShade.opacity(0.75), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: RoomsSpace.x4) {
                Text(away.isEmpty ? "No recordings yet. What you record in a room is listed here."
                     : RoomRecordingRules.awayLine(away))
                    .roomsHeading(.page).foregroundStyle(Brand.paper)
                    .frame(maxWidth: 520, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Go to your rooms", action: actions.showRooms)
                    .buttonStyle(RoomsPillStyle(filled: false))
                    .roomsOnCard()
            }
            .padding(34)
        }
        .frame(maxWidth: 1376, maxHeight: 460)
        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .padding(.horizontal, RoomsLayout.pageEdge)
        .padding(.top, RoomsSpace.x3)
        .padding(.bottom, RoomsSpace.x6)
    }

    private struct Choice {
        let id: UUID
        let name: String
    }

    /// The rooms that have a recording, in the order of their newest.
    private var rooms: [Choice] {
        var seen: Set<UUID> = []
        return recordings.compactMap { recording in
            guard let id = recording.roomID ?? recording.roomName.map(Self.sampleID), let name = recording.roomName,
                  seen.insert(id).inserted else { return nil }
            return Choice(id: id, name: name)
        }
    }

    /// Sample rows name their room without an id.
    private static func sampleID(_ name: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for (i, byte) in name.utf8.enumerated() { bytes[i % 16] = bytes[i % 16] &* 31 &+ byte }
        return NSUUID(uuidBytes: bytes) as UUID
    }

    /// A room whose last recording went counts as all of them.
    private var picked: Choice? { rooms.first { $0.id == chosen } }

    private var shown: [RoomRecording] {
        let found = finding ? recordings.filter { RoomFindRules.matches($0, typed) } : recordings
        guard let picked else { return found }
        return found.filter { ($0.roomID ?? $0.roomName.map(Self.sampleID)) == picked.id }
    }

    private var find: some View {
        HStack(spacing: RoomsSpace.x1) {
            RoomsField(placeholder: "Name, room or person", text: $typed)
                .focused($typing)
                .frame(width: 260)
                .onAppear { typing = true }
                .onExitCommand(perform: stopFinding)
            RoomsBarIconButton(icon: RoomsSymbol.close, label: "Stop finding", action: stopFinding)
        }
    }

    private func stopFinding() {
        finding = false
        typed = ""
    }

    private var filter: some View {
        RoomsMenuButton(name: "Which room", rows: {
            [RoomsMenuRow(title: "All rooms", isChosen: picked == nil) { chosen = nil }]
                + rooms.map { room in RoomsMenuRow(title: room.name, isChosen: picked?.id == room.id) { chosen = room.id } }
        }) {
            HStack(spacing: RoomsSpace.x2) {
                Text(picked?.name ?? "All rooms").font(.rooms(.small, .semibold)).lineLimit(1)
                RoomsIcon(RoomsSymbol.chevronDown, small: true)
            }
            .padding(.horizontal, 15)
            .frame(height: 36)
            .background(Brand.quiet, in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel("Showing \(picked?.name ?? "all rooms")")
    }
}
