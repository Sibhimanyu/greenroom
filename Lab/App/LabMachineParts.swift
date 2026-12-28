//
//  LabMachineParts.swift
//
//  Pieces the machine screens share: the permissions notice with Show setup, the agent-update line, the three-step setup
//  guide (the empty grid and Help) and the Rename sheet.
//
import SwiftUI

// MARK: The status word

/// The one way a machine's state is written, beside its `LabStateDot`: red while recording, amber for a problem, green
/// while you have it, quiet otherwise.
struct LabStatusWord: View {
    let dot: LabMachineState.Dot
    let word: String

    var body: some View {
        Text(word).font(.lab(.small, dot == .recording ? .semibold : .regular)).monospacedDigit().lineLimit(1).help(word)
            .foregroundStyle(style)
    }

    private var style: Color {
        switch dot {
        case .warning: return LabColor.amber
        case .recording: return LabColor.red
        case .ring: return LabColor.liveText
        case .running, .lock, .sleep, .offline, .waiting: return LabColor.muted
        }
    }
}

// MARK: The operating system

/// The small mark before a machine's model. Takes the text's colour.
struct LabOSGlyph: View {
    let family: LabOSFamily

    var body: some View {
        Group {
            switch family {
            case .mac: symbol("apple.logo")
            case .linux: symbol("terminal")
            case .unknown: symbol("desktopcomputer")
            case .windows:
                // Four plain panes, not the coloured logo.
                VStack(spacing: 1) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: 1) { ForEach(0..<2, id: \.self) { _ in Rectangle().frame(width: 3.5, height: 3.5) } }
                    }
                }
            }
        }
        .frame(width: 13, height: 13)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(family.name)
        .help(family.name)
    }

    private func symbol(_ name: String) -> some View { Image(systemName: name).labIcon(11) }
}

// MARK: Permissions on the device

/// What is off on the device, in amber, and the button that opens its set-up window there.
struct LabSetupNotice: View {
    let notice: String
    let deviceName: String
    var reason: String?
    var show: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(notice).font(.lab(.caption)).foregroundStyle(LabColor.amber)
                .fixedSize(horizontal: false, vertical: true)
            Button(LabDeviceRules.showSetupTitle(name: deviceName), action: show)
                .buttonStyle(.labPill(.quiet, .small))
                .unavailable(because: reason)
                .help(reason ?? "Opens the set-up window on \(deviceName)")
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: Agent update

/// The agent-update line of a device: available with Update, the running step, updated, or what went wrong with Try again.
/// `compact` is the one-line form.
struct LabUpdateRow: View {
    let display: LabUpdateDisplay
    let deviceName: String
    var compact = false
    var update: () -> Void = {}

    var body: some View {
        switch display {
        case .none: EmptyView()
        case let .available(words, _, why):
            line { text(words, LabColor.muted); button("Update", why) }
        case let .updating(words):
            line { ProgressView().controlSize(.small).scaleEffect(compact ? 0.7 : 1); text(words, LabColor.muted) }
        case let .updated(words):
            line { Image(systemName: "checkmark.circle").labIcon(12).foregroundStyle(LabColor.liveText); text(words, LabColor.muted) }
        case let .failed(reason, why):
            line {
                Image(systemName: "exclamationmark.triangle").labIcon(12).foregroundStyle(LabColor.amber)
                text(reason, LabColor.amber).help(reason)
                button("Try again", why)
            }
        }
    }

    private func line<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }.accessibilityElement(children: .contain)
    }

    private func text(_ words: String, _ color: Color) -> some View {
        Text(words).font(.lab(.caption)).foregroundStyle(color).lineLimit(compact ? 1 : 3).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func button(_ title: String, _ why: String?) -> some View {
        let label = Button(title, action: update)
        Group {
            if compact { label.buttonStyle(.plain).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.act).underline() }
            else { label.buttonStyle(.labPill(.quiet, .small)) }
        }
        .fixedSize()
        .unavailable(because: why)
        .help(why ?? "Installs the new agent on \(deviceName)")
        .accessibilityLabel("\(title): \(deviceName)")
    }
}

// MARK: The setup guide

/// First run, and from Help: three numbered steps in a narrow column.
struct LabSetupGuide: View {
    static let instructions = URL(string: "https://sibhimanyu.github.io/greenroom/lab/")!

