//
//  MeetingEditContent.swift
//  Greenroom
//
//  What both edit sheets draw (spec docs/specs/meeting-edit-sheets.md): the
//  Personal room sheet and the scheduled-meeting sheet (New and Edit) are one
//  design, grouped sections on a scroll with a pinned footer. Stateless, so the
//  off-screen render (scripts/render/scheduled.sh) can show every state; the
//  coordinator-bound sheets are PersonalRoomSettingsSheet and
//  NewScheduledMeetingSheet.
//
import SwiftUI

struct MeetingEditContent: View {
    let title: String
    /// The meeting number, spaced. nil for a new meeting.
    let numberText: String?
    /// Name, repeat and time: the scheduled meeting's own section.
    let showsSchedule: Bool
    @Binding var request: NewMeetingRequest
    /// The join link and passcode of an existing meeting once loaded.
    let invite: MeetingInvite?
    let loading: Bool
    /// An existing meeting has been read from Zoom (always true for New).
    let loaded: Bool
    let saving: Bool
    /// Something differs from what Zoom has (always true for New).
    let changed: Bool
    /// One plain sentence: a load failure, Zoom keeping a value, a refusal.
    let message: String?
    let primaryTitle: String
    @Binding var revealed: Bool
    var onCopyNumber: () -> Void = {}
    var onCopyLink: () -> Void = {}
    var onCopyPasscode: () -> Void = {}
    /// Draws the "Copied" state (renders only).
    var showCopied = false
    /// The tallest the scrolling part gets before it scrolls (a render passes more to show everything).
    /// The scroll area's tallest; by default as tall as the screen allows.
    var scrollCap: CGFloat = FittingScroll<EmptyView>.screenCap()
    var onDelete: (() -> Void)?
    let onCancel: () -> Void
    let onSave: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var nameFocused: Bool

    static let straightIn = "Come straight in"
    static let waitForMe = "Wait for me to let them in"
    static let durations = [30, 45, 60, 90, 120]
    static let kindNames: [(NewMeetingRequest.Kind, String)] = [(.once, "Once"), (.weekly, "Weekly"), (.noFixedTime, "No fixed time")]

