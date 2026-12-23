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
        Text(word).font(.system(size: 11, weight: .medium)).monospacedDigit().lineLimit(1).help(word)
            .foregroundStyle(style)
    }

    private var style: AnyShapeStyle {
        switch dot {
        case .warning: return AnyShapeStyle(Color.labAmberText)
        case .recording: return AnyShapeStyle(Color.red)
        case .ring: return AnyShapeStyle(Brand.text)
        case .running, .lock, .sleep, .offline, .waiting: return AnyShapeStyle(.secondary)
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
        .frame(width: 12, height: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(family.name)
        .help(family.name)
    }

    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.system(size: 10, weight: .medium)) }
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
            Text(notice).font(.system(size: 11)).foregroundStyle(Color.labAmberText)
                .fixedSize(horizontal: false, vertical: true)
            Button(LabDeviceRules.showSetupTitle(name: deviceName), action: show)
                .buttonStyle(.bordered).controlSize(.small).lineLimit(1)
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
            line { text(words, .secondary); button("Update", why) }
        case let .updating(words):
            line { ProgressView().controlSize(.small).scaleEffect(compact ? 0.7 : 1); text(words, .secondary) }
        case let .updated(words):
            line { Image(systemName: "checkmark.circle").font(.system(size: 11)).foregroundStyle(Brand.text); text(words, .secondary) }
        case let .failed(reason, why):
            line {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(Color.labAmber)
                text(reason, Color.labAmberText).help(reason)
                button("Try again", why)
            }
        }
    }

    private func line<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }.accessibilityElement(children: .contain)
    }

    private func text(_ words: String, _ color: Color) -> some View {
        Text(words).font(.system(size: 11)).foregroundStyle(color).lineLimit(compact ? 1 : 3).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func button(_ title: String, _ why: String?) -> some View {
        let label = Button(title, action: update)
        Group {
            if compact { label.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.link) }
            else { label.buttonStyle(.bordered).controlSize(.small) }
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
                    Text("Set up your lab laptops").font(.system(size: 20, weight: .heavy)).tracking(-0.3)
                        .accessibilityAddTraits(.isHeader)
                }
                HStack(spacing: 6) {
                    Text("Three steps, once per laptop.").font(.callout).foregroundStyle(.secondary)
                    Link("Full instructions", destination: Self.instructions).font(.callout).foregroundStyle(Brand.link)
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
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func step<Content: View>(_ n: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Circle().fill(Brand.buttonFill))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 14, weight: .semibold))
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
        GreenroomSegmented("Tester computer", selection: $system, options: LabInstallSystem.allCases) { Text($0.title) }
            .fixedSize()
    }
}

/// What the tester sees: the set-up window in small. A picture, not controls.
struct LabTesterPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What the tester sees").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            VStack(spacing: 7) {
                Text(SetupRules.allowTitle).font(.system(size: 12, weight: .bold))
                VStack(spacing: 4) {
                    ForEach(SetupPermission.allCases.filter(\.required), id: \.self) { permission in
                        HStack(spacing: 8) {
                            Image(systemName: permission.symbol).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
                            Text(permission.name).font(.system(size: 11))
                            Spacer()
                            if permission == .screen {
                                Text("Allow").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 7).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.09)))
                            } else {
                                Text("\u{2713} Allowed").font(.system(size: 10, weight: .semibold)).foregroundStyle(Brand.text)
                            }
                        }
                    }
                }
                Text(SetupRules.allowAll).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Brand.buttonFill))
            }
            .padding(10).frame(width: 280)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename machine").font(.system(size: 17, weight: .bold))
            Text("This is the name on its card and in recordings. The laptop keeps its own name.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Name", text: $name).textFieldStyle(.greenroom).onSubmit(rename)
                .accessibilityLabel("Machine name")
            if let failure { Text(failure).font(.callout).foregroundStyle(Color.labAmberText) }
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Rename", action: rename).buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .keyboardShortcut(.defaultAction).unavailable(because: reason)
            }
        }
        .padding(22).frame(width: 400)
    }

    private func rename() {
        guard reason == nil else { return }
        if let why = commit(name) { failure = why } else { done() }
    }
}
