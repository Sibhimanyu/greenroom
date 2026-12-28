//
//  HelperSetupView.swift
//
//  What is inside the set-up window: the three steps across the top (1 Allow, 2 Pair, 3 Ready) and the step's content.
//  It only draws a `SetupSnapshot` and calls `SetupActions`, so `--render-cards` can draw every state off-screen
//  (HelperSetupRender). The look is the Lab app's (Lab/App/Style, `HelperKit`): white and sand, Mona Sans, deep green
//  pills, amber only for something that went wrong. Light only.
//
import SwiftUI

struct SetupSnapshot: Equatable {
    var permissions = HelperPermissions()
    var waiting: SetupPermission?
    var walking = false
    var skippedOptional = false
    var restarting = false
    var paired: Bool?
    var deviceName = ""
    /// The code on this Mac while the control room is pairing.
    var pairing: PairingCard?

    var step: SetupStep { SetupRules.step(permissions, paired: paired, skippedOptional: skippedOptional) }
}

struct SetupActions {
    var allow: (SetupPermission) -> Void = { _ in }
    var allowAll: () -> Void = {}
    var skip: () -> Void = {}
    var restart: () -> Void = {}
    var rename: (String) -> Void = { _ in }
}

struct HelperSetupView: View {
    static let width: CGFloat = 560