    private var existing: Bool { numberText != nil || onDelete != nil }
    private var usable: Bool { !loading && !saving && (loaded || !existing) }
    private var blocker: String? { MeetingEditRules.blocker(request.options, invite: existing ? invite : nil) }
    private var canSave: Bool {
        usable && changed && blocker == nil && (!showsSchedule || request.isValid)
    }
    private var needsPasscodeRule: Bool {
        MeetingEditRules.waitingRoomRule(request.options, invite: existing ? invite : nil) != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            FittingScroll(maxHeight: scrollCap) { sections.padding(20).disabled(!usable).opacity(loaded || !existing ? 1 : 0.5) }
            Divider()
            footer
        }
        .frame(width: 520)
        .centresSheetOnScreen()
        .onAppear { if showsSchedule && !existing { nameFocused = true } }
    }

    // MARK: Header and footer

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.title3.weight(.semibold))
            if let numberText {
                Text(numberText).font(.callout.monospacedDigit()).foregroundStyle(.secondary).textSelection(.enabled)
                CopyButton("Copy meeting number", iconOnly: true, copied: showCopied, action: onCopyNumber)
            }
            Spacer()
            if loading { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            HStack {
                if let onDelete {
                    Button("Delete meeting\u{2026}", role: .destructive, action: onDelete)
                        .buttonStyle(.bordered)
                        .foregroundStyle(.red)
                        .controlSize(.large)
                        .disabled(saving || loading)
                }
                Spacer()
                SheetFooterButtons(primaryTitle: primaryTitle, saving: saving, canSave: canSave,
                                   onCancel: onCancel, onSave: onSave)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: Sections

    private var sections: some View {
        VStack(alignment: .leading, spacing: 20) {
            if showsSchedule {
                nameSection
                scheduleSection
            }
            if existing, let invite, loaded { inviteSection(invite) }
            joinSection
            videoSection
            passcodeSection
        }
    }

    private var nameSection: some View {
        SheetSection(title: "Meeting") {
            TextField("e.g. Weekly team sync", text: $request.name)
                .textFieldStyle(.greenroom)
                .controlSize(.large)
                .focused($nameFocused)
                .onSubmit { if canSave { onSave() } }
                .padding(12)
        }
    }

    private var scheduleSection: some View {
        SheetSection(title: "When", footer: scheduleFooter) {
            SheetSegmentedRow(title: "Repeats",
                              selection: Binding(get: { request.kind }, set: { v in fold { request.kind = v } }),
                              options: Self.kindNames.map(\.0),
                              name: { kind in Self.kindNames.first { $0.0 == kind }?.1 ?? "" })
            switch request.kind {
            case .once:
                SheetDivider()
                SheetRow(label: "Date") {
                    DatePicker("Date", selection: $request.onceStart, displayedComponents: .date).labelsHidden()
                }
                SheetDivider()
                SheetRow(label: "Time") {
                    DatePicker("Time", selection: $request.onceStart, displayedComponents: .hourAndMinute).labelsHidden()
                }
                SheetDivider()
                durationRow
            case .weekly:
                SheetDivider()
                dayChips
                SheetDivider()
                SheetRow(label: "Time") {
                    Picker("Time", selection: startMinute) {
                        ForEach(Array(stride(from: 0, to: 24 * 60, by: 15)), id: \.self) { Text(Self.clock($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SheetDivider()
                durationRow
            case .noFixedTime:
                EmptyView()
            }
        }
    }

    private var scheduleFooter: String {
        switch request.kind {
        case .once: return "\(Self.zone)."
        case .weekly: return "\(Self.zone). Repeats for 50 weeks."
        case .noFixedTime: return "No set time. Start it whenever you like."
        }
    }

    private static var zone: String { TimeZone.current.localizedName(for: .generic, locale: .current) ?? TimeZone.current.identifier }

    private var durationRow: some View {
        let options = Array(Set(Self.durations + [request.durationMinutes])).sorted()
        return SheetRow(label: "Duration") {
            Picker("Duration", selection: $request.durationMinutes) {
                ForEach(options, id: \.self) { Text("\($0) min").tag($0) }
            }
            .labelsHidden().fixedSize()
        }
    }

    private var dayChips: some View {
        HStack(spacing: 6) {
            ForEach(NewMeetingRequest.weekdays, id: \.zoom) { day in
                let on = request.days.contains(day.zoom)
                Button {
                    if on { request.days.remove(day.zoom) } else { request.days.insert(day.zoom) }
                } label: {
                    Text(day.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(Capsule().fill(on ? AnyShapeStyle(Brand.buttonFill) : AnyShapeStyle(.quaternary)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func inviteSection(_ invite: MeetingInvite) -> some View {
        SheetSection(title: "Invite") {
            SheetRow(label: "Join link") {
                HStack(spacing: 8) {
                    Text(invite.joinURL)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: 250, alignment: .trailing)
                    CopyButton("Copy link", copied: showCopied, action: onCopyLink)
                }
            }
            SheetDivider()
            SheetRow(label: "Passcode") {
                HStack(spacing: 8) {
                    if !invite.passcode.isEmpty {
                        Text(revealed ? invite.passcode : String(repeating: "\u{2022}", count: max(invite.passcode.count, 6)))
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                        // A word, not the eye: the eye means "everyone sees it" (VisibilitySymbols).
                        Button { revealed.toggle() } label: { Text(revealed ? "Hide" : "Show") }
                            .buttonStyle(.bordered).controlSize(.small).foregroundStyle(.primary)
                            .help(revealed ? "Hide passcode" : "Show passcode")
                            .accessibilityLabel(revealed ? "Hide passcode" : "Show passcode")
                        CopyButton("Copy passcode", iconOnly: true, copied: showCopied, action: onCopyPasscode)
                    } else {
                        Text(invite.hasPasscode ? "Set, but Zoom does not show it" : "No passcode")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var joinSection: some View {
        SheetSection(title: "When people join") {
            SheetSegmentedRow(title: "When people join",
                              selection: Binding(get: { request.studentsJoinDirectly ? Self.straightIn : Self.waitForMe },
                                                 set: { v in withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { request.studentsJoinDirectly = (v == Self.straightIn) } }),
                              options: [Self.straightIn, Self.waitForMe], name: { $0 },
                              note: needsPasscodeRule ? MeetingEditRules.waitingRoomRuleText
                                  : request.studentsJoinDirectly
                                  ? "No waiting room. Anyone with the link joins at once."
                                  : "Zoom\u{2019}s waiting room is on. You admit each person from Participants.",
                              noteIsWarning: needsPasscodeRule)
            // Only with "Come straight in": with the waiting room everyone waits for you anyway, so the
            // switch folds away rather than sitting greyed out (owner, 2026-11-29: the two read as overlapping).
            if request.options.canJoinBeforeHost {
                SheetDivider()
                SheetToggleRow(label: "Open the meeting before you start",
                               caption: request.options.effectiveJoinBeforeHost
                                   ? "Early arrivals can join and talk before you arrive."
                                   : "Early arrivals wait until you start.",
                               isOn: Binding(get: { request.options.effectiveJoinBeforeHost },
                                             set: { request.options.joinBeforeHost = $0 }))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            SheetDivider()
            SheetToggleRow(label: "Mute people when they join",
                           isOn: Binding(get: { request.options.muteUponEntry ?? false },
                                         set: { request.options.muteUponEntry = $0 }))
        }
    }

    private var videoSection: some View {
        SheetSection(title: "Video when the meeting starts") {
            SheetToggleRow(label: "Your video on",
                           isOn: Binding(get: { request.options.hostVideo ?? false },
                                         set: { request.options.hostVideo = $0 }))
            SheetDivider()
            SheetToggleRow(label: "Everyone\u{2019}s video on",
                           isOn: Binding(get: { request.options.participantVideo ?? false },
                                         set: { request.options.participantVideo = $0 }))
        }
    }

    private var passcodeSection: some View {
        let problem = MeetingEditRules.passcodeProblem(request.options.passcode)
        return SheetSection(title: "Passcode", footer: problem == nil ? passcodeCaption : nil) {
            VStack(alignment: .leading, spacing: 6) {
                TextField(existing ? "New passcode" : "Passcode (optional)", text: $request.options.passcode)
                    .textFieldStyle(.greenroom)
                    .controlSize(.large)
                    .autocorrectionDisabled()
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(Brand.netText)
                }
            }
            .padding(12)
        }
    }

    private var passcodeCaption: String {
        existing ? "Leave empty to keep the passcode as it is. Up to 10 letters, numbers or @ - _ *."
                 : "Leave empty to use your Zoom account\u{2019}s default. Up to 10 letters, numbers or @ - _ *."
    }

    // MARK: Helpers

    private var startMinute: Binding<Int> {
        Binding(get: { request.hour * 60 + request.minute },
                set: { request.hour = $0 / 60; request.minute = $0 % 60 })
    }

    private static func clock(_ minuteOfDay: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60,
                                         second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func fold(_ change: () -> Void) {
        if reduceMotion { change() } else { withAnimation(.easeInOut(duration: 0.2)) { change() } }
    }
}
