//
//  HelperSetupView.swift
//
//  What is inside the set-up window: the three steps across the top (1 Allow, 2 Pair, 3 Ready) and the step's content.
//  It only draws a `SetupSnapshot` and calls `SetupActions`, so `--render-cards` can draw every state off-screen
//  (HelperSetupRender). Fonts, spacing and colour as DESIGN.md: system fonts, brand tokens from `Brand`, amber only for
//  something that went wrong. Plain window background: glass is for floating controls, not for a page.
//
import AppKit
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
    static let width: CGFloat = 520

    var snapshot: SetupSnapshot
    var actions = SetupActions()
    var clock: CardClock = .live
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            steps.padding(.top, 18).padding(.bottom, 20)
            Divider()
            Group {
                switch snapshot.step {
                case .allow: allow
                case .pair: pair
                case .ready: ready
                }
            }
            .padding(24)
        }
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Steps

    private var steps: some View {
        HStack(spacing: 10) {
            ForEach(SetupStep.allCases, id: \.self) { step in
                let done = step.rawValue < snapshot.step.rawValue || (step == .ready && snapshot.step == .ready)
                let current = step == snapshot.step && !done
                if step != .allow {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 34, height: 1)
                }
                HStack(spacing: 7) {
                    ZStack {
                        Circle().fill(done || current ? Brand.buttonFill : Color.primary.opacity(0.08))
                        if done { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
                        else { Text("\(step.rawValue)").font(.system(size: 11, weight: .bold)).foregroundStyle(current ? Color.white : Color.secondary) }
                    }
                    .frame(width: 20, height: 20)
                    Text(step.title).font(.system(size: 12.5, weight: current ? .semibold : .regular))
                        .foregroundStyle(current ? Color.primary : Color.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(step.rawValue), \(step.title)\(done ? ", done" : current ? ", now" : "")")
            }
        }
    }

    private func header(_ title: String, _ words: String) -> some View {
        VStack(spacing: 6) {
            Image("SetupIcon").resizable().interpolation(.high).frame(width: 56, height: 56).accessibilityHidden(true)
            Text(title).font(.system(size: 19, weight: .bold)).tracking(-0.3).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(words).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 1 Allow

    private var allow: some View {
        VStack(spacing: 16) {
            header(SetupRules.allowTitle, SetupRules.allowWhy)
            VStack(spacing: 0) {
                ForEach(Array(SetupPermission.allCases.enumerated()), id: \.element) { index, permission in
                    if index > 0 { Divider() }
                    row(permission)
                }
            }
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            allowFooter
        }
    }

    private func row(_ permission: SetupPermission) -> some View {
        let state = SetupRules.rowState(permission, snapshot.permissions, waiting: snapshot.waiting)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Image(systemName: permission.symbol).font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(permission.name).font(.system(size: 13, weight: .semibold))
                        if !permission.required { Text("Optional").font(.system(size: 10.5)).foregroundStyle(.secondary) }
                    }
                    Text(permission.why).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                switch state {
                case .allowed:
                    Label("Allowed", systemImage: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.text)
                case .needed:
                    Button("Allow") { actions.allow(permission) }.buttonStyle(SetupButton())
                        .accessibilityLabel("Allow \(permission.name)")
                case .waiting:
                    HStack(spacing: 6) {
                        SetupSpinner()
                        Text(permission.needsSwitch ? "Waiting for Settings\u{2026}" : "Waiting\u{2026}")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                }
            }
            if state == .waiting, permission.needsSwitch {
                HStack(spacing: 8) {
                    Text(SetupRules.switchHint).font(.system(size: 11.5)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Open Settings") { actions.allow(permission) }.buttonStyle(SetupLink())
                    if permission == .screen || permission == .inputMonitoring {
                        Button(SetupRules.checkAgain) { actions.restart() }.buttonStyle(SetupLink())
                            .help("Restarts Greenroom Lab. Use it if the switch is on and this row has not changed.")
                    }
                }
                .padding(.leading, 36)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var allowFooter: some View {
        let optionalOnly = SetupRules.requiredMissing(snapshot.permissions).isEmpty
        VStack(spacing: 8) {
            if snapshot.restarting {
                HStack(spacing: 6) { SetupSpinner(); Text(SetupRules.restarting).font(.system(size: 12)).foregroundStyle(.secondary) }
            } else {
                HStack(spacing: 10) {
                    if optionalOnly {
                        Button(SetupRules.skip, action: actions.skip).buttonStyle(SetupButton(large: true))
                    }
                    Button(snapshot.walking ? "Waiting for you\u{2026}" : SetupRules.allowAll, action: actions.allowAll)
                        .buttonStyle(SetupButton(prominent: true, large: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled(snapshot.walking)          // a moment of visible progress
                }
            }
            Text(optionalOnly ? SetupRules.requiredDone : SetupRules.localNetworkHint)
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    // MARK: 2 Pair

    @ViewBuilder private var pair: some View {
        if let card = snapshot.pairing, card.phase != .closed {
            code(card)
        } else {
            VStack(spacing: 16) {
                header(SetupRules.pairTitle, SetupRules.pairInstruction(deviceName: snapshot.deviceName))
                PairIllustration(deviceName: snapshot.deviceName)
                if snapshot.pairing?.phase == .closed {
                    Label(SetupRules.expired, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(SetupColors.amberText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                nameField
                HStack(spacing: 6) { SetupSpinner(); Text(SetupRules.waitingForObserver).font(.system(size: 12)).foregroundStyle(.secondary) }
            }
        }
    }

    private var nameField: some View {
        HStack(spacing: 8) {
            Text("This Mac appears as:").font(.system(size: 12.5)).foregroundStyle(.secondary)
            if editing {
                TextField("Name", text: $draft).textFieldStyle(.roundedBorder).frame(width: 200).onSubmit(save)
                Button("Save", action: save).buttonStyle(SetupButton())
            } else {
                Text(snapshot.deviceName).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Button("Edit") { draft = snapshot.deviceName; editing = true }.buttonStyle(SetupLink())
                    .accessibilityLabel("Edit this Mac's name")
            }
        }
    }

    private func save() {
        if let name = SetupRules.cleanName(draft, current: snapshot.deviceName) { actions.rename(name) }
        editing = false
    }

    private func code(_ card: PairingCard) -> some View {
        let groups = PairingCardRules.codeGroups(card.code)
        return VStack(spacing: 14) {
            header(card.phase == .paired ? PairingCardRules.pairedLine(hostName: card.hostName) : SetupRules.codeTitle,
                   card.phase == .paired ? "One moment\u{2026}" : "\(card.hostName.isEmpty ? "Your observer" : card.hostName) asked to pair with this Mac.")
            if card.phase == .paired {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(Brand.text).accessibilityLabel("Paired")
                    .frame(height: 96)
            } else {
                HStack(spacing: PairingCardRules.groupGap) {
                    Text(groups.0)
                    if let second = groups.1 { Text(second) }
                }
                .font(.system(size: 64, weight: .semibold, design: .monospaced)).tracking(4)
                .frame(maxWidth: .infinity).frame(height: 96)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Pairing code \(card.code.map(String.init).joined(separator: " "))")
                if let tries = card.triesLeft {
                    Text(PairingCardRules.wrongCodeLine(triesLeft: tries)).font(.system(size: 12.5)).foregroundStyle(SetupColors.amberText)
                }
                countdown(card)
                Text(PairingCardRules.hint).font(.system(size: 12)).foregroundStyle(.secondary)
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
            .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
    }

    // MARK: 3 Ready

    private var ready: some View {
        VStack(spacing: 14) {
            header(SetupRules.readyTitle, SetupRules.readyBody)
            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(Brand.text).accessibilityHidden(true)
                .padding(.vertical, 6)
        }
    }
}

enum SetupColors {
    /// `--net-text` on light, `--net` lifted on dark (DESIGN.md: amber text under 14 pt).
    static let amberText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0xF0 / 255, green: 0xB2 / 255, blue: 0x4A / 255, alpha: 1)
            : NSColor(srgbRed: 0x96 / 255, green: 0x60 / 255, blue: 0x0A / 255, alpha: 1)
    })
}

/// The window's buttons. Drawn here so the primary one stays green when the window is behind System Settings.
struct SetupButton: ButtonStyle {
    var prominent = false
    var large = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 13 : 12, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, large ? 22 : 12).padding(.vertical, large ? 8 : 4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(prominent ? Brand.buttonFill : Color.primary.opacity(0.09)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.55)
            .contentShape(Rectangle())
    }
}

struct SetupLink: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Brand.link)
            .opacity(configuration.isPressed ? 0.6 : 1).contentShape(Rectangle()).fixedSize()
    }
}

/// A still arc: an AppKit progress view draws nothing in the off-screen render, and waiting here is the person's turn.
struct SetupSpinner: View {
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().trim(from: 0.1, to: 0.8).stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .frame(width: 11, height: 11)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityHidden(true)
    }
}

/// One permission, when something in a test needs it and it is missing (`HelperSetupCoordinator`'s card panel).
struct PermissionCardView: View {
    static let width: CGFloat = 380

    var permission: SetupPermission
    var restarting = false
    var done = false
    var open: () -> Void = {}
    var restart: () -> Void = {}
    var later: () -> Void = {}

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image("SetupIcon").resizable().interpolation(.high).frame(width: 56, height: 56).accessibilityHidden(true)
                Text(PermissionAskRules.cardTitle(permission)).font(.system(size: 15, weight: .bold)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(PermissionAskRules.cardWhy(permission)).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if done {
                Label(PermissionAskRules.done, systemImage: "checkmark.circle.fill").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Brand.green)
            } else if restarting {
                HStack(spacing: 8) { SetupSpinner(); Text(SetupRules.restarting).font(.system(size: 12)).foregroundStyle(.secondary) }
            } else {
                Text(SetupRules.switchHint).font(.system(size: 12)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12).frame(maxWidth: .infinity)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 12) {
                    Button(PermissionAskRules.notNow, action: later).buttonStyle(SetupButton(large: true))
                    Button(PermissionAskRules.openSettings, action: open).buttonStyle(SetupButton(prominent: true, large: true))
                }
                if permission == .screen || permission == .inputMonitoring {
                    Button(SetupRules.checkAgain, action: restart).buttonStyle(SetupLink())
                        .help("Restarts Greenroom Lab. Use it if the switch is on and this is still here.")
                }
            }
        }
        .padding(24)
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// What to look for on the other Mac: its Add machine sheet with this Mac's row and the Pair button.
private struct PairIllustration: View {
    let deviceName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(SetupRules.observerMac).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            Text("Add a machine").font(.system(size: 13, weight: .bold))
            HStack(spacing: 10) {
                Image(systemName: "laptopcomputer").foregroundStyle(.secondary)
                Text(deviceName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text("Pair").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Brand.buttonFill))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        .accessibilityHidden(true)
    }
}
