//
//  LabPairSheet.swift
//
//  "Pair": opened by the Pair button on a found device. It asks that device to show a 6-digit code on its OWN screen
//  (`LabDeviceHub.requestCode`), then the person types the code here and the real exchange runs (`LabDeviceHub.pair`: SPAKE2, both
//  certificate fingerprints confirmed). The code never comes to this Mac. Shape follows PhonePairingSheet / ScanToJoinSheet
//  (App/UI/): title, one line of help, status line, Done.
//
//  A device that cannot show a code (no one signed in, helper not running) answers `no_display`: the sheet then tells the person
//  to run `sudo grlab pair` on it and type that code instead. The agent counts the tries (three wrong ones close its window)
//  and the 5 minutes; the words come from `LabPairingRules` and `LabPairWords`. Closing the sheet without pairing (Cancel, Esc)
//  tells a device that accepted the request to close its window and hide the card (`LabDeviceHub.cancelCode`).
//
import SwiftUI

/// The sheet's state and its three network steps. One per open sheet.
@MainActor
final class LabPairFlow: ObservableObject {
    @Published private(set) var stage: LabPairingRules.Stage = .asking
    @Published private(set) var message: String?
    @Published private(set) var busy = false
    /// The agent said its window is closed or the tries ran out: only a new request reopens it.
    @Published private(set) var closed = false
    @Published private(set) var paired = false
    private var ended = false

    private let hub: LabDeviceHub
    let device: LabFoundDevice

    init(hub: LabDeviceHub, device: LabFoundDevice) { self.hub = hub; self.device = device }

    /// Asks the device to show a code (again, after it closed its window).
    func request() {
        stage = .asking; message = nil; closed = false
        Task {
            let outcome = await hub.requestCode(from: device)
            let next = LabPairingRules.stage(for: outcome)
            if ended {
                // The sheet closed while the request was on its way: a device that accepted it must not keep its card up.
                if LabPairingRules.shouldCancel(stage: next, paired: false) { hub.cancelCode(on: device) }
                return
            }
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
            case .windowClosed, .windowExpired: closed = true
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

struct LabPairSheet: View {
    let done: () -> Void
    @StateObject private var flow: LabPairFlow
    @State private var typed = ""
    @FocusState private var focused: Bool

    init(hub: LabDeviceHub, device: LabFoundDevice, done: @escaping () -> Void) {
        _flow = StateObject(wrappedValue: LabPairFlow(hub: hub, device: device))
        self.done = done
    }

    private var typing: Bool { if case .typing = flow.stage { return true } else { return false } }

    private var blockReason: String? {
        if flow.busy { return "Pairing\u{2026}" }
        if !typing { return "Waiting for \(flow.device.name) to show a code." }
        return LabPairingRules.pairBlockReason(typed: typed, closed: flow.closed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pair \(flow.device.name)").font(.system(size: 20, weight: .heavy)).tracking(-0.3)
            Text(LabPairingRules.prompt(flow.stage, deviceName: flow.device.name))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if typing {
                TextField("000000", text: $typed)
                    .textFieldStyle(.greenroom).controlSize(.large)
                    .font(.system(size: 28, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .focused($focused)
                    .onChange(of: typed) { _, new in
                        let clean = LabPairingRules.sanitized(new)
                        if clean != new { typed = clean }
                    }
                    .onSubmit(submit)
                    .accessibilityLabel("Pairing code")
            }
            if let message = flow.message {
                Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if flow.busy || flow.stage == .asking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                if flow.closed || isStopped {
                    Button("Ask again") { typed = ""; flow.request() }
                        .buttonStyle(.borderedProminent).tint(Brand.buttonFill).keyboardShortcut(.defaultAction)
                } else {
                    Button("Pair", action: submit)
                        .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                        .keyboardShortcut(.defaultAction)
                        .unavailable(because: blockReason)
                }
            }
        }
        .padding(24).frame(width: 420)
        .onAppear { flow.request() }
        .onDisappear { flow.end() }
        .onChange(of: typing) { _, now in if now { focused = true } }
        .onChange(of: flow.paired) { _, ok in if ok { done() } }
    }

    private var isStopped: Bool { if case .stopped = flow.stage { return true } else { return false } }

    private func cancel() { flow.end(); done() }

    private func submit() {
        guard blockReason == nil else { return }
        flow.submit(typed)
    }
}
