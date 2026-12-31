//
//  WaitingRoomSection.swift
//  Greenroom
//
//  The one waiting-room list every People surface draws, and the one model behind its
//  Admit and Admit all buttons (Meeting window, its pop-out, the meeting view windows'
//  People and Hands up). No list keeps admit state of its own.
//  Spec: docs/specs/waiting-room-admit.md (R1, R2, R3).
//
//  The click answers at once: Admitting with a small spinner, the button disabled. Zoom
//  confirms by taking the person off the waiting list (onUserLeftWaitingRoom, or the
//  list itself), and the row animates out. An error, or five quiet seconds, brings the
//  button back with one plain line. The rules are in WaitingAdmitRules.swift.
//
import SwiftUI

@MainActor
final class WaitingAdmitModel: ObservableObject {

    /// The model every surface shares.
    static let shared = WaitingAdmitModel()

    /// What the model asks of Zoom. Left empty until a meeting's controls wire it.
    struct Backend {
        var admitOne: (UInt32) -> Bool = { _ in false }
        var admitAll: () -> Bool = { false }
        var waiting: () -> [WaitingPerson] = { [] }
        var record: (_ action: String, _ ok: Bool, _ sentence: String) -> Void = { _, _, _ in }
    }

    var backend = Backend()
    @Published private(set) var state = WaitingAdmitState()
    private var wake: Task<Void, Never>?

    func admit(_ person: WaitingPerson) {
        guard !state.begin([person], all: false, now: Date()).isEmpty else { return }
        let ok = backend.admitOne(person.id)
        backend.record("admit", ok, "Admitted \(person.name)")
        if !ok { change { $0.refused([person.id], now: Date()) } }
        rearm()
    }

    /// `people`: everyone on the waiting list, not only who a search shows.
    func admitAll(_ people: [WaitingPerson]) {
        let ids = state.begin(people, all: true, now: Date())
        guard !ids.isEmpty else { return }
        let ok = backend.admitAll()
        backend.record("admit_all", ok, "Admitted everyone waiting")
        if !ok { change { $0.refused(ids, now: Date()) } }
        rearm()
    }

    /// Zoom's own word that someone left the waiting room.
    func waitingLeft(_ id: UInt32) { change { $0.confirm(id) } }

    /// A look at who is waiting now: whoever left was admitted, whoever stayed too long failed.
    func sync(present: Set<UInt32>) {
        change { $0.sync(present: present, now: Date()) }
        rearm()
    }

    func reset() {
        wake?.cancel(); wake = nil
        state = WaitingAdmitState()
    }

    private func change(_ body: (inout WaitingAdmitState) -> Void) {
        var next = state
        body(&next)
        if next != state { state = next }
    }

    /// Wakes once at the next deadline (a timeout, or the failure line going) and looks again.
    private func rearm() {
        wake?.cancel(); wake = nil
        guard let deadline = state.nextDeadline else { return }
        wake = Task { [weak self] in
            let wait = max(0.05, deadline.timeIntervalSinceNow + 0.02)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.sync(present: Set(self.backend.waiting().map(\.id)))
        }
    }
}

struct WaitingRoomSection: View {
    @ObservedObject var model: WaitingAdmitModel
    /// What a search shows.
    let shown: [MeetingWaitingRow]
    /// Everyone waiting, for the count and for Admit all.
    let everyone: [MeetingWaitingRow]
    var canDeny = false
    var onDeny: (UInt32) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.panelTextScale) private var scale

    private static let blue = Color(nsColor: NSColor(srgbRed: 0x0E / 255, green: 0x71 / 255, blue: 0xEB / 255, alpha: 1))

    var body: some View {
        let all = model.state.allButton(waiting: everyone.count)
        VStack(alignment: .leading, spacing: 0) {
            header(all)
            if let notice = model.state.notice {
                Text(notice)
                    .panelFont(12).foregroundStyle(Color(nsColor: MeetingTheme.netNS))
                    .padding(.horizontal, 16).padding(.bottom, 6)
                    .transition(.opacity)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            ForEach(shown) { person in
                row(person)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
            Rectangle().fill(MeetingTheme.hairline).frame(height: 1).padding(.top, 6).padding(.horizontal, 12)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: shown.map(\.id))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.state.notice)
    }

    private func header(_ all: AdmitAllButton) -> some View {
        HStack {
            Text("Waiting room (\(everyone.count))")
                .panelFont(12, weight: .semibold).foregroundStyle(MeetingTheme.secondaryText)
            Spacer()
            if all != .hidden {
                let busy: Bool = { if case .admitting = all { return true } else { return false } }()
                Button {
                    model.admitAll(everyone.map { WaitingPerson(id: $0.id, name: $0.name) })
                } label: {
                    HStack(spacing: 5) {
                        if busy { ProgressView().controlSize(.mini).frame(width: 12, height: 12) }
                        Text(WaitingAdmitWords.allTitle(all))
                    }
                    .panelFont(12, weight: .medium).foregroundStyle(.white)
                    .padding(.horizontal, 10).panelFrame(height: 24)
                    .background(MeetingTheme.raised, in: RoundedRectangle(cornerRadius: MeetingTheme.controlRadius))
                    .opacity(busy ? 0.7 : 1)
                }
                .buttonStyle(.meetingControl)
                .disabled(busy)
                .accessibilityLabel(busy ? "Admitting everyone" : "Admit everyone waiting")
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
    }

    /// Past this text size the buttons no longer fit beside the name, so they go under it.
    private static let stacksAbove: CGFloat = 1.2

    @ViewBuilder private func row(_ person: MeetingWaitingRow) -> some View {
        if scale > Self.stacksAbove {
            VStack(alignment: .leading, spacing: 8) {
                who(person)
                HStack(spacing: 10) { buttons(person) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 7)
        } else {
            HStack(spacing: 10) {
                who(person)
                Spacer(minLength: 4)
                buttons(person)
            }
            .padding(.horizontal, 16).panelFrame(height: 46)
        }
    }

    private func who(_ person: MeetingWaitingRow) -> some View {
        HStack(spacing: 10) {
            Avatar(name: person.name)
            Text(person.name).panelFont(13).lineLimit(1)
        }
    }

    @ViewBuilder private func buttons(_ person: MeetingWaitingRow) -> some View {
        let busy = model.state.isAdmitting(person.id)
        if canDeny {
            Button { onDeny(person.id) } label: {
                Text("Deny").panelFont(12, weight: .medium).foregroundStyle(.white)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 12).panelFrame(height: 24)
                    .background(MeetingTheme.raised, in: RoundedRectangle(cornerRadius: MeetingTheme.controlRadius))
            }
            .buttonStyle(.meetingControl).disabled(busy)
            .accessibilityLabel("Deny \(person.name)")
        }
        Button { model.admit(WaitingPerson(id: person.id, name: person.name)) } label: {
            HStack(spacing: 5) {
                if busy { ProgressView().controlSize(.mini).frame(width: 12, height: 12) }
                Text(WaitingAdmitWords.rowTitle(admitting: busy)).lineLimit(1).fixedSize()
            }
            .panelFont(12, weight: .medium).foregroundStyle(.white)
            .padding(.horizontal, 12).panelFrame(height: 24)
            .background(Self.blue.opacity(busy ? 0.6 : 1), in: RoundedRectangle(cornerRadius: MeetingTheme.controlRadius))
        }
        .buttonStyle(.meetingControl).disabled(busy)
        .accessibilityLabel(busy ? "Admitting \(person.name)" : "Admit \(person.name)")
    }
}