    /// Off where the page already has a title of its own (the empty grid).
    var showsTitle = true
    @State private var system = LabInstallSystem.macLinux

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                if showsTitle {
                    Text("Set up your lab laptops").labHeading(.sheet)
                        .accessibilityAddTraits(.isHeader)
                }
                HStack(spacing: 6) {
                    Text("Three steps, once per laptop.").foregroundStyle(LabColor.muted)
                    Link("Full instructions", destination: Self.instructions).font(.lab(.body, .semibold)).foregroundStyle(LabColor.act).underline()
                }
            }
            step(1, "Install on each lab laptop") {
                LabInstallSwitch(system: $system)
                body_(system.installStep)
                LabMonoField(text: system.command, copyHelp: "Copy the install command")
            }
            step(2, system.allowTitle) {
                body_(system.allowWords)
                if system == .macLinux { LabTesterPreview() }
            }
            step(3, "Come back here and press Pair") {
                body_("Press Add machine, then Pair next to it, and type the code its window shows.")
            }
        }
    }

    private func body_(_ text: String) -> some View {
        Text(text).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func step<Content: View>(_ n: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.lab(.small, .semibold)).foregroundStyle(LabColor.onAct)
                .frame(width: 26, height: 26).background(Circle().fill(LabColor.act))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.lab(.heading, .semibold))
                content()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(n): \(title)")
    }
}

/// Which command to show: a Mac (and Linux) or a Windows PC.
struct LabInstallSwitch: View {
    @Binding var system: LabInstallSystem

    var body: some View {
        LabSegmented("Tester computer", selection: $system, options: LabInstallSystem.allCases, size: .small) { Text($0.title) }
            .fixedSize()
    }
}

/// What the tester sees: the set-up window in small. A picture, not controls.
struct LabTesterPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What the tester sees").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
            VStack(spacing: 7) {
                Text(SetupRules.allowTitle).font(.lab(.small, .semibold))
                VStack(spacing: 4) {
                    ForEach(SetupPermission.allCases.filter(\.required), id: \.self) { permission in
                        HStack(spacing: 8) {
                            Image(systemName: permission.symbol).labIcon(12).foregroundStyle(LabColor.muted).frame(width: 16)
                            Text(permission.name).font(.lab(.caption))
                            Spacer()
                            if permission == .screen {
                                Text("Allow").font(.lab(.tiny, .semibold)).padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(Capsule().fill(LabColor.surface))
                            } else {
                                Text("\u{2713} Allowed").font(.lab(.tiny, .semibold)).foregroundStyle(LabColor.liveText)
                            }
                        }
                    }
                }
                Text(SetupRules.allowAll).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.onAct)
                    .padding(.horizontal, 16).padding(.vertical, 4)
                    .background(Capsule().fill(LabColor.act))
            }
            .padding(14).frame(width: 290)
            .labCard(corner: LabRadius.field)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The tester sees a window titled \(SetupRules.allowTitle), with an \(SetupRules.allowAll) button.")
    }
}

/// Rename: one field, the Rename button says why it is dimmed.
struct LabRenameSheet: View {
    let current: String
    let others: [String]
    let commit: (String) -> String?
    let done: () -> Void
    @State private var name: String
    @State private var failure: String?

    init(current: String, others: [String], commit: @escaping (String) -> String?, done: @escaping () -> Void) {
        self.current = current; self.others = others; self.commit = commit; self.done = done
        _name = State(initialValue: current)
    }

    private var reason: String? { LabDeviceViewRules.renameBlockReason(name, others: others) }

    var body: some View {
        LabDialog(title: "Rename machine", message: "This is the name on its card and in recordings. The laptop keeps its own name.") {
            TextField("Name", text: $name).textFieldStyle(.lab(height: 44)).onSubmit(rename)
                .accessibilityLabel("Machine name")
            if let failure { Text(failure).font(.lab(.small)).foregroundStyle(LabColor.amber) }
        } buttons: {
            Spacer()
            Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("Rename", action: rename).buttonStyle(.labPill(.main))
                .keyboardShortcut(.defaultAction).unavailable(because: reason)
        }
    }

    private func rename() {
        guard reason == nil else { return }
        if let why = commit(name) { failure = why } else { done() }
    }
}
