//
//  LabPairSheet.swift
//
//  "Pair": opened by the Pair button on a nearby device (docs/specs/lab-ux.md, "Pairing"). It asks that device to show a
//  6-digit code on its OWN screen (`LabDeviceHub.requestCode`), then the person types the code here and the real exchange
//  runs (`LabDeviceHub.pair`: SPAKE2, both certificate fingerprints confirmed). The code never comes to this Mac.
//  The sheet leads with what to look at: a laptop with a card on its screen and "Type the code shown on Ana's MacBook";
//  six separate digit boxes, 3 + 3 (`LabDigitBoxRules`: typing moves along, paste fills all six, Delete goes back, the
//  sixth digit submits, so there is no Pair button to press); one line under them that changes (counting down; amber
//  after a wrong code with the tries left; closed); then a check and "Paired with Ana's MacBook" for a second before the
//  sheet closes. A device that cannot show a code (`no_display`) gets the `sudo grlab pair` words instead.
//  Cancel closes the sheet and takes the card off the tester's screen (`LabDeviceHub.cancelCode`).
//
//  `LabPairSheetBody` only draws the values it is given (so it can be rendered with sample data); `LabPairSheet` runs
//  the flow and the clock.
//
import SwiftUI

/// The sheet's state and its network steps. One per open sheet.
@MainActor
final class LabPairFlow: ObservableObject {
    @Published private(set) var stage: LabPairingRules.Stage = .asking
    @Published private(set) var message: String?
    @Published private(set) var busy = false
    /// The agent said its window is closed or the tries ran out: only a new request reopens it.
    @Published private(set) var closed: LabPairLineRules.ClosedReason?
    @Published private(set) var paired = false
    /// When the code on the device's screen stops working.
    @Published private(set) var expiresAt: Date?
    /// Counts up on every wrong code, so the boxes know to clear.
    @Published private(set) var wrongCount = 0
    private var ended = false

    private let hub: LabDeviceHub
    let device: LabFoundDevice
    /// Known only for a machine paired before.
    var family: LabOSFamily { hub.family(for: device.id) }

    init(hub: LabDeviceHub, device: LabFoundDevice) { self.hub = hub; self.device = device }

    /// Asks the device to show a code (again, after it closed its window).
    func request() {
        stage = .asking; message = nil; closed = nil; expiresAt = nil
        Task {
            let outcome = await hub.requestCode(from: device)
            let next = LabPairingRules.stage(for: outcome)
            if ended {
                // The sheet closed while the request was on its way: a device that accepted it must not keep its card up.
                if LabPairingRules.shouldCancel(stage: next, paired: false) { hub.cancelCode(on: device) }
                return
            }
            if case .waiting(let seconds) = outcome { expiresAt = Date().addingTimeInterval(TimeInterval(seconds)) }
            stage = next
        }
    }

    func submit(_ code: String) {
        guard !busy else { return }
        busy = true; message = nil
        Task {
            let verdict = await hub.pair(found: device, code: code)
            busy = false
            switch verdict {
            case .paired: paired = true
            case .windowClosed: closed = .triesUsedUp
            case .windowExpired: closed = .expired
            case .wrong: wrongCount += 1
            default: break
            }
            message = LabPairingRules.message(for: verdict)
        }
    }

    /// The sheet is going away (Cancel, Esc, or Done): a request the device accepted is cancelled unless pairing worked.
    func end() {
        guard !ended else { return }
        ended = true
        if LabPairingRules.shouldCancel(stage: stage, paired: paired) { hub.cancelCode(on: device) }
    }
}

/// Everything the sheet draws, as values.
struct LabPairSheetModel: Equatable {
    var deviceName: String
    var stage: LabPairingRules.Stage
    var digits: String
    var secondsLeft: Int?
    var message: String?
    var closed: LabPairLineRules.ClosedReason?
    var busy: Bool
    var paired: Bool
    /// What the machine runs, when it was paired before.
    var family = LabOSFamily.unknown

    var typing: Bool { if case .typing = stage { return true } else { return false } }
    var onScreen: Bool { if case .typing(let on) = stage { return on } else { return false } }
    var stoppedWords: String? { if case .stopped(let why) = stage { return why } else { return nil } }
    var canTypeCode: Bool { typing && closed == nil && !paired }
}

struct LabPairSheetBody: View {
    let model: LabPairSheetModel
    @Binding var typed: String
    var cancel: () -> Void = {}
    var pairAgain: () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var line: LabPairLineRules.Line {
        LabPairLineRules.line(deviceName: model.deviceName, secondsLeft: model.secondsLeft, message: model.message, closed: model.closed)
    }
    private var amber: Bool { line.tone == .amber }