    var snapshot: SetupSnapshot
    var actions = SetupActions()
    var clock: CardClock = .live
    /// The off-screen render's: the name field open, as after "Edit".
    var startsEditing = false
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            steps.padding(.top, 4)
            Group {
                switch snapshot.step {
                case .allow: allow
                case .pair: pair
                case .ready: ready
                }
            }
            .padding(.horizontal, 28).padding(.top, 18).padding(.bottom, 20)
        }
        .frame(width: Self.width)
        .background(LabColor.surface)
        .labBase()
    }

    // MARK: Steps

    /// The three steps as the Lab app's switcher: a sand track, the current one deep green.
    private var steps: some View {
        HStack(spacing: 14) {
            LabBrandMark(height: 28)
            switcher
        }
    }

    private var switcher: some View {
        HStack(spacing: 4) {
            ForEach(SetupStep.allCases, id: \.self) { step in
                let done = step.rawValue < snapshot.step.rawValue || (step == .ready && snapshot.step == .ready)
                let current = step == snapshot.step && !done
                HStack(spacing: 7) {
                    if done {
                        HelperCheck(size: 18)
                    } else {
                        Text("\(step.rawValue)").font(.lab(.caption, .bold)).foregroundStyle(current ? LabColor.onAct : LabColor.muted)
                    }
                    Text(step.title).font(.lab(.small, .semibold))
                        .foregroundStyle(current ? LabColor.onAct : done ? LabColor.ink : LabColor.muted)
                }
                .padding(.horizontal, 18)
                .frame(height: 32)
                .background(current ? LabColor.act : .clear, in: Capsule())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(step.rawValue), \(step.title)\(done ? ", done" : current ? ", now" : "")")
            }
        }
        .padding(4)
        .background(LabColor.quiet, in: Capsule())
    }

    private func header(_ title: String, _ words: String) -> some View {
        VStack(spacing: 8) {
            Text(title).labHeading(.sheet).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(words).foregroundStyle(LabColor.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 1 Allow

    private var allow: some View {
        VStack(spacing: 14) {
            header(SetupRules.allowTitle, SetupRules.allowWhy)
            VStack(spacing: 6) {
                ForEach(SetupPermission.allCases, id: \.self) { row($0) }
            }
            allowFooter
        }
    }

    private func row(_ permission: SetupPermission) -> some View {
        let state = SetupRules.rowState(permission, snapshot.permissions, waiting: snapshot.waiting)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: permission.symbol).labIcon(17).foregroundStyle(LabColor.act).frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 8) {
                        Text(permission.name).font(.lab(.body, .semibold))
                        if !permission.required { LabTagChip(text: "Optional", ink: LabColor.muted) }
                    }
                    Text(permission.why).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                switch state {
                case .allowed:
                    HStack(spacing: 7) {
                        HelperCheck(size: 22)
                        Text("Allowed").font(.lab(.small, .semibold)).foregroundStyle(LabColor.liveText)
                    }
                    .accessibilityElement(children: .combine)
                case .needed:
                    Button("Allow") { actions.allow(permission) }.buttonStyle(.labPill(.white, .small))
                        .accessibilityLabel("Allow \(permission.name)")
                case .waiting:
                    HStack(spacing: 7) {
                        SetupSpinner()
                        Text(permission.needsSwitch ? "Waiting for Settings\u{2026}" : "Waiting\u{2026}")
                            .font(.lab(.small)).foregroundStyle(LabColor.muted)
                    }
                }
            }
            if state == .waiting, permission.needsSwitch {
                VStack(alignment: .leading, spacing: 8) {
                    Text(SetupRules.switchHint).font(.lab(.small)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 18) {
                        Button { actions.allow(permission) } label: { Text("Open Settings").labLink() }
                        if permission == .screen || permission == .inputMonitoring {
                            Button { actions.restart() } label: { Text(SetupRules.checkAgain).labLink() }
                                .help("Restarts Greenroom Lab. Use it if the switch is on and this row has not changed.")
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.leading, 38)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .labCard(corner: LabRadius.field)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var allowFooter: some View {
        let optionalOnly = SetupRules.requiredMissing(snapshot.permissions).isEmpty
        VStack(spacing: 10) {
            if snapshot.restarting {
                HStack(spacing: 8) { SetupSpinner(); Text(SetupRules.restarting).font(.lab(.small)).foregroundStyle(LabColor.muted) }
                    .frame(height: 44)
            } else {
                HStack(spacing: 10) {
                    if optionalOnly {
                        Button(SetupRules.skip, action: actions.skip).buttonStyle(.labPill())
                    }
                    Button(snapshot.walking ? "Waiting for you\u{2026}" : SetupRules.allowAll, action: actions.allowAll)
                        .buttonStyle(.labPill(snapshot.walking ? .quiet : .main))
                        .keyboardShortcut(.defaultAction)
                        .disabled(snapshot.walking)          // a moment of visible progress
                }
            }
            Text(optionalOnly ? SetupRules.requiredDone : SetupRules.localNetworkHint)
                .font(.lab(.caption)).foregroundStyle(LabColor.muted)
        }
    }

    // MARK: 2 Pair

    @ViewBuilder private var pair: some View {
        if let card = snapshot.pairing, card.phase != .closed {
            code(card)
        } else {
            VStack(spacing: 18) {
                header(SetupRules.pairTitle, SetupRules.pairInstruction(deviceName: snapshot.deviceName))
                PairIllustration(deviceName: snapshot.deviceName)
                if snapshot.pairing?.phase == .closed {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").labIcon(14)
                        Text(SetupRules.expired).font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(LabColor.amber)
                }
                nameField
                HStack(spacing: 8) { SetupSpinner(); Text(SetupRules.waitingForObserver).font(.lab(.small)).foregroundStyle(LabColor.muted) }
            }
        }
    }

    private var nameField: some View {
        HStack(spacing: 10) {
            Text("This Mac appears as:").font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize()
            if editing || startsEditing {
                TextField("Name", text: $draft).textFieldStyle(.lab(height: 34)).onSubmit(save)
                    .frame(width: 220)
                    .onAppear { if startsEditing { draft = snapshot.deviceName } }
                Button("Save", action: save).buttonStyle(.labPill(.quiet, .small))
            } else {
                Text(snapshot.deviceName).font(.lab(.small, .semibold)).lineLimit(2).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                Button { draft = snapshot.deviceName; editing = true } label: { Text("Edit").labLink() }
                    .buttonStyle(.plain).fixedSize()
                    .accessibilityLabel("Edit this Mac's name")
            }
        }
    }

    private func save() {
        if let name = SetupRules.cleanName(draft, current: snapshot.deviceName) { actions.rename(name) }
        editing = false
    }

    private func code(_ card: PairingCard) -> some View {
        VStack(spacing: 18) {
            header(card.phase == .paired ? PairingCardRules.pairedLine(hostName: card.hostName) : SetupRules.codeTitle,
                   card.phase == .paired ? "One moment\u{2026}" : "\(card.hostName.isEmpty ? "Your observer" : card.hostName) asked to pair with this Mac.")
            if card.phase == .paired {
                HelperCheck().frame(height: 88).accessibilityElement().accessibilityLabel("Paired")
            } else {
                HelperCodeBoxes(code: card.code, box: CGSize(width: 66, height: 88))
                if let tries = card.triesLeft {
                    Text(PairingCardRules.wrongCodeLine(triesLeft: tries)).font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                countdown(card)
                Text(PairingCardRules.hint).font(.lab(.caption)).foregroundStyle(LabColor.muted)
            }
        }
    }

    @ViewBuilder private func countdown(_ card: PairingCard) -> some View {
        switch clock {
        case .fixed(let now): expires(card, now)
        case .live: TimelineView(.periodic(from: .now, by: 1)) { expires(card, $0.date) }
        }
    }

    private func expires(_ card: PairingCard, _ now: Date) -> some View {
        Text("Expires in \(PairingCardRules.countdown(secondsLeft: PairingCardRules.secondsLeft(expiresAt: card.expiresAt, now: now)))")
            .font(.lab(.small)).monospacedDigit().foregroundStyle(LabColor.muted)
    }

    // MARK: 3 Ready

    private var ready: some View {
        VStack(spacing: 20) {
            header(SetupRules.readyTitle, SetupRules.readyBody)
            HelperCheck().padding(.vertical, 6)
        }
    }
}

/// One permission, when something in a test needs it and it is missing (`HelperSetupCoordinator`'s card panel).
struct PermissionCardView: View {
    static let width: CGFloat = 420

    var permission: SetupPermission
    var restarting = false
    var done = false
    var open: () -> Void = {}
    var restart: () -> Void = {}
    var later: () -> Void = {}

    var body: some View {
        VStack(spacing: 16) {
            LabBrandMark(height: 36)          // the window's title and the heading already say the name
            VStack(spacing: 8) {
                Text(PermissionAskRules.cardTitle(permission)).labHeading(.sheet).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(PermissionAskRules.cardWhy(permission)).foregroundStyle(LabColor.muted).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if done {
                VStack(spacing: 8) {
                    HelperCheck(size: 48)
                    Text(PermissionAskRules.done).font(.lab(.body, .semibold)).foregroundStyle(LabColor.liveText)
                }
                .accessibilityElement(children: .combine)
            } else if restarting {
                HStack(spacing: 8) { SetupSpinner(); Text(SetupRules.restarting).font(.lab(.small)).foregroundStyle(LabColor.muted) }
            } else {
                Text(SetupRules.switchHint).font(.lab(.small)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14).frame(maxWidth: .infinity)
                    .labCard(corner: LabRadius.field)
                HStack(spacing: 10) {
                    Button(PermissionAskRules.notNow, action: later).buttonStyle(.labPill())
                    Button(PermissionAskRules.openSettings, action: open).buttonStyle(.labPill(.main))
                }
                if permission == .screen || permission == .inputMonitoring {
                    Button(action: restart) { Text(SetupRules.checkAgain).labLink() }.buttonStyle(.plain)
                        .help("Restarts Greenroom Lab. Use it if the switch is on and this is still here.")
                }
            }
        }
        .padding(28)
        .frame(width: Self.width)
        .background(LabColor.surface)
        .labBase()
    }
}

/// What to look for on the other Mac: its Add machine sheet with this Mac's row and the Pair button.
private struct PairIllustration: View {
    let deviceName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(SetupRules.observerMac).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
            Text("Add a machine").font(.lab(.heading, .semibold))
            HStack(spacing: 10) {
                Image(systemName: "laptopcomputer").labIcon(15).foregroundStyle(LabColor.muted)
                Text(deviceName).font(.lab(.small, .semibold)).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text("Pair").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.onAct)
                    .padding(.horizontal, 14).frame(height: 28)
                    .background(LabColor.act, in: Capsule())
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
            .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
        }
        .padding(16)
        .frame(width: 400, alignment: .leading)
        .labCard()
        .accessibilityHidden(true)
    }
}
