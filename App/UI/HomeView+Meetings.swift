//
//  HomeView+Meetings.swift
//  Greenroom
//
//  The status log and the My Meetings picker.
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

    // MARK: My Meetings picker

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
        let chosen = chosenScheduledEntry
        let entries = coordinator.scheduledEntries
        return Menu {
            if entries.isEmpty {
                if coordinator.isLoadingScheduled {
                    Text("Loading\u{2026}")
                } else if !hasS2SCredentials {
                    Button("Set up Zoom in Settings \u{2192} Zoom") { coordinator.openZoomSettings() }
                } else {
                    Text("No scheduled meetings yet")
                }
            } else {
                ForEach(entries) { entry in
                    if entry.canEdit {
                        scheduledMenuItem(entry, chosen: chosen)
                    } else {
                        scheduledMenuItem(entry, chosen: chosen).help(ZoomPersonalRoom.help)
                        Text(ZoomPersonalRoom.note)
                        if entries.count > 1 { Divider() }
                    }
                }
            }
            Divider()
            Button("Refresh") { coordinator.refreshScheduledMeetings() }
            // No long note here: a menu never wraps, so one long line made the whole menu that
            // wide (owner, 2026-11-29). The note is the picker's hover help instead.
        } label: {
            ScheduledPickerField(chosen: chosen, placeholder: scheduledPlaceholder, height: Self.fieldHeight)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(isLive)
        .opacity(isLive ? 0.6 : 1)
        .help(chosen?.canEdit == false ? ZoomPersonalRoom.help : MeetingMode.scheduledHelp)
        .accessibilityLabel("Meeting")
    }

    func scheduledMenuItem(_ entry: ScheduledEntry, chosen: ScheduledEntry?) -> some View {
        Button {
            coordinator.selectScheduledEntry(entry)
        } label: {
            if chosen?.id == entry.id {
                Label(ScheduledListRules.label(entry), systemImage: "checkmark")
            } else {
                Text(ScheduledListRules.label(entry))
            }
        }
    }

    /// Nothing scheduled yet (loaded, credentials present): say so, and the +
    /// button turns green.
    var noScheduledYet: Bool {
        hasS2SCredentials && coordinator.scheduledMeetings.isEmpty && !coordinator.isLoadingScheduled
    }

    var scheduledPlaceholder: String {
        noScheduledYet && coordinator.personalRoom == nil ? "No scheduled meetings yet" : "Choose a meeting"
    }

    /// The row: the picker, then Edit and New as square buttons in the same
    /// field look. Both vanish without Zoom credentials.
    var scheduledRow: some View {
        HStack(spacing: 8) {
            scheduledPicker
            if hasS2SCredentials {
                // The personal room opens its one-setting sheet (waiting room); it is
                // never renamed, rescheduled or deleted here.
                let pencil = PersonalRoomSettingsRules.pencil(chosen: chosenScheduledEntry, isLive: isLive)
                scheduledSquare("pencil", help: pencil.help, highlight: false, disabled: !pencil.enabled) {
                    switch chosenScheduledEntry {
                    case .personalRoom(let room)?: openPersonalRoom(room)
                    case .meeting(let m)?: openScheduled(.edit(m.id))
                    case nil: break
                    }
                }
                scheduledSquare("plus", help: "New scheduled meeting", highlight: noScheduledYet,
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