    var body: some View {
        VStack(spacing: 18) {
            LabPairIllustration(success: model.paired).frame(width: 150, height: 96)
            if model.paired {
                Text(LabPairLineRules.successWords(deviceName: model.deviceName)).font(.system(size: 20, weight: .bold)).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Text(LabPairLineRules.title(deviceName: model.deviceName, onScreen: model.onScreen || !model.typing))
                    .font(.system(size: 20, weight: .bold)).tracking(-0.3).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if model.onScreen {
                    // The words over the code on the tester's Mac, so the two people can tell they are on the same step.
                    Text(LabPlatformCopy.typeTheCode(model.family)).font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            footer
        }
        .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 20)
        .frame(width: 440)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.25), value: model.paired)
    }

    @ViewBuilder private var content: some View {
        if let words = model.stoppedWords {
            Text(words).font(.callout).foregroundStyle(Color.labAmberText).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        } else if model.stage == .asking {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Asking \(model.deviceName) to show a code\u{2026}").font(.callout).foregroundStyle(.secondary) }
        } else {
            if !model.onScreen {
                VStack(spacing: 8) {
                    Text(LabPairLineRules.noDisplayWords(deviceName: model.deviceName)).font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    LabMonoField(text: LabPairLineRules.noDisplayCommand, copyHelp: "Copy the command")
                }
            }
            digitBoxes
            if model.onScreen || model.message != nil || model.closed != nil {
                Text(line.text).font(.system(size: 12.5))
                    .foregroundStyle(amber ? AnyShapeStyle(Color.labAmberText) : AnyShapeStyle(.secondary))
                    .monospacedDigit().multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(amber ? [] : .updatesFrequently)
            }
        }
    }

    private var digitBoxes: some View {
        let slots = LabDigitBoxRules.slots(typed)
        let active = LabDigitBoxRules.apply(typed: typed).active
        return ZStack {
            HStack(spacing: 8) {
                ForEach(0..<LabDigitBoxRules.count, id: \.self) { i in
                    if LabDigitBoxRules.hasGap(before: i) { Spacer().frame(width: 12) }
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quinary)
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(boxStroke(index: i, active: active), lineWidth: focused && i == active && model.canTypeCode ? 1.5 : 0.75)
                        Text(slots[i]).font(.system(size: 28, weight: .semibold, design: .monospaced))
                    }
                    .frame(width: 46, height: 58)
                }
            }
            .opacity(model.canTypeCode ? 1 : 0.5)
            // One hidden field takes everything typed or pasted; the boxes only draw it.
            TextField("", text: $typed)
                .textFieldStyle(.plain).foregroundStyle(.clear).tint(.clear).focused($focused)
                .disabled(!model.canTypeCode || model.busy)
                .opacity(0.02)
                .accessibilityLabel("Pairing code")
                .accessibilityValue(LabDigitBoxRules.spoken(typed))
                .accessibilityHint("Type the six digits shown on \(model.deviceName)'s screen. The last digit pairs.")
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onAppear { focused = true }
        .onChange(of: model.canTypeCode) { _, can in if can { focused = true } }
        .onChange(of: model.busy) { _, busy in if !busy, model.canTypeCode { focused = true } }
    }

    private func boxStroke(index: Int, active: Int) -> AnyShapeStyle {
        if amber && model.canTypeCode { return AnyShapeStyle(Color.labAmber) }
        if focused && index == active && model.canTypeCode { return AnyShapeStyle(Brand.green) }
        return AnyShapeStyle(Color(nsColor: .separatorColor))
    }

    private var footer: some View {
        HStack {
            if model.busy { ProgressView().controlSize(.small) }
            Spacer()
            if !model.paired {
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                if model.closed != nil || model.stoppedWords != nil {
                    Button("Pair", action: pairAgain).buttonStyle(.borderedProminent).tint(Brand.buttonFill).keyboardShortcut(.defaultAction)
                        .accessibilityHint("Asks the laptop for a new code")
                }
            }
        }
    }
}

/// A laptop with a card on its screen, or a check where the card was.
struct LabPairIllustration: View {
    let success: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.secondary.opacity(0.55), lineWidth: 2))
                    .frame(width: 118, height: 74)
                    .overlay {
                        if success {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(Brand.green)
                                .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                        } else {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quaternary)
                                .overlay(VStack(spacing: 4) {
                                    HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(Color.primary.opacity(0.6)).frame(width: 7, height: 10) } }
                                    HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(Color.primary.opacity(0.6)).frame(width: 7, height: 10) } }
                                })
                                .frame(width: 58, height: 38)
                        }
                    }
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.secondary.opacity(0.55)).frame(width: 140, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The real sheet: runs the flow and the countdown.
struct LabPairSheet: View {
    let done: () -> Void
    @StateObject private var flow: LabPairFlow
    @State private var typed = ""
    @State private var celebrating = false

    init(hub: LabDeviceHub, device: LabFoundDevice, done: @escaping () -> Void) {
        _flow = StateObject(wrappedValue: LabPairFlow(hub: hub, device: device))
        self.done = done
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            LabPairSheetBody(model: model(at: context.date), typed: $typed, cancel: cancel, pairAgain: { typed = ""; flow.request() })
        }
        .onAppear { flow.request() }
        .onDisappear { flow.end() }
        .onChange(of: typed) { old, new in
            let state = LabDigitBoxRules.apply(typed: new, previous: old)
            if state.digits != new { typed = state.digits }
            if state.submits, flow.stage.isTyping, !flow.busy { flow.submit(state.digits) }
        }
        .onChange(of: flow.wrongCount) { _, _ in typed = "" }
        .onChange(of: flow.closed) { _, why in if why != nil { typed = "" } }
        .onChange(of: flow.paired) { _, ok in
            guard ok else { return }
            celebrating = true
            // The check and "Paired with ..." stay for a second, then the sheet closes and the tile rises into Paired.
            Task { try? await Task.sleep(nanoseconds: 1_000_000_000); done() }
        }
    }

    private func model(at date: Date) -> LabPairSheetModel {
        LabPairSheetModel(deviceName: flow.device.name, stage: flow.stage, digits: typed,
                          secondsLeft: flow.expiresAt.map { max(0, Int($0.timeIntervalSince(date).rounded(.up))) },
                          message: flow.message, closed: flow.closed, busy: flow.busy, paired: flow.paired, family: flow.family)
    }

    private func cancel() { flow.end(); done() }
}

private extension LabPairingRules.Stage {
    var isTyping: Bool { if case .typing = self { return true } else { return false } }
}
