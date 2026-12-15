//
//  PermissionSetupView.swift
//  Greenroom
//
//  The setup guide's permissions section: one step per permission, the same shape every time.
//  Icon, one plain line of why, a status chip with four honest states, a live proof, one primary
//  button, and Continue (a required step can only be skipped with "Skip for now", and Home keeps
//  flagging it). Decisions are SetupStepRules'; the live checks are PermissionSetupModel's.
//
import AppKit
import SwiftUI

struct PermissionSetupView: View {
    @StateObject private var model: PermissionSetupModel
    let inMeeting: Bool
    /// Where the section's last step leads (the guide's next page).
    let finish: () -> Void
    /// Where Back on the first step leads (the guide's previous page).
    let back: () -> Void

    init(model: @autoclosure @escaping () -> PermissionSetupModel, start: SetupPermission?, inMeeting: Bool,
         back: @escaping () -> Void, finish: @escaping () -> Void) {
        _model = StateObject(wrappedValue: {
            let m = model()
            if let start { m.enter(start) }
            return m
        }())
        self.inMeeting = inMeeting
        self.back = back
        self.finish = finish
    }

    private var steps: [SetupPermission] { model.steps }
    private var index: Int { steps.firstIndex(of: model.current) ?? 0 }
    private var state: SetupStepState { model.state(model.current) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Allow what Greenroom needs").font(.title.bold())
                Text("Each one is asked here, once, and checked for real. Step \(index + 1) of \(steps.count).")
                    .foregroundStyle(.secondary)
            }
            dots
            card
            Spacer(minLength: 0)
            navigation
        }
        .padding(.horizontal, 8)
        .onAppear { model.begin() }
        .onDisappear { model.end() }
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(steps) { step in
                let s = model.state(step)
                Button { model.enter(step) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: s == .allowed ? "checkmark.circle.fill" : SetupStepRules.symbol(step))
                            .font(.caption)
                        if step == model.current { Text(SetupStepRules.title(step)).font(.caption.weight(.semibold)) }
                    }
                    .foregroundStyle(step == model.current ? Color.primary : (s == .allowed ? Brand.text : Color.secondary))
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(Capsule().fill(step == model.current ? Color.secondary.opacity(0.18) : .clear))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(SetupStepRules.title(step)), \(SetupStepRules.chipWords(s))")
                .help(SetupStepRules.title(step))
            }
            Spacer()
        }
    }

    private var card: some View {
        let step = model.current
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: SetupStepRules.symbol(step))
                    .font(.title2.weight(.semibold))
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(SetupStepRules.title(step)).font(.title3.bold())
                        Text(SetupStepRules.isRequired(step) ? "Required" : "Optional")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(SetupStepRules.why(step)).foregroundStyle(.secondary)
                }
                Spacer()
                chip
            }
            proof
            if let note { Text(note).font(.callout).foregroundStyle(state == .allowedNotWorking || state == .off ? Brand.netText : Color.secondary)
                .fixedSize(horizontal: false, vertical: true) }
            if inMeeting {
                Label("A meeting is running. Finish this after it ends, so no prompt interrupts it.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            buttons
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private var chip: some View {
        let s = state
        let good = s == .allowed
        let bad = s == .off || s == .allowedNotWorking
        return HStack(spacing: 5) {
            Image(systemName: good ? "checkmark.circle.fill" : (bad ? "exclamationmark.triangle.fill" : "circle.dotted"))
                .font(.system(size: 10, weight: .bold))
            Text(SetupStepRules.chipWords(s)).font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(good ? Brand.text : (bad ? Brand.netText : Color.secondary))
        .padding(.horizontal, 10).frame(height: 26)
        .background(Capsule().fill((good ? Brand.green : (bad ? Brand.net : Color.secondary)).opacity(0.14)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(SetupStepRules.chipWords(s))")
    }

    private var note: String? {
        if let problem = model.problem { return problem }
        if model.current == .screenRecording, state == .allowedNotWorking, !model.screenReopened {
            return "macOS applies Screen Recording after Greenroom reopens. Reopen it and this step checks again."
        }
        if model.current == .browser, state == .notAsked, model.flags[.browser] == .notAsked {
            return "Open your browser first; macOS can only ask about an app that is running."
        }
        return SetupStepRules.stateNote(model.current, state)
    }

    // MARK: Proof

    @ViewBuilder private var proof: some View {
        if [.microphone, .camera, .screenRecording].contains(model.current), model.currentProvenByRunning {
            Label("Working in the meeting that is running.", systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary)
        } else if [.microphone, .camera, .screenRecording].contains(model.current), state == .allowedNotChecked {
            EmptyView()
        } else {
            liveProof
        }
    }

    @ViewBuilder private var liveProof: some View {
        switch model.current {
        case .microphone where model.flags[.microphone] == .allowed:
            VStack(alignment: .leading, spacing: 6) {
                LevelBar(level: model.level)
                Text(model.deviceName.map { "Listening to \($0)" } ?? "Opening your microphone\u{2026}")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .camera where model.flags[.camera] == .allowed:
            HStack(spacing: 10) {
                Group {
                    if let image = model.thumbnail {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .frame(width: 160, height: 90)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
                Text(model.deviceName ?? "Opening your camera\u{2026}").font(.caption).foregroundStyle(.secondary)
            }
        case .screenRecording where model.screenPicture != nil:
            Image(nsImage: model.screenPicture!).resizable().scaledToFit()
                .frame(width: 200)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("One picture of your screen")
        case .notifications where model.testSent:
            Label("A test notification was sent.", systemImage: "bell.badge").font(.callout).foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        let step = model.current
        HStack(spacing: 10) {
            switch SetupStepRules.primaryAction(state) {
            case .ask:
                Button(SetupStepRules.grantTitle(step)) { model.grant(step) }
                    .buttonStyle(.borderedProminent).unavailable(because: ButtonReasons.permissionInMeeting(inMeeting: inMeeting))
            case .openSettings:
                Button("Open System Settings") { model.openSettings(step) }.buttonStyle(.borderedProminent)
            case .openSettingsAndFinder:
                if SetupStepRules.needsRelaunch(step, state), !model.screenReopened {
                    Button("Quit & Reopen") { model.quitAndReopen() }
                        .buttonStyle(.borderedProminent).unavailable(because: ButtonReasons.permissionInMeeting(inMeeting: inMeeting))
                    Button("Open System Settings") { model.openSettings(step) }
                } else {
                    Button("Open System Settings") { model.openSettings(step) }.buttonStyle(.borderedProminent)
                    Button("Show this copy in Finder") { model.showThisCopy() }
                    if step == .screenRecording {
                        Button("Quit & Reopen") { model.quitAndReopen() }.unavailable(because: ButtonReasons.permissionInMeeting(inMeeting: inMeeting))
                    }
                }
            case .none:
                if state == .allowed, step == .notifications {
                    Button("Send a test notification") { model.grant(.notifications) }.unavailable(because: ButtonReasons.permissionInMeeting(inMeeting: inMeeting))
                }
            }
            Spacer()
        }
    }

    // MARK: Navigation

    private var navigation: some View {
        HStack(spacing: 12) {
            Button("Back") { if index > 0 { model.enter(steps[index - 1]) } else { back() } }
            Spacer()
            if state != .allowed, state != .allowedNotChecked {
                Button(SetupStepRules.isRequired(model.current) ? "Skip for now" : "Skip") { advance() }
                    .help(SetupStepRules.isRequired(model.current) ? "Home keeps a Finish setup button until this works." : "You can allow this later.")
            }
            Button(index == steps.count - 1 ? "Done with permissions" : "Continue") { advance() }
                .buttonStyle(.borderedProminent)
                .unavailable(because: ButtonReasons.continuePermission(allowed: state == .allowed || state == .allowedNotChecked))
        }
    }

    private func advance() {
        model.forgetResumeIfDone()
        if index < steps.count - 1 { model.enter(steps[index + 1]) } else { finish() }
    }
}

private struct LevelBar: View {
    let level: Double
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(Brand.green).frame(width: max(4, proxy.size.width * level))
            }
        }
        .frame(height: 8)
        .animation(.easeOut(duration: 0.08), value: level)
        .accessibilityLabel("Microphone level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}
