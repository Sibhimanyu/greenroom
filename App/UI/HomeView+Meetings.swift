//
//  HomeView+Meetings.swift
//  Greenroom
//
//  The status log and the Meeting picker (new, personal room, scheduled).
//
//  Part of HomeView (split out of HomeView.swift; behaviour unchanged). The state lives in
//  HomeView itself; this file only holds the members, so they are not `private`.
//
import AVFoundation
import SwiftUI

extension HomeView {
    // MARK: Status log

    /// The log, when shown: a fixed 180pt box. Fixed, not flexible, so the
    /// window's growth is exactly the box, and the newest line is in view.
    var statusLog: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if coordinator.statusLines.isEmpty {
                    Text("Nothing yet. Start a session and each step shows up here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(coordinator.statusLines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.callout)
                                .textSelection(.enabled)
                                .id(index)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.statusLogHeight)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8)) // DESIGN.md radius-sm
            .onAppear { scrollToNewestStatus(proxy) }
            .onChange(of: coordinator.statusLines.count) { _, _ in scrollToNewestStatus(proxy) }
        }
    }

    func scrollToNewestStatus(_ proxy: ScrollViewProxy) {
        guard let newest = coordinator.statusLines.indices.last else { return }
        // Next runloop pass: on expand the rows are created in the same layout
        // pass that runs this, and scrollTo cannot target a row not yet there.
        DispatchQueue.main.async { proxy.scrollTo(newest, anchor: .bottom) }
    }

    // MARK: Meeting picker

    /// The entry the meeting number in the field is (the personal room by its PMI).
    var chosenScheduledEntry: ScheduledEntry? {
        ScheduledListRules.chosen(digits: coordinator.meetingNumberDigits, in: coordinator.scheduledEntries)
    }

    var hasS2SCredentials: Bool {
        coordinator.zoomHostingReady
    }

    /// One full-width picker in the field's own look (`ScheduledPickerField`).
    /// The personal room is pinned first, with its note as a grey line under it.
    var scheduledPicker: some View {
        let isNew = mode == .create
        let chosen = isNew ? nil : chosenScheduledEntry
        let entries = coordinator.scheduledEntries
        let stageRows = UpcomingRules.stageRows(crewClient.plans)
        let rows = UpcomingRules.rows(entries: entries, stage: stageRows)
        return Menu {
            // R107: a new meeting is the first choice, not a tab of its own.
            Button {
                coordinator.selectNewMeeting()
            } label: {
                if isNew { Label(Self.newMeetingLabel, systemImage: "checkmark") } else { Text(Self.newMeetingLabel) }
            }
            .help("A fresh meeting under your Zoom account, with you as host.")
            Section("Your meetings") {
            if rows.isEmpty {
                if coordinator.isLoadingScheduled {
                    Text("Loading\u{2026}")
                } else if !hasS2SCredentials {
                    Button("Set up Zoom in Settings \u{2192} Connections \u{2192} Zoom") { coordinator.openZoomSettings() }
                } else {
                    Text("No scheduled meetings yet")
                }
            } else {
                ForEach(rows) { row in
                    switch row {
                    case .meeting(let entry):
                        if entry.canEdit {
                            scheduledMenuItem(entry, chosen: chosen, tag: Self.zoomID(entry).map { UpcomingRules.meetingTag($0, stage: stageRows) } ?? "")
                        } else {
                            scheduledMenuItem(entry, chosen: chosen).help(ZoomPersonalRoom.help)
                            Text(ZoomPersonalRoom.note)
                            if rows.count > 1 { Divider() }
                        }
                    case .stage(let stage):
                        // A scheduled session with no meeting of this Mac's list: listed here, started from its card or its offer.
                        Text(UpcomingRules.label(stage))
                            .help(stage.mode == CrewInviteRules.modeMeeting ? "A meeting session you scheduled. Start it from the Upcoming list." : "A Stage session you scheduled. Start Stage mode to run it.")
                    }
                }
            }
            }
            Divider()
            Button("Refresh") { coordinator.refreshScheduledMeetings(); Task { await crewClient.refreshUpcoming() } }
            // No long note here: a menu never wraps, so one long line made the whole menu that
            // wide (owner, 2026-11-29). The note is the picker's hover help instead.
        } label: {
            ScheduledPickerField(chosen: chosen, placeholder: isNew ? Self.newMeetingLabel : scheduledPlaceholder,
                                 isNew: isNew, height: Self.fieldHeight)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(isLive)
        .opacity(isLive ? 0.6 : 1)
        .help(isNew ? "Start makes a fresh meeting. Pick your personal room or a scheduled meeting here instead." : chosen?.canEdit == false ? ZoomPersonalRoom.help : MeetingMode.scheduledHelp)
        .accessibilityLabel("Meeting")
    }

    func scheduledMenuItem(_ entry: ScheduledEntry, chosen: ScheduledEntry?, tag: String = "") -> some View {
        let words = tag.isEmpty ? ScheduledListRules.label(entry) : "\(ScheduledListRules.label(entry)) \u{2014} \(tag)"
        return Button {
            coordinator.selectScheduledEntry(entry)
        } label: {
            if chosen?.id == entry.id {
                Label(words, systemImage: "checkmark")
            } else {
                Text(words)
            }
        }
    }

    static func zoomID(_ entry: ScheduledEntry) -> String? {
        if case .meeting(let m) = entry { return String(m.id) }
        return nil
    }

    /// "Set up" (one-session S30): the chosen Zoom meeting gets a scheduled session. Its time is the service's next start for it,
    /// else the meeting's own if it is still to come, else now.
    func setUp(_ m: ZoomServerToServerClient.ScheduledMeeting) {
        let now = Date(), id = String(m.id)
        let at = crewClient.zoomStarts[id] ?? m.startTime.flatMap { $0 > now ? $0 : nil } ?? now
        Task { _ = await crewClient.setUp(zoomID: id, title: m.topic, at: at) }
    }

    /// Nothing scheduled yet (loaded, credentials present): say so, and the +
    /// button turns green.
    var noScheduledYet: Bool {
        hasS2SCredentials && coordinator.scheduledMeetings.isEmpty && !coordinator.isLoadingScheduled
    }

    var scheduledPlaceholder: String {
        noScheduledYet && coordinator.personalRoom == nil ? "No scheduled meetings yet" : "Choose a meeting"
    }

    static let newMeetingLabel = "New meeting"

    /// The row: the picker (and a new meeting's name), then Edit and Schedule
    /// as square buttons in the same field look. Both vanish without Zoom credentials.
    var scheduledRow: some View {
        HStack(spacing: 8) {
            if mode == .create {
                // R107: a new meeting has a name for its folder; the picker hugs its words.
                scheduledPicker.fixedSize(horizontal: true, vertical: false)
                nameField
            } else {
                scheduledPicker
            }
            if hasS2SCredentials {
                // The personal room opens its one-setting sheet (waiting room); it is
                // never renamed, rescheduled or deleted here.
                let pencil = PersonalRoomSettingsRules.pencil(chosen: chosenScheduledEntry, isLive: isLive)
                if mode == .join {
                    scheduledSquare("pencil", help: pencil.help, highlight: false, disabled: !pencil.enabled) {
                        switch chosenScheduledEntry {
                        case .personalRoom(let room)?: openPersonalRoom(room)
                        case .meeting(let m)?: openScheduled(.edit(m.id))
                        case nil: break
                        }
                    }
                }
                if mode == .join, case .meeting(let m)? = chosenScheduledEntry, crewClient.canSetUp(zoomID: String(m.id)) {
                    Button(CrewInviteRules.setUpTitle) { setUp(m) }
                        .controlSize(.large).disabled(isLive).help(CrewInviteRules.setUpHelp)
                }
                scheduledSquare("calendar.badge.plus", help: "New scheduled meeting", highlight: noScheduledYet,
                                disabled: isLive) { openScheduled(.new) }
            }
        }
    }

    /// The meeting panels open in a window of their own, centred on Home (meeting-edit-sheets R1.5).
    func openPersonalRoom(_ room: ZoomPersonalRoom) {
        MeetingSheetWindowController.shared.open(title: "Personal room", coordinator: coordinator) {
            PersonalRoomSettingsSheet(room: room)
        }
    }

    func openScheduled(_ mode: NewScheduledMeetingSheet.Mode) {
        let title: String
        if case .new = mode { title = "New scheduled meeting" } else { title = "Edit meeting" }
        MeetingSheetWindowController.shared.open(title: title, coordinator: coordinator) {
            NewScheduledMeetingSheet(mode: mode)
        }
    }

    func scheduledSquare(_ symbol: String, help: String, highlight: Bool, disabled: Bool,
                                 action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(highlight ? Color.white : Color.primary)
                .frame(width: Self.fieldHeight, height: Self.fieldHeight)
                .background { shape.fill(highlight ? AnyShapeStyle(Brand.buttonFill) : AnyShapeStyle(.quinary)) }
                .overlay { shape.strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5) }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .help(help)
        .accessibilityLabel(help)
    }
}
